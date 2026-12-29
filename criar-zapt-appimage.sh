#!/usr/bin/env bash
# Zapt: gera o AppImage (baixador e conversor de vídeo/música) para Ubuntu/Zorin x86_64, com ffmpeg, Deno e jq embutidos.
# O app tem menu para baixar MÚSICA ou VÍDEO escolhendo formato e qualidade (com o
# tamanho estimado antes de baixar), converter arquivos para Discord/WhatsApp/redes
# sociais e atualizar o yt-dlp.
#
# Uso:
#   ./criar-zapt-appimage.sh                # completo (~215 MB)
#   ./criar-zapt-appimage.sh --sem-deno     # sem Deno (YouTube pode falhar)
#   ./criar-zapt-appimage.sh --sem-ffmpeg   # sem ffmpeg (sem MP3, sem conversão)
#
#   ./criar-zapt-appimage.sh --so-dependencias   # só confere/instala as dependências
#   ./criar-zapt-appimage.sh --limpar-cache      # apaga os downloads guardados (~215 MB) e sai
#   ./criar-zapt-appimage.sh --sem-cache         # baixa tudo de novo, sem usar nem guardar o cache
#
# Os downloads ficam em ~/.cache/zapt: ao rodar de novo, só baixa o que tiver versão nova.
#
# As dependências (curl, xz-utils, unzip, zenity e a biblioteca FUSE) são conferidas e
# instaladas automaticamente com apt; só pede a sua senha se algo estiver faltando.
# O arquivo zapt-x86_64.AppImage é criado na pasta onde você rodar o script.
# Se já existir um, ele é guardado como zapt-x86_64.AppImage.anterior.
set -euo pipefail

WITH_FFMPEG=1
WITH_DENO=1
ONLY_DEPS=0
USE_CACHE=1
CLEAN_CACHE=0
for arg in "$@"; do
    case "$arg" in
        --sem-ffmpeg) WITH_FFMPEG=0 ;;
        --sem-deno)   WITH_DENO=0 ;;
        --so-dependencias) ONLY_DEPS=1 ;;
        --sem-cache)  USE_CACHE=0 ;;
        --limpar-cache) CLEAN_CACHE=1 ;;
        -h|--help)    sed -n '2,20p' "$0"; exit 0 ;;
        *) echo "Opção desconhecida: $arg" >&2; exit 1 ;;
    esac
done

if [ "$(uname -m)" != "x86_64" ]; then
    echo "Este script gera AppImage apenas para x86_64." >&2
    exit 1
fi

CACHE_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/zapt"
if [ "$CLEAN_CACHE" = 1 ]; then
    rm -rf "$CACHE_DIR"
    echo "Cache apagado: $CACHE_DIR"
    exit 0
fi

# ---------------------------------------------------------------------------
# Dependências: confere o que falta e instala sozinho (Ubuntu, Zorin, Mint, Debian)
# ---------------------------------------------------------------------------
echo "==> Conferindo dependências..."
MISSING=()
need_cmd() { command -v "$1" >/dev/null 2>&1 || MISSING+=("$2"); }
need_cmd curl curl
need_cmd tar tar
[ "$WITH_FFMPEG" = 1 ] && need_cmd xz xz-utils
[ "$WITH_DENO" = 1 ] && need_cmd unzip unzip
need_cmd zenity zenity          # janelas do app (sem ele, o app usa o terminal)
# FUSE 2: necessário para abrir qualquer AppImage (o nome do pacote muda conforme a versão)
if ! ldconfig -p 2>/dev/null | grep -q 'libfuse\.so\.2'; then
    if apt-cache show libfuse2t64 >/dev/null 2>&1; then MISSING+=(libfuse2t64); else MISSING+=(libfuse2); fi
fi

if [ "${#MISSING[@]}" -gt 0 ]; then
    echo "    Faltam: ${MISSING[*]}"
    if command -v apt-get >/dev/null 2>&1; then
        SUDO=""
        if [ "$(id -u)" -ne 0 ]; then
            if command -v sudo >/dev/null 2>&1; then SUDO="sudo"; else echo "    Sem permissão de administrador (sudo não encontrado)." >&2; fi
        fi
        echo "    Instalando (pode pedir a sua senha)..."
        $SUDO apt-get install -y "${MISSING[@]}" ||
            { $SUDO apt-get update && $SUDO apt-get install -y "${MISSING[@]}"; } ||
            echo "    Não consegui instalar tudo automaticamente." >&2
    else
        echo "    Este sistema não usa apt. Instale manualmente: ${MISSING[*]}" >&2
    fi
else
    echo "    Tudo certo, nada a instalar."
fi

# o que é indispensável para gerar o AppImage
for cmd in curl tar; do
    command -v "$cmd" >/dev/null || { echo "Falta o comando essencial: $cmd" >&2; exit 1; }
done
[ "$WITH_FFMPEG" = 1 ] && { command -v xz >/dev/null || { echo "Falta o comando essencial: xz (pacote xz-utils)" >&2; exit 1; }; }
[ "$WITH_DENO" = 1 ] && { command -v unzip >/dev/null || { echo "Falta o comando essencial: unzip" >&2; exit 1; }; }
command -v zenity >/dev/null || echo "    Aviso: sem o zenity o app abrirá o menu no terminal, não em janelas."
[ "$ONLY_DEPS" = 1 ] && { echo "Dependências conferidas."; exit 0; }

OUT_DIR="$PWD"
FINAL="$OUT_DIR/zapt-x86_64.AppImage"
TMP_IMG="$OUT_DIR/.zapt-novo.AppImage"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK" "$TMP_IMG"' EXIT
APPDIR="$WORK/AppDir"
mkdir -p "$APPDIR/usr/bin" "$APPDIR/usr/share/ytdlp-app"

# ---------------------------------------------------------------------------
# Downloads com cache (~/.cache/zapt): só baixa de novo se a versão no site mudou
# ---------------------------------------------------------------------------
remote_stamp() {   # url -> "etag tamanho data" do arquivo final (depois dos redirecionamentos)
    curl -fsSIL --max-time 20 "$1" 2>/dev/null | tr -d '\r' | awk '
        /^HTTP\// { e = ""; c = ""; m = "" }
        tolower($1) == "etag:" { e = $2 }
        tolower($1) == "content-length:" { c = $2 }
        tolower($1) == "last-modified:" { m = $0; sub(/^[^:]*: */, "", m) }
        END { if (e != "" || c != "") print e "|" c "|" m }'
}

fetch() {   # rótulo url destino
    local label="$1" url="$2" dest="$3" f new
    if [ "$USE_CACHE" != 1 ] || ! mkdir -p "$CACHE_DIR" 2>/dev/null; then
        curl -fL --progress-bar -o "$dest" "$url"
        return $?
    fi
    f="$CACHE_DIR/$(printf '%s' "$url" | cksum | cut -d' ' -f1)-${url##*/}"
    new="$(remote_stamp "$url")"
    if [ -s "$f" ] && [ -n "$new" ] && [ "$new" = "$(cat "$f.stamp" 2>/dev/null)" ]; then
        echo "    $label: já é a versão mais recente (do cache)."
    elif [ -s "$f" ] && [ -z "$new" ]; then
        echo "    $label: não consegui conferir a versão; usando a cópia do cache."
    else
        echo "    $label: baixando..."
        if curl -fL --progress-bar -o "$f.part" "$url"; then
            mv -f "$f.part" "$f"
            printf '%s' "$new" >"$f.stamp"
        else
            rm -f "$f.part"
            if [ -s "$f" ]; then
                echo "    $label: o download falhou; usando a cópia do cache." >&2
            else
                return 1
            fi
        fi
    fi
    cp -f "$f" "$dest"
}

echo "==> Baixando yt-dlp..."
fetch yt-dlp https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp_linux "$APPDIR/usr/bin/yt-dlp"

echo "==> Baixando jq (lê as informações dos vídeos)..."
fetch jq https://github.com/jqlang/jq/releases/latest/download/jq-linux-amd64 "$APPDIR/usr/bin/jq"

if [ "$WITH_FFMPEG" = 1 ]; then
    echo "==> Baixando ffmpeg (build estático do projeto yt-dlp)..."
    fetch ffmpeg https://github.com/yt-dlp/FFmpeg-Builds/releases/latest/download/ffmpeg-master-latest-linux64-gpl.tar.xz "$WORK/ffmpeg.tar.xz"
    tar -xJf "$WORK/ffmpeg.tar.xz" -C "$APPDIR/usr/bin" --strip-components=2 \
        ffmpeg-master-latest-linux64-gpl/bin/ffmpeg \
        ffmpeg-master-latest-linux64-gpl/bin/ffprobe
fi

if [ "$WITH_DENO" = 1 ]; then
    echo "==> Baixando Deno (necessário para o yt-dlp baixar do YouTube)..."
    fetch deno https://github.com/denoland/deno/releases/latest/download/deno-x86_64-unknown-linux-gnu.zip "$WORK/deno.zip"
    unzip -q -o "$WORK/deno.zip" deno -d "$APPDIR/usr/bin"
fi

echo "==> Baixando appimagetool..."
fetch appimagetool https://github.com/AppImage/appimagetool/releases/download/continuous/appimagetool-x86_64.AppImage "$WORK/appimagetool"
chmod +x "$WORK/appimagetool"

echo "==> Montando o AppDir..."
cat > "$APPDIR/AppRun" <<'APPRUN_EOF'
#!/bin/bash
# AppRun do Zapt (AppImage com yt-dlp, ffmpeg, Deno e jq)
HERE="$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")"
export PATH="$HERE/usr/bin:$PATH"
export LC_NUMERIC=C

ZAPT_VERSION="2026.12.28"
APP_SHARE="$HERE/usr/share/ytdlp-app"
DATA_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/yt-dlp-appimage"
USER_BIN="$DATA_DIR/yt-dlp"            # cópia do yt-dlp que o app atualiza
BASE_ID_FILE="$DATA_DIR/base-id"       # de qual AppImage a cópia veio
BUNDLED_BIN="$HERE/usr/bin/yt-dlp"     # yt-dlp que veio dentro do AppImage
BUNDLED_ID="$(stat -c '%s-%Y' "$BUNDLED_BIN" 2>/dev/null)"

# Limites de envio, em MB (conferidos em out/2026; as redes mudam isso de vez em quando).
# Para qualquer outro limite, use "Outro limite de tamanho" no conversor.
LIM_DISCORD=20          # Discord, conta grátis
LIM_DISCORD_BASIC=50    # Discord, Nitro Basic
LIM_WHATSAPP=16         # WhatsApp, vídeo/áudio enviado como mídia (como documento vai até 2 GB)

# Usa o ffmpeg embutido, se existir
FFARGS=()
if [ -x "$HERE/usr/bin/ffmpeg" ]; then
    FFARGS=(--ffmpeg-location "$HERE/usr/bin")
fi
BASE_FFARGS=("${FFARGS[@]}")

# Se o AppImage foi recriado (traz outro yt-dlp), descarta a cópia atualizada antiga
if [ -x "$USER_BIN" ] && [ "$(cat "$BASE_ID_FILE" 2>/dev/null)" != "$BUNDLED_ID" ]; then
    rm -f "$USER_BIN" "$BASE_ID_FILE"
fi

YTDLP_VER=""
use_best_bin() {
    if [ -x "$USER_BIN" ]; then YTDLP="$USER_BIN"; else YTDLP="$BUNDLED_BIN"; fi
}
use_best_bin

# O AppImage é somente leitura: para atualizar, copiamos o yt-dlp para a pasta
# do usuário e deixamos o próprio yt-dlp se atualizar ali. O arquivo .AppImage
# nunca é alterado nem precisa ser apagado.
ensure_user_bin() {
    mkdir -p "$DATA_DIR"
    if [ ! -x "$USER_BIN" ]; then
        cp "$BUNDLED_BIN" "$USER_BIN" && echo "$BUNDLED_ID" > "$BASE_ID_FILE"
    fi
    YTDLP="$USER_BIN"
}

update_args() {   # $1 = ""|nightly|stable
    case "$1" in
        nightly) echo "-U --update-to nightly" ;;
        stable)  echo "-U --update-to stable" ;;
        *)       echo "-U" ;;
    esac
}

reset_update() {
    rm -f "$USER_BIN" "$BASE_ID_FILE"
    use_best_bin
    echo "Voltou para o yt-dlp que veio dentro do app."
}

about_text() {
    local origem="embutida no app"
    [ "$YTDLP" = "$USER_BIN" ] && origem="atualizada pelo app"
    echo "Zapt: $ZAPT_VERSION"
    echo "yt-dlp: $("$YTDLP" --version 2>/dev/null) ($origem)"
    echo "ffmpeg: $(ffmpeg -version 2>/dev/null | head -n1 | cut -d' ' -f1-3)"
    echo "deno: $(deno --version 2>/dev/null | head -n1)"
    echo "AppImage: ${APPIMAGE:-(não está rodando como AppImage)}"
}

# ---------------------------------------------------------------------------
# Utilidades
# ---------------------------------------------------------------------------
WORKD=""
ZAPT_UI_DIR=""   # config temporária (só com o CSS do tema) passada ao zenity
ZAPT_UI_OWNER=""
cleanup_tmp() {
    [ -n "$WORKD" ] && rm -rf "$WORKD"
    [ -n "$ZAPT_UI_DIR" ] && rm -rf "$ZAPT_UI_DIR"
    return 0
}
mkwork() {
    [ -n "$WORKD" ] && return 0
    WORKD="$(mktemp -d)"
    trap cleanup_tmp EXIT
}

kill_tree() {
    local p
    for p in $(pgrep -P "$1" 2>/dev/null); do kill_tree "$p"; done
    kill "$1" 2>/dev/null
}

is_pos() { awk -v x="$1" 'BEGIN { exit !(x + 0 > 0) }'; }

# 12345678 -> "12,3 MB"   (MB = 1.000.000 bytes, como no gerenciador de arquivos do Ubuntu)
fmt_mb() {
    awk -v b="$1" 'BEGIN {
        if (b >= 1e9) s = sprintf("%.2f GB", b / 1e9);
        else if (b >= 1e6) s = sprintf("%.1f MB", b / 1e6);
        else s = sprintf("%.0f KB", b / 1e3);
        gsub(/\./, ",", s); print s }'
}
# Ao baixar vários itens, SIZE_MULT multiplica os tamanhos estimados de um item
# (assim as telas já mostram o TOTAL). Fora disso fica em 1.
SIZE_MULT=1
scale_b() { awk -v b="$1" -v m="${SIZE_MULT:-1}" 'BEGIN { printf "%.0f", b * m }'; }
fmt_size() {
    if is_pos "$1"; then printf '≈ %s' "$(fmt_mb "$(scale_b "$1")")"; else printf 'tamanho desconhecido'; fi
}
size_range() {   # menor maior (bytes)
    if ! is_pos "$1" || ! is_pos "$2"; then printf 'tamanho desconhecido'; return; fi
    if [ "$1" = "$2" ]; then fmt_size "$1"; else printf 'de ≈ %s a %s' "$(fmt_mb "$(scale_b "$1")")" "$(fmt_mb "$(scale_b "$2")")"; fi
}
fmt_dur() {
    awk -v s="$1" 'BEGIN {
        s = int(s + 0.5); h = int(s / 3600); m = int((s % 3600) / 60); x = s % 60;
        if (h > 0) printf "%d:%02d:%02d", h, m, x; else printf "%d:%02d", m, x }'
}
# parse_time "1:20" -> segundos. Aceita 90, 1:20, 1:02:03, 1:20.5 (vírgula também). rc 1 se inválido.
parse_time() {
    awk -v s="$1" 'BEGIN {
        gsub(/[ \t]/, "", s); gsub(/,/, ".", s)
        n = split(s, p, ":")
        if (s == "" || n > 3) exit 1
        t = 0
        for (i = 1; i <= n; i++) {
            if (i < n) { if (p[i] !~ /^[0-9]+$/) exit 1 }
            else if (p[i] !~ /^[0-9]+(\.[0-9]+)?$/) exit 1
            if (i > 1 && p[i] + 0 >= 60) exit 1
            t = t * 60 + p[i]
        }
        printf "%.3f", t }'
}
num_g() { awk -v s="$1" 'BEGIN { printf "%g", s }'; }            # 80.000 -> 80
tag_time() {     # segundos -> 1m20s (para nomes de arquivo)
    awk -v s="$1" 'BEGIN {
        s = int(s + 0.5); h = int(s / 3600); m = int((s % 3600) / 60); x = s % 60
        if (h > 0) printf "%dh%02dm%02ds", h, m, x; else if (m > 0) printf "%dm%02ds", m, x; else printf "%ds", x }'
}

# size_diff ESTIMADO REAL [palavra]  ->  " (estimado ≈ 4,8 MB; diferença +8%)"   (vazio se não há estimativa)
size_diff() {
    is_pos "$1" && is_pos "$2" || return 0
    awk -v e="$1" -v r="$2" -v w="${3:-estimado}" -v em="$(fmt_mb "$1")" 'BEGIN {
        d = (r - e) / e * 100
        s = sprintf("%+.0f%%", d); if (s == "+0%" || s == "-0%") s = "0%"
        printf " (%s ≈ %s; diferença %s)", w, em, s }'
}

# Executa $@ (gravação de estado) com flock em $DATA_DIR/.estado.lock.
# Se o flock não existir no sistema, roda direto, sem a trava.
with_state_lock() {
    mkdir -p "$DATA_DIR" 2>/dev/null || return 0
    if ! command -v flock >/dev/null 2>&1; then
        "$@"
        return $?
    fi
    (
        flock -x 9 2>/dev/null || :
        "$@"
    ) 9>>"$DATA_DIR/.estado.lock"
}

# record_size TIPO DESCRIÇÃO ESTIMADO REAL: anota no histórico (para ver o quanto a estimativa erra)
record_size_locked() {
    local f="$DATA_DIR/estimativas.log" tmp
    printf '%s|%s|%s|%s|%s|%s\n' "$(date '+%Y-%m-%d %H:%M')" "$1" "${2//|//}" "${3%.*}" "${4%.*}" \
        "$(awk -v e="$3" -v r="$4" 'BEGIN { printf "%+.1f", (r - e) / e * 100 }')" >>"$f" 2>/dev/null || return 0
    if [ "$(wc -l <"$f" 2>/dev/null)" -gt 500 ]; then
        tmp="$(mktemp "$DATA_DIR/.estimativas.XXXXXX" 2>/dev/null)" || return 0
        if tail -n 400 "$f" >"$tmp" 2>/dev/null; then
            mv -f "$tmp" "$f" 2>/dev/null || rm -f "$tmp"
        else
            rm -f "$tmp"
        fi
    fi
    return 0
}
record_size() {
    is_pos "$3" && is_pos "$4" || return 0
    mkdir -p "$DATA_DIR" 2>/dev/null || return 0
    with_state_lock record_size_locked "$@"
    return 0
}

minmax() {       # lê linhas "a|b|bytes|..." e imprime "menor|maior"
    awk -F'|' 'NF { if ($3 != "") { if (min == "" || $3 + 0 < min + 0) min = $3; if ($3 + 0 > max + 0) max = $3 } }
               END { printf "%s|%s", min, max }'
}

# Pasta de destino: ~/Música para música, ~/Vídeos para vídeo
dest_for() {
    local d="" k="$1"
    d="$(pref_get "dir_$k")"
    if [ -n "$d" ]; then
        mkdir -p "$d" 2>/dev/null
        [ -d "$d" ] && { echo "$d"; return 0; }
    fi
    if [ "$k" = "musica" ]; then
        d="$(xdg-user-dir MUSIC 2>/dev/null || true)"
    else
        d="$(xdg-user-dir VIDEOS 2>/dev/null || true)"
    fi
    if [ -z "$d" ] || [ ! -d "$d" ]; then d="$HOME"; fi
    echo "$d"
}

# ---------------------------------------------------------------------------
# Nome dos arquivos e metadados da música
# ---------------------------------------------------------------------------
name_tpl() {   # modelo (sem extensão) do nome do arquivo, do yt-dlp. ".NB" = limite em bytes
    case "$(pref_get name_tpl titulo)" in
        canal) printf '%s' '%(uploader|Desconhecido).40B - %(title).140B' ;;
        data) printf '%s' '%(upload_date>%Y-%m-%d|sem data)s - %(title).160B' ;;
        artista) printf '%s' '%(artist,uploader|Desconhecido).40B - %(title).140B' ;;
        *) printf '%s' '%(title).190B' ;;
    esac
}
name_label() {
    case "$(pref_get name_tpl titulo)" in
        canal) printf 'Canal - Título' ;;
        data) printf 'Data - Título' ;;
        artista) printf 'Artista - Título' ;;
        *) printf 'Título' ;;
    esac
}

# Música: tira "(Official Video)", "[Lyrics]"... do título e separa "Artista - Título" nas etiquetas
META_ARGS=()
meta_args() {
    META_ARGS=()
    [ "$(pref_get meta_clean off)" = on ] || return 0
    META_ARGS=(
        --replace-in-metadata title '(?i)\s*[\(\[][^\)\]]*(official|oficial|lyrics?|letra|visuali[sz]er|audio|áudio|video|vídeo|clipe|\bmv\b|\bhd\b|\b4k\b)[^\)\]]*[\)\]]' ''
        --replace-in-metadata uploader ' - Topic$' ''
        --replace-in-metadata artist ' - Topic$' ''
        --parse-metadata 'title:(?P<artist>.+?)\s+-\s+(?P<title>.+)'
    )
}

# ---------------------------------------------------------------------------
# Preferências (arquivo simples "chave=valor" na pasta de dados do app)
#   last_*  = última escolha feita (sempre guardada)     fixed_* = padrão fixo definido pelo usuário
#   memory  = last (lembrar a última) | fixed (usar o padrão fixo) | off (sempre perguntar do zero)
# ---------------------------------------------------------------------------
PREFS_FILE="$DATA_DIR/prefs"
PICK_AFMT=""; PICK_AQ=""; PICK_VCONT=""; PICK_VH=""

pref_get() {   # chave [valor se não existir]
    local v
    v="$(grep -a "^$1=" "$PREFS_FILE" 2>/dev/null | tail -n1)"
    v="${v#*=}"
    printf '%s' "${v:-${2:-}}"
}
pref_set_locked() {   # chave valor (com a trava de estado já tomada)
    local tmp
    tmp="$(mktemp "$DATA_DIR/.prefs.XXXXXX" 2>/dev/null)" || return 0
    if { grep -av "^$1=" "$PREFS_FILE" 2>/dev/null; printf '%s=%s\n' "$1" "${2//$'\n'/ }"; } >"$tmp" 2>/dev/null; then
        mv -f "$tmp" "$PREFS_FILE" 2>/dev/null || rm -f "$tmp"
    else
        rm -f "$tmp"
    fi
    return 0
}
pref_set() {   # chave valor
    mkdir -p "$DATA_DIR" 2>/dev/null || return 0
    with_state_lock pref_set_locked "$@"
    return 0
}
pref_del_prefix_locked() {   # prefixo (com a trava de estado já tomada)
    local tmp
    [ -f "$PREFS_FILE" ] || return 0
    tmp="$(mktemp "$DATA_DIR/.prefs.XXXXXX" 2>/dev/null)" || return 0
    grep -av "^$1" "$PREFS_FILE" >"$tmp" 2>/dev/null
    mv -f "$tmp" "$PREFS_FILE" 2>/dev/null || rm -f "$tmp"
    return 0
}
pref_del_prefix() {   # apaga todas as chaves que começam com o prefixo
    with_state_lock pref_del_prefix_locked "$@"
    return 0
}
pref_default() {   # nome (ex.: audio_fmt) -> valor que deve vir marcado (vazio = sem preferência)
    case "$(pref_get memory last)" in
        last) pref_get "last_$1" ;;
        fixed) pref_get "fixed_$1" ;;
    esac
}
pref_remember() { pref_set "last_$1" "$2"; }   # nome valor

remember_picks() {   # $1 = musica|video: guarda o que foi escolhido
    if [ "$1" = musica ]; then
        [ -n "$PICK_AFMT" ] && pref_remember audio_fmt "$PICK_AFMT"
        [ -n "$PICK_AQ" ] && pref_remember audio_q "$PICK_AQ"
    else
        [ -n "$PICK_VCONT" ] && pref_remember video_cont "$PICK_VCONT"
        [ -n "$PICK_VH" ] && pref_remember video_h "$PICK_VH"
        if [ -n "$PICK_SUBS" ]; then
            pref_remember subs "$PICK_SUBS"
            [ -n "$PICK_SMODE" ] && pref_remember subs_mode "$PICK_SMODE"
        fi
    fi
    return 0
}

# ---------------------------------------------------------------------------
# Atalho no menu de aplicativos
# ---------------------------------------------------------------------------
install_shortcut() {
    local APPIMG="${APPIMAGE:-}"
    local BASE="${XDG_DATA_HOME:-$HOME/.local/share}"
    if [ -z "$APPIMG" ]; then
        echo "Abra o app a partir do arquivo .AppImage para criar o atalho."
        return 1
    fi
    mkdir -p "$BASE/applications" "$BASE/icons/hicolor/scalable/apps"
    rm -f "$BASE/applications/yt-dlp.desktop" "$BASE/icons/hicolor/scalable/apps/yt-dlp.svg"   # atalho da versão antiga
    cp "$APP_SHARE/zapt.svg" "$BASE/icons/hicolor/scalable/apps/zapt.svg"
    cat > "$BASE/applications/zapt.desktop" <<DESKTOP_INNER_EOF
[Desktop Entry]
Type=Application
Name=Zapt
Comment=Baixa músicas (MP3) e vídeos (MP4)
Exec="$APPIMG" %U
Icon=zapt
StartupWMClass=zapt
Terminal=false
Categories=AudioVideo;Network;
Actions=Musica;Video;Converter;Atualizar;

[Desktop Action Musica]
Name=Baixar música
Exec="$APPIMG" --gui-musica

[Desktop Action Video]
Name=Baixar vídeo
Exec="$APPIMG" --gui-video

[Desktop Action Converter]
Name=Converter arquivo para compartilhar
Exec="$APPIMG" --gui-converter

[Desktop Action Atualizar]
Name=Atualizar o yt-dlp
Exec="$APPIMG" --gui-atualizar
DESKTOP_INNER_EOF
    # "Abrir com" nos vídeos e músicas: Converter para compartilhar
    cat > "$BASE/applications/zapt-converter.desktop" <<DESKTOP_INNER_EOF
[Desktop Entry]
Type=Application
Name=Converter para compartilhar (Zapt)
Comment=Converte vídeos e músicas para Discord, WhatsApp e redes sociais
Exec="$APPIMG" --converter %F
Icon=zapt
StartupWMClass=zapt
Terminal=false
Categories=AudioVideo;
MimeType=video/mp4;video/x-matroska;video/webm;video/quicktime;video/x-msvideo;video/mpeg;video/ogg;video/3gpp;video/x-flv;video/x-ms-wmv;audio/mpeg;audio/mp4;audio/x-m4a;audio/ogg;audio/flac;audio/x-flac;audio/x-wav;audio/wav;audio/webm;audio/aac;audio/opus;audio/x-opus+ogg;
DESKTOP_INNER_EOF
    # Botão direito no arquivo > Scripts > Converter para compartilhar (Nautilus e Nemo)
    local sd
    for sd in "$BASE/nautilus/scripts" "$BASE/nemo/scripts"; do
        case "$sd" in
            */nemo/scripts) [ -d "$BASE/nemo" ] || continue ;;
        esac
        mkdir -p "$sd"
        cat > "$sd/Converter para compartilhar (Zapt)" <<SCRIPT_INNER_EOF
#!/bin/sh
exec "$APPIMG" --converter "\$@"
SCRIPT_INNER_EOF
        chmod +x "$sd/Converter para compartilhar (Zapt)"
    done
    update-desktop-database "$BASE/applications" 2>/dev/null || true
    echo "Atalho criado. Procure por \"Zapt\" no menu de aplicativos."
    echo "Clique com o botão direito no ícone para ir direto a Música, Vídeo, Converter ou Atualizar."
    echo "Nos vídeos e músicas: botão direito > Abrir com > Converter para compartilhar (Zapt),"
    echo "ou botão direito > Scripts > Converter para compartilhar (Zapt)."
}

