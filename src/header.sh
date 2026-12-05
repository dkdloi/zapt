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