remove_shortcut() {
    local BASE="${XDG_DATA_HOME:-$HOME/.local/share}"
    rm -f "$BASE/applications/zapt.desktop" "$BASE/applications/zapt-converter.desktop" "$BASE/icons/hicolor/scalable/apps/zapt.svg"
    rm -f "$BASE/nautilus/scripts/Converter para compartilhar (Zapt)" "$BASE/nemo/scripts/Converter para compartilhar (Zapt)"
    rm -f "$BASE/applications/yt-dlp.desktop" "$BASE/icons/hicolor/scalable/apps/yt-dlp.svg"
    update-desktop-database "$BASE/applications" 2>/dev/null || true
    echo "Atalho removido."
}

# ---------------------------------------------------------------------------
# Camada de interface: o mesmo fluxo roda em janelas (zenity) ou no terminal.
# UI=gui|tty. As listas chegam por stdin, uma linha por item: "id|coluna1|coluna2".
# ---------------------------------------------------------------------------
UI=""
RUNLOG=""

have_gui() {
    command -v zenity >/dev/null 2>&1 && { [ -n "${DISPLAY:-}" ] || [ -n "${WAYLAND_DISPLAY:-}" ]; }
}
# Todas as janelas do Zapt são do zenity. O zenity 3 aceitava --class/--name e
# --window-icon; o zenity 4 (GTK4) retirou --class/--name (sai com 255 "opção não
# disponível" antes de abrir a janela), trocou --window-icon por --icon e, no Wayland
# nativo, não deixa definir o ícone da janela. Então o nome do processo (argv[0]=zapt)
# define WM_CLASS/app_id nas duas versões, as opções são detectadas uma vez, e no
# Wayland com XWayland rodamos no X11 para o ícone valer mesmo sem atalho instalado.
# O ícone é a versão 128x128: o PNG de 256 passa do limite de um pedido X e o GTK/zenity
# falha ao definir _NET_WM_ICON (em alguns ambientes a janela fica sem ícone nenhum).
if [ -f "$HERE/zapt-ui.png" ]; then
    ZAPT_UI_ICON="$HERE/zapt-ui.png"
else
    ZAPT_UI_ICON="$HERE/zapt.png"
fi
ZAPT_ZENITY_CLASS=()
if zenity --class=zapt --name=zapt --version >/dev/null 2>&1; then
    ZAPT_ZENITY_CLASS=(--class=zapt --name=zapt)
fi
ZAPT_ZENITY_ICON_OPT="--window-icon"
if zenity --icon=x --version >/dev/null 2>&1; then
    ZAPT_ZENITY_ICON_OPT="--icon"
fi
ZAPT_ZENITY_X11=""
if [ -n "${WAYLAND_DISPLAY:-}" ] && [ -n "${DISPLAY:-}" ]; then
    ZAPT_ZENITY_X11=1
fi

# ---------------------------------------------------------------------------
# Tema visual das janelas: CSS do GTK parecido com o WinUI/Fluent Design.
# Segue o tema claro/escuro e a cor de destaque do sistema (portal e gsettings);
# se não descobrir, usa o claro e o azul padrão do Windows. O CSS fica numa
# pasta temporária usada só pelo zenity (XDG_CONFIG_HOME), sem mexer no
# ~/.config do usuário. Se algo falhar, o zenity abre com a aparência normal.
# ZAPT_UI_DARK=1|0 e ZAPT_UI_ACCENT=#rrggbb são só para os testes.
# ---------------------------------------------------------------------------
ZAPT_UI_READY=""

zapt_hex_ok() {
    case "${1:-}" in
        '#'[0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F]) return 0 ;;
        *) return 1 ;;
    esac
}

zapt_timeout() {
    if command -v timeout >/dev/null 2>&1; then
        timeout 2 "$@"
    else
        "$@"
    fi
}

zapt_color_blend() {   # cor1 cor2 0..1 -> #rrggbb (mesma conta do tema do Windows)
    awk -v a="$1" -v b="$2" -v t="${3:-0}" '
        function hex(s, i,   k, c, v) {
            v = 0
            for (k = 0; k < 2; k++) {
                c = tolower(substr(s, i + k, 1))
                v = v * 16 + index("0123456789abcdef", c) - 1
            }
            return v
        }
        BEGIN {
            t = t + 0
            if (t < 0) t = 0
            if (t > 1) t = 1
            r = hex(a, 2) + (hex(b, 2) - hex(a, 2)) * t
            g = hex(a, 4) + (hex(b, 4) - hex(a, 4)) * t
            bl = hex(a, 6) + (hex(b, 6) - hex(a, 6)) * t
            printf "#%02x%02x%02x\n", int(r + 0.5), int(g + 0.5), int(bl + 0.5)
        }'
}

zapt_color_text() {   # fundo -> preto ou branco, o que fica legível (YIQ)
    awk -v c="$1" '
        function hex(s, i,   k, x, v) {
            v = 0
            for (k = 0; k < 2; k++) {
                x = tolower(substr(s, i + k, 1))
                v = v * 16 + index("0123456789abcdef", x) - 1
            }
            return v
        }
        BEGIN {
            r = hex(c, 2); g = hex(c, 4); b = hex(c, 6)
            y = (0.299 * r + 0.587 * g + 0.114 * b) / 255
            print (y >= 0.55 ? "#000000" : "#ffffff")
        }'
}

zapt_accent_hex() {   # nome do GNOME ou #rrggbb -> #rrggbb
    local v="${1,,}"
    if zapt_hex_ok "$v"; then
        printf '%s' "$v"
        return 0
    fi
    case "$v" in
        blue)   printf '%s' "#3584e4" ;;
        teal)   printf '%s' "#2190a4" ;;
        green)  printf '%s' "#3a944a" ;;
        yellow) printf '%s' "#c88800" ;;
        orange) printf '%s' "#ed5b00" ;;
        red)    printf '%s' "#e62d42" ;;
        pink)   printf '%s' "#d56199" ;;
        purple) printf '%s' "#9141ac" ;;
        slate)  printf '%s' "#6f8396" ;;
        brown)  printf '%s' "#b39169" ;;
        *) return 1 ;;
    esac
}

zapt_portal_read() {   # chave do portal -> saída do gdbus
    command -v gdbus >/dev/null 2>&1 || return 1
    zapt_timeout gdbus call --session \
        --dest org.freedesktop.portal.Desktop \
        --object-path /org/freedesktop/portal/desktop \
        --method org.freedesktop.portal.Settings.Read \
        org.freedesktop.appearance "$1" 2>/dev/null
}

zapt_portal_scheme() {   # dark | light (vazio se o portal não souber)
    local raw
    raw="$(zapt_portal_read color-scheme)" || return 1
    [[ "$raw" =~ uint32[[:space:]]+([0-9]+) ]] || return 1
    case "${BASH_REMATCH[1]}" in
        1) printf '%s' dark ;;
        2) printf '%s' light ;;
        *) return 1 ;;
    esac
}

zapt_portal_accent() {   # cor de destaque do portal -> #rrggbb
    local raw vals r g b out
    raw="$(zapt_portal_read accent-color)" || return 1
    vals="$(printf '%s\n' "$raw" | grep -oE '[0-9]+(\.[0-9]+)?' | head -n3 | tr '\n' ' ')"
    read -r r g b _ <<<"$vals" || return 1
    [ -n "$r" ] && [ -n "$g" ] && [ -n "$b" ] || return 1
    out="$(awk -v r="$r" -v g="$g" -v b="$b" 'BEGIN {
        r += 0; g += 0; b += 0
        if (r < 0 || r > 1 || g < 0 || g > 1 || b < 0 || b > 1) exit 1
        printf "#%02x%02x%02x\n", int(r * 255 + 0.5), int(g * 255 + 0.5), int(b * 255 + 0.5)
    }')" || return 1
    printf '%s' "$out"
}

zapt_gsettings_get() {   # chave da interface -> valor sem aspas
    local raw
    command -v gsettings >/dev/null 2>&1 || return 1
    raw="$(zapt_timeout gsettings get org.gnome.desktop.interface "$1" 2>/dev/null)" || return 1
    printf '%s' "$raw" | tr -d "'\""
}

zapt_is_dark() {
    local scheme gtktheme
    case "${ZAPT_UI_DARK:-}" in
        1 | true | yes | dark) return 0 ;;
        0 | false | no | light) return 1 ;;
    esac
    scheme="$(zapt_portal_scheme 2>/dev/null)" || scheme=""
    if [ -z "$scheme" ]; then
        scheme="$(zapt_gsettings_get color-scheme 2>/dev/null)" || scheme=""
    fi
    case "$scheme" in
        dark | prefer-dark) return 0 ;;
        light | prefer-light) return 1 ;;
    esac
    gtktheme="$(zapt_gsettings_get gtk-theme 2>/dev/null)" || gtktheme=""
    case "$gtktheme" in
        *-dark | *:dark) return 0 ;;
    esac
    return 1
}

zapt_detect_accent() {
    local raw name hex
    if [ -n "${ZAPT_UI_ACCENT:-}" ]; then
        zapt_accent_hex "$ZAPT_UI_ACCENT" && return 0
    fi
    raw="$(zapt_portal_accent 2>/dev/null)" || raw=""
    if [ -n "$raw" ]; then
        printf '%s' "$raw"
        return 0
    fi
    name="$(zapt_gsettings_get accent-color 2>/dev/null)" || name=""
    if [ -n "$name" ] && hex="$(zapt_accent_hex "$name")"; then
        printf '%s' "$hex"
        return 0
    fi
    return 1
}

# Mantém no XDG_CONFIG_HOME temporário os outros arquivos do usuário (bookmarks
# do seletor de arquivos, dconf, settings.ini...), menos o CSS do GTK.
zapt_link_config() {
    local dst="$1" src="${XDG_CONFIG_HOME:-$HOME/.config}" item name base
    [ -d "$src" ] || return 0
    for item in "$src"/*; do
        [ -e "$item" ] || continue
        name="${item##*/}"
        case "$name" in gtk-3.0 | gtk-4.0) continue ;; esac
        ln -s "$item" "$dst/$name" 2>/dev/null || true
    done
    for item in "$src"/gtk-3.0/* "$src"/gtk-4.0/*; do
        [ -e "$item" ] || continue
        base="${item##*/}"
        name="${item%/*}"
        name="${name##*/}"
        case "$base" in gtk.css | gtk-dark.css) continue ;; esac
        ln -s "$item" "$dst/$name/$base" 2>/dev/null || true
    done
    return 0
}

ui_write_gtk4_css() {
cat <<ZAPT_CSS4
/* Zapt: tema WinUI/Fluent para o zenity (GTK4/libadwaita). Gerado automaticamente. */
@define-color accent_bg_color ${P_ACCENT};
@define-color accent_fg_color ${P_ACCENT_TEXT};
@define-color accent_color ${P_ACCENT};
@define-color window_bg_color ${P_BG};
@define-color window_fg_color ${P_TEXT};
@define-color view_bg_color ${P_FIELD};
@define-color view_fg_color ${P_TEXT};
@define-color headerbar_bg_color ${P_BG};
@define-color headerbar_fg_color ${P_TEXT};
@define-color headerbar_backdrop_color ${P_BG};
@define-color headerbar_border_color ${P_BORDER};
@define-color card_bg_color ${P_CARD};
@define-color card_fg_color ${P_TEXT};
@define-color dialog_bg_color ${P_BG};
@define-color dialog_fg_color ${P_TEXT};
@define-color popover_bg_color ${P_CARD};
@define-color popover_fg_color ${P_TEXT};
@define-color sidebar_bg_color ${P_BG};
@define-color sidebar_fg_color ${P_TEXT};
@define-color sidebar_backdrop_color ${P_BG};
@define-color sidebar_border_color ${P_BORDER};
@define-color borders ${P_BORDER};

:root {
    --accent-bg-color: ${P_ACCENT};
    --accent-fg-color: ${P_ACCENT_TEXT};
    --accent-color: ${P_ACCENT};
    --window-bg-color: ${P_BG};
    --window-fg-color: ${P_TEXT};
    --view-bg-color: ${P_FIELD};
    --view-fg-color: ${P_TEXT};
    --headerbar-bg-color: ${P_BG};
    --headerbar-fg-color: ${P_TEXT};
    --headerbar-backdrop-color: ${P_BG};
    --headerbar-border-color: ${P_BORDER};
    --card-bg-color: ${P_CARD};
    --card-fg-color: ${P_TEXT};
    --dialog-bg-color: ${P_BG};
    --dialog-fg-color: ${P_TEXT};
    --popover-bg-color: ${P_CARD};
    --popover-fg-color: ${P_TEXT};
    --sidebar-bg-color: ${P_BG};
    --sidebar-fg-color: ${P_TEXT};
    --sidebar-backdrop-color: ${P_BG};
    --sidebar-border-color: ${P_BORDER};
}

window,
window.background,
.background {
    background-color: ${P_BG};
    color: ${P_TEXT};
    font-family: ${P_FONT_TEXT};
}
window.messagedialog {
    background-color: ${P_BG};
    color: ${P_TEXT};
    border-radius: 8px;
}
window.messagedialog.csd:not(.solid-csd) {
    border-radius: 8px;
}
window.messagedialog .message-area {
    padding-top: 24px;
    padding-bottom: 8px;
    border-spacing: 10px;
}
window.messagedialog .message-area.has-heading.has-body {
    border-spacing: 8px;
}
window.messagedialog .message-area > .heading-bin,
window.messagedialog .message-area > .body,
window.messagedialog .message-area > .child {
    padding-left: 24px;
    padding-right: 24px;
}
window.messagedialog .message-area.has-heading.has-body > .child {
    margin-top: 8px;
}
window.messagedialog .response-area {
    padding: 12px 24px 20px 24px;
    border-spacing: 8px;
}
window.messagedialog .response-area > button {
    min-height: 22px;
    min-width: 80px;
    padding: 5px 16px;
    border-radius: 4px;
}
.title-1, .title-2, .title-3, .title-4 {
    font-family: ${P_FONT_DISPLAY};
    font-weight: 600;
    color: ${P_TEXT};
}
window.messagedialog .heading-bin .title-2,
window.messagedialog .heading-bin .title-4 {
    font-size: 15pt;
}
label.body {
    font-size: 10.5pt;
    color: ${P_TEXT};
}
window.messagedialog .child label {
    color: ${P_TEXT};
}

/* Botões: padrão claro com borda, principal na cor de destaque */
button {
    min-height: 22px;
    padding: 5px 16px;
    border-radius: 4px;
    border: 1px solid ${P_CONTROL_BORDER};
    background-color: ${P_CONTROL};
    background-image: none;
    color: ${P_TEXT};
    box-shadow: none;
    text-shadow: none;
    font-weight: 500;
    -gtk-icon-size: 16px;
}
button:hover {
    background-color: ${P_CONTROL_HOVER};
    border-color: ${P_CONTROL_BORDER_HOVER};
}
button:active,
button:checked,
button.keyboard-activating {
    background-color: ${P_CONTROL_PRESSED};
}
button:focus-visible {
    outline: 2px solid ${P_ACCENT};
    outline-offset: 1px;
}
button:disabled {
    background-color: ${P_CONTROL};
    color: ${P_DISABLED};
    border-color: ${P_BORDER};
}
button.default,
button.suggested-action {
    background-color: ${P_ACCENT};
    border-color: ${P_ACCENT};
    color: ${P_ACCENT_TEXT};
    font-weight: 600;
}
button.default:hover,
button.suggested-action:hover {
    background-color: ${P_ACCENT_HOVER};
    border-color: ${P_ACCENT_HOVER};
    color: ${P_ACCENT_TEXT};
}
button.default:active,
button.suggested-action:active,
button.default:checked,
button.suggested-action:checked {
    background-color: ${P_ACCENT_PRESSED};
    border-color: ${P_ACCENT_PRESSED};
    color: ${P_ACCENT_TEXT};
}
button.default:disabled,
button.suggested-action:disabled {
    background-color: ${P_CONTROL};
    border-color: ${P_BORDER};
    color: ${P_DISABLED};
}
button.destructive-action {
    background-color: #c42b1c;
    border-color: #c42b1c;
    color: #ffffff;
}
button.destructive-action:hover {
    background-color: #d13438;
    border-color: #d13438;
}
button.flat,
button.image-button:not(.text-button) {
    background-color: transparent;
    border-color: transparent;
    box-shadow: none;
}
button.flat:hover,
button.image-button:not(.text-button):hover {
    background-color: ${P_NAV_HOVER};
    border-color: transparent;
}
button.flat:active,
button.image-button:not(.text-button):active {
    background-color: ${P_NAV_SELECTED};
}
windowcontrols > button {
    min-width: 24px;
    min-height: 24px;
    padding: 4px;
    border-radius: 0;
    border-color: transparent;
    background-color: transparent;
}
windowcontrols > button:hover {
    background-color: ${P_NAV_HOVER};
}
windowcontrols > button.close:hover {
    background-color: #c42b1c;
    color: #ffffff;
}

/* Campos de texto */
entry {
    min-height: 28px;
    padding: 4px 10px;
    border-radius: 4px;
    border: 1px solid ${P_CONTROL_BORDER};
    background-color: ${P_FIELD};
    background-image: none;
    color: ${P_TEXT};
    box-shadow: none;
    caret-color: ${P_TEXT};
    transition: border-color 120ms ease, box-shadow 120ms ease;
}
entry > text {
    background-color: transparent;
    color: inherit;
}
entry > text > placeholder {
    color: ${P_DISABLED};
}
entry:hover {
    border-color: ${P_CONTROL_BORDER_HOVER};
}
entry:focus,
entry:focus-within {
    border-color: ${P_ACCENT};
    box-shadow: inset 0 -2px 0 ${P_ACCENT};
    outline: none;
}
entry:disabled {
    background-color: ${P_CONTROL};
    color: ${P_DISABLED};
    border-color: ${P_BORDER};
}
selection {
    background-color: ${P_SELECTION};
    color: ${P_SELECTION_TEXT};
}
textview {
    background-color: ${P_FIELD};
    color: ${P_TEXT};
    border: 1px solid ${P_BORDER};
    border-radius: 4px;
}
textview.view {
    padding: 8px;
}
textview > text {
    background-color: ${P_FIELD};
    color: ${P_TEXT};
}
textview > text > selection {
    background-color: ${P_SELECTION};
    color: ${P_SELECTION_TEXT};
}

/* Listas, escolhas e marcações */
columnview,
columnview.view {
    background-color: ${P_FIELD};
    color: ${P_TEXT};
    border: 1px solid ${P_BORDER};
    border-radius: 4px;
}
columnview > listview,
listview,
list {
    background-color: ${P_FIELD};
    color: ${P_TEXT};
}
columnview > header {
    background-color: ${P_BG};
    border-bottom: 1px solid ${P_BORDER};
}
columnview > header > button {
    min-height: 0;
    min-width: 0;
    padding: 6px 8px;
    border: none;
    border-radius: 0;
    border-bottom: 1px solid ${P_BORDER};
    background-color: ${P_BG};
    color: ${P_SECONDARY};
    font-size: 9pt;
    font-weight: 600;
    box-shadow: none;
}
columnview > header > button:hover {
    background-color: ${P_NAV_HOVER};
    color: ${P_TEXT};
}
columnview > header > button > box {
    color: inherit;
    font-weight: 600;
}
columnview > listview > row {
    padding: 0;
    background-color: transparent;
}
columnview > listview > row > cell {
    padding: 6px 8px;
    min-height: 22px;
}
columnview > listview > row:hover {
    background-color: ${P_NAV_HOVER};
}
columnview > listview > row:selected {
    background-color: ${P_SELECTION};
    color: ${P_SELECTION_TEXT};
}
columnview > listview > row:selected label,
columnview > listview > row:selected cell {
    color: ${P_SELECTION_TEXT};
}
listview > row:selected {
    background-color: ${P_SELECTION};
    color: ${P_SELECTION_TEXT};
}
checkbutton {
    padding: 2px;
    border-radius: 4px;
    border-spacing: 6px;
}
checkbutton > check,
checkbutton > radio,
check,
radio {
    min-width: 16px;
    min-height: 16px;
    border: 1px solid ${P_CONTROL_BORDER};
    background-color: ${P_FIELD};
    background-image: none;
    box-shadow: none;
    color: ${P_ACCENT_TEXT};
    -gtk-icon-size: 12px;
}
checkbutton > check,
check {
    border-radius: 3px;
}
checkbutton > radio,
radio {
    border-radius: 999px;
}
checkbutton > check:checked,
checkbutton > check:indeterminate,
checkbutton > radio:checked,
check:checked,
radio:checked {
    background-color: ${P_ACCENT};
    border-color: ${P_ACCENT};
    color: ${P_ACCENT_TEXT};
}

/* Barra de progresso e rolagem */
progressbar {
    color: ${P_SECONDARY};
    font-size: 9pt;
}
progressbar.horizontal > trough {
    min-height: 6px;
    border: none;
    border-radius: 3px;
    background-color: ${P_TROUGH};
    box-shadow: none;
}
progressbar > trough > progress {
    min-height: 6px;
    border-radius: 3px;
    background-color: ${P_ACCENT};
    box-shadow: none;
}
progressbar > text {
    color: ${P_SECONDARY};
}
scrollbar {
    background-color: transparent;
    border: none;
}
scrollbar > range > trough {
    background-color: transparent;
    border: none;
}
scrollbar > range > trough > slider {
    min-width: 6px;
    min-height: 6px;
    margin: 2px;
    border: none;
    border-radius: 999px;
    background-color: ${P_CONTROL_BORDER};
    box-shadow: none;
}
scrollbar > range > trough > slider:hover {
    background-color: ${P_SECONDARY};
}
scrollbar > range > trough > slider:active {
    background-color: ${P_ACCENT};
}
scrollbar.vertical > range > trough > slider {
    min-width: 6px;
    min-height: 32px;
}
scrollbar.horizontal > range > trough > slider {
    min-width: 32px;
    min-height: 6px;
}

/* Barra de busca, menus e seletor de arquivos */
searchbar > revealer > box {
    background-color: ${P_BG};
    border-bottom: 1px solid ${P_BORDER};
    padding: 6px;
}
popover > contents {
    background-color: ${P_CARD};
    color: ${P_TEXT};
    border: 1px solid ${P_BORDER};
    border-radius: 6px;
}
popover modelbutton:hover,
popover row:hover {
    background-color: ${P_NAV_HOVER};
}
popover modelbutton:selected,
popover row:selected {
    background-color: ${P_SELECTION};
    color: ${P_SELECTION_TEXT};
}
headerbar,
.titlebar,
headerbar:backdrop,
.titlebar:backdrop {
    background-color: ${P_BG};
    color: ${P_TEXT};
    border-bottom: 1px solid ${P_BORDER};
    box-shadow: none;
    min-height: 36px;
}
filechooser {
    background-color: ${P_BG};
    color: ${P_TEXT};
}
placessidebar {
    background-color: ${P_BG};
    color: ${P_TEXT};
    border-right: 1px solid ${P_BORDER};
}
placessidebar > viewport > list {
    background-color: transparent;
}
placessidebar row {
    padding: 4px 8px;
    min-height: 28px;
    border-radius: 4px;
}
placessidebar row:hover {
    background-color: ${P_NAV_HOVER};
}
placessidebar row:selected {
    background-color: ${P_SELECTION};
    color: ${P_SELECTION_TEXT};
}
placessidebar row:selected label,
placessidebar row:selected image {
    color: ${P_SELECTION_TEXT};
}
pathbar > button {
    min-height: 0;
    padding: 4px 8px;
    border-color: transparent;
    background-color: transparent;
}
pathbar > button:hover {
    background-color: ${P_NAV_HOVER};
}
filechooser columnview > listview > row > cell {
    padding: 4px 6px;
    min-height: 22px;
}
filechooser actionbar > revealer > box {
    background-color: ${P_BG};
    border-top: 1px solid ${P_BORDER};
    padding: 8px 12px;
}
tooltip {
    background-color: ${P_CARD};
    color: ${P_TEXT};
    border: 1px solid ${P_BORDER};
}
ZAPT_CSS4
}

ui_write_gtk3_css() {
cat <<ZAPT_CSS3
/* Zapt: tema WinUI/Fluent para o zenity (GTK3). Gerado automaticamente. */
@define-color theme_bg_color ${P_BG};
@define-color theme_fg_color ${P_TEXT};
@define-color theme_base_color ${P_FIELD};
@define-color theme_text_color ${P_TEXT};
@define-color theme_selected_bg_color ${P_ACCENT};
@define-color theme_selected_fg_color ${P_ACCENT_TEXT};
@define-color insensitive_bg_color ${P_CONTROL};
@define-color insensitive_fg_color ${P_DISABLED};
@define-color borders ${P_BORDER};
@define-color unfocused_borders ${P_BORDER};

window,
dialog,
.background,
.dialog-vbox {
    background-color: ${P_BG};
    background-image: none;
    color: ${P_TEXT};
    font-family: ${P_FONT_TEXT};
}
.titlebar,
headerbar,
.titlebar:backdrop,
headerbar:backdrop {
    background-color: ${P_BG};
    background-image: none;
    color: ${P_TEXT};
    border-bottom: 1px solid ${P_BORDER};
    box-shadow: none;
    min-height: 32px;
}
.dialog-action-area {
    background-color: ${P_BG};
    border-top: 1px solid ${P_BORDER};
    padding: 8px 12px;
}
label {
    color: ${P_TEXT};
}
.dim-label {
    color: ${P_SECONDARY};
}

button {
    min-height: 22px;
    padding: 5px 16px;
    border-radius: 4px;
    border: 1px solid ${P_CONTROL_BORDER};
    background-color: ${P_CONTROL};
    background-image: none;
    color: ${P_TEXT};
    box-shadow: none;
    text-shadow: none;
    -gtk-icon-shadow: none;
    font-weight: 500;
    outline-color: ${P_ACCENT};
}
button:hover {
    background-color: ${P_CONTROL_HOVER};
    border-color: ${P_CONTROL_BORDER_HOVER};
}
button:active,
button:checked {
    background-color: ${P_CONTROL_PRESSED};
    background-image: none;
    box-shadow: none;
}
button:focus {
    border-color: ${P_ACCENT};
}
button:disabled {
    background-color: ${P_CONTROL};
    background-image: none;
    color: ${P_DISABLED};
    border-color: ${P_BORDER};
}
button.default,
button.suggested-action {
    background-color: ${P_ACCENT};
    background-image: none;
    border-color: ${P_ACCENT};
    color: ${P_ACCENT_TEXT};
    font-weight: 600;
}
button.default:hover,
button.suggested-action:hover {
    background-color: ${P_ACCENT_HOVER};
    border-color: ${P_ACCENT_HOVER};
    color: ${P_ACCENT_TEXT};
}
button.default:active,
button.suggested-action:active {
    background-color: ${P_ACCENT_PRESSED};
    border-color: ${P_ACCENT_PRESSED};
    color: ${P_ACCENT_TEXT};
}
button.default:disabled,
button.suggested-action:disabled {
    background-color: ${P_CONTROL};
    border-color: ${P_BORDER};
    color: ${P_DISABLED};
}
button.destructive-action {
    background-color: #c42b1c;
    border-color: #c42b1c;
    color: #ffffff;
}
button.flat,
button.link {
    background-color: transparent;
    border-color: transparent;
    box-shadow: none;
}
button.flat:hover,
button.link:hover {
    background-color: ${P_NAV_HOVER};
}

entry {
    min-height: 26px;
    padding: 4px 10px;
    border-radius: 4px;
    border: 1px solid ${P_CONTROL_BORDER};
    background-color: ${P_FIELD};
    background-image: none;
    color: ${P_TEXT};
    box-shadow: none;
    caret-color: ${P_TEXT};
}
entry:focus {
    border-color: ${P_ACCENT};
    box-shadow: inset 0 -2px ${P_ACCENT};
}
entry:disabled {
    background-color: ${P_CONTROL};
    color: ${P_DISABLED};
    border-color: ${P_BORDER};
}
entry selection {
    background-color: ${P_SELECTION};
    color: ${P_SELECTION_TEXT};
}
textview {
    background-color: ${P_FIELD};
    background-image: none;
    color: ${P_TEXT};
    border: 1px solid ${P_BORDER};
    border-radius: 4px;
}
textview text {
    background-color: ${P_FIELD};
    background-image: none;
    color: ${P_TEXT};
}
textview text selection {
    background-color: ${P_SELECTION};
    color: ${P_SELECTION_TEXT};
}
textview border {
    background-color: ${P_FIELD};
}

scrolledwindow {
    border-color: ${P_BORDER};
}
treeview.view {
    background-color: ${P_FIELD};
    background-image: none;
    color: ${P_TEXT};
    border-color: ${P_BORDER};
}
treeview.view:selected,
treeview.view:selected:focus {
    background-color: ${P_SELECTION};
    background-image: none;
    color: ${P_SELECTION_TEXT};
}
treeview.view header button {
    min-height: 0;
    padding: 6px 8px;
    border: none;
    border-bottom: 1px solid ${P_BORDER};
    border-radius: 0;
    background-color: ${P_BG};
    background-image: none;
    color: ${P_SECONDARY};
    font-weight: 600;
    box-shadow: none;
}
treeview.view header button:hover {
    background-color: ${P_NAV_HOVER};
    color: ${P_TEXT};
}
checkbutton check,
radiobutton radio,
check,
radio {
    min-width: 16px;
    min-height: 16px;
    border: 1px solid ${P_CONTROL_BORDER};
    background-color: ${P_FIELD};
    background-image: none;
    box-shadow: none;
    color: ${P_ACCENT_TEXT};
    -gtk-icon-shadow: none;
}
checkbutton check,
check {
    border-radius: 3px;
}
radiobutton radio,
radio {
    border-radius: 999px;
}
checkbutton check:checked,
radiobutton radio:checked,
check:checked,
radio:checked {
    background-color: ${P_ACCENT};
    background-image: none;
    border-color: ${P_ACCENT};
    color: ${P_ACCENT_TEXT};
}

progressbar trough {
    min-height: 6px;
    border: none;
    border-radius: 3px;
    background-color: ${P_TROUGH};
    background-image: none;
    box-shadow: none;
}
progressbar progress {
    min-height: 6px;
    border: none;
    border-radius: 3px;
    background-color: ${P_ACCENT};
    background-image: none;
    box-shadow: none;
}
progressbar text {
    color: ${P_SECONDARY};
}
scrollbar {
    background-color: transparent;
    border: none;
    background-image: none;
}
scrollbar trough {
    background-color: transparent;
    border: none;
    background-image: none;
}
scrollbar slider {
    min-width: 6px;
    min-height: 6px;
    margin: 2px;
    border: none;
    border-radius: 999px;
    background-color: ${P_CONTROL_BORDER};
    background-image: none;
}
scrollbar slider:hover {
    background-color: ${P_SECONDARY};
}
scrollbar slider:active {
    background-color: ${P_ACCENT};
}
scrollbar.vertical slider {
    min-width: 6px;
    min-height: 32px;
}
scrollbar.horizontal slider {
    min-width: 32px;
    min-height: 6px;
}

menu,
.menu,
.context-menu {
    background-color: ${P_CARD};
    background-image: none;
    color: ${P_TEXT};
    border: 1px solid ${P_BORDER};
}
menuitem:hover {
    background-color: ${P_NAV_HOVER};
}
tooltip {
    background-color: ${P_CARD};
    color: ${P_TEXT};
    border: 1px solid ${P_BORDER};
}
filechooser,
placessidebar,
.sidebar {
    background-color: ${P_BG};
    background-image: none;
    color: ${P_TEXT};
}
placessidebar row,
.sidebar row {
    padding: 4px 8px;
    border-radius: 4px;
}
placessidebar row:hover,
.sidebar row:hover {
    background-color: ${P_NAV_HOVER};
}
placessidebar row:selected,
.sidebar row:selected {
    background-color: ${P_SELECTION};
    background-image: none;
    color: ${P_SELECTION_TEXT};
}
ZAPT_CSS3
}

ui_theme_init() {
    [ -n "$ZAPT_UI_READY" ] && return 0
    ZAPT_UI_READY=1
    local P_BG P_CARD P_BORDER P_FIELD P_TEXT P_SECONDARY P_DISABLED
    local P_CONTROL P_CONTROL_BORDER P_CONTROL_HOVER P_CONTROL_PRESSED
    local P_NAV_HOVER P_NAV_SELECTED P_TROUGH P_ACCENT P_ACCENT_TEXT
    local P_ACCENT_HOVER P_ACCENT_PRESSED P_SELECTION P_SELECTION_TEXT
    local P_CONTROL_BORDER_HOVER P_FONT_TEXT P_FONT_DISPLAY

    if zapt_is_dark; then
        P_BG="#202020"; P_CARD="#2b2b2b"; P_BORDER="#3d3d3d"; P_FIELD="#2d2d2d"
        P_TEXT="#ffffff"; P_SECONDARY="#c8c8c8"; P_DISABLED="#8a8a8a"
        P_CONTROL="#2d2d2d"; P_CONTROL_BORDER="#4a4a4a"
        P_CONTROL_HOVER="#333333"; P_CONTROL_PRESSED="#272727"
        P_NAV_HOVER="#292929"; P_NAV_SELECTED="#333333"; P_TROUGH="#3a3a3a"
        P_ACCENT="#60cdff"
    else
        P_BG="#f3f3f3"; P_CARD="#ffffff"; P_BORDER="#e5e5e5"; P_FIELD="#ffffff"
        P_TEXT="#1b1b1b"; P_SECONDARY="#5f5f5f"; P_DISABLED="#9a9a9a"
        P_CONTROL="#fdfdfd"; P_CONTROL_BORDER="#d6d6d6"
        P_CONTROL_HOVER="#f5f5f5"; P_CONTROL_PRESSED="#ebebeb"
        P_NAV_HOVER="#eaeaea"; P_NAV_SELECTED="#e0e0e0"; P_TROUGH="#e6e6e6"
        P_ACCENT="#0078d4"
    fi
    if P_ACCENT="$(zapt_detect_accent 2>/dev/null)"; then
        zapt_hex_ok "$P_ACCENT" || P_ACCENT=""
    else
        P_ACCENT=""
    fi
    if [ -z "$P_ACCENT" ]; then
        if [ "$P_BG" = "#202020" ]; then P_ACCENT="#60cdff"; else P_ACCENT="#0078d4"; fi
    fi
    P_ACCENT_TEXT="$(zapt_color_text "$P_ACCENT")"
    P_ACCENT_HOVER="$(zapt_color_blend "$P_ACCENT" "#ffffff" 0.12)"
    P_ACCENT_PRESSED="$(zapt_color_blend "$P_ACCENT" "#000000" 0.14)"
    P_SELECTION="$(zapt_color_blend "$P_ACCENT" "$P_BG" 0.62)"
    P_SELECTION_TEXT="$(zapt_color_text "$P_SELECTION")"
    P_CONTROL_BORDER_HOVER="$(zapt_color_blend "$P_CONTROL_BORDER" "$P_TEXT" 0.25)"
    P_FONT_TEXT='"Segoe UI Variable Text", "Segoe UI", "Inter", "Noto Sans", "Ubuntu Sans", sans-serif'
    P_FONT_DISPLAY='"Segoe UI Variable Display", "Segoe UI Variable Text", "Segoe UI", "Inter", "Noto Sans", "Ubuntu Sans", sans-serif'

    ZAPT_UI_DIR="$(mktemp -d "${TMPDIR:-/tmp}/zapt-tema.XXXXXX" 2>/dev/null)" || {
        ZAPT_UI_DIR=""
        return 0
    }
    ZAPT_UI_OWNER="${BASHPID:-$$}"
    # Num subshell (ex.: $(ui_links ...) ou o zenity da barra de progresso) não
    # mexe no trap do processo principal; o zenity_ui apaga a pasta ao terminar.
    if [ "${BASHPID:-$$}" = "$$" ]; then
        trap cleanup_tmp EXIT
    fi
    if ! mkdir -p "$ZAPT_UI_DIR/gtk-4.0" "$ZAPT_UI_DIR/gtk-3.0" 2>/dev/null; then
        rm -rf "$ZAPT_UI_DIR"
        ZAPT_UI_DIR=""
        return 0
    fi
    zapt_link_config "$ZAPT_UI_DIR"
    if ! ui_write_gtk4_css >"$ZAPT_UI_DIR/gtk-4.0/gtk.css" 2>/dev/null ||
       ! ui_write_gtk3_css >"$ZAPT_UI_DIR/gtk-3.0/gtk.css" 2>/dev/null; then
        rm -rf "$ZAPT_UI_DIR"
        ZAPT_UI_DIR=""
        return 0
    fi
    return 0
}

zenity_ui() {
    local icon=() envs=() rc=0 own_theme=0
    ui_theme_init
    if [ -n "$ZAPT_UI_DIR" ] && [ "${BASHPID:-$$}" != "$$" ] &&
       [ "$ZAPT_UI_OWNER" = "${BASHPID:-$$}" ]; then
        own_theme=1
    fi
    if [ -f "$ZAPT_UI_ICON" ]; then
        icon=("$ZAPT_ZENITY_ICON_OPT=$ZAPT_UI_ICON")
    fi
    if [ -n "$ZAPT_ZENITY_X11" ]; then
        envs+=(GDK_BACKEND=x11)
    fi
    if [ -n "$ZAPT_UI_DIR" ]; then
        envs+=(XDG_CONFIG_HOME="$ZAPT_UI_DIR")
    fi
    if [ "${#envs[@]}" -gt 0 ]; then
        ( export "${envs[@]}"; exec -a zapt zenity "${ZAPT_ZENITY_CLASS[@]}" "${icon[@]}" "$@" )
    else
        ( exec -a zapt zenity "${ZAPT_ZENITY_CLASS[@]}" "${icon[@]}" "$@" )
    fi
    rc=$?
    if [ "$own_theme" = 1 ] && [ -n "$ZAPT_UI_DIR" ]; then
        rm -rf "$ZAPT_UI_DIR"
        ZAPT_UI_DIR=""
    fi
    return $rc
}
have_tty() { [ -t 0 ] && [ -t 1 ]; }
pause() { IFS= read -r -p "Pressione Enter para continuar. " _ </dev/tty || true; }

# ui_menu TÍTULO TEXTO [RÓTULO_CANCELAR]   (linhas "id|rótulo")  -> imprime o id
ui_menu() {
    local title="$1" text="$2" cancel="${3:-Sair}" rows=() row id lbl args=() n opt
    mapfile -t rows
    if [ "$UI" = gui ]; then
        for row in "${rows[@]}"; do
            IFS='|' read -r id lbl <<<"$row"
            args+=("$id" "$lbl")
        done
        zenity_ui --list --title="$title" --text="$text" --width=500 \
            --height=$((190 + 38 * ${#rows[@]})) \
            --column=id --column="Ação" --hide-column=1 --print-column=1 \
            --ok-label="Escolher" --cancel-label="$cancel" "${args[@]}" 2>/dev/null
        return $?
    fi
    while true; do
        printf '\n%s\n' "$text" >&2
        n=0
        for row in "${rows[@]}"; do
            n=$((n + 1))
            IFS='|' read -r id lbl <<<"$row"
            printf '  %d) %s\n' "$n" "$lbl" >&2
        done
        printf '  0) %s\n' "$cancel" >&2
        IFS= read -r -p "Escolha: " opt </dev/tty || return 1
        [ "$opt" = 0 ] && return 1
        case "$opt" in '' | *[!0-9]*) continue ;; esac
        [ "$opt" -ge 1 ] && [ "$opt" -le "${#rows[@]}" ] || continue
        IFS='|' read -r id lbl <<<"${rows[$((opt - 1))]}"
        printf '%s' "$id"
        return 0
    done
}

# ui_choose TÍTULO TEXTO PADRÃO CABEÇALHO1 CABEÇALHO2   (linhas "id|col1|col2") -> imprime o id
ui_choose() {
    local title="$1" text="$2" def="$3" h1="$4" h2="$5"
    local rows=() row id c1 c2 args=() n=0 opt mark height found=0
    mapfile -t rows
    [ "${#rows[@]}" -gt 0 ] || return 1
    for row in "${rows[@]}"; do
        IFS='|' read -r id _ <<<"$row"
        [ "$id" = "$def" ] && found=1
    done
    if [ "$found" = 0 ]; then IFS='|' read -r def _ <<<"${rows[0]}"; fi
    if [ "$UI" = gui ]; then
        for row in "${rows[@]}"; do
            IFS='|' read -r id c1 c2 <<<"$row"
            mark=FALSE
            [ "$id" = "$def" ] && mark=TRUE
            args+=("$mark" "$id" "$c1" "$c2")
        done
        height=$((250 + 34 * ${#rows[@]}))
        [ "$height" -gt 640 ] && height=640
        zenity_ui --list --radiolist --title="$title" --text="$text" --width=760 --height="$height" \
            --column="" --column=id --column="$h1" --column="$h2" --hide-column=2 --print-column=2 \
            --ok-label="Continuar" --cancel-label="Voltar" "${args[@]}" 2>/dev/null
        return $?
    fi
    while true; do
        printf '\n%s\n\n' "$text" >&2
        n=0
        for row in "${rows[@]}"; do
            n=$((n + 1))
            IFS='|' read -r id c1 c2 <<<"$row"
            mark=" "
            [ "$id" = "$def" ] && mark="*"
            printf ' %s%2d) %s\n        %s\n' "$mark" "$n" "$c1" "$c2" >&2
        done
        printf '\n  0) Voltar     (Enter = opção marcada com *)\n' >&2
        IFS= read -r -p "Escolha: " opt </dev/tty || return 1
        [ "$opt" = 0 ] && return 1
        if [ -z "$opt" ]; then printf '%s' "$def"; return 0; fi
        case "$opt" in *[!0-9]*) continue ;; esac
        [ "$opt" -ge 1 ] && [ "$opt" -le "${#rows[@]}" ] || continue
        IFS='|' read -r id _ <<<"${rows[$((opt - 1))]}"
        printf '%s' "$id"
        return 0
    done
}

# ui_entry TÍTULO TEXTO [PADRÃO] [vazio] -> imprime o texto digitado ("vazio" = aceita Enter em branco no terminal)
ui_entry() {
    local v
    if [ "$UI" = gui ]; then
        zenity_ui --entry --title="$1" --text="$2" --entry-text="${3:-}" --width=540 \
            --ok-label="Continuar" --cancel-label="Cancelar" 2>/dev/null
        return $?
    fi
    printf '\n%s\n' "$2" >&2
    IFS= read -r -p "> " v </dev/tty || return 1
    [ -z "$v" ] && v="${3:-}"
    [ -n "$v" ] || [ "${4:-}" = vazio ] || return 1      # Enter em branco = cancelar (salvo se pedido "vazio")
    printf '%s' "$v"
}

# ui_links TEXTO -> imprime o que foi colado (um ou vários links)
ui_links() {
    local line out=""
    if [ "$UI" = gui ]; then
        mkwork
        printf '%s\n' "# $1" "# Uma linha por link. Linhas que começam com # são ignoradas." "" >"$WORKD/links.txt"
        zenity_ui --text-info --editable --title="Zapt: cole os links" --filename="$WORKD/links.txt" \
            --width=680 --height=380 --ok-label="Continuar" --cancel-label="Cancelar" 2>/dev/null
        return $?
    fi
    printf '\n%s\n(Um link por linha. Linha em branco para continuar; em branco logo de início = cancelar.)\n' "$1" >&2
    while IFS= read -r -p "> " line </dev/tty; do
        [ -n "$line" ] || break
        out+="$line"$'\n'
    done
    [ -n "$out" ] || return 1
    printf '%s' "$out"
}

# Do texto colado, tira os links (separados por espaço ou linha), sem repetir e sem comentários
links_from_text() {
    awk '/^[[:space:]]*#/ { next } { for (i = 1; i <= NF; i++) if (!seen[$i]++) print $i }'
}

# sel_expr N EXPRESSÃO -> índices (1..N), um por linha.  "1,3,5-8", "menos 2,4", "todos" ou vazio.
sel_expr() {
    awk -v n="$1" -v e="$2" 'BEGIN {
        e = tolower(e); gsub(/[ \t]/, "", e)
        if (e == "" || e == "todos") { for (i = 1; i <= n; i++) print i; exit }
        excl = 0
        if (sub(/^menos/, "", e)) excl = 1
        m = split(e, p, ",")
        for (k = 1; k <= m; k++) {
            if (p[k] ~ /^[0-9]+$/) { a = p[k] + 0; b = a }
            else if (p[k] ~ /^[0-9]+-[0-9]+$/) { split(p[k], r, "-"); a = r[1] + 0; b = r[2] + 0 }
            else exit 2
            if (a > b || a < 1 || b > n) exit 2
            for (i = a; i <= b; i++) s[i] = 1
        }
        for (i = 1; i <= n; i++) if ((excl && !(i in s)) || (!excl && (i in s))) print i
    }'
}

# ui_checklist TÍTULO TEXTO CABEÇALHO1 CABEÇALHO2   (linhas "id|col1|col2", todas marcadas)
# -> imprime os ids marcados, um por linha
ui_checklist() {
    local title="$1" text="$2" h1="$3" h2="$4"
    local rows=() row id c1 c2 args=() n=0 ans sel i
    mapfile -t rows
    [ "${#rows[@]}" -gt 0 ] || return 1
    if [ "$UI" = gui ]; then
        for row in "${rows[@]}"; do
            IFS='|' read -r id c1 c2 <<<"$row"
            c1="${c1//$'\x1f'/|}"; c2="${c2//$'\x1f'/|}"
            args+=(TRUE "$id" "$c1" "$c2")
        done
        zenity_ui --list --checklist --title="$title" --text="$text" --width=840 --height=620 \
            --column="" --column=id --column="$h1" --column="$h2" --hide-column=2 --print-column=2 \
            --separator=$'\n' --ok-label="Continuar" --cancel-label="Voltar" "${args[@]}" 2>/dev/null
        return $?
    fi
    while true; do
        printf '\n%s\n\n' "$text" >&2
        n=0
        for row in "${rows[@]}"; do
            n=$((n + 1))
            IFS='|' read -r id c1 c2 <<<"$row"
            c1="${c1//$'\x1f'/|}"; c2="${c2//$'\x1f'/|}"
            printf ' %3d) %s  [%s]\n' "$n" "$c1" "$c2" >&2
        done
        printf '\nDigite os números a baixar (ex.: 1,3,5-8), "menos 2,4" para tirar alguns,\n"todos" ou Enter para todos.   0 = voltar\n' >&2
        IFS= read -r -p "Escolha: " ans </dev/tty || return 1
        [ "$ans" = 0 ] && return 1
        sel="$(sel_expr "$n" "$ans")" || { printf 'Não entendi. Tente de novo.\n' >&2; continue; }
        [ -n "$sel" ] || { printf 'Nada selecionado.\n' >&2; continue; }
        while read -r i; do
            IFS='|' read -r id _ <<<"${rows[$((i - 1))]}"
            printf '%s\n' "$id"
        done <<<"$sel"
        return 0
    done
}

# ui_confirm TEXTO [ROTULO_OK] [ROTULO_CANCELAR] [s|n = padrão no terminal] -> 0 se OK
ui_confirm() {
    local a def="${4:-s}" hint="[S/n]"
    if [ "$UI" = gui ]; then
        zenity_ui --question --no-markup --title="Zapt" --text="$1" \
            --ok-label="${2:-OK}" --cancel-label="${3:-Cancelar}" --width=500 2>/dev/null
        return $?
    fi
    [ "$def" = n ] && hint="[s/N]"
    printf '\n%s\n\n' "$1" >&2
    IFS= read -r -p "${2:-OK}? $hint " a </dev/tty || return 1
    case "${a,,}" in
        s | sim | y | yes) return 0 ;;
        n | nao | não) return 1 ;;
        *) [ "$def" = s ] ;;
    esac
}

# ui_text TÍTULO ARQUIVO   (mostra um texto longo)
ui_text() {
    if [ "$UI" = gui ]; then
        zenity_ui --text-info --title="$1" --filename="$2" --width=780 --height=480 \
            --ok-label="Fechar" 2>/dev/null
    else
        printf '\n'; cat "$2" >&2; printf '\n'
        pause
    fi
}

ui_info() {
    if [ "$UI" = gui ]; then
        zenity_ui --info --no-markup --title="Zapt" --text="$1" --width=500 \
            --ok-label="Fechar" 2>/dev/null
    else
        printf '\n%s\n\n' "$1" >&2
        pause
    fi
}

# ui_fail TÍTULO DICA   (mostra a dica e a saída do último comando; dá para copiar um relatório)
clip_copy() {   # arquivo -> 0 se conseguiu copiar para a área de transferência
    if [ -n "${WAYLAND_DISPLAY:-}" ] && command -v wl-copy >/dev/null 2>&1; then
        wl-copy <"$1"
    elif [ -n "${DISPLAY:-}" ] && command -v xclip >/dev/null 2>&1; then
        xclip -selection clipboard <"$1"
    elif [ -n "${DISPLAY:-}" ] && command -v xsel >/dev/null 2>&1; then
        xsel --clipboard --input <"$1"
    else
        return 1
    fi
}

make_report() {   # título mensagem -> $WORKD/relatorio.txt
    local f="$WORKD/relatorio.txt" os
    os="$(. /etc/os-release 2>/dev/null && printf '%s' "${PRETTY_NAME:-Linux}")"
    {
        echo "=== Relatório de erro do Zapt ==="
        echo "Data: $(date '+%Y-%m-%d %H:%M:%S %z')"
        echo "Zapt: $ZAPT_VERSION"
        echo "yt-dlp: $("$YTDLP" --version 2>/dev/null) ($([ "$YTDLP" = "$USER_BIN" ] && echo 'atualizado pelo app' || echo 'embutido no app'))"
        echo "ffmpeg: $(ffmpeg -version 2>/dev/null | head -n1 | cut -d' ' -f1-3)"
        echo "deno: $(deno --version 2>/dev/null | head -n1)"
        echo "Sistema: $os ($(uname -r))"
        echo "Interface: ${UI:-?}"
        echo
        echo "Onde: $1"
        if [ -s "$WORKD/links.list" ]; then
            echo "Links:"
            sed 's/^/  /' "$WORKD/links.list"
        elif [ -n "${DL_URL:-}" ]; then
            echo "Link: $DL_URL"
        fi
        case "$1" in *baixar* | *"ler o link"*)
            [ "${#YARGS[@]}" -gt 0 ] && echo "Opções do yt-dlp: ${YARGS[*]}" ;;
        esac
        echo
        echo "Mensagem do Zapt:"
        printf '%s\n' "$2"
        echo
        echo "Saída do último comando (sem as barras de progresso):"
        {
            [ -s "$RUNLOG" ] && cat "$RUNLOG"
            [ "$UI" != gui ] && [ -s "$WORKD/lasterr" ] && cat "$WORKD/lasterr"
        } 2>/dev/null | grep -av '^\[download\] *[0-9.]*% of' | tail -n 60
    } 2>&1 | sed "s|$HOME|~|g" >"$f"
}

report_copy() {   # título mensagem
    local out
    mkwork
    make_report "$1" "$2"
    if clip_copy "$WORKD/relatorio.txt"; then
        ui_info "Relatório copiado! Cole (Ctrl+V) numa mensagem para quem está te ajudando.

Ele tem as versões, o sistema, o link e a saída do erro (o seu nome de usuário é trocado por ~)."
    else
        out="$HOME/Zapt-relatorio-$(date +%Y%m%d-%H%M%S).txt"
        cp "$WORKD/relatorio.txt" "$out"
        ui_info "Não consegui copiar automaticamente (instale o xclip ou o wl-clipboard para isso).

Salvei o relatório em:
$out

É só enviar esse arquivo para quem está te ajudando."
    fi
}

ui_fail() {
    local f out
    mkwork
    f="$WORKD/erro.txt"
    if [ "$UI" = gui ]; then
        { printf '%s\n\n' "$2"; [ -s "$RUNLOG" ] && grep -av '^\[download\] *[0-9.]*% of' "$RUNLOG"; } >"$f"
        while true; do
            out="$(zenity_ui --text-info --title="$1" --filename="$f" --width=720 --height=420 \
                --ok-label="Fechar" --extra-button="Copiar relatório" 2>/dev/null)"
            [ "$out" = "Copiar relatório" ] || return 0
            report_copy "$1" "$2"
        done
    else
        printf '\n%s\n\n' "$2" >&2
        IFS= read -r -p "Enter para continuar, ou R para copiar o relatório: " out </dev/tty || true
        case "$out" in r | R) report_copy "$1" "$2" ;; esac
    fi
}

# ui_pick_file -> imprime o caminho escolhido
ui_pick_file() {
    local dir f
    dir="$(xdg-user-dir VIDEOS 2>/dev/null || true)"
    [ -d "$dir" ] || dir="$HOME"
    if [ "$UI" = gui ]; then
        zenity_ui --file-selection --title="Escolha o vídeo ou a música" --filename="$dir/" \
            --file-filter="Vídeo e áudio | *.mp4 *.mkv *.webm *.mov *.avi *.m4v *.flv *.ts *.3gp *.mp3 *.m4a *.opus *.ogg *.flac *.wav *.aac *.wma" \
            --file-filter="Todos os arquivos | *" 2>/dev/null
        return $?
    fi
    printf '\nArraste o arquivo para cá (ou digite o caminho) e pressione Enter.\n' >&2
    printf 'Enter em branco = voltar.\n' >&2
    IFS= read -r -p "> " f </dev/tty || return 1
    f="${f#\'}"; f="${f%\'}"; f="${f#\"}"; f="${f%\"}"
    f="${f//\\ / }"
    case "$f" in "~/"*) f="$HOME/${f:2}" ;; esac
    [ -n "$f" ] || return 1
    printf '%s' "$f"
}

# ui_pick_dir TÍTULO PASTA_INICIAL -> imprime a pasta escolhida
ui_pick_dir() {
    local d
    if [ "$UI" = gui ]; then
        zenity_ui --file-selection --directory --title="$1" --filename="${2%/}/" 2>/dev/null
        return $?
    fi
    printf '\n%s\nArraste a pasta para cá (ou digite o caminho) e pressione Enter.\n' "$1" >&2
    printf 'Enter em branco = voltar.\n' >&2
    IFS= read -r -p "> " d </dev/tty || return 1
    d="${d#\'}"; d="${d%\'}"; d="${d#\"}"; d="${d%\"}"
    d="${d//\\ / }"
    case "$d" in "~/"*) d="$HOME/${d:2}" ;; esac
    [ -d "$d" ] || return 1
    printf '%s' "$d"
}

# Mostra a porcentagem de uma conversão lendo o arquivo de progresso do ffmpeg
enc_pct() {
    local st cur tot t
    st="$(cat "$WORKD/stage" 2>/dev/null)"
    cur="${st%/*}"
    tot="${st#*/}"
    t="$(grep -a '^out_time_us=' "$WORKD/prog" 2>/dev/null | tail -n1 | cut -d= -f2)"
    case "$t" in '' | *[!0-9]*) t=0 ;; esac
    awk -v c="${cur:-1}" -v n="${tot:-1}" -v t="$t" -v d="$P_DUR" \
        'BEGIN { p = ((c - 1) + (d > 0 ? t / 1e6 / d : 0)) / n * 100; if (p > 99) p = 99; if (p < 0) p = 0; printf "%d", p }'
}

# Progresso geral de uma fila de downloads (lê "k/n" em $WORKD/stage e o % do item atual no log)
q_pct() {
    local st cur tot ip
    st="$(cat "$WORKD/stage" 2>/dev/null)"
    cur="${st%/*}"
    tot="${st#*/}"
    ip="$(tail -c 20000 "$RUNLOG" 2>/dev/null | tac | sed '/^\[\[ITEM /q' | grep -ao '[0-9][0-9]*\(\.[0-9]*\)\?%' | head -n1)"
    ip="${ip%\%}"; ip="${ip%%.*}"
    case "$ip" in '' | *[!0-9]*) ip=0 ;; esac
    awk -v c="${cur:-1}" -v n="${tot:-1}" -v t="$ip" \
        'BEGIN { p = ((c - 1) + t / 100) / n * 100; if (p > 99) p = 99; if (p < 0) p = 0; printf "%d", p }'
}

# ui_run TEXTO COMANDO...     RUN_KIND=pulse|dl|dlq|enc
# O comando pode mudar o texto mostrado escrevendo em $WORKD/runtext.
# Nas janelas: roda em segundo plano com barra de progresso e botão Cancelar (retorna 130).
# No terminal: roda direto, mostrando a saída do comando.
ui_run() {
    local text="$1" pid rc pct args=()
    shift
    mkwork
    rm -f "$WORKD/runtext"
    if [ "$UI" != gui ]; then
        printf '%s\n' "$text" >&2
        "$@"
        return $?
    fi
    RUNLOG="$WORKD/run.log"
    : >"$RUNLOG"
    "$@" >"$RUNLOG" 2>&1 &
    pid=$!
    case "${RUN_KIND:-pulse}" in enc | dlq) args=(--percentage=0) ;; *) args=(--pulsate) ;; esac
    (
        local cur
        while kill -0 "$pid" 2>/dev/null; do
            cur="$text"
            [ -s "$WORKD/runtext" ] && cur="$(cat "$WORKD/runtext")"
            case "${RUN_KIND:-pulse}" in
                enc) pct="$(enc_pct)"; echo "$pct"; echo "# $cur ($pct%)" ;;
                dlq) pct="$(q_pct)"; echo "$pct"; echo "# $cur" ;;
                dl) pct="$(grep -ao '[0-9][0-9.]*%' "$RUNLOG" 2>/dev/null | tail -n1)"; echo "# $cur $pct" ;;
                *) echo "# $cur" ;;
            esac
            sleep 0.5
        done
        echo 100
    ) | zenity_ui --progress "${args[@]}" --auto-close --no-markup --title="Zapt" \
        --text="$text" --width=480 2>/dev/null
    rc=${PIPESTATUS[1]}
    rm -f "$WORKD/runtext"
    if [ "$rc" -ne 0 ]; then
        kill_tree "$pid"
        wait "$pid" 2>/dev/null
        return 130
    fi
    wait "$pid"
    return $?
}

# ---------------------------------------------------------------------------
# Atualização do yt-dlp
# ---------------------------------------------------------------------------
update_job() {
    # shellcheck disable=SC2046
    "$USER_BIN" $(update_args "$1")
}

flow_update() {   # $1 = ""|nightly|stable
    local before after rc
    mkwork
    : >"$WORKD/lasterr"
    ensure_user_bin
    before="$("$USER_BIN" --version 2>/dev/null)"
    RUN_KIND=pulse ui_run "Atualizando o yt-dlp…" update_job "$1"
    rc=$?
    [ "$rc" -eq 130 ] && return 0
    after="$("$USER_BIN" --version 2>/dev/null)"
    YTDLP_VER=""
    if [ "$rc" -ne 0 ]; then
        ui_fail "Zapt: erro ao atualizar" "Não foi possível atualizar o yt-dlp. Confira a internet e tente de novo."
        return 0
    fi
    if [ "$before" = "$after" ]; then
        ui_info "O yt-dlp já está na versão mais recente deste canal ($after)."
    else
        ui_info "Atualizado: $before → $after"
    fi
}

# ---------------------------------------------------------------------------
# Aviso de versão nova do yt-dlp
# ---------------------------------------------------------------------------
UPD_CACHE="$DATA_DIR/update_check"   # linhas: "<epoch> <canal> <versão ou ->"
GH_BASE="${ZAPT_GH_BASE:-https://github.com}"

http_location() {   # url -> valor do cabeçalho Location (sem seguir o redirecionamento)
    local u="$1" out=""
    if command -v curl >/dev/null 2>&1; then
        out="$(curl -sSI --max-time 4 "$u" 2>/dev/null)"
    elif command -v wget >/dev/null 2>&1; then
        out="$(wget -q -S --spider --max-redirect=0 --timeout=4 "$u" 2>&1)"
    elif command -v deno >/dev/null 2>&1; then
        out="$(timeout 6 deno eval --allow-net \
            "const r=await fetch('$u',{method:'HEAD',redirect:'manual'});console.log('location: '+(r.headers.get('location')||''))" 2>/dev/null)"
    fi
    printf '%s\n' "$out" | tr -d '\r' | awk 'tolower($1) == "location:" { print $2; exit }'
}

ytdlp_channel() {   # nightly se a versão tem 4 partes (2026.10.21.232810), senão stable
    if [ "$(printf '%s' "$1" | awk -F. '{ print NF }')" -ge 4 ]; then echo nightly; else echo stable; fi
}

latest_remote() {   # canal -> versão mais recente publicada (vazio se não deu)
    local repo="yt-dlp/yt-dlp" loc
    [ "$1" = nightly ] && repo="yt-dlp/yt-dlp-nightly-builds"
    loc="$(http_location "$GH_BASE/$repo/releases/latest")"
    case "$loc" in */tag/*) loc="${loc##*/tag/}" ;; *) return 0 ;; esac
    printf '%s' "$loc" | grep -E '^[0-9]{4}\.[0-9]{2}\.[0-9]{2}([.0-9]*)?$' || true
}

version_newer() {   # $1 mais nova que $2?
    [ -n "$1" ] && [ -n "$2" ] && [ "$1" != "$2" ] &&
        [ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | tail -n1)" = "$1" ]
}

# Descobre a versão mais nova (usa o cache: 12 h se deu certo, 1 h se falhou). Imprime a versão ou nada.
latest_known() {   # $1 = canal   $2 = "cache" para só olhar o cache
    local now t ch v ttl
    now="$(date +%s)"
    if [ -s "$UPD_CACHE" ]; then
        read -r t ch v <"$UPD_CACHE"
        if [ "$ch" = "$1" ] && [ -n "$t" ]; then
            ttl=43200; [ "$v" = "-" ] && ttl=3600
            if [ "$((now - t))" -lt "$ttl" ] || [ "${2:-}" = cache ]; then
                [ "$v" = "-" ] || printf '%s' "$v"
                return 0
            fi
        fi
    fi
    [ "${2:-}" = cache ] && return 0
    v="$(latest_remote "$1")"
    mkdir -p "$DATA_DIR"
    printf '%s %s %s\n' "$now" "$1" "${v:--}" >"$UPD_CACHE"
    printf '%s' "$v"
}

update_available() {   # só cache, sem rede: imprime a versão nova, se houver
    local cur ch lat
    [ "$(pref_get update_check on)" = on ] || return 1
    cur="${YTDLP_VER:-$("$YTDLP" --version 2>/dev/null)}"
    ch="$(ytdlp_channel "$cur")"
    lat="$(latest_known "$ch" cache)"
    version_newer "$lat" "$cur" && { printf '%s' "$lat"; return 0; }
    return 1
}

# Pergunta uma vez por versão nova se quer atualizar
UPD_ASKED=0
update_notice() {
    local cur ch lat
    [ "$UPD_ASKED" = 0 ] || return 0
    UPD_ASKED=1
    [ "$(pref_get update_check on)" = on ] || return 0
    cur="$("$YTDLP" --version 2>/dev/null)"
    [ -n "$cur" ] || return 0
    ch="$(ytdlp_channel "$cur")"
    lat="$(latest_known "$ch")"
    version_newer "$lat" "$cur" || return 0
    [ "$(pref_get update_seen)" = "$lat" ] && return 0
    pref_set update_seen "$lat"
    if ui_confirm "Há uma versão nova do yt-dlp.

Você usa: $cur
Nova: $lat

O YouTube muda sempre e versões antigas podem dar erro 403. Atualizar agora?" "Atualizar" "Agora não"; then
        flow_update ""
    fi
}

# ---------------------------------------------------------------------------
# Aviso de versão nova do próprio Zapt (o arquivo VERSION do repositório no GitHub)
# ---------------------------------------------------------------------------
ZAPT_RAW_BASE="${ZAPT_RAW_BASE:-https://raw.githubusercontent.com/dkdloi/zapt/main}"
ZAPT_PAGE="${ZAPT_PAGE:-https://github.com/dkdloi/zapt}"
APPUPD_CACHE="$DATA_DIR/app_update_check"   # "<epoch> <versão ou ->"

http_get() {   # url -> corpo (vazio se falhar)
    local u="$1"
    if command -v curl >/dev/null 2>&1; then
        curl -fsS --max-time 4 "$u" 2>/dev/null
    elif command -v wget >/dev/null 2>&1; then
        wget -qO- -T 4 "$u" 2>/dev/null
    elif command -v deno >/dev/null 2>&1; then
        timeout 6 deno eval --allow-net "const r=await fetch('$u');if(r.ok)console.log(await r.text())" 2>/dev/null
    fi
}

app_latest_known() {   # $1 = "cache" para só olhar o cache (sem rede)
    local now t v ttl
    now="$(date +%s)"
    if [ -s "$APPUPD_CACHE" ]; then
        read -r t v <"$APPUPD_CACHE"
        if [ -n "$t" ]; then
            ttl=43200; [ "$v" = "-" ] && ttl=3600
            if [ "$((now - t))" -lt "$ttl" ] || [ "${1:-}" = cache ]; then
                [ "$v" = "-" ] || printf '%s' "$v"
                return 0
            fi
        fi
    fi
    [ "${1:-}" = cache ] && return 0
    v="$(http_get "$ZAPT_RAW_BASE/VERSION" | head -n1 | tr -d '[:space:]')"
    printf '%s' "$v" | grep -Eq '^[0-9]{4}\.[0-9]{2}\.[0-9]{2}(\.[0-9]+)?$' || v=""
    mkdir -p "$DATA_DIR"
    printf '%s %s\n' "$now" "${v:--}" >"$APPUPD_CACHE"
    printf '%s' "$v"
}

APPUPD_ASKED=0
app_update_notice() {
    local lat
    [ "$APPUPD_ASKED" = 0 ] || return 0
    APPUPD_ASKED=1
    [ "$(pref_get app_update_check on)" = on ] || return 0
    lat="$(app_latest_known)"
    version_newer "$lat" "$ZAPT_VERSION" || return 0
    [ "$(pref_get app_update_seen)" = "$lat" ] && return 0
    pref_set app_update_seen "$lat"
    if ui_confirm "Há uma versão nova do Zapt.

Você usa: $ZAPT_VERSION
Nova: $lat

Para atualizar, baixe o script novo na página do Zapt e rode de novo (o AppImage atual é guardado como .anterior). Abrir a página agora?" "Abrir a página" "Agora não"; then
        xdg-open "$ZAPT_PAGE" >/dev/null 2>&1 || ui_info "Abra no navegador: $ZAPT_PAGE"
    fi
}

# ---------------------------------------------------------------------------
# Cookies do navegador (vídeos com restrição de idade, só para membros, verificação anti-robô)
# ---------------------------------------------------------------------------
apply_cookies() {   # liga/desliga --cookies-from-browser em todas as chamadas do yt-dlp dentro do app
    local b
    FFARGS=("${BASE_FFARGS[@]}")
    b="$(pref_get cookies)"
    [ -n "$b" ] && FFARGS+=(--cookies-from-browser "$b")
    return 0
}

any_dir() { local d; for d in "$@"; do [ -d "$d" ] && return 0; done; return 1; }

detect_browsers() {   # linhas "id|Nome|onde" dos navegadores com perfil nesta conta
    local h="$HOME"
    any_dir "$h/.mozilla/firefox" "$h/.config/mozilla/firefox" "$h/snap/firefox/common/.mozilla/firefox" "$h/.var/app/org.mozilla.firefox" &&
        echo "firefox|Firefox|não pede senha; o mais simples"
    any_dir "$h/.config/google-chrome" "$h/.var/app/com.google.Chrome" && echo "chrome|Google Chrome|pode pedir a senha do chaveiro"
    any_dir "$h/.config/chromium" "$h/snap/chromium/common/chromium" "$h/.var/app/org.chromium.Chromium" && echo "chromium|Chromium|pode pedir a senha do chaveiro"
    any_dir "$h/.config/BraveSoftware/Brave-Browser" "$h/.var/app/com.brave.Browser" && echo "brave|Brave|pode pedir a senha do chaveiro"
    any_dir "$h/.config/microsoft-edge" && echo "edge|Microsoft Edge|pode pedir a senha do chaveiro"
    any_dir "$h/.config/vivaldi" && echo "vivaldi|Vivaldi|pode pedir a senha do chaveiro"
    any_dir "$h/.config/opera" && echo "opera|Opera|pode pedir a senha do chaveiro"
    return 0
}

cookie_label() { local b; b="$(pref_get cookies)"; if [ -n "$b" ]; then printf '%s' "$b"; else printf 'desligado'; fi; }

cookie_test() {   # navegador -> lê os cookies (sem acessar nenhum site) e guarda o resultado em $WORKD/cookietest
    "$YTDLP" --cookies-from-browser "$1" --simulate --no-warnings --socket-timeout 3 \
        "http://127.0.0.1:9/zapt-teste.mp4" >"$WORKD/cookietest" 2>&1 </dev/null
    return 0
}

flow_cookies() {   # rc 0 = ficou configurado (ou desligado de propósito)
    local rows b n err
    mkwork
    rows="$(detect_browsers)"
    if [ -z "$rows" ]; then
        ui_info "Não encontrei perfil de nenhum navegador compatível (Firefox, Chrome, Chromium, Brave, Edge, Vivaldi ou Opera) nesta conta."
        return 1
    fi
    rows+=$'\noff|Não usar cookies|volta ao normal'
    b="$(printf '%s\n' "$rows" | ui_choose "Zapt: cookies do navegador" "Cookies deixam o Zapt acessar vídeos que exigem login (restrição de idade, só para membros, verificação do YouTube), usando a sua sessão já logada no navegador.

Qual navegador usar?" "$(pref_get cookies)" "Navegador" "Observação")" || return 1
    if [ "$b" = off ]; then
        pref_set cookies ""
        apply_cookies
        ui_info "Cookies desligados."
        return 0
    fi
    ui_confirm "Usar os cookies do navegador \"$b\"?

• Os cookies são lidos só no seu computador e usados nos pedidos do yt-dlp ao site; o Zapt não envia nada para outro lugar.
• O YouTube pode limitar ou bloquear contas usadas com ferramentas como o yt-dlp. Se puder, deixe o navegador logado numa conta secundária.
• Se o navegador estiver aberto e der erro, feche-o e tente de novo." "Testar e usar" "Cancelar" n || return 1
    : >"$WORKD/cookietest"
    RUN_KIND=pulse ui_run "Lendo os cookies do $b…" cookie_test "$b"
    [ $? -eq 130 ] && return 1
    n="$(grep -aoE 'Extracted [0-9]+ cookies' "$WORKD/cookietest" | grep -aoE '[0-9]+' | head -n1)"
    if [ -n "$n" ] && [ "$n" -gt 0 ]; then
        pref_set cookies "$b"
        apply_cookies
        ui_info "Pronto: li $n cookies do $b e vou usá-los nos downloads.

Dá para desligar em Mais opções > Preferências > Cookies do navegador."
        return 0
    fi
    err="$(grep -a 'ERROR' "$WORKD/cookietest" | head -n1 | cut -c1-300)"
    ui_info "Não consegui ler os cookies do $b${err:+:
$err}

Se o navegador estiver aberto, feche-o e tente de novo. No Chrome e parecidos, o Zapt pode precisar da senha do chaveiro do sistema."
    return 1
}

# O erro parece de "precisa estar logado"? (olha a saída do último yt-dlp)
needs_login_err() {
    cat "$WORKD/lasterr" "$WORKD/xerr" 2>/dev/null |
        grep -aqiE "sign in to confirm|confirm your age|age-restricted|age restricted|members-only|members only|join this channel|login required|sign in if you.ve been granted|this video is private|private video|cookies"
}

offer_cookies() {   # depois de uma falha: oferece usar cookies. rc 0 = configurou, vale tentar de novo
    [ -z "$(pref_get cookies)" ] || return 1
    needs_login_err || return 1
    ui_confirm "Este vídeo parece exigir login (restrição de idade, vídeo só para membros, privado ou verificação do YouTube).

Quer usar os cookies do seu navegador, onde você já está logado, e tentar de novo?" "Usar cookies…" "Não" || return 1
    flow_cookies || return 1
    [ -n "$(pref_get cookies)" ]
}

onoff() {   # chave padrão(on|off) -> "ligado"/"desligado"
    if [ "$(pref_get "$1" "$2")" = on ]; then printf 'ligado'; else printf 'desligado'; fi
}
toggle_pref() {   # chave padrão(on|off)
    if [ "$(pref_get "$1" "$2")" = on ]; then pref_set "$1" off; else pref_set "$1" on; fi
}
mem_label() {
    case "$(pref_get memory last)" in
        fixed) printf 'manter o meu padrão' ;;
        off) printf 'sempre perguntar do zero' ;;
        *) printf 'lembrar a última escolha' ;;
    esac
}

# texto com o que está guardado (para as telas de preferências)
prefs_summary() {
    local l f
    for l in last fixed; do
        f="$([ "$l" = last ] && echo 'Última escolha' || echo 'Padrão fixo')"
        printf '%s — Música: %s%s · Vídeo: %s%s\n' "$f" \
            "$(pref_get "${l}_audio_fmt" '—' | tr a-z A-Z)" "$(pref_get "${l}_audio_q" | sed 's/^./ &/;s/$/ kbps/;s/^ kbps$//')" \
            "$(pref_get "${l}_video_cont" '—' | tr a-z A-Z)" "$(pref_get "${l}_video_h" | sed 's/^./ até &/;s/$/p/;s/^p$//')"
    done
}

fix_defaults() {
    local k n=0
    for k in audio_fmt audio_q video_cont video_h subs subs_mode; do
        if [ -n "$(pref_get "last_$k")" ]; then
            pref_set "fixed_$k" "$(pref_get "last_$k")"
            n=$((n + 1))
        fi
    done
    if [ "$n" -eq 0 ]; then
        ui_info "Ainda não há escolhas guardadas. Baixe algo uma vez e depois volte aqui."
        return 0
    fi
    pref_set memory fixed
    ui_info "Pronto: as suas últimas escolhas viraram o padrão fixo.

$(prefs_summary | tail -n1)

Para voltar a lembrar sempre a última escolha, mude em \"Escolhas de formato e qualidade\"."
}

short_path() { local p="$1"; printf '%s' "${p/#$HOME/~}"; }

flow_files() {
    local c d n
    while true; do
        c="$(ui_menu "Zapt: pastas e nomes dos arquivos" "Onde salvar e como nomear o que você baixa." Voltar <<EOF
dirm|Pasta das músicas: $(short_path "$(dest_for musica)")
dirv|Pasta dos vídeos: $(short_path "$(dest_for video)")
ask|Perguntar a pasta a cada download: $(onoff dest_ask off)
padrao|Voltar às pastas padrão do sistema
nome|Nome dos arquivos: $(name_label)
meta|Música: limpar o título e separar artista: $(onoff meta_clean off)
EOF
)" || return 0
        case "$c" in
            dirm | dirv)
                d="$(ui_pick_dir "Escolha a pasta" "$(dest_for "$([ "$c" = dirm ] && echo musica || echo video)")")" || continue
                [ -n "$d" ] || continue
                pref_set "dir_$([ "$c" = dirm ] && echo musica || echo video)" "$d"
                ;;
            ask) toggle_pref dest_ask off ;;
            padrao)
                pref_del_prefix dir_
                ui_info "Pronto: músicas e vídeos voltam para as pastas padrão do sistema."
                ;;
            nome)
                n="$(printf '%s\n' \
                    'titulo|Título|Meu Vídeo.mp4' \
                    'artista|Artista - Título|Banda - Música.mp3 (usa o artista da faixa ou o canal)' \
                    'canal|Canal - Título|Canal - Meu Vídeo.mp4' \
                    'data|Data - Título|2026-10-22 - Meu Vídeo.mp4 (ajuda a organizar por data)' |
                    ui_choose "Zapt: nome dos arquivos" "Como nomear os arquivos baixados?" "$(pref_get name_tpl titulo)" "Modelo" "Exemplo")" &&
                    pref_set name_tpl "$n"
                ;;
            meta)
                toggle_pref meta_clean off
                if [ "$(pref_get meta_clean off)" = on ]; then
                    [ "$(pref_get name_tpl titulo)" = titulo ] && pref_set name_tpl artista
                    ui_info "Ligado. Nas músicas, o Zapt tira \"(Official Video)\", \"[Lyrics]\" e parecidos do título e, quando o título for \"Artista - Música\", separa os dois nas etiquetas do arquivo.

Deixei o nome dos arquivos como \"Artista - Título\", para o nome continuar com o artista. Dá para mudar em \"Nome dos arquivos\"."
                fi
                ;;
        esac
    done
}

flow_prefs() {
    local c m
    while true; do
        c="$(ui_menu "Zapt: preferências" "$(prefs_summary)

O que você quer ajustar?" Voltar <<EOF
memoria|Escolhas de formato e qualidade: $(mem_label)
arquivos|Pastas e nomes dos arquivos…
cookies|Cookies do navegador (vídeos com login): $(cookie_label)
fixar|Usar as minhas últimas escolhas como padrão fixo
esquecer|Esquecer as escolhas guardadas
aviso|Aviso de versão nova do yt-dlp: $(onoff update_check on)
avisoapp|Aviso de versão nova do Zapt: $(onoff app_update_check on)
hw|Aceleração por hardware na conversão: $(onoff hw off)
EOF
)" || return 0
        case "$c" in
            memoria)
                m="$(printf '%s\n' \
                    'last|Lembrar a última escolha|o app já vem com o último formato e qualidade marcados' \
                    'fixed|Manter o meu padrão|usa sempre o padrão fixo que você definiu (veja "Usar as minhas últimas escolhas como padrão fixo")' \
                    'off|Sempre perguntar do zero|não marca nada de antemão' |
                    ui_choose "Zapt: preferências" "Como o Zapt deve escolher o formato e a qualidade de antemão?" "$(pref_get memory last)" "Modo" "Como funciona")" &&
                    pref_set memory "$m"
                ;;
            arquivos) flow_files ;;
            cookies) flow_cookies ;;
            fixar) fix_defaults ;;
            esquecer)
                if ui_confirm "Esquecer o formato e a qualidade guardados (a última escolha e o padrão fixo)?" "Esquecer" "Cancelar" n; then
                    pref_del_prefix last_
                    pref_del_prefix fixed_
                    ui_info "Pronto, esqueci as escolhas guardadas."
                fi
                ;;
            aviso) toggle_pref update_check on ;;
            avisoapp) toggle_pref app_update_check on ;;
            hw) flow_hw_pref ;;
        esac
    done
}

# Mostra o quanto as estimativas de tamanho erraram nos últimos downloads e conversões
flow_history() {
    local f="$DATA_DIR/estimativas.log" t
    if [ ! -s "$f" ]; then
        ui_info "Ainda não há registros. Depois de baixar ou converter, o Zapt anota aqui o tamanho estimado e o tamanho final."
        return 0
    fi
    mkwork
    t="$WORKD/historico.txt"
    {
        echo "Quanto o tamanho final diferiu do estimado (+ = ficou maior, - = ficou menor)."
        echo "Média por tipo, em todos os registros:"
        awk -F'|' '{ s[$2] += $6; a[$2] += ($6 < 0 ? -$6 : $6); n[$2]++ }
            END { for (k in n) printf "  %-16s %3d registros · diferença média %+.1f%% · erro médio %.1f%%\n", k, n[k], s[k] / n[k], a[k] / n[k] }' "$f" | sort
        echo
        echo "Últimos registros (mais recente primeiro):"
        tail -n 30 "$f" | tac | awk -F'|' '
            function fm(b,   s) {
                if (b >= 1e9) s = sprintf("%.2f GB", b / 1e9); else if (b >= 1e6) s = sprintf("%.1f MB", b / 1e6); else s = sprintf("%.0f KB", b / 1e3)
                gsub(/\./, ",", s); return s }
            { printf "  %s  %-14s estimado %s → final %s (%+.1f%%)\n      %s\n", $1, $2, fm($4), fm($5), $6, $3 }'
    } >"$t"
    ui_text "Zapt: histórico de estimativas" "$t"
}

flow_more() {
    local c
    c="$(ui_menu "Zapt: mais opções" "Escolha uma opção:" "Voltar" <<'EOF'
nightly|Atualizar para a versão nightly (se o YouTube der erro 403)
estavel|Atualizar para a versão estável
resetar|Voltar para a versão que veio dentro do app
prefs|Preferências…
historico|Ver o histórico de estimativas de tamanho
atalho|Criar atalho no menu de aplicativos
sematalho|Remover o atalho do menu de aplicativos
sobre|Sobre (versões instaladas)
EOF
)" || return 0
    case "$c" in
        nightly) flow_update nightly ;;
        estavel) flow_update stable ;;
        resetar) reset_update >/dev/null; YTDLP_VER=""; ui_info "Voltou para o yt-dlp que veio dentro do app." ;;
        prefs) flow_prefs ;;
        historico) flow_history ;;
        atalho) ui_info "$(install_shortcut 2>&1)" ;;
        sematalho) ui_info "$(remove_shortcut 2>&1)" ;;
        sobre) ui_info "$(about_text)" ;;
    esac
}

# ---------------------------------------------------------------------------
# Recorte de um trecho (início e fim), no download e na conversão
# ---------------------------------------------------------------------------
CLIP_ON=0; CLIP_S=0; CLIP_E=0; CLIP_DUR=0; CLIP_TAG=""; CLIP_IN=()

clip_text() {
    if is_pos "$CLIP_E"; then
        printf 'Trecho: %s a %s (%s)' "$(fmt_dur "$CLIP_S")" "$(fmt_dur "$CLIP_E")" "$(fmt_dur "$CLIP_DUR")"
    else
        printf 'Trecho: de %s até o final' "$(fmt_dur "$CLIP_S")"
    fi
}

# ask_clip DURAÇÃO_TOTAL (0 = desconhecida): pergunta início e fim. Preenche CLIP_*. rc 1 = voltar.
ask_clip() {
    local total="$1" a b s e hint="" def_end=""
    if is_pos "$total"; then
        hint="
Duração total: $(fmt_dur "$total")"
        def_end="$(fmt_dur "$total")"
    fi
    while true; do
        a="$(ui_entry "Recortar: início" "Onde o trecho começa? (exemplos: 1:20, 90, 1:02:03)$hint" "0:00")" || return 1
        s="$(parse_time "${a:-0:00}")" || { ui_info "Não entendi \"$a\". Escreva minutos e segundos, como 1:20."; continue; }
        b="$(ui_entry "Recortar: fim" "Onde o trecho termina? (exemplo: 2:45)
Deixe em branco para ir até o final.$hint" "$def_end" vazio)" || return 1
        e=""
        if [ -n "${b//[[:space:]]/}" ]; then
            e="$(parse_time "$b")" || { ui_info "Não entendi \"$b\". Escreva minutos e segundos, como 2:45."; continue; }
            if ! is_pos "$e"; then ui_info "O fim precisa ser depois do início."; continue; fi
        fi
        if is_pos "$total"; then
            if ! awk -v s="$s" -v t="$total" 'BEGIN { exit !(s < t) }'; then
                ui_info "O início ($(fmt_dur "$s")) passa do final do arquivo ($(fmt_dur "$total"))."
                continue
            fi
            if [ -z "$e" ] || awk -v e="$e" -v t="$total" 'BEGIN { exit !(e > t) }'; then e="$total"; fi
        fi
        if [ -n "$e" ] && ! awk -v s="$s" -v e="$e" 'BEGIN { exit !(e - s >= 1) }'; then
            ui_info "O fim precisa ser depois do início, e o trecho precisa ter pelo menos 1 segundo."
            continue
        fi
        break
    done
    CLIP_S="$s"
    CLIP_E="${e:-0}"
    if [ -n "$e" ]; then CLIP_DUR="$(awk -v s="$s" -v e="$e" 'BEGIN { printf "%.3f", e - s }')"; else CLIP_DUR=0; fi
    # trecho que cobre o arquivo todo = sem recorte
    if is_pos "$total" && ! is_pos "$s" && awk -v e="$CLIP_E" -v t="$total" 'BEGIN { exit !(e >= t - 0.5) }'; then
        CLIP_ON=0
        return 0
    fi
    CLIP_ON=1
    CLIP_TAG="$(tag_time "$s")-$([ -n "$e" ] && tag_time "$e" || echo fim)"
    return 0
}

# choose_clip TEXTO DURAÇÃO: "inteiro ou só um trecho?". CLIP_ON=0|1. rc 1 = voltar.
choose_clip() {
    local text="$1" total="$2" c d="sem recorte"
    CLIP_ON=0
    is_pos "$total" && d="duração $(fmt_dur "$total")"
    while true; do
        c="$(printf '%s\n' "inteiro|Inteiro|$d" \
            'trecho|Só um trecho|você escolhe o início e o fim (exemplo: de 1:20 até 2:45)' |
            ui_choose "Zapt" "$text" inteiro "O que usar" "Detalhes")" || return 1
        [ "$c" = inteiro ] && return 0
        ask_clip "$total" && return 0
    done
}

# junta o recorte aos argumentos do yt-dlp (usa o ffmpeg para cortar; as pontas são recodificadas)
apply_clip_args() {
    [ "$CLIP_ON" = 1 ] || return 0
    local i end=inf
    is_pos "$CLIP_E" && end="$(num_g "$CLIP_E")"
    YARGS+=(--download-sections "*$(num_g "$CLIP_S")-$end" --force-keyframes-at-cuts)
    for ((i = 0; i < ${#YARGS[@]}; i++)); do
        if [ "${YARGS[$i]}" = "-o" ]; then
            YARGS[$((i + 1))]="${YARGS[$((i + 1))]%".%(ext)s"} (trecho $CLIP_TAG).%(ext)s"
            break
        fi
    done
}

# opções de recorte para o ffmpeg (antes do -i)
clip_in_args() {
    CLIP_IN=()
    [ "$CLIP_ON" = 1 ] || return 0
    CLIP_IN=(-ss "$(num_g "$CLIP_S")")
    is_pos "$CLIP_E" && CLIP_IN+=(-to "$(num_g "$CLIP_E")")
    return 0
}

# ---------------------------------------------------------------------------
# Download: escolha de formato e qualidade, com o tamanho estimado antes de confirmar
# ---------------------------------------------------------------------------
I_TYPE=""; I_TITLE=""; I_DUR=0
BA_ID=""; BA_EXT=""; BA_ABR=""; BA_CODEC=""; BA_BYTES=""
VROWS=()
SEL_LABEL=""; SEL_BYTES=""; YARGS=(); YFALLBACK=""   # YFALLBACK: outro seletor (-f) para tentar se o 1º falhar
DEST=""; DL_URL=""; SAVED=""; LAST_FILE=""

fetch_info_job() {
    "$YTDLP" "${FFARGS[@]}" --no-playlist --no-warnings -J "$1" >"$WORKD/info.json"
}

load_baudio() {
    IFS='|' read -r BA_ID BA_EXT BA_ABR BA_CODEC BA_BYTES \
        <<<"$(jq -r -f "$APP_SHARE/baudio.jq" "$WORKD/info.json" 2>/dev/null)"
    [ "${BA_ABR:-0}" = 0 ] && BA_ABR=""
    return 0
}

parse_info() {
    local f="$WORKD/info.json"
    { [ -s "$f" ] && jq -e . "$f" >/dev/null 2>&1; } || return 1
    I_TYPE="$(jq -r '._type // "video"' "$f")"
    I_TITLE="$(jq -r '.title // "sem título"' "$f")"
    I_DUR="$(jq -r '(.duration // 0) | tostring' "$f")"
    load_baudio
    return 0
}

info_text() {
    local t="$I_TITLE
Duração: $(fmt_dur "$I_DUR")"
    if [ "${BATCH_N:-1}" -gt 1 ]; then
        t="$BATCH_N itens: os tamanhos abaixo são o TOTAL estimado (calculado pelo 1º item e pela duração dos demais).
Item de exemplo: $t"
    fi
    if [ -n "$BA_ID" ]; then t="$t · áudio original do site: $BA_EXT${BA_ABR:+ ~$BA_ABR kbps}"; fi
    if [ "$CLIP_ON" = 1 ]; then t="$t
$(clip_text) · os tamanhos abaixo já são só desse trecho"; fi
    printf '%s' "$t"
}

audio_est() { awk -v k="$1" -v d="$I_DUR" 'BEGIN { printf "%d", k * 125 * d * 1.01 }'; }   # bytes a k kbps
lossless_est() { awk -v f="$1" -v d="$I_DUR" 'BEGIN { printf "%d", d * 176400 * f }'; }  # 44,1 kHz, 16 bits, estéreo

audio_format_rows() {
    if [ -n "$BA_ID" ]; then
        printf 'orig|Original|sem reconverter (%s%s) · %s\n' "$BA_EXT" "${BA_ABR:+, ~$BA_ABR kbps}" "$(fmt_size "$BA_BYTES")"
    fi
    printf 'mp3|MP3|toca em qualquer aparelho · %s\n' "$(size_range "$(audio_est 96)" "$(audio_est 320)")"
    printf 'm4a|M4A (AAC)|ótimo em celulares e Apple · %s\n' "$(size_range "$(audio_est 96)" "$(audio_est 256)")"
    printf 'opus|OPUS|melhor qualidade por tamanho · %s\n' "$(size_range "$(audio_est 64)" "$(audio_est 160)")"
    printf 'flac|FLAC|sem perdas, arquivo grande · %s\n' "$(fmt_size "$(lossless_est 0.6)")"
    printf 'wav|WAV|sem compressão, arquivo enorme · %s\n' "$(fmt_size "$(lossless_est 1)")"
}

audio_quality_rows() {   # $1 = mp3|m4a|opus
    local list k
    case "$1" in
        mp3) list="320:máxima 256:muito_boa 192:recomendada 128:compacta 96:mínima" ;;
        m4a) list="256:máxima 192:recomendada 128:compacta 96:mínima" ;;
        *) list="160:máxima 128:recomendada 96:compacta 64:mínima" ;;
    esac
    for k in $list; do
        printf '%s|%s kbps — %s|%s\n' "${k%%:*}" "${k%%:*}" "$(tr _ ' ' <<<"${k#*:}")" "$(fmt_size "$(audio_est "${k%%:*}")")"
    done
}

pick_audio() {
    local af aq def fdef qdef
    YFALLBACK=""
    PICK_AFMT=""; PICK_AQ=""
    fdef="$(pref_default audio_fmt)"
    qdef="$(pref_default audio_q)"
    while true; do
        af="$(audio_format_rows | ui_choose "Música — formato" "$(info_text)" "${fdef:-mp3}" "Formato" "Detalhes e tamanho estimado")" || return 1
        case "$af" in
            orig | flac | wav) aq=""; break ;;
        esac
        case "$af" in opus) def=128 ;; *) def=192 ;; esac
        [ -n "$qdef" ] && def="$qdef"
        aq="$(audio_quality_rows "$af" | ui_choose "Música — qualidade ($af)" "$(info_text)" "$def" "Qualidade" "Tamanho estimado")" && break
    done
    PICK_AFMT="$af"; PICK_AQ="$aq"
    case "$af" in
        orig)
            YARGS=(-f "${BA_ID}/ba/b" -x --audio-format best)
            YFALLBACK="ba/b"
            SEL_LABEL="Original ($BA_EXT${BA_ABR:+, ~$BA_ABR kbps}), sem reconverter"
            SEL_BYTES="$BA_BYTES" ;;
        flac)
            YARGS=(-f "ba/b" -x --audio-format flac --embed-thumbnail --convert-thumbnails jpg)
            SEL_LABEL="FLAC (sem perdas)"
            SEL_BYTES="$(lossless_est 0.6)" ;;
        wav)
            YARGS=(-f "ba/b" -x --audio-format wav)
            SEL_LABEL="WAV (sem compressão)"
            SEL_BYTES="$(lossless_est 1)" ;;
        *)
            YARGS=(-f "ba/b" -x --audio-format "$af" --audio-quality "${aq}K" --embed-thumbnail --convert-thumbnails jpg)
            SEL_LABEL="${af^^} · ${aq} kbps"
            SEL_BYTES="$(audio_est "$aq")" ;;
    esac
    meta_args
    YARGS+=(--embed-metadata "${META_ARGS[@]}" --no-playlist -o "$(name_tpl).%(ext)s" --trim-filenames 180 -P "$DEST")
    return 0
}

load_vrows() { mapfile -t VROWS < <(jq -r --arg cont "$1" -f "$APP_SHARE/rows.jq" "$WORKD/info.json" 2>/dev/null); }

video_container_rows() {
    local c mn mx top desc
    for c in mp4 mkv webm; do
        load_vrows "$c"
        [ "${#VROWS[@]}" -gt 0 ] || continue
        IFS='|' read -r mn mx <<<"$(printf '%s\n' "${VROWS[@]}" | minmax)"
        top="${VROWS[0]%%|*}"
        case "$c" in
            mp4) desc="funciona em tudo (celular, TV, WhatsApp)" ;;
            mkv) desc="qualidade máxima, qualquer codec" ;;
            *) desc="formato aberto (VP9), bom para computador" ;;
        esac
        printf '%s|%s|%s · até %sp · %s\n' "$c" "${c^^}" "$desc" "$top" "$(size_range "$mn" "$mx")"
    done
}

pick_video() {
    local c row i def pick n h lab bytes vv va sel asel cdef hmax
    YFALLBACK=""
    PICK_VCONT=""; PICK_VH=""
    cdef="$(pref_default video_cont)"
    hmax="$(pref_default video_h)"
    case "$hmax" in '' | *[!0-9]*) hmax=1080 ;; esac
    local -a out=()
    n="$(video_container_rows | wc -l)"
    if [ "$n" -eq 0 ]; then
        # site sem detalhes de qualidade: baixa o melhor disponível
        SEL_LABEL="melhor qualidade disponível (MP4)"
        SEL_BYTES=""
        YARGS=(-f "bv*+ba/b" --merge-output-format mp4 --embed-metadata --no-playlist \
            -o "$(name_tpl).%(ext)s" --trim-filenames 180 -P "$DEST")
        return 0
    fi
    while true; do
        c="$(video_container_rows | ui_choose "Vídeo — formato" "$(info_text)" "$cdef" "Formato" "Detalhes e tamanho estimado")" || return 1
        load_vrows "$c"
        out=()
        def=""
        i=0
        for row in "${VROWS[@]}"; do
            i=$((i + 1))
            IFS='|' read -r h lab bytes _ <<<"$row"
            if [ -z "$def" ] && [ "${h:-0}" -le "$hmax" ]; then def="$i"; fi
            out+=("$i|$lab|$(fmt_size "$bytes")")
        done
        [ -n "$def" ] || def=1
        pick="$(printf '%s\n' "${out[@]}" | ui_choose "Vídeo — qualidade (${c^^})" "$(info_text)" "$def" "Qualidade" "Tamanho estimado")" && break
    done
    IFS='|' read -r h lab SEL_BYTES vv va <<<"${VROWS[$((pick - 1))]}"
    PICK_VCONT="$c"; PICK_VH="$h"
    sel="$vv${va:+"+$va"}"
    SEL_LABEL="${c^^} · $lab"
    YARGS=(-f "$sel/bv*[height<=$h]+ba/b[height<=$h]" --merge-output-format "$c" --remux-video "$c" \
        --embed-metadata --no-playlist -o "$(name_tpl).%(ext)s" --trim-filenames 180 -P "$DEST")
    # Plano B se der erro (ex.: 403 numa faixa de áudio): mantém o MESMO vídeo e deixa o yt-dlp
    # escolher o áudio sozinho (ele prefere a faixa original); sem áudio separado, tudo automático.
    case "$c" in mp4) asel="ba[ext=m4a]/ba" ;; webm) asel="ba[ext=webm]/ba" ;; *) asel="ba" ;; esac
    if [ -n "$va" ]; then
        YFALLBACK="$vv+$asel/bv*[height<=$h]+ba/b[height<=$h]"
    else
        YFALLBACK="bv*[height<=$h]+ba/b[height<=$h]"
    fi
    if [ "${BATCH_N:-1}" -gt 1 ]; then
        YFALLBACK=""
        # vários itens: os códigos de formato do 1º vídeo não valem para os outros,
        # então pede a mesma altura (e o mesmo tipo de codec) em cada um
        case "$c" in
            mp4) YARGS[1]="bv*[height<=$h][vcodec^=avc]+ba[ext=m4a]/bv*[height<=$h][ext=mp4]+ba/bv*[height<=$h]+ba/b[height<=$h]" ;;
            webm) YARGS[1]="bv*[height<=$h][ext=webm]+ba[ext=webm]/bv*[height<=$h]+ba/b[height<=$h]" ;;
            *) YARGS[1]="bv*[height<=$h]+ba/b[height<=$h]" ;;
        esac
    fi
    return 0
}

# ---------------------------------------------------------------------------
# Legendas (só em vídeo, sem recorte): baixar e embutir ou salvar em .srt
# ---------------------------------------------------------------------------
PICK_SUBS=""; PICK_SMODE=""

subs_avail() {   # $1 = prefixo do idioma (pt, en) -> m (do autor) | a (automática) | n (não achei)
    [ "${BATCH_N:-1}" -eq 1 ] && [ -s "$WORKD/info.json" ] || { printf '?'; return 0; }
    jq -r --arg p "$1" '
        (((.subtitles // {}) | keys) | map(select(startswith($p))) | length) as $m
        | (((.automatic_captions // {}) | keys) | map(select(startswith($p))) | length) as $a
        | if $m > 0 then "m" elif $a > 0 then "a" else "n" end' "$WORKD/info.json" 2>/dev/null || printf '?'
}
subs_note() {   # prefixo -> texto curto
    case "$(subs_avail "$1")" in
        m) printf 'legenda feita pelo autor' ;;
        a) printf 'só automática: será ignorada (evita bloqueio 429)' ;;
        n) printf 'não encontrei neste vídeo' ;;
        *) printf 'só se for feita pelo autor' ;;
    esac
}

subs_prefixes() {   # pt | en | pten | other:es,fr -> um prefixo por linha
    case "$1" in
        pt) echo pt ;;
        en) echo en ;;
        pten) printf 'pt\nen\n' ;;
        other:*) printf '%s' "${1#other:}" | tr ',' '\n' | tr 'A-Z' 'a-z' | grep -v '^$' ;;
    esac
}

SUBS_NOTE=""
pick_subs() {   # depois de pick_video: acrescenta as opções de legenda em YARGS. rc 1 = voltar
    local c d m mdef ex expr cont p keep="" nauto=0 nnone=0
    PICK_SUBS=""; PICK_SMODE=""; SUBS_NOTE=""
    [ "$CLIP_ON" = 1 ] && return 0           # com recorte as legendas não acompanham o trecho
    [ -n "$PICK_VCONT" ] || return 0         # sem detalhes de qualidade, não mexe
    d="$(pref_default subs)"; mdef="$(pref_default subs_mode)"
    case "$d" in other:*) ex="${d#other:}"; d=other ;; esac
    c="$(printf '%s\n' \
        "none|Sem legendas|só o vídeo" \
        "pt|Português|$(subs_note pt)" \
        "en|Inglês|$(subs_note en)" \
        "pten|Português e inglês|só as feitas pelo autor" \
        "other|Outro idioma…|você digita o código (es, fr, ja…)" |
        ui_choose "Vídeo — legendas" "$(info_text)

Só baixo legendas feitas pelo autor do vídeo. As automáticas (geradas ou traduzidas pelo YouTube) são ignoradas, porque o YouTube costuma bloquear esses pedidos (erro 429).

Quer legendas junto com o vídeo?" "${d:-none}" "Legendas" "Situação neste vídeo")" || return 1
    if [ "$c" = other ]; then
        ex="$(ui_entry "Legendas" "Código(s) do idioma, separados por vírgula (exemplos: es  ou  es,fr  ou  ja):" "${ex:-es}")" || return 1
        ex="$(printf '%s' "$ex" | tr -cd 'A-Za-z,-')"
        [ -n "$ex" ] || return 0
        c="other:$ex"
    fi
    PICK_SUBS="$c"
    [ "$c" = none ] && return 0
    # só entram idiomas com legenda do autor (ou, em lote, qualquer um: cada vídeo tem o seu caso)
    while IFS= read -r p; do
        case "$(subs_avail "$p")" in
            m | '?') keep="${keep:+$keep,}$p.*" ;;
            a) nauto=$((nauto + 1)) ;;
            *) nnone=$((nnone + 1)) ;;
        esac
    done < <(subs_prefixes "$c")
    if [ "$nauto" -gt 0 ]; then
        SUBS_NOTE="Legenda automática ignorada para prevenir bloqueio do YouTube (erro 429); o vídeo foi baixado com sucesso."
    elif [ -z "$keep" ] && [ "$nnone" -gt 0 ]; then
        SUBS_NOTE="Este vídeo não tem legenda do autor no idioma escolhido; o vídeo foi baixado sem legenda."
    fi
    if [ -z "$keep" ]; then
        SEL_LABEL="$SEL_LABEL · sem legendas (só havia automática)"
        [ "$nauto" -eq 0 ] && SEL_LABEL="$SEL_LABEL · sem legendas (não há do autor)"
        return 0
    fi
    m="$(printf '%s\n' \
        "embed|Embutida no vídeo|aparece no player; dá para ligar e desligar" \
        "file|Arquivo .srt separado|fica ao lado do vídeo, com o mesmo nome" |
        ui_choose "Vídeo — legendas" "Como guardar as legendas?" "${mdef:-embed}" "Modo" "Resultado")" || return 1
    PICK_SMODE="$m"
    expr="$keep"
    YARGS+=(--write-subs --sleep-subtitles 2 --sub-langs "$expr")
    cont="${PICK_VCONT:-mp4}"
    if [ "$m" = embed ]; then
        YARGS+=(--embed-subs)
        [ "$cont" = webm ] && YARGS+=(--sub-format "vtt/best") || YARGS+=(--convert-subs srt)
        SEL_LABEL="$SEL_LABEL · legendas do autor (embutidas)"
    else
        YARGS+=(--convert-subs srt)
        SEL_LABEL="$SEL_LABEL · legendas do autor (arquivo .srt)"
    fi
    [ "$nauto" -gt 0 ] && SEL_LABEL="$SEL_LABEL; automática ignorada"
    return 0
}

# Cópia de YARGS sem as opções de legenda -> NOSUBS (para tentar de novo só com o vídeo)
yargs_has_subs() { local a; for a in "${YARGS[@]}"; do [ "$a" = --write-subs ] && return 0; done; return 1; }
strip_subs() {
    local i=0 a
    NOSUBS=()
    while [ "$i" -lt "${#YARGS[@]}" ]; do
        a="${YARGS[$i]}"
        case "$a" in
            --write-subs | --write-auto-subs | --embed-subs) ;;
            --sub-langs | --convert-subs | --sub-format | --sleep-subtitles) i=$((i + 1)) ;;
            *) NOSUBS+=("$a") ;;
        esac
        i=$((i + 1))
    done
}

# ydl_try URL [argumentos extras]: baixa com YARGS; se falhar e houver plano B (YFALLBACK),
# tenta mais uma vez com ele (o que já foi baixado é reaproveitado pelo yt-dlp).
# Roda o yt-dlp guardando só o stderr (para saber o motivo da falha) sem atrapalhar a barra de progresso
yt_run() {
    local rc
    "$YTDLP" "${FFARGS[@]}" "$@" </dev/null 2> >(tee "$WORKD/lasterr" >&2)
    rc=$?
    sleep 0.3   # dá tempo do tee terminar de gravar
    return $rc
}

# Erro que costuma passar sozinho (limite de pedidos, queda de rede, 5xx)? Erros definitivos não entram.
transient_err() {
    [ -s "$WORKD/lasterr" ] || return 1
    if grep -aqiE 'sign in to confirm|private video|video unavailable|not available in your country|members-only|age-restricted|has been removed|copyright|requested format is not available' "$WORKD/lasterr"; then
        return 1
    fi
    grep -aqiE 'HTTP Error (403|429|5[0-9][0-9])|too many requests|timed out|connection reset|connection aborted|temporary failure|unable to connect|incompleteread|EOF occurred|remote end closed|name resolution' "$WORKD/lasterr"
}

# A última falha do yt-dlp foi ao baixar as LEGENDAS (ex.: erro 429 do YouTube)? O plano B de formato não adianta nesse caso.
subs_err() {
    [ -s "$WORKD/lasterr" ] || return 1
    grep -aqiE 'unable to download (video )?subtitles|subtitles?.*(429|too many requests)' "$WORKD/lasterr"
}

# Uma rodada: formato escolhido -> plano B de formato -> só o vídeo, sem legendas.
# Se a falha foi nas legendas, vai direto para "só o vídeo, sem legendas" (sem gastar o plano B de formato).
ydl_once() {
    local url="$1" nl=() rc fb=() skip_fb=0
    shift
    [ "$UI" = gui ] && nl=(--newline)
    yt_run "${nl[@]}" "${YARGS[@]}" "$@" --print-to-file "after_move:filepath" "$SAVED" "$url"
    rc=$?
    if [ "$rc" -ne 0 ] && yargs_has_subs && subs_err; then skip_fb=1; fi
    if [ "$rc" -ne 0 ] && [ -n "$YFALLBACK" ] && [ "$skip_fb" = 0 ]; then
        printf '\nA primeira tentativa falhou; tentando de outro jeito...\n'
        [ "${RUN_KIND:-}" = dl ] && printf '%s' "Tentando de outro jeito…" >"$WORKD/runtext"
        fb=("${YARGS[@]}")
        fb[1]="$YFALLBACK"
        yt_run "${nl[@]}" "${fb[@]}" "$@" --print-to-file "after_move:filepath" "$SAVED" "$url"
        rc=$?
    fi
    if [ "$rc" -ne 0 ] && yargs_has_subs; then
        printf '\nNão consegui as legendas (o YouTube pode ter limitado os pedidos). Baixando só o vídeo...\n'
        [ "${RUN_KIND:-}" = dl ] && printf '%s' "Baixando só o vídeo…" >"$WORKD/runtext"
        strip_subs
        yt_run "${nl[@]}" "${NOSUBS[@]}" "$@" --print-to-file "after_move:filepath" "$SAVED" "$url"
        rc=$?
        [ "$rc" -eq 0 ] && printf '%s\n' "$url" >>"$WORKD/subslost"
    fi
    return $rc
}

# Baixa com até 3 rodadas: se o erro for passageiro (403, 429, rede), espera e tenta de novo sozinho.
yargs_short_name() {   # troca o modelo -o por um nome curto e seguro (título cortado + id do vídeo)
    local i
    for ((i = 0; i < ${#YARGS[@]}; i++)); do
        if [ "${YARGS[$i]}" = "-o" ]; then
            case "${YARGS[$((i + 1))]}" in
                *"(trecho"*) YARGS[$((i + 1))]="%(title).60B [%(id)s] (trecho ${YARGS[$((i + 1))]##*(trecho }" ;;
                *) YARGS[$((i + 1))]='%(title).60B [%(id)s].%(ext)s' ;;
            esac
            break
        fi
    done
}

ydl_try() {
    local n=1 max=3 rc pause prev short=0
    local -a yargs_orig=("${YARGS[@]}")
    local -a pauses
    read -r -a pauses <<<"${ZAPT_RETRY_PAUSE:-5 15}"
    : >"$WORKD/lasterr"
    while true; do
        ydl_once "$@"
        rc=$?
        if [ "$rc" -eq 0 ]; then YARGS=("${yargs_orig[@]}"); return 0; fi
        if grep -aqi 'file name too long' "$WORKD/lasterr" 2>/dev/null && [ "$short" = 0 ]; then
            short=1
            printf '\nO nome do arquivo ficou comprido demais; usando um nome mais curto...\n'
            yargs_short_name
            continue
        fi
        if [ "$n" -ge "$max" ] || ! transient_err; then YARGS=("${yargs_orig[@]}"); return "$rc"; fi
        pause="${pauses[$((n - 1))]:-15}"
        n=$((n + 1))
        printf '\nErro passageiro do site. Tentando de novo em %ss (tentativa %s de %s)...\n' "$pause" "$n" "$max"
        prev="$(cat "$WORKD/runtext" 2>/dev/null)"
        case "${RUN_KIND:-}" in dl | dlq) printf '%s' "Erro passageiro; nova tentativa em ${pause}s ($n de $max)…" >"$WORKD/runtext" ;; esac
        sleep "$pause"
        [ -n "$prev" ] && printf '%s' "$prev" >"$WORKD/runtext"
    done
}

download_job() { ydl_try "$DL_URL"; }

# ---------------------------------------------------------------------------
# Vários links, playlists e fila de downloads
# ---------------------------------------------------------------------------
ITEM_URL=(); ITEM_TITLE=(); ITEM_DUR=(); ITEM_GROUP=(); ITEM_SRC=()
QSEL=(); BATCH_N=1; NLINKS=0

# Lê cada link (sem baixar nada) e guarda o JSON em $WORKD/x<N>.json
expand_job() {
    local u i=0 msg
    : >"$WORKD/xfail.txt"
    while IFS= read -r u; do
        i=$((i + 1))
        msg="Lendo o link $i de $NLINKS…"
        [ "$NLINKS" -eq 1 ] && msg="Buscando informações do link…"
        printf '%s' "$msg" >"$WORKD/runtext"
        if ! "$YTDLP" "${FFARGS[@]}" --flat-playlist --no-playlist --no-warnings -J "$u" \
            >"$WORKD/x$i.json" </dev/null 2> >(tee -a "$WORKD/xerr" >&2); then
            printf '%s\n' "$u" >>"$WORKD/xfail.txt"
            rm -f "$WORKD/x$i.json"
        fi
    done <"$WORKD/links.list"
}

# Monta a lista de itens (ITEM_*) a partir dos JSON lidos. Playlist vira vários itens.
build_items() {
    local i=0 u url title dur grp
    ITEM_URL=(); ITEM_TITLE=(); ITEM_DUR=(); ITEM_GROUP=(); ITEM_SRC=()
    while IFS= read -r u; do
        i=$((i + 1))
        [ -s "$WORKD/x$i.json" ] || continue
        jq -e . "$WORKD/x$i.json" >/dev/null 2>&1 || continue
        while IFS=$'\t' read -r url title dur grp; do
            case "$url" in http://* | https://*) ;; *) continue ;; esac
            [ "$grp" = "-" ] && grp=""
            ITEM_URL+=("$url")
            ITEM_TITLE+=("$title")
            ITEM_DUR+=("${dur:-0}")
            ITEM_GROUP+=("$grp")
            ITEM_SRC+=("$i")
        done < <(jq -r --arg u "$u" -f "$APP_SHARE/items.jq" "$WORKD/x$i.json" 2>/dev/null)
    done <"$WORKD/links.list"
}

# Deixa escolher quais itens baixar (todos vêm marcados). Preenche QSEL com os índices.
select_items() {
    local i n="${#ITEM_URL[@]}" rows="" dur lab g sel
    for ((i = 0; i < n; i++)); do
        dur="—"
        is_pos "${ITEM_DUR[$i]}" && dur="$(fmt_dur "${ITEM_DUR[$i]}")"
        lab="${ITEM_TITLE[$i]//|//}"
        g="${ITEM_GROUP[$i]}"
        rows+="$i|$lab|$dur${g:+ · $g}"$'\n'
    done
    while true; do
        sel="$(printf '%s' "$rows" | ui_checklist "Zapt" \
            "Encontrei $n itens. Todos já vêm marcados; desmarque os que você não quer baixar." \
            "Título" "Duração")" || return 1
        mapfile -t QSEL <<<"$sel"
        [ -n "${QSEL[0]:-}" ] && return 0
        ui_info "Marque pelo menos um item."
    done
}

fail_read() {
    ui_fail "Zapt: não consegui ler o link" "Não consegui ler este link. Confira o endereço.
Se for do YouTube e o erro for 403 ou de acesso, use Mais opções > Atualizar para a versão nightly."
}

# Baixa os itens de QSEL, um de cada vez, com as opções já escolhidas em YARGS
# ---- fila pendente: guarda o que falta baixar para retomar depois ----
QUEUE_FILE="$DATA_DIR/fila-pendente.sh"
QMODE=""; RESUMED=0
Q_MODE=""; Q_DEST=""; Q_LABEL=""; Q_YARGS=(); Q_URL=(); Q_TITLE=(); Q_GROUP=()

queue_save_pending_locked() {   # $1 = arquivo com os índices já baixados (um por linha); apaga se nada falta
    local i keep=() tmp
    for i in "${QSEL[@]}"; do
        grep -qx "$i" "$1" 2>/dev/null || keep+=("$i")
    done
    if [ "${#keep[@]}" -eq 0 ]; then rm -f "$QUEUE_FILE"; return 0; fi
    tmp="$(mktemp "$DATA_DIR/.fila-pendente.XXXXXX" 2>/dev/null)" || return 0
    {
        printf 'Q_MODE=%q\nQ_DEST=%q\nQ_LABEL=%q\n' "$QMODE" "$DEST" "$SEL_LABEL"
        printf 'Q_YARGS=('; printf '%q ' "${YARGS[@]}"; printf ')\n'
        printf 'Q_URL=('; for i in "${keep[@]}"; do printf '%q ' "${ITEM_URL[$i]}"; done; printf ')\n'
        printf 'Q_TITLE=('; for i in "${keep[@]}"; do printf '%q ' "${ITEM_TITLE[$i]}"; done; printf ')\n'
        printf 'Q_GROUP=('; for i in "${keep[@]}"; do printf '%q ' "${ITEM_GROUP[$i]}"; done; printf ')\n'
    } >"$tmp" 2>/dev/null
    mv -f "$tmp" "$QUEUE_FILE" 2>/dev/null || rm -f "$tmp"
    return 0
}
queue_save_pending() {
    mkdir -p "$DATA_DIR" 2>/dev/null || return 0
    with_state_lock queue_save_pending_locked "$@"
    return 0
}

queue_job() {
    local i k=0 n="${#QSEL[@]}" grp=()
    : >"$WORKD/qfail.txt"
    : >"$WORKD/qdone.txt"
    queue_save_pending "$WORKD/qdone.txt"
    for i in "${QSEL[@]}"; do
        k=$((k + 1))
        echo "$k/$n" >"$WORKD/stage"
        printf 'Baixando %s de %s: %s' "$k" "$n" "${ITEM_TITLE[$i]}" >"$WORKD/runtext"
        printf '\n[[ITEM %s/%s]] %s\n' "$k" "$n" "${ITEM_TITLE[$i]}"
        grp=()
        [ -n "${ITEM_GROUP[$i]}" ] && grp=(-P "$DEST/${ITEM_GROUP[$i]}")
        if ydl_try "${ITEM_URL[$i]}" "${grp[@]}"; then
            printf '%s\n' "$i" >>"$WORKD/qdone.txt"
            queue_save_pending "$WORKD/qdone.txt"
        else
            printf '%s\n' "${ITEM_TITLE[$i]}" >>"$WORKD/qfail.txt"
        fi
    done
    return 0
}

# Carrega a fila guardada (variáveis Q_*). rc 1 = não há fila válida.
queue_load_pending() {
    [ -s "$QUEUE_FILE" ] || return 1
    Q_MODE=""; Q_DEST=""; Q_LABEL=""; Q_YARGS=(); Q_URL=(); Q_TITLE=(); Q_GROUP=()
    # shellcheck disable=SC1090
    . "$QUEUE_FILE" 2>/dev/null || { rm -f "$QUEUE_FILE"; return 1; }
    if [ "${#Q_URL[@]}" -eq 0 ] || [ "${#Q_URL[@]}" -ne "${#Q_TITLE[@]}" ]; then rm -f "$QUEUE_FILE"; return 1; fi
    return 0
}

resume_queue() {
    local i n="${#Q_URL[@]}"
    mkwork
    ITEM_URL=("${Q_URL[@]}"); ITEM_TITLE=("${Q_TITLE[@]}"); ITEM_GROUP=("${Q_GROUP[@]}")
    ITEM_DUR=(); ITEM_SRC=(); QSEL=()
    for ((i = 0; i < n; i++)); do QSEL+=("$i"); done
    YARGS=("${Q_YARGS[@]}"); YFALLBACK=""
    DEST="$Q_DEST"; SEL_LABEL="$Q_LABEL"; SEL_BYTES=""; QMODE="$Q_MODE"
    SAVED="$WORKD/saved.txt"
    : >"$SAVED"; : >"$WORKD/subslost"
    RESUMED=1
    batch_download
    RESUMED=0
}

RESUME_ASKED=0
resume_notice() {   # ao abrir: se ficou fila pela metade, pergunta o que fazer (uma vez por sessão)
    local c n list
    [ "$RESUME_ASKED" = 0 ] || return 0
    RESUME_ASKED=1
    queue_load_pending || return 0
    n="${#Q_URL[@]}"
    list="$(printf '%s\n' "${Q_TITLE[@]:0:4}" | sed 's/^/ • /')"
    [ "$n" -gt 4 ] && list+="
  …e mais $((n - 4))."
    c="$(ui_menu "Zapt" "Ficou uma fila de downloads sem terminar ($n item(ns)): foi cancelada, teve erro ou o computador desligou.

$list" "Agora não" <<'EOF'
continuar|Continuar de onde parou
descartar|Descartar essa fila
EOF
)" || return 0
    case "$c" in
        continuar) resume_queue ;;
        descartar) rm -f "$QUEUE_FILE" ;;
    esac
}

batch_download() {   # depois do queue_job: mostra o resumo
    local rc nfail=0 nsaved=0 total=0 f n="${#QSEL[@]}" text est
    RUN_KIND=dlq ui_run "Baixando…" queue_job
    rc=$?
    [ -s "$WORKD/qfail.txt" ] && nfail="$(wc -l <"$WORKD/qfail.txt")"
    if [ -s "$SAVED" ]; then
        nsaved="$(grep -c . "$SAVED")"
        while IFS= read -r f; do
            [ -f "$f" ] && total=$((total + $(stat -c %s "$f")))
        done <"$SAVED"
    fi
    if [ "$rc" -eq 130 ]; then
        ui_info "Cancelado. Os $nsaved itens que já tinham sido baixados continuam em: $DEST

O que faltou ficou guardado: na próxima vez que abrir o Zapt, ele pergunta se você quer continuar."
        return 0
    fi
    if [ "$nfail" -eq 0 ]; then
        if [ "$n" -eq 1 ]; then text="Pronto! 1 item baixado."; else text="Pronto! $n itens baixados."; fi
    else
        text="Pronto! $((n - nfail)) de $n itens baixados."
    fi
    est="$(scale_b "${SEL_BYTES:-0}")"
    text+="
Tamanho total: $(fmt_mb "$total")"
    if [ "$RESUMED" != 1 ] && [ "$nfail" -eq 0 ] && [ "$nsaved" -eq "$n" ]; then
        text+="$(size_diff "$est" "$total")"
        record_size baixar-lote "$SEL_LABEL ($n itens)" "$est" "$total"
    fi
    text+="
Pasta: $DEST"
    if yargs_has_subs && [ ! -s "$WORKD/subslost" ]; then
        text+="

Legendas: só as feitas pelo autor são baixadas; vídeos sem elas ficam sem legenda (as automáticas são ignoradas para evitar o erro 429)."
    fi
    if [ -s "$WORKD/subslost" ]; then
        text+="

Atenção: em $(grep -c . "$WORKD/subslost") item(ns) não consegui as legendas (o YouTube limitou os pedidos, erro 429), então eles foram salvos sem legenda. Tente de novo mais tarde."
    fi
    if [ "$nfail" -gt 0 ]; then
        text+="

Não consegui baixar $nfail:
$(head -n 10 "$WORKD/qfail.txt" | sed 's/^/ • /')"
        [ "$nfail" -gt 10 ] && text+="
  …e mais $((nfail - 10))."
        text+="

Eles ficaram guardados: na próxima vez que abrir o Zapt, ele pergunta se você quer tentar de novo.
Se o erro for 403 e persistir, use Mais opções > Atualizar para a versão nightly."
    fi
    ui_info "$text"
}

download_main() {   # $1 = musica|video (vazio = pergunta)
    local mode="${1:-}" txt rc text n i first tries nfail note mult real est clip_line
    mkwork
    SIZE_MULT=1; BATCH_N=1; SUBS_NOTE=""

    txt="$(ui_links "Cole o link do vídeo ou da música. Dá para colar vários links (um por linha) e também links de playlist.")" || return 0
    printf '%s\n' "$txt" | links_from_text >"$WORKD/links.list"
    NLINKS="$(wc -l <"$WORKD/links.list")"
    [ "$NLINKS" -gt 0 ] || return 0
    if [ -z "$mode" ]; then
        mode="$(printf '%s\n' 'musica|Música|somente o áudio' 'video|Vídeo|imagem e som' |
            ui_choose "Zapt" "O que você quer baixar?" musica "Tipo" "Detalhes")" || return 0
    fi

    : >"$WORKD/xerr"; : >"$WORKD/lasterr"
    RUN_KIND=pulse ui_run "Lendo o link…" expand_job
    rc=$?
    [ "$rc" -eq 130 ] && return 0
    build_items
    if [ "${#ITEM_URL[@]}" -eq 0 ] && offer_cookies; then
        RUN_KIND=pulse ui_run "Lendo o link…" expand_job
        rc=$?
        [ "$rc" -eq 130 ] && return 0
        build_items
    fi
    nfail="$(wc -l <"$WORKD/xfail.txt")"
    if [ "${#ITEM_URL[@]}" -eq 0 ]; then
        fail_read
        return 0
    fi
    if [ "$nfail" -gt 0 ]; then
        ui_info "Não consegui ler $nfail dos links; sigo com os outros:
$(sed 's/^/ • /' "$WORKD/xfail.txt")"
    fi

    # quais itens baixar
    if [ "${#ITEM_URL[@]}" -eq 1 ]; then QSEL=(0); else select_items || return 0; fi
    n="${#QSEL[@]}"

    if [ "$n" -eq 1 ]; then
        i="${QSEL[0]}"
        if [ -z "${ITEM_GROUP[$i]}" ]; then
            cp "$WORKD/x${ITEM_SRC[$i]}.json" "$WORKD/info.json"   # link solto: o JSON já é o completo
        else
            RUN_KIND=pulse ui_run "Buscando informações do vídeo…" fetch_info_job "${ITEM_URL[$i]}"
            rc=$?
            [ "$rc" -eq 130 ] && return 0
            [ "$rc" -eq 0 ] || { fail_read; return 0; }
        fi
        parse_info || { fail_read; return 0; }
        if [ "$I_TYPE" = playlist ]; then
            ui_info "Este link leva a outra lista de vídeos. Abra a lista no navegador e cole o link de cada playlist."
            return 0
        fi
    else
        # vários itens: usa o primeiro que responder como exemplo para as opções e tamanhos
        BATCH_N="$n"
        first=-1
        tries=0
        for i in "${QSEL[@]}"; do
            tries=$((tries + 1))
            [ "$tries" -gt 3 ] && break
            RUN_KIND=pulse ui_run "Lendo as opções de qualidade…" fetch_info_job "${ITEM_URL[$i]}"
            rc=$?
            [ "$rc" -eq 130 ] && return 0
            if [ "$rc" -eq 0 ] && parse_info && [ "$I_TYPE" != playlist ]; then first="$i"; break; fi
        done
        if [ "$first" -lt 0 ]; then fail_read; return 0; fi
        # total estimado = tamanho do 1º item × (soma das durações ÷ duração do 1º)
        mult="$(for i in "${QSEL[@]}"; do echo "${ITEM_DUR[$i]}"; done |
            awk -v d="$I_DUR" '{ s += ($1 + 0 > 0 && d + 0 > 0) ? $1 / d : 1 } END { printf "%.4f", s }')"
        SIZE_MULT="$mult"
    fi

    # recorte (só quando é um item; em lote não faz sentido o mesmo trecho para todos)
    CLIP_ON=0
    if [ "$n" -eq 1 ]; then
        choose_clip "$(info_text)" "$I_DUR" || return 0
        if [ "$CLIP_ON" = 1 ] && is_pos "$I_DUR" && is_pos "$CLIP_DUR"; then
            SIZE_MULT="$(awk -v c="$CLIP_DUR" -v d="$I_DUR" 'BEGIN { printf "%.4f", c / d }')"
        fi
    fi

    DEST="$(dest_for "$mode")"
    if [ "$(pref_get dest_ask off)" = on ]; then
        DEST="$(ui_pick_dir "Onde salvar?" "$DEST")" || return 0
        [ -n "$DEST" ] || return 0
    fi
    note=""
    for i in "${QSEL[@]}"; do
        [ -n "${ITEM_GROUP[$i]}" ] && { note=" (playlists em subpastas com o nome da lista)"; break; }
    done
    while true; do
        if [ "$mode" = musica ]; then
            pick_audio || return 0
        else
            pick_video || return 0
            pick_subs || continue
        fi
        apply_clip_args
        if [ "$n" -gt 1 ]; then
            text="Baixar $n itens com estas opções?

Formato: $SEL_LABEL
Tamanho total estimado: $(fmt_size "$SEL_BYTES")
Salvar em: $DEST$note"
        else
            clip_line=""
            [ "$CLIP_ON" = 1 ] && clip_line="$(clip_text)
"
            text="Baixar com estas opções?

Título: $I_TITLE
${clip_line}Formato: $SEL_LABEL
Tamanho estimado: $(fmt_size "$SEL_BYTES")
Salvar em: $DEST"
            [ "$CLIP_ON" = 1 ] && text="$text

O recorte baixa só esse pedaço, mas pode levar um pouco mais de tempo."
        fi
        ui_confirm "$text" "Baixar" "Voltar" && break
    done
    remember_picks "$mode"

    SAVED="$WORKD/saved.txt"
    : >"$SAVED"; : >"$WORKD/subslost"
    if [ "$n" -gt 1 ]; then
        QMODE="$mode"
        batch_download
        return 0
    fi

    DL_URL="${ITEM_URL[${QSEL[0]}]}"
    RUN_KIND=dl ui_run "Baixando…" download_job
    rc=$?
    [ "$rc" -eq 130 ] && return 0
    if [ "$rc" -ne 0 ] && offer_cookies; then
        RUN_KIND=dl ui_run "Baixando…" download_job
        rc=$?
        [ "$rc" -eq 130 ] && return 0
    fi
    if [ "$rc" -ne 0 ]; then
        ui_fail "Zapt: erro ao baixar" "DICA: erros 403 do YouTube costumam ser passageiros. Tente de novo.
Se persistir, volte ao menu e use: Mais opções > Atualizar para a versão nightly."
        return 0
    fi
    LAST_FILE="$(tail -n1 "$SAVED")"
    if [ -f "$LAST_FILE" ]; then
        real="$(stat -c %s "$LAST_FILE")"
        est="$(scale_b "${SEL_BYTES:-0}")"
        record_size baixar "$SEL_LABEL" "$est" "$real"
        if ui_confirm "Pronto!

$(basename "$LAST_FILE")
Tamanho final: $(fmt_mb "$real")$(size_diff "$est" "$real")
Pasta: $(dirname "$LAST_FILE")$([ -n "$SUBS_NOTE" ] && printf '\n\n%s' "$SUBS_NOTE")$([ -s "$WORKD/subslost" ] && printf '\n\nAtenção: não consegui as legendas (o YouTube limitou os pedidos, erro 429).\nO vídeo foi salvo sem elas; tente de novo mais tarde.')

Quer converter para compartilhar (Discord, WhatsApp...)?" "Converter…" "Fechar" n; then
            flow_convert "$LAST_FILE"
        fi
    else
        ui_info "Pronto! Salvo em: $DEST"
    fi
}

flow_download() {   # $1 = musica|video (vazio = pergunta)
    local rc
    download_main "$@"
    rc=$?
    SIZE_MULT=1; BATCH_N=1; CLIP_ON=0
    return $rc
}

# ---------------------------------------------------------------------------
# Conversão para compartilhar (Discord, WhatsApp, redes sociais...)
# ---------------------------------------------------------------------------
P_DUR=0; P_SIZE=0; P_KIND=""; P_W=0; P_H=0; P_SHORT=0; P_VCODEC=""; P_ACODEC=""
P_VBR=0; P_FPS=0; P_VIDX=""; P_PICIDX=""; P_EXT=""
PL_SHORT=0; PL_VK=0; PL_AK=0; PL_EST=0; PL_MODE=""; PL_FPS30=0; PL_LOW=0
PA_K=0; PA_EST=0; PA_LOW=0
PR_NAME=""; PR_SFX=""; PR_LIM=0; PR_K=0; CUSTOM_LIM=""
CONV_IN=""; CV_KIND=""; CV_OUT=""; CV_DESC=""; CV_EST=0; CV_LOW=0; CV_ACTUAL=""

probe_file() {   # $1 = arquivo -> P_*
    local f="$1" j
    mkwork
    j="$WORKD/probe.json"
    ffprobe -v error -print_format json -show_format -show_streams "$f" >"$j" 2>/dev/null || return 1
    P_SIZE="$(stat -c %s "$f")"
    local P_VBR_RAW P_ABR P_FMTBR
    eval "$(jq -r '
        def num: if . == null then 0 else (tonumber? // 0) end;
        ([.streams[] | select(.codec_type == "video" and ((.disposition.attached_pic // 0) == 0))][0]) as $v
        | ([.streams[] | select(.codec_type == "video" and ((.disposition.attached_pic // 0) == 1))][0]) as $p
        | ([.streams[] | select(.codec_type == "audio")][0]) as $a
        | [ "P_DUR=\((.format.duration | num) | @sh)",
            "P_KIND=\((if $v then "video" else "audio" end) | @sh)",
            "P_VIDX=\(($v.index // "") | @sh)",
            "P_PICIDX=\(($p.index // "") | @sh)",
            "P_W=\(($v.width // 0) | @sh)",
            "P_H=\(($v.height // 0) | @sh)",
            "P_VCODEC=\(($v.codec_name // "") | @sh)",
            "P_ACODEC=\(($a.codec_name // "") | @sh)",
            "P_VBR_RAW=\((($v.bit_rate | num) / 1000) | @sh)",
            "P_ABR=\((($a.bit_rate | num) / 1000) | @sh)",
            "P_FMTBR=\(((.format.bit_rate | num) / 1000) | @sh)",
            "P_FPS=\((($v.avg_frame_rate // "0/1") | split("/") | ((.[0] | num) / ((.[1] | num) | if . == 0 then 1 else . end))) | @sh)"
          ] | join("\n")' "$j")"
    P_SHORT=$((P_W < P_H ? P_W : P_H))
    P_VBR="$(awk -v r="$P_VBR_RAW" -v f="$P_FMTBR" -v a="$P_ABR" -v s="$P_SIZE" -v d="$P_DUR" 'BEGIN {
        if (r > 0) v = r; else if (f > 0) v = f - a; else if (d > 0) v = s * 8 / d / 1000 - a; else v = 0;
        if (v < 0) v = 0; printf "%d", v }')"
    return 0
}

# plan_video LIMITE_MB(0 = sem limite) [MARGEM]  ->  PL_*
plan_video() {
    local out
    out="$(awk -v D="$P_DUR" -v L="$1" -v M="${2:-0.92}" -v SS="$P_SHORT" -v SVK="$P_VBR" \
        -v HA="$([ -n "$P_ACODEC" ] && echo 1 || echo 0)" -v FPS="$P_FPS" 'BEGIN {
        n = split("1080 720 480 360 240", T, " ")
        split("2800 1300 650 350 180", TH, " ")      # kbps mínimos para cada resolução
        split("6000 3500 1600 900 500", CAP, " ")    # teto de kbps no modo "sem limite"
        low = 0
        if (L > 0) {
            total = L * 1e6 * M * 8 / D / 1000
            ak = HA ? ((total < 500) ? 64 : ((total < 1200) ? 96 : 128)) : 0
            vk = total - ak
            sel = n
            for (i = 1; i <= n; i++) if (T[i] <= SS + 1 && vk >= TH[i]) { sel = i; break }
            if (vk < TH[n]) low = 1
            mode = "twopass"
        } else {
            sel = n
            for (i = 1; i <= n; i++) if (T[i] <= SS + 1) { sel = i; break }
            ak = HA ? 128 : 0
            vk = CAP[sel]
            mode = "crf"
        }
        if (SVK > 0 && vk > SVK * 1.3) vk = SVK * 1.3     # não faz sentido passar da taxa do original
        if (vk < 50) vk = 50
        outs = T[sel]
        if (SS > 0 && SS < outs) outs = SS                  # nunca aumenta a resolução
        fps30 = (L > 0 && FPS > 30.5) ? 1 : 0
        est = (vk + ak) * 1000 / 8 * D * 1.01
        printf "%d %d %d %d %s %d %d", outs, vk, ak, est, mode, fps30, low }')"
    read -r PL_SHORT PL_VK PL_AK PL_EST PL_MODE PL_FPS30 PL_LOW <<<"$out"
}

# plan_audio KBPS_FIXO LIMITE_MB(0 = usa KBPS_FIXO) -> PA_*
plan_audio() {
    local out
    out="$(awk -v D="$P_DUR" -v K="$1" -v L="$2" 'BEGIN {
        low = 0
        if (L > 0) { k = int(L * 1e6 * 0.95 * 8 / D / 1000); if (k > 192) k = 192; if (k < 64) low = 1; if (k < 32) k = 32 }
        else k = K
        printf "%d %d %d", k, k * 125 * D * 1.01, low }')"
    read -r PA_K PA_EST PA_LOW <<<"$out"
}

fits_already() {   # vídeo: já é MP4/H.264/AAC e já cabe no limite ($1 em MB)?
    is_pos "$1" || return 1
    [ "$CLIP_ON" = 1 ] && return 1     # com recorte sempre é preciso converter
    [ "$P_KIND" = video ] && [ "$P_VCODEC" = h264 ] && { [ -z "$P_ACODEC" ] || [ "$P_ACODEC" = aac ]; } || return 1
    case "${P_EXT,,}" in mp4 | m4v) ;; *) return 1 ;; esac
    awk -v s="$P_SIZE" -v l="$1" 'BEGIN { exit !(s <= l * 1e6 * 0.98) }'
}
fits_already_audio() {
    is_pos "$1" || return 1
    [ "$CLIP_ON" = 1 ] && return 1
    [ "${AF_MODE:-none}" = none ] || return 1
    [ "$P_KIND" = audio ] && [ "$P_ACODEC" = mp3 ] || return 1
    awk -v s="$P_SIZE" -v l="$1" 'BEGIN { exit !(s <= l * 1e6 * 0.98) }'
}

preset_info() {   # id -> PR_*
    PR_K=0
    case "$1" in
        discord) PR_NAME="Discord — conta grátis"; PR_SFX="discord"; PR_LIM=$LIM_DISCORD ;;
        discord50) PR_NAME="Discord — Nitro Basic"; PR_SFX="discord"; PR_LIM=$LIM_DISCORD_BASIC ;;
        whatsapp) PR_NAME="WhatsApp"; PR_SFX="whatsapp"; PR_LIM=$LIM_WHATSAPP ;;
        social) PR_NAME="Redes sociais — alta qualidade"; PR_SFX="social"; PR_LIM=0 ;;
        mp3_192) PR_NAME="MP3 192 kbps"; PR_SFX="mp3-192"; PR_LIM=0; PR_K=192 ;;
        mp3_128) PR_NAME="MP3 128 kbps"; PR_SFX="mp3-128"; PR_LIM=0; PR_K=128 ;;
        audio) PR_NAME="Só o áudio, em MP3"; PR_SFX="audio"; PR_LIM=0; PR_K=128 ;;
        custom) PR_NAME="Limite personalizado"; PR_SFX="compacto"; PR_LIM="$CUSTOM_LIM" ;;
    esac
}

preset_label() {   # nome com o limite entre parênteses
    if is_pos "$PR_LIM" && [ "$1" != custom ]; then printf '%s (até %s MB)' "$PR_NAME" "$PR_LIM"; else printf '%s' "$PR_NAME"; fi
}

conv_video_desc() {   # $1 = limite em MB (0 = sem limite)
    local est
    if fits_already "$1"; then
        printf 'já cabe: o original tem %s, não precisa converter' "$(fmt_mb "$P_SIZE")"
        return
    fi
    plan_video "$1"
    if [ "$PL_MODE" = twopass ]; then est="≈ $(fmt_mb "$PL_EST")"; else est="até $(fmt_mb "$PL_EST")"; fi
    printf 'MP4 · %sp · %s' "$PL_SHORT" "$est"
    if [ "$PL_LOW" = 1 ]; then printf ' · vídeo longo: qualidade baixa'; fi
}

conv_audio_desc() {   # $1 = kbps fixo, $2 = limite em MB
    if fits_already_audio "$2"; then
        printf 'já cabe: o original tem %s, não precisa converter' "$(fmt_mb "$P_SIZE")"
        return
    fi
    plan_audio "$1" "$2"
    printf 'MP3 · %s kbps · ≈ %s' "$PA_K" "$(fmt_mb "$PA_EST")"
    if [ "$PA_LOW" = 1 ]; then printf ' · áudio longo: qualidade baixa'; fi
}

conv_video_rows() {
    local id
    for id in discord discord50 whatsapp social; do
        preset_info "$id"
        printf '%s|%s|%s\n' "$id" "$(preset_label "$id")" "$(conv_video_desc "$PR_LIM")"
    done
    printf 'custom|Outro limite de tamanho…|você escolhe o tamanho máximo em MB\n'
    if [ -n "$P_ACODEC" ]; then
        plan_audio 128 0
        printf 'audio|Só o áudio, em MP3|MP3 · 128 kbps · ≈ %s\n' "$(fmt_mb "$PA_EST")"
    fi
}

conv_audio_rows() {
    local id
    for id in mp3_192 mp3_128; do
        preset_info "$id"
        printf '%s|%s|%s\n' "$id" "$PR_NAME" "$(conv_audio_desc "$PR_K" 0)"
    done
    for id in discord discord50 whatsapp; do
        preset_info "$id"
        printf '%s|%s|%s\n' "$id" "$(preset_label "$id")" "$(conv_audio_desc 0 "$PR_LIM")"
    done
    printf 'custom|Outro limite de tamanho…|você escolhe o tamanho máximo em MB\n'
}

out_path() {   # arquivo sufixo extensão -> caminho livre ao lado do original
    local dir base cand n=0
    dir="$(dirname "$1")"
    base="$(basename "${1%.*}")"
    cand="$dir/$base ($2).$3"
    while [ -e "$cand" ]; do
        n=$((n + 1))
        cand="$dir/$base ($2 $n).$3"
    done
    printf '%s' "$cand"
}

ff() {   # ffmpeg com progresso: em arquivo (janelas) ou na tela (terminal)
    if [ "$UI" = gui ]; then
        : >"$WORKD/prog"
        ffmpeg -hide_banner -nostdin -loglevel error -nostats -progress "$WORKD/prog" "$@"
    else
        ffmpeg -hide_banner -nostdin -loglevel error -stats "$@"
    fi
}

encode_video_cpu() {   # entrada saída   (usa PL_*)
    local in="$1" out="$2" tmp vf="" vfa=() aa amap=()
    tmp="${out%.*}.parcial.mp4"
    if [ "$PL_SHORT" -lt "$P_SHORT" ]; then
        vf="scale='if(gt(iw,ih),-2,$PL_SHORT)':'if(gt(iw,ih),$PL_SHORT,-2)'"
    fi
    if [ "$PL_FPS30" = 1 ]; then vf="${vf:+$vf,}fps=30"; fi
    [ -n "$vf" ] && vfa=(-vf "$vf")
    if [ "$PL_AK" -gt 0 ]; then
        aa=(-c:a aac -b:a "${PL_AK}k" -ac 2)
        amap=(-map "0:a:0?")
    else
        aa=(-an)
    fi
    if [ "$PL_MODE" = twopass ]; then
        echo "1/2" >"$WORKD/stage"
        ff -y "${CLIP_IN[@]}" -i "$in" -map "0:$P_VIDX" "${vfa[@]}" -c:v libx264 -preset fast -profile:v high -pix_fmt yuv420p \
            -b:v "${PL_VK}k" -pass:v 1 -passlogfile "$WORKD/pass" -an -f null /dev/null || { rm -f "$tmp"; return 1; }
        echo "2/2" >"$WORKD/stage"
        ff -y "${CLIP_IN[@]}" -i "$in" -map "0:$P_VIDX" "${amap[@]}" "${vfa[@]}" -c:v libx264 -preset fast -profile:v high -pix_fmt yuv420p \
            -b:v "${PL_VK}k" -pass:v 2 -passlogfile "$WORKD/pass" "${aa[@]}" -movflags +faststart "$tmp" || { rm -f "$tmp"; return 1; }
    else
        echo "1/1" >"$WORKD/stage"
        ff -y "${CLIP_IN[@]}" -i "$in" -map "0:$P_VIDX" "${amap[@]}" "${vfa[@]}" -c:v libx264 -preset fast -profile:v high -pix_fmt yuv420p \
            -crf 22 -maxrate "${PL_VK}k" -bufsize "$((PL_VK * 2))k" "${aa[@]}" -movflags +faststart "$tmp" || { rm -f "$tmp"; return 1; }
    fi
    mv -f "$tmp" "$out"
}

# ---- aceleração por hardware (VAAPI, GPU Intel/AMD) ----
HW_DEV=""; HW_FELL=0
hw_device() {   # imprime o dispositivo de render, se existir
    local d
    for d in "${ZAPT_DRI:-/dev/dri}"/renderD*; do [ -e "$d" ] && { printf '%s' "$d"; return 0; }; done
    return 1
}
hw_test() {   # codifica 0,3 s de teste na GPU; 0 = funciona
    local d
    d="$(hw_device)" || return 1
    ffmpeg -hide_banner -nostdin -loglevel error -y -vaapi_device "$d" \
        -f lavfi -i testsrc=duration=0.3:size=320x240:rate=25 \
        -vf 'format=nv12,hwupload' -c:v h264_vaapi -f null - >/dev/null 2>&1
}
hw_active() { [ "$(pref_get hw off)" = on ] && [ "$HW_FELL" = 0 ] && HW_DEV="$(hw_device)"; }

encode_video_hw() {   # entrada saída   (usa PL_*; uma passada só)
    local in="$1" out="$2" tmp vf="" aa amap=()
    tmp="${out%.*}.parcial.mp4"
    if [ "$PL_SHORT" -lt "$P_SHORT" ]; then
        vf="scale='if(gt(iw,ih),-2,$PL_SHORT)':'if(gt(iw,ih),$PL_SHORT,-2)'"
    fi
    if [ "$PL_FPS30" = 1 ]; then vf="${vf:+$vf,}fps=30"; fi
    vf="${vf:+$vf,}format=nv12,hwupload"
    if [ "$PL_AK" -gt 0 ]; then
        aa=(-c:a aac -b:a "${PL_AK}k" -ac 2)
        amap=(-map "0:a:0?")
    else
        aa=(-an)
    fi
    echo "1/1" >"$WORKD/stage"
    ff -y -vaapi_device "$HW_DEV" "${CLIP_IN[@]}" -i "$in" -map "0:$P_VIDX" "${amap[@]}" -vf "$vf" \
        -c:v h264_vaapi -b:v "${PL_VK}k" -maxrate "${PL_VK}k" -bufsize "$((PL_VK * 2))k" \
        "${aa[@]}" -movflags +faststart "$tmp" || { rm -f "$tmp"; return 1; }
    mv -f "$tmp" "$out"
}

encode_video() {   # entrada saída: tenta a GPU (se ligada) e cai para a CPU se falhar
    if hw_active; then
        encode_video_hw "$1" "$2" && return 0
        HW_FELL=1
        echo "[zapt] a aceleração por hardware falhou; refazendo pela CPU" >&2
    fi
    encode_video_cpu "$1" "$2"
}

flow_hw_pref() {
    local d msg
    if ! d="$(hw_device)"; then
        ui_info "Não encontrei a placa de vídeo para aceleração (/dev/dri/renderD*).

Em Ubuntu/Zorin com vídeo Intel, instale o driver com:
  sudo apt install intel-media-va-driver-non-free vainfo
e abra o Zapt de novo. Sem isso a conversão segue normal, só mais lenta."
        return 0
    fi
    if [ "$(pref_get hw off)" = on ]; then
        pref_set hw off
        ui_info "Aceleração por hardware desligada. A conversão volta a usar só a CPU."
        return 0
    fi
    mkwork
    if RUN_KIND=pulse ui_run "Testando a placa de vídeo…" hw_test; then
        pref_set hw on
        HW_FELL=0
        msg="Pronto: a aceleração por hardware está ligada ($d).

A conversão de vídeo deve ficar bem mais rápida. O tamanho final pode variar um pouco mais do que na CPU; se passar do limite, o Zapt refaz com margem maior."
    else
        msg="O teste de codificação na placa de vídeo falhou, então deixei desligado.

Em Intel, costuma resolver: sudo apt install intel-media-va-driver-non-free vainfo
Confira com: vainfo"
    fi
    ui_info "$msg"
}

# Ajustes de áudio na conversão de música: normalizar volume e/ou cortar silêncio do começo e do fim
AF_MODE="none"; AF_ARGS=()
af_build() {
    local chain=""
    AF_ARGS=()
    case "$AF_MODE" in sil | both)
        chain="silenceremove=start_periods=1:start_duration=0.02:start_threshold=-50dB:start_silence=0.1,areverse,silenceremove=start_periods=1:start_duration=0.02:start_threshold=-50dB:start_silence=0.1,areverse" ;;
    esac
    case "$AF_MODE" in norm | both)
        chain="${chain:+$chain,}loudnorm=I=-16:TP=-1.5:LRA=11" ;;
    esac
    [ -n "$chain" ] && AF_ARGS=(-af "$chain" -ar 44100)
    return 0
}
af_desc() {
    case "$AF_MODE" in
        norm) printf ' · volume normalizado' ;;
        sil) printf ' · sem silêncio no começo e no fim' ;;
        both) printf ' · volume normalizado · sem silêncio no começo e no fim' ;;
    esac
}
ask_audio_adjust() {   # rc 1 = voltar
    local a
    a="$(printf '%s\n' \
        'none|Sem ajustes|converte como está' \
        'norm|Normalizar o volume|deixa tudo no mesmo volume (bom para músicas de fontes diferentes e podcasts)' \
        'sil|Cortar o silêncio do começo e do fim|tira os segundos mudos das pontas' \
        'both|Os dois|normaliza e corta o silêncio' |
        ui_choose "Converter para compartilhar" "Quer ajustar o áudio?" "$(pref_get last_aadj none)" "Ajuste" "O que faz")" || return 1
    AF_MODE="$a"
    pref_remember aadj "$a"
    af_build
    return 0
}

encode_audio() {   # entrada saída   (usa PA_K)
    local in="$1" out="$2" tmp extra=()
    tmp="${out%.*}.parcial.mp3"
    [ "$PA_K" -lt 80 ] && extra=(-ac 1 -ar 44100)
    echo "1/1" >"$WORKD/stage"
    if [ "$P_KIND" = audio ] && [ -n "$P_PICIDX" ]; then
        # mantém a capa do álbum; se não der, tenta de novo sem ela
        ff -y "${CLIP_IN[@]}" -i "$in" -map "0:a:0" -map "0:$P_PICIDX" -c:v copy -c:a libmp3lame -b:a "${PA_K}k" "${extra[@]}" "${AF_ARGS[@]}" \
            -map_metadata 0 -id3v2_version 3 "$tmp" 2>/dev/null ||
            ff -y "${CLIP_IN[@]}" -i "$in" -vn -map "0:a:0" -c:a libmp3lame -b:a "${PA_K}k" "${extra[@]}" "${AF_ARGS[@]}" \
                -map_metadata 0 -id3v2_version 3 "$tmp" || { rm -f "$tmp"; return 1; }
    else
        ff -y "${CLIP_IN[@]}" -i "$in" -vn -map "0:a:0" -c:a libmp3lame -b:a "${PA_K}k" "${extra[@]}" "${AF_ARGS[@]}" \
            -map_metadata 0 -id3v2_version 3 "$tmp" || { rm -f "$tmp"; return 1; }
    fi
    mv -f "$tmp" "$out"
}

conv_job() {
    [ -n "${CONV_LABEL:-}" ] && printf '%s' "$CONV_LABEL" >"$WORKD/runtext"
    if [ "$CV_KIND" = video ]; then encode_video "$CONV_IN" "$CV_OUT"; else encode_audio "$CONV_IN" "$CV_OUT"; fi
}

# Calcula o plano do preset escolhido. Retorna 1 se não há o que converter.
conv_prepare() {
    local id="$1"
    preset_info "$id"
    if [ "$id" = audio ] || [ "$P_KIND" = audio ]; then
        CV_KIND=audio
        if fits_already_audio "$PR_LIM"; then
            [ "${CONV_QUIET:-0}" = 1 ] || ui_info "Este arquivo já tem $(fmt_mb "$P_SIZE") e é MP3: já cabe no limite de $PR_LIM MB. Pode enviar como está."
            return 1
        fi
        plan_audio "$PR_K" "$PR_LIM"
        CV_OUT="$(out_path "$CONV_IN" "$PR_SFX${CLIP_TAG:+ $CLIP_TAG}" mp3)"
        CV_EST="$PA_EST"
        CV_LOW="$PA_LOW"
        CV_DESC="MP3 · ${PA_K} kbps$([ "$PA_K" -lt 80 ] && printf ' · mono')"
    else
        CV_KIND=video
        if fits_already "$PR_LIM"; then
            [ "${CONV_QUIET:-0}" = 1 ] || ui_info "Este vídeo já tem $(fmt_mb "$P_SIZE") e já está em MP4/H.264: cabe no limite de $PR_LIM MB. Pode enviar como está."
            return 1
        fi
        plan_video "$PR_LIM"
        CV_OUT="$(out_path "$CONV_IN" "$PR_SFX${CLIP_TAG:+ $CLIP_TAG}" mp4)"
        CV_EST="$PL_EST"
        CV_LOW="$PL_LOW"
        CV_DESC="MP4 (H.264) · ${PL_SHORT}p · áudio AAC ${PL_AK} kbps"
        [ "$PL_AK" -eq 0 ] && CV_DESC="MP4 (H.264) · ${PL_SHORT}p · sem áudio"
    fi
    return 0
}

# Converte; se o vídeo passar do limite, tenta uma vez de novo com mais margem.
conv_run() {
    local margin=0.92 attempt=1 rc actual
    CV_ACTUAL=""
    while true; do
        [ "$CV_KIND" = video ] && plan_video "$PR_LIM" "$margin"
        RUN_KIND=enc ui_run "Convertendo…" conv_job
        rc=$?
        if [ "$rc" -ne 0 ]; then
            rm -f "${CV_OUT%.*}".parcial.*
            return "$rc"
        fi
        actual="$(stat -c %s "$CV_OUT")"
        if [ "$CV_KIND" = video ] && is_pos "$PR_LIM" && [ "$attempt" -lt 2 ] &&
            awk -v a="$actual" -v l="$PR_LIM" 'BEGIN { exit !(a > l * 1e6) }'; then
            margin="$(awk -v m="$margin" -v a="$actual" -v l="$PR_LIM" 'BEGIN { printf "%.4f", m * (l * 1e6 / a) * 0.97 }')"
            rm -f "$CV_OUT"
            attempt=2
            continue
        fi
        CV_ACTUAL="$actual"
        return 0
    done
}

conv_summary() {
    if [ "$P_KIND" = video ]; then
        printf '%sx%s · %s · %s' "$P_W" "$P_H" "$(fmt_dur "$P_DUR")" "$(fmt_mb "$P_SIZE")"
    else
        printf 'Áudio · %s · %s' "$(fmt_dur "$P_DUR")" "$(fmt_mb "$P_SIZE")"
    fi
}

flow_convert() {   # $1 = arquivo (vazio = abre o seletor de arquivos)
    local f="${1:-}" head preset ans text est_txt lim_txt res
    mkwork
    : >"$WORKD/lasterr"
    AF_MODE="none"; af_build
    if ! command -v ffmpeg >/dev/null 2>&1 || ! command -v ffprobe >/dev/null 2>&1; then
        ui_info "Para converter é preciso o ffmpeg. Gere o AppImage sem a opção --sem-ffmpeg."
        return 0
    fi
    if [ -z "$f" ]; then
        f="$(ui_pick_file)" || return 0
        [ -n "$f" ] || return 0
    fi
    if [ ! -f "$f" ]; then
        ui_info "Arquivo não encontrado:
$f"
        return 0
    fi
    if ! probe_file "$f" || ! is_pos "$P_DUR"; then
        ui_info "Não consegui ler este arquivo como vídeo ou áudio."
        return 0
    fi
    CONV_IN="$f"
    P_EXT="${f##*.}"
    head="Arquivo: $(basename "$f")
$(conv_summary)"

    # inteiro ou só um trecho? (P_DUR passa a ser a duração do trecho: os tamanhos já saem certos)
    CLIP_ON=0; CLIP_TAG=""; CLIP_IN=()
    choose_clip "$head" "$P_DUR" || return 0
    if [ "$CLIP_ON" = 1 ]; then
        clip_in_args
        if is_pos "$CLIP_DUR"; then P_DUR="$CLIP_DUR"; fi
        head="$head
$(clip_text)"
    else
        CLIP_TAG=""
    fi

    while true; do
        if [ "$P_KIND" = video ]; then
            preset="$(conv_video_rows | ui_choose "Converter para compartilhar" "$head" "" "Para onde vai" "O que será feito e tamanho estimado")" || return 0
        else
            preset="$(conv_audio_rows | ui_choose "Converter para compartilhar" "$head" "" "Para onde vai" "O que será feito e tamanho estimado")" || return 0
        fi
        CUSTOM_LIM=""
        if [ "$preset" = custom ]; then
            ans="$(ui_entry "Tamanho máximo" "Tamanho máximo do arquivo, em MB (exemplo: 25):" "25")" || continue
            ans="${ans//,/.}"
            if ! is_pos "$ans"; then
                ui_info "Digite um número maior que zero."
                continue
            fi
            CUSTOM_LIM="$ans"
        fi
        AF_MODE="none"; af_build
        if [ "$preset" = audio ] || [ "$P_KIND" = audio ]; then
            ask_audio_adjust || continue
        fi
        conv_prepare "$preset" || continue
        [ "$CV_KIND" = audio ] && CV_DESC="$CV_DESC$(af_desc)"

        if is_pos "$PR_LIM"; then
            lim_txt=" (limite de $PR_LIM MB)"
        else
            lim_txt=""
        fi
        if [ "$CV_KIND" = video ] && [ "$PL_MODE" = crf ]; then est_txt="até ≈ $(fmt_mb "$CV_EST")"; else est_txt="≈ $(fmt_mb "$CV_EST")"; fi
        text="Converter agora?

Para: $(preset_label "$preset")
Arquivo: $(basename "$f")$([ "$CLIP_ON" = 1 ] && printf '\n%s' "$(clip_text)")
Resultado: $CV_DESC
Tamanho estimado: $est_txt$lim_txt
Será salvo como:
$(basename "$CV_OUT")"
        [ "$CV_LOW" = 1 ] && text="$text

Atenção: o arquivo é longo para esse limite, então a qualidade ficará baixa."
        ui_confirm "$text" "Converter" "Voltar" || continue
        break
    done

    conv_run
    res=$?
    if [ "$res" -eq 130 ]; then return 0; fi
    if [ "$res" -ne 0 ]; then
        ui_fail "Zapt: erro ao converter" "A conversão falhou. Confira se o arquivo não está corrompido."
        return 0
    fi
    local diff_word=estimado kind=converter
    if [ "$CV_KIND" = video ] && [ "$PL_MODE" = crf ]; then diff_word="teto estimado"; kind=converter-teto; fi
    record_size "$kind" "$CV_DESC" "$CV_EST" "$CV_ACTUAL"
    text="Pronto!

$(basename "$CV_OUT")
Tamanho final: $(fmt_mb "$CV_ACTUAL")$(size_diff "$CV_EST" "$CV_ACTUAL" "$diff_word")
Pasta: $(dirname "$CV_OUT")"
    if is_pos "$PR_LIM" && awk -v a="$CV_ACTUAL" -v l="$PR_LIM" 'BEGIN { exit !(a > l * 1e6) }'; then
        text="$text

Atenção: ficou acima do limite de $PR_LIM MB. Converta de novo com \"Outro limite\" um pouco menor."
    fi
    if [ "$PR_SFX" = whatsapp ]; then
        text="$text

Dica: no WhatsApp, enviar como Documento permite até 2 GB, sem recompressão."
    fi
    if ui_confirm "$text" "Abrir pasta" "Fechar" n; then
        xdg-open "$(dirname "$CV_OUT")" >/dev/null 2>&1 &
    fi
}

# ---------------------------------------------------------------------------
# Converter uma pasta inteira
# ---------------------------------------------------------------------------
CONV_QUIET=0; CONV_LABEL=""
MEDIA_EXT='mp4|mkv|webm|mov|avi|m4v|flv|ts|3gp|mp3|m4a|opus|ogg|flac|wav|aac|wma'

folder_scan_job() {   # lê cada arquivo e grava em $WORKD/folder.rec registros separados por NUL: indice, caminho, tipo, duração, bytes
    local i=0 f
    : >"$WORKD/folder.rec"
    for f in "${FOLDER_FILES[@]}"; do
        printf '%s' "Lendo a pasta… ($((i + 1)) de ${#FOLDER_FILES[@]})" >"$WORKD/runtext"
        if probe_file "$f" && is_pos "$P_DUR"; then
            printf '%s\0%s\0%s\0%s\0%s\0' "$i" "$f" "$P_KIND" "$P_DUR" "$P_SIZE" >>"$WORKD/folder.rec"
        fi
        i=$((i + 1))
    done
}

folder_video_rows() {
    local id
    for id in discord discord50 whatsapp social; do
        preset_info "$id"
        printf '%s|%s|%s\n' "$id" "$(preset_label "$id")" "$([ "$PR_LIM" -gt 0 ] 2>/dev/null && echo "cada vídeo é reduzido para caber em $PR_LIM MB" || echo "sem limite de tamanho, ótima qualidade")"
    done
    printf 'custom|Outro limite de tamanho…|você escolhe o tamanho máximo, em MB\n'
}
folder_audio_rows() {
    local id
    for id in mp3_192 mp3_128; do preset_info "$id"; printf '%s|%s|MP3 · %s kbps\n' "$id" "$PR_NAME" "$PR_K"; done
    for id in discord discord50 whatsapp; do
        preset_info "$id"
        printf '%s|%s|cada música é ajustada para caber em %s MB\n' "$id" "$(preset_label "$id")" "$PR_LIM"
    done
    printf 'custom|Outro limite de tamanho…|você escolhe o tamanho máximo, em MB\n'
}

flow_convert_folder() {   # $1 = pasta (vazio = abre o seletor)
    local dir="${1:-}" start rec=0 f i n nv=0 na=0 rows="" sel ans pv="" pa="" id kind dur size
    local -a ids=() chosen=() FOL_PATH=() FOL_KIND=()
    local nfiles=0 shown
    local ok=0 skipped=0 failed=0 tin=0 tout=0 k=0 text res
    mkwork
    : >"$WORKD/lasterr"
    if ! command -v ffmpeg >/dev/null 2>&1 || ! command -v ffprobe >/dev/null 2>&1; then
        ui_info "Para converter é preciso o ffmpeg. Gere o AppImage sem a opção --sem-ffmpeg."
        return 0
    fi
    if [ -z "$dir" ]; then
        start="$(xdg-user-dir VIDEOS 2>/dev/null || true)"; [ -d "$start" ] || start="$HOME"
        dir="$(ui_pick_dir "Escolha a pasta com os vídeos e músicas" "$start")" || return 0
        [ -n "$dir" ] || return 0
    fi
    if [ ! -d "$dir" ]; then ui_info "Pasta não encontrada:
$dir"; return 0; fi
    ui_confirm "Pasta: $dir

Incluir também as subpastas?" "Incluir subpastas" "Só esta pasta" n && rec=1
    FOLDER_FILES=()
    while IFS= read -r -d '' f; do
        case "$(basename "$f")" in
            *.parcial.* | *" ("discord*")."* | *" ("whatsapp*")."* | *" ("social*")."* | *" ("mp3-192*")."* | *" ("mp3-128*")."* | *" ("audio*")."* | *" ("compacto*")."*) continue ;;
        esac
        FOLDER_FILES+=("$f")
        [ "${#FOLDER_FILES[@]}" -ge 300 ] && break
    done < <(find "$dir" $([ "$rec" = 1 ] || echo -maxdepth 1) -type f -regextype posix-extended -iregex ".*\\.($MEDIA_EXT)" -print0 2>/dev/null | sort -z)
    if [ "${#FOLDER_FILES[@]}" -eq 0 ]; then
        ui_info "Não encontrei vídeos nem músicas nessa pasta (os arquivos já convertidos pelo Zapt são ignorados)."
        return 0
    fi
    RUN_KIND=pulse ui_run "Lendo a pasta…" folder_scan_job
    [ $? -eq 130 ] && return 0
    [ -s "$WORKD/folder.rec" ] || { ui_info "Não consegui ler nenhum desses arquivos como vídeo ou áudio."; return 0; }
    rows=""
    # Os nomes de arquivo ficam em arrays (nunca em linhas separadas por "|"); a seleção volta pelo índice. Na lista aparece o nome real.
    while IFS= read -r -d '' i && IFS= read -r -d '' f && IFS= read -r -d '' kind && IFS= read -r -d '' dur && IFS= read -r -d '' size; do
        FOL_PATH[i]="$f"; FOL_KIND[i]="$kind"; nfiles=$((nfiles + 1))
        shown="${f#"$dir"/}"
        shown="${shown//[$'\n\r\t']/ }"; shown="${shown//|/$'\x1f'}"   # "|" separa as colunas da linha; viaja como \x1f e o ui_checklist devolve o "|"
        case "$shown" in -*) shown="./$shown" ;; esac   # o zenity tomaria "-nome" por uma opção
        rows+="$i|$shown|$([ "$kind" = video ] && echo vídeo || echo música) · $(fmt_dur "$dur") · $(fmt_mb "$size")"$'\n'
    done <"$WORKD/folder.rec"
    sel="$(printf '%s' "$rows" | ui_checklist "Converter uma pasta" \
        "Encontrei $nfiles arquivo(s). Todos já vêm marcados; desmarque os que você não quer converter." \
        "Arquivo" "Tipo · duração · tamanho")" || return 0
    mapfile -t chosen <<<"$sel"
    [ -n "${chosen[0]:-}" ] || return 0
    for i in "${chosen[@]}"; do
        kind="${FOL_KIND[$i]:-}"
        if [ "$kind" = video ]; then nv=$((nv + 1)); else na=$((na + 1)); fi
    done
    CUSTOM_LIM=""
    if [ "$nv" -gt 0 ]; then
        pv="$(folder_video_rows | ui_choose "Converter uma pasta" "Para onde vão os $nv vídeo(s)?" "" "Para onde vai" "O que será feito")" || return 0
    fi
    if [ "$na" -gt 0 ]; then
        pa="$(folder_audio_rows | ui_choose "Converter uma pasta" "Para onde vão as $na música(s)?" "" "Para onde vai" "O que será feito")" || return 0
    fi
    if [ "$pv" = custom ] || [ "$pa" = custom ]; then
        ans="$(ui_entry "Tamanho máximo" "Tamanho máximo de cada arquivo, em MB (exemplo: 25):" "25")" || return 0
        ans="${ans//,/.}"
        is_pos "$ans" || { ui_info "Digite um número maior que zero."; return 0; }
        CUSTOM_LIM="$ans"
    fi
    AF_MODE="none"; af_build
    if [ "$na" -gt 0 ]; then ask_audio_adjust || return 0; fi
    text="Converter $((nv + na)) arquivo(s)?"
    [ "$nv" -gt 0 ] && { preset_info "$pv"; text+="
 • $nv vídeo(s) → $(preset_label "$pv")"; }
    [ "$na" -gt 0 ] && { preset_info "$pa"; text+="
 • $na música(s) → $(preset_label "$pa")$(af_desc)"; }
    text+="

Os arquivos novos ficam ao lado dos originais, com o destino no nome (por exemplo, \"video (discord).mp4\"). Os originais não são mexidos."
    ui_confirm "$text" "Converter tudo" "Voltar" || return 0

    CLIP_ON=0; CLIP_TAG=""; CLIP_IN=(); CONV_QUIET=1
    n="${#chosen[@]}"; k=0
    : >"$WORKD/folder_fail.txt"; : >"$WORKD/folder_skip.txt"
    for i in "${chosen[@]}"; do
        k=$((k + 1))
        f="${FOL_PATH[$i]:-}"
        [ -n "$f" ] || continue
        probe_file "$f" || { failed=$((failed + 1)); printf '%s\n' "${f#"$dir"/}" >>"$WORKD/folder_fail.txt"; continue; }
        CONV_IN="$f"; P_EXT="${f##*.}"
        if [ "$P_KIND" = video ]; then id="$pv"; else id="$pa"; fi
        if ! conv_prepare "$id"; then
            skipped=$((skipped + 1)); printf '%s\n' "${f#"$dir"/}" >>"$WORKD/folder_skip.txt"
            continue
        fi
        CONV_LABEL="Convertendo $k de $n: $(basename "$f")"
        conv_run
        res=$?
        if [ "$res" -eq 130 ]; then
            CONV_LABEL=""; CONV_QUIET=0
            ui_info "Cancelado. $ok arquivo(s) já tinham sido convertidos e continuam na pasta."
            return 0
        fi
        if [ "$res" -ne 0 ]; then
            failed=$((failed + 1)); printf '%s\n' "${f#"$dir"/}" >>"$WORKD/folder_fail.txt"
            continue
        fi
        ok=$((ok + 1)); tin=$((tin + P_SIZE)); tout=$((tout + CV_ACTUAL))
        record_size converter-pasta "$CV_DESC" "$CV_EST" "$CV_ACTUAL"
    done
    CONV_LABEL=""; CONV_QUIET=0
    text="Pronto! $ok de $n arquivo(s) convertido(s)."
    [ "$ok" -gt 0 ] && text+="
Tamanho: $(fmt_mb "$tin") → $(fmt_mb "$tout")"
    text+="
Pasta: $dir"
    [ "$skipped" -gt 0 ] && text+="

Já cabiam no limite, então não precisaram converter ($skipped):
$(head -n 8 "$WORKD/folder_skip.txt" | sed 's/^/ • /')"
    [ "$failed" -gt 0 ] && text+="

Falharam ($failed):
$(head -n 8 "$WORKD/folder_fail.txt" | sed 's/^/ • /')"
    if ui_confirm "$text" "Abrir pasta" "Fechar" n; then
        xdg-open "$dir" >/dev/null 2>&1 &
    fi
}

# ---------------------------------------------------------------------------
# Menu principal e escolha do modo de interface
# ---------------------------------------------------------------------------
CONV_FILES=()

main_menu() {
    local c u
    update_notice
    app_update_notice
    resume_notice
    while true; do
        [ -n "$YTDLP_VER" ] || YTDLP_VER="$("$YTDLP" --version 2>/dev/null)"
        c="$(ui_menu "Zapt" "Zapt (yt-dlp $YTDLP_VER) — o que você quer fazer?" Sair <<EOF
musica|Baixar música
video|Baixar vídeo
converter|Converter um arquivo para compartilhar…
pasta|Converter uma pasta inteira…
atualizar|Atualizar o yt-dlp$(u="$(update_available)" && printf ' (há uma versão nova: %s)' "$u")
mais|Mais opções…
EOF
)" || return 0
        case "$c" in
            musica | video) flow_download "$c" ;;
            converter) flow_convert "" ;;
            pasta) flow_convert_folder "" ;;
            atualizar) flow_update "" ;;
            mais) flow_more ;;
        esac
    done
}

run_flow() {
    local f
    case "$1" in
        "") main_menu ;;
        musica | video) update_notice; app_update_notice; resume_notice; flow_download "$1" ;;
        atualizar) flow_update "" ;;
        pasta) flow_convert_folder "${CONV_FILES[0]:-}" ;;
        converter)
            if [ "${#CONV_FILES[@]}" -eq 0 ]; then
                flow_convert ""
            else
                for f in "${CONV_FILES[@]}"; do
                    if [ -d "$f" ]; then flow_convert_folder "$f"; else flow_convert "$f"; fi
                done
            fi
            ;;
    esac
}

# $1 = fluxo (vazio = menu principal)
interactive() {
    local flow="${1:-}"
    if have_tty; then
        UI=tty
    elif have_gui; then
        UI=gui
    elif command -v x-terminal-emulator >/dev/null 2>&1; then
        # Sem zenity e sem terminal: reabre o próprio AppImage dentro de um terminal
        if [ "$flow" = converter ] && [ "${#CONV_FILES[@]}" -gt 0 ]; then
            exec x-terminal-emulator -e "${APPIMAGE:-$0}" --converter "${CONV_FILES[@]}"
        fi
        exec x-terminal-emulator -e "${APPIMAGE:-$0}" --fluxo "$flow"
    else
        echo "Instale o zenity (sudo apt install zenity) ou rode a partir de um terminal." >&2
        exit 1
    fi
    apply_cookies
    if [ "$UI" = gui ]; then ui_theme_init; fi
    run_flow "$flow"
    exit 0
}

# ---------------------------------------------------------------------------
# Linha de comando (tudo isto também está nos menus)
# ---------------------------------------------------------------------------

# Para testes: carrega só as funções
[ -n "${YTDLP_APP_LIB:-}" ] && return 0

[ "${1:-}" = "--instalar-atalho" ] && { install_shortcut; exit $?; }
[ "${1:-}" = "--remover-atalho" ] && { remove_shortcut; exit 0; }
[ "${1:-}" = "--reset-update" ] && { reset_update; exit 0; }

# --nightly = atualizar para a versão nightly
if [ "$#" -eq 1 ] && [ "$1" = "--nightly" ]; then
    set -- -U --update-to nightly
fi

# Qualquer comando de atualização do yt-dlp (-U, --update, --update-to ...)
WANT_UPDATE=0
for a in "$@"; do
    case "$a" in -U | --update | --update-to | --update-to=*) WANT_UPDATE=1 ;; esac
done
if [ "$WANT_UPDATE" = 1 ]; then
    ensure_user_bin
    exec "$USER_BIN" "${FFARGS[@]}" "$@"
fi

# Janelas específicas (usadas pelos atalhos do menu de aplicativos)
case "${1:-}" in
    --gui-musica) interactive musica ;;
    --gui-video) interactive video ;;
    --gui-atualizar) interactive atualizar ;;
    --gui-converter) interactive converter ;;
    --gui-converter-pasta) interactive pasta ;;
    --converter-pasta) shift; CONV_FILES=("$@"); interactive pasta ;;
    --fluxo) interactive "${2:-}" ;;
    --converter) shift; CONV_FILES=("$@"); interactive converter ;;
esac

# Só caminhos de arquivos existentes (Abrir com, arrastar para o ícone): vai para o conversor
if [ "$#" -ge 1 ]; then
    ALL_FILES=1
    for a in "$@"; do
        case "$a" in -*) ALL_FILES=0; break ;; esac
        [ -f "$a" ] || [ -d "$a" ] || { ALL_FILES=0; break; }
    done
    if [ "$ALL_FILES" = 1 ]; then CONV_FILES=("$@"); interactive converter; fi
fi

# Atalhos:  --musica [opções] URL   |   --video [opções] URL   (salvam na pasta atual, em MP3 / MP4)
if [ "$#" -ge 1 ] && { [ "$1" = "--musica" ] || [ "$1" = "--video" ]; }; then
    MODE="${1#--}"
    shift
    if [ "$#" -eq 0 ]; then
        echo "Uso: yt-dlp --$MODE URL" >&2
        exit 1
    fi
    if [ "$MODE" = musica ]; then
        MODE_ARGS=(--no-playlist -x --audio-format mp3 --audio-quality 0
            --embed-thumbnail --convert-thumbnails jpg --embed-metadata -o "%(title).190B.%(ext)s")
    else
        MODE_ARGS=(--no-playlist -f "bv*[ext=mp4]+ba[ext=m4a]/b[ext=mp4]/bv*+ba/b"
            --merge-output-format mp4 -o "%(title).190B.%(ext)s")
    fi
    exec "$YTDLP" "${FFARGS[@]}" "${MODE_ARGS[@]}" "$@"
fi

# Sem argumentos: abre o menu principal (janelas ou terminal)
if [ "$#" -eq 0 ]; then
    interactive ""
fi

# Qualquer outra coisa: repassa direto ao yt-dlp
exec "$YTDLP" "${FFARGS[@]}" "$@"
APPRUN_EOF

cat > "$APPDIR/usr/share/ytdlp-app/rows.jq" <<'ROWS_JQ_EOF'
# Opções de qualidade de vídeo para um contêiner.
# Uso: jq -r --arg cont mp4|mkv|webm -f rows.jq info.json
# Saída, uma linha por qualidade (a mais alta primeiro):
#   altura|rótulo|bytes|id_video|id_audio
# "bytes" vem vazio quando o site não informa tamanho nem taxa de bits.
# "id_audio" vem vazio quando o formato de vídeo já traz o som junto.

def fsize($dur):
  (.filesize // .filesize_approx //
   (if ((.tbr // 0) > 0 and $dur > 0) then (.tbr * 125 * $dur) else null end));

# taxa de bits só do vídeo (tira a parte do áudio nos formatos combinados)
def vbr_eff:
  (.vbr // ((.tbr // 0) - (if (.acodec // "x") != "none" then (.abr // 96) else 0 end)));

# na mesma resolução, prefere VP9 (eficiente e tocável), depois AV1, depois H.264
def codec_rank:
  ((.vcodec // "") | if test("^vp0?9") then 3 elif test("^av01") then 2 else 1 end);

# MP4 só com vídeo compatível (H.264); AV1 e VP9 ficam para MKV/WEBM
def ok_video($c):
  if $c == "mp4" then
    (.ext == "mp4" and (((.vcodec // "") | test("^(av01|vp0?9)")) | not))
  elif $c == "webm" then (.ext == "webm")
  else true end;

# áudio: faixa ORIGINAL primeiro (como o yt-dlp; dublagens têm language_preference menor),
# sem versões "DRC", depois maior taxa de bits; em empate, a primeira da lista
def arank: [ (.language_preference // -1), (((.format_id // "") | test("drc")) | not), (.abr // .tbr // 0) ];

def ok_audio($c):
  if $c == "mp4" then (.ext == "m4a")
  elif $c == "webm" then (.ext == "webm")
  else true end;

(.duration // 0) as $dur
| (.formats // []) as $f
| ($f | map(select(.vcodec != "none" and ((.height // 0) > 0) and ok_video($cont)))) as $vids
| ($f | map(select(.vcodec == "none" and ((.acodec // "x") != "none") and ok_audio($cont)))
      | to_entries | sort_by([(.value | arank), -.key]) | last | .value) as $a
| $vids
| group_by([.height, ((.fps // 30) >= 50)])
| map(sort_by([codec_rank, vbr_eff]) | last)
| map(
    . as $v
    | (if ((.acodec // "x") == "none") then $a else null end) as $aud
    | select(((.acodec // "x") != "none") or ($aud != null))
    | ($v | fsize($dur)) as $vsz
    | (if $aud then ($aud | fsize($dur)) else 0 end) as $asz
    | { h: $v.height,
        hi: (($v.fps // 30) >= 50),
        v: $v.format_id,
        a: ($aud.format_id // ""),
        size: (if ($vsz != null and $asz != null) then (($vsz + $asz) | floor) else null end) }
  )
| sort_by(-.h, (if .hi then 0 else 1 end))
| .[]
| [ .h, ("\(.h)p" + (if .hi then "60" else "" end)), (.size // ""), .v, .a ]
| join("|")
ROWS_JQ_EOF

cat > "$APPDIR/usr/share/ytdlp-app/baudio.jq" <<'BAUDIO_JQ_EOF'
# Melhor áudio original disponível (sem reconverter).
# Uso: jq -r -f baudio.jq info.json
# Saída (uma linha, ou nada se o site não tem áudio separado):
#   id|extensão|kbps|codec|bytes

# Mesma ideia do yt-dlp: primeiro a faixa de áudio ORIGINAL (language_preference maior;
# dublagens vêm abaixo), depois a que não é versão "DRC" (volume comprimido), depois a de
# maior taxa de bits. Em empate, a primeira da lista.
def arank: [ (.language_preference // -1), (((.format_id // "") | test("drc")) | not), (.abr // .tbr // 0) ];

(.duration // 0) as $dur
| [ (.formats // [])[]
    | select(.vcodec == "none" and ((.acodec // "x") != "none")) ]
| to_entries
| sort_by([(.value | arank), -.key])
| last
| select(. != null)
| .value
| (.filesize // .filesize_approx
   // (if ((.tbr // 0) > 0 and $dur > 0) then (.tbr * 125 * $dur) else null end)) as $sz
| [ .format_id,
    .ext,
    ((.abr // .tbr // 0) | floor),
    (.acodec // ""),
    (if $sz == null then "" else ($sz | floor) end) ]
| join("|")
BAUDIO_JQ_EOF

cat > "$APPDIR/usr/share/ytdlp-app/items.jq" <<'ITEMS_JQ_EOF'
# Entrada: JSON de um link (vídeo ou playlist, lido com --flat-playlist). Variável: $u = link original.
# Saída: uma linha por item, separada por tab:  url  título  duração(s)  pasta
# "pasta" é o nome da playlist (próprio para nome de pasta) ou "-" quando o item é um link solto.
def clean: gsub("[\\x01-\\x1f]"; " ");
if (._type // "video") == "playlist" then
    ((.title // "playlist") | tostring | clean | gsub("[/\\\\:*?\"<>|]"; "_") | gsub("^[. ]+"; "") | .[0:80]) as $g
    | (if $g == "" then "playlist" else $g end) as $g
    | (.entries // [])[]
    | select(. != null)
    | [ (.url // .webpage_url // "-"),
        ((.title // "sem título") | tostring | clean),
        ((.duration // 0) | tonumber? // 0 | tostring),
        $g ]
    | @tsv
else
    [ $u,
      ((.title // "sem título") | tostring | clean),
      ((.duration // 0) | tonumber? // 0 | tostring),
      "-" ]
    | @tsv
end
ITEMS_JQ_EOF

cat > "$APPDIR/zapt.desktop" <<'DESKTOP_EOF'
[Desktop Entry]
Type=Application
Name=Zapt
Comment=Baixa músicas e vídeos e converte para compartilhar
Comment[en]=Download music (MP3) and videos (MP4)
Exec=zapt %U
Icon=zapt
StartupWMClass=zapt
Terminal=false
Categories=AudioVideo;Network;
Actions=Musica;Video;Converter;Atualizar;

[Desktop Action Musica]
Name=Baixar música
Exec=zapt --gui-musica

[Desktop Action Video]
Name=Baixar vídeo
Exec=zapt --gui-video

[Desktop Action Converter]
Name=Converter arquivo para compartilhar
Exec=zapt --gui-converter

[Desktop Action Atualizar]
Name=Atualizar o yt-dlp
Exec=zapt --gui-atualizar
DESKTOP_EOF

cat > "$APPDIR/usr/share/ytdlp-app/zapt.svg" <<'SVG_EOF'
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 256 256" width="256" height="256" xmlns:c2pa="http://c2pa.org/manifest">
  <defs>
    <linearGradient id="bg" x1="0" y1="0" x2="0" y2="1">
      <stop offset="0" stop-color="#16367f"/>
      <stop offset="1" stop-color="#0a1b45"/>
    </linearGradient>
    <linearGradient id="bolt" x1="0" y1="0" x2="0" y2="1">
      <stop offset="0" stop-color="#ffe45c"/>
      <stop offset="1" stop-color="#ffb800"/>
    </linearGradient>
  </defs>
  <rect width="256" height="256" rx="56" fill="url(#bg)"/>
  <!-- raio que termina em ponta de seta para baixo -->
  <path d="M158 30 L84 134 L120 134 L104 196 L178 110 L141 110 Z" fill="url(#bolt)" stroke="#fff3b0" stroke-width="3" stroke-linejoin="round"/>
  <!-- base do download -->
  <path d="M66 222 H190" stroke="#4cc9f0" stroke-width="14" stroke-linecap="round"/>
<metadata><c2pa:manifest>AAAWgmp1bWIAAAAeanVtZGMycGEAEQAQgAAAqgA4m3EDYzJwYQAAABZcanVtYgAAAEdqdW1kYzJtYQARABCAAACqADibcQN1cm46YzJwYToyNTE0MzVhMi00MDdkLTQ3YzItOTA1My0xNGUyMDYxNmJkMmUAAAADl2p1bWIAAAApanVtZGMyYXMAEQAQgAAAqgA4m3EDYzJwYS5hc3NlcnRpb25zAAAAALxqdW1iAAAARGp1bWRjYm9yABEAEIAAAKoAOJtxE2MycGEuaW5ncmVkaWVudC52MwAAAAAYYzJzaEvnPYrcmcbKHqesnh4JKcUAAABwY2JvcqNpZGM6Zm9ybWF0bWltYWdlL3N2Zyt4bWxqaW5zdGFuY2VJRHgseG1wOmlpZDozOWNmMTE4My1lOTk2LTQ2OTEtYmQzNC05M2M4NjhkNWFkYmVscmVsYXRpb25zaGlwaHBhcmVudE9mAAAB4mp1bWIAAABBanVtZGNib3IAEQAQgAAAqgA4m3ETYzJwYS5hY3Rpb25zLnYyAAAAABhjMnNo8xf8Mg7vnjUms+/FtoHi2gAAAZljYm9yomdhY3Rpb25zgqJmYWN0aW9ua2MycGEub3BlbmVkanBhcmFtZXRlcnOha2luZ3JlZGllbnRzgaJjdXJseC1zZWxmI2p1bWJmPWMycGEuYXNzZXJ0aW9ucy9jMnBhLmluZ3JlZGllbnQudjNkaGFzaFggnTTGlL5BRkIkXkZYNJwkBh+h6tzf1s2l/VIw+yDXcCKkZmFjdGlvbngdY29tLmFudGhyb3BpYy5jbGF1ZGUucHJvdmlkZWRqcGFyYW1ldGVyc6F4H2NvbS5hbnRocm9waWMub3JpZ2luLWNvbmZpZGVuY2VndW5rbm93bmtkZXNjcmlwdGlvbnhmQ2xhdWRlIHByb3ZpZGVkIHRoaXMgZmlsZSBhdCB0aGUgcmVxdWVzdCBvZiBhIHVzZXIgYW5kIG1heSBoYXZlIGNyZWF0ZWQgb3IgbW9kaWZpZWQgdGhlIGZpbGUgY29udGVudHMubXNvZnR3YXJlQWdlbnShZG5hbWVmQ2xhdWRlcmFsbEFjdGlvbnNJbmNsdWRlZPUAAADIanVtYgAAAEBqdW1kY2JvcgARABCAAACqADibcRNjMnBhLmhhc2guZGF0YQAAAAAYYzJzaMDsIh0gMf4AUJ7YkImJYN8AAACAY2JvcqVjYWxnZnNoYTI1NmNwYWRMAAAAAAAAAAAAAAAAZGhhc2hYIFP2bts0mDAZnha7UF+hgVXTfyi20oUi5d0hXloW+e7NZG5hbWVuanVtYmYgbWFuaWZlc3RqZXhjbHVzaW9uc4GiZXN0YXJ0GQN2Zmxlbmd0aBkeBAAAAj5qdW1iAAAAJ2p1bWRjMmNsABEAEIAAAKoAOJtxA2MycGEuY2xhaW0udjIAAAACD2Nib3KlY2FsZ2ZzaGEyNTZpc2lnbmF0dXJleE1zZWxmI2p1bWJmPS9jMnBhL3VybjpjMnBhOjI1MTQzNWEyLTQwN2QtNDdjMi05MDUzLTE0ZTIwNjE2YmQyZS9jMnBhLnNpZ25hdHVyZWppbnN0YW5jZUlEeCx4bXA6aWlkOjE4MzBkYzYzLWUxNWYtNGViZi05NWE4LThiOTYyZTYyZGVlN3JjcmVhdGVkX2Fzc2VydGlvbnODomN1cmx4LXNlbGYjanVtYmY9YzJwYS5hc3NlcnRpb25zL2MycGEuaW5ncmVkaWVudC52M2RoYXNoWCCdNMaUvkFGQiReRlg0nCQGH6Hq3N/WzaX9UjD7INdwIqJjdXJseCpzZWxmI2p1bWJmPWMycGEuYXNzZXJ0aW9ucy9jMnBhLmFjdGlvbnMudjJkaGFzaFggFR9/1PCXp3NZMVTzLeJ6eHYiV74LvI61WyfU5SiqJIqiY3VybHgpc2VsZiNqdW1iZj1jMnBhLmFzc2VydGlvbnMvYzJwYS5oYXNoLmRhdGFkaGFzaFgg185fg1JgxIcUrjFH8Im3JgvFulTpb2Ydf788aAxtOVZ0Y2xhaW1fZ2VuZXJhdG9yX2luZm+jZG5hbWVvQW50aHJvcGljIEZpbGVzZ3ZlcnNpb25lMS4wLjBrc3BlY1ZlcnNpb25lMi40LjAAABA4anVtYgAAAChqdW1kYzJjcwARABCAAACqADibcQNjMnBhLnNpZ25hdHVyZQAAABAIY2JvctKEWQISogEmGCFZAgowggIGMIIBjaADAgECAhRA5aAK7sI50L64g/oGQgU9Z1UTADAKBggqhkjOPQQDAzBJMRcwFQYDVQQKEw5BbnRocm9waWMsIFBCQzEuMCwGA1UEAxMlQW50aHJvcGljIENvbnRlbnQgQ3JlZGVudGlhbHMgUm9vdCBDQTAeFw0yNjA4MDcxODQzNTZaFw0yODA4MDYxOTQzNTZaMEQxFzAVBgNVBAoTDkFudGhyb3BpYywgUEJDMSkwJwYDVQQDEyBBbnRocm9waWMgQ2xhdWRlIENvbnRlbnQgU2lnbmluZzBZMBMGByqGSM49AgEGCCqGSM49AwEHA0IABJh6CmvLUBgFFNU0vUKlOVtE6djd17L5SuwX0LemFisBM3dkd/3cyjxFA3Qo5S46fX0/ihY0VZ7mfb9KF703t5OjWDBWMA4GA1UdDwEB/wQEAwIHgDAVBgNVHSUEDjAMBgorBgEEAYPoXgIBMAwGA1UdEwEB/wQCMAAwHwYDVR0jBBgwFoAUzlHiBIFOZFsj+OPEz5o+nMHXXMIwCgYIKoZIzj0EAwMDZwAwZAIwMXMdFJ4BetLLVY7ORuE9noqbbAZOZn/aArXyTwFAZfKrPzxF2vPoJNf1+UCdg1XGAjBwX1zd9WGqYkqmL5SFqw1QySjr1zJfpJM9+1rdDwSPLMOPOjKuiXjoU/pUUeG9RwmhY3BhZFkNngAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAPZYQDD+IVMIVR6N7qzDTCfhNwZHbfbeuUZ7Vguw10PcMlw8M594nuOlzDykdq9kKJQEFye6k1ox84l1tza1Kt6uWlA=</c2pa:manifest></metadata></svg>
SVG_EOF

base64 -d > "$APPDIR/zapt.png" <<'PNG_EOF'
iVBORw0KGgoAAAANSUhEUgAAAQAAAAEACAYAAABccqhmAAAWfmNhQlgAABZ+anVtYgAAAB5qdW1k
YzJwYQARABCAAACqADibcQNjMnBhAAAAFlhqdW1iAAAAR2p1bWRjMm1hABEAEIAAAKoAOJtxA3Vy
bjpjMnBhOjZjZjQ5NDc5LTAwNTEtNDViYy04Y2Y1LTMzZjkzMWZkM2IyYQAAAAOTanVtYgAAAClq
dW1kYzJhcwARABCAAACqADibcQNjMnBhLmFzc2VydGlvbnMAAAAAuGp1bWIAAABEanVtZGNib3IA
EQAQgAAAqgA4m3ETYzJwYS5pbmdyZWRpZW50LnYzAAAAABhjMnNoFDIfV8XhjdiRgqSdANQyIgAA
AGxjYm9yo2lkYzpmb3JtYXRpaW1hZ2UvcG5namluc3RhbmNlSUR4LHhtcDppaWQ6YWYwOGIyNTEt
NDgzNy00NTgxLTljNzMtZDQ5NzBhYTk4NWRlbHJlbGF0aW9uc2hpcGhwYXJlbnRPZgAAAeJqdW1i
AAAAQWp1bWRjYm9yABEAEIAAAKoAOJtxE2MycGEuYWN0aW9ucy52MgAAAAAYYzJzaFtfK5isRJnd
NWi5O9gTMosAAAGZY2JvcqJnYWN0aW9uc4KiZmFjdGlvbmtjMnBhLm9wZW5lZGpwYXJhbWV0ZXJz
oWtpbmdyZWRpZW50c4GiY3VybHgtc2VsZiNqdW1iZj1jMnBhLmFzc2VydGlvbnMvYzJwYS5pbmdy
ZWRpZW50LnYzZGhhc2hYIMhnPV/gL69zL3HiP09ISrbI4vOe4mQ1VMWOniYMdI+ppGZhY3Rpb254
HWNvbS5hbnRocm9waWMuY2xhdWRlLnByb3ZpZGVkanBhcmFtZXRlcnOheB9jb20uYW50aHJvcGlj
Lm9yaWdpbi1jb25maWRlbmNlZ3Vua25vd25rZGVzY3JpcHRpb254ZkNsYXVkZSBwcm92aWRlZCB0
aGlzIGZpbGUgYXQgdGhlIHJlcXVlc3Qgb2YgYSB1c2VyIGFuZCBtYXkgaGF2ZSBjcmVhdGVkIG9y
IG1vZGlmaWVkIHRoZSBmaWxlIGNvbnRlbnRzLm1zb2Z0d2FyZUFnZW50oWRuYW1lZkNsYXVkZXJh
bGxBY3Rpb25zSW5jbHVkZWT1AAAAyGp1bWIAAABAanVtZGNib3IAEQAQgAAAqgA4m3ETYzJwYS5o
YXNoLmRhdGEAAAAAGGMyc2gVWTvEQqjFpp+8o11UD9a0AAAAgGNib3KlY2FsZ2ZzaGEyNTZjcGFk
TQAAAAAAAAAAAAAAAABkaGFzaFgg7oZRx2PrJFaToY0CnG+h7xI6NznaU6wdS0r0QvzfM3BkbmFt
ZW5qdW1iZiBtYW5pZmVzdGpleGNsdXNpb25zgaJlc3RhcnQYIWZsZW5ndGgZFooAAAI+anVtYgAA
ACdqdW1kYzJjbAARABCAAACqADibcQNjMnBhLmNsYWltLnYyAAAAAg9jYm9ypWNhbGdmc2hhMjU2
aXNpZ25hdHVyZXhNc2VsZiNqdW1iZj0vYzJwYS91cm46YzJwYTo2Y2Y0OTQ3OS0wMDUxLTQ1YmMt
OGNmNS0zM2Y5MzFmZDNiMmEvYzJwYS5zaWduYXR1cmVqaW5zdGFuY2VJRHgseG1wOmlpZDo1YTE2
YTQ5OC03MmI5LTQxMmMtYmM0Mi1iMTlhMmRmMGMyODZyY3JlYXRlZF9hc3NlcnRpb25zg6JjdXJs
eC1zZWxmI2p1bWJmPWMycGEuYXNzZXJ0aW9ucy9jMnBhLmluZ3JlZGllbnQudjNkaGFzaFggyGc9
X+Avr3MvceI/T0hKtsji857iZDVUxY6eJgx0j6miY3VybHgqc2VsZiNqdW1iZj1jMnBhLmFzc2Vy
dGlvbnMvYzJwYS5hY3Rpb25zLnYyZGhhc2hYIFSPPiEnPJZiwT9Lh8mmb8TkU4YDlFTLe5pzU2UV
ywvFomN1cmx4KXNlbGYjanVtYmY9YzJwYS5hc3NlcnRpb25zL2MycGEuaGFzaC5kYXRhZGhhc2hY
IFC7I+AvQaCmqen74NS5XK2yCdB9uEThLSPyFoWzfYwedGNsYWltX2dlbmVyYXRvcl9pbmZvo2Ru
YW1lb0FudGhyb3BpYyBGaWxlc2d2ZXJzaW9uZTEuMC4wa3NwZWNWZXJzaW9uZTIuNC4wAAAQOGp1
bWIAAAAoanVtZGMyY3MAEQAQgAAAqgA4m3EDYzJwYS5zaWduYXR1cmUAAAAQCGNib3LShFkCEqIB
JhghWQIKMIICBjCCAY2gAwIBAgIUQOWgCu7COdC+uIP6BkIFPWdVEwAwCgYIKoZIzj0EAwMwSTEX
MBUGA1UEChMOQW50aHJvcGljLCBQQkMxLjAsBgNVBAMTJUFudGhyb3BpYyBDb250ZW50IENyZWRl
bnRpYWxzIFJvb3QgQ0EwHhcNMjYwODA3MTg0MzU2WhcNMjgwODA2MTk0MzU2WjBEMRcwFQYDVQQK
Ew5BbnRocm9waWMsIFBCQzEpMCcGA1UEAxMgQW50aHJvcGljIENsYXVkZSBDb250ZW50IFNpZ25p
bmcwWTATBgcqhkjOPQIBBggqhkjOPQMBBwNCAASYegpry1AYBRTVNL1CpTlbROnY3dey+UrsF9C3
phYrATN3ZHf93Mo8RQN0KOUuOn19P4oWNFWe5n2/She9N7eTo1gwVjAOBgNVHQ8BAf8EBAMCB4Aw
FQYDVR0lBA4wDAYKKwYBBAGD6F4CATAMBgNVHRMBAf8EAjAAMB8GA1UdIwQYMBaAFM5R4gSBTmRb
I/jjxM+aPpzB11zCMAoGCCqGSM49BAMDA2cAMGQCMDFzHRSeAXrSy1WOzkbhPZ6Km2wGTmZ/2gK1
8k8BQGXyqz88Rdrz6CTX9flAnYNVxgIwcF9c3fVhqmJKpi+UhasNUMko69cyX6STPfta3Q8EjyzD
jzoyrol46FP6VFHhvUcJoWNwYWRZDZ4AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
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
R9oAAAAASUVORK5CYII=
PNG_EOF
base64 -d > "$APPDIR/zapt-ui.png" <<'PNG_UI_EOF'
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
PNG_UI_EOF


chmod +x "$APPDIR/AppRun" "$APPDIR/usr/bin/"*
cp -f "$APPDIR/zapt.png" "$APPDIR/.DirIcon"

echo "==> Gerando o AppImage..."
# --appimage-extract-and-run: funciona mesmo sem libfuse2 instalado
ARCH=x86_64 "$WORK/appimagetool" --appimage-extract-and-run \
    -u "gh-releases-zsync|dkdloi|zapt|latest|Zapt-*-x86_64.AppImage.zsync" \
    "$APPDIR" "$TMP_IMG" >/dev/null
chmod +x "$TMP_IMG"

# O appimagetool gera o .zsync com o nome temporário; renomeia para o nome final
if [ -e "$TMP_IMG.zsync" ]; then
    sed -i "s|^Filename: .*|Filename: $(basename "$FINAL")|" "$TMP_IMG.zsync"
    sed -i "s|^URL: .*|URL: $(basename "$FINAL")|" "$TMP_IMG.zsync"
fi

# Guarda o AppImage anterior (se houver) em vez de exigir que você o apague
if [ -e "$FINAL" ]; then
    mv -f "$FINAL" "$FINAL.anterior"
    echo "O AppImage anterior foi guardado como: $FINAL.anterior"
fi
mv "$TMP_IMG" "$FINAL"
if [ -e "$TMP_IMG.zsync" ]; then
    mv -f "$TMP_IMG.zsync" "$FINAL.zsync"
    echo "Atualização automática: $FINAL.zsync"
fi

echo
echo "Pronto: $FINAL"
echo
echo "Abra o Zapt (duplo clique ou ./zapt-x86_64.AppImage) para ver o menu."
echo "Para ter o ícone no menu de aplicativos: Mais opções > Criar atalho."
echo "Depois de testar a nova versão, você pode apagar o arquivo .anterior."
