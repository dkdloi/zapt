# Funções comuns dos testes. Use: . "$(dirname "$0")/../lib.sh"
# Locale fixo: os testes dependem de como o bash escreve nomes com acento (printf %q) e do UTF-8 dos nomes de arquivo.
# O runner do GitHub usa UTF-8 e esta máquina de desenvolvimento pode usar "C"; sem fixar, o mesmo teste dá resultados diferentes.
export LC_ALL=C.UTF-8
[ "$(printf '%q' '¦')" = '¦' ] || { echo "ERRO: o locale C.UTF-8 não está disponível neste sistema (os testes precisam dele)" >&2; exit 2; }
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PASS=0; FAIL=0; RUN_ENV=()   # RUN_ENV: variáveis extras para o app, ex.: RUN_ENV=(FAKE_SUBS=manual)

t_setup() {   # cria um AppDir de teste isolado em $T (HOME, dados e fila de respostas próprios)
    t_cleanup
    T="$(mktemp -d)"
    trap 't_cleanup' EXIT
    RUN_ENV=()   # cada caso comeca sem variaveis extras; quem precisa define depois de t_setup
    mkdir -p "$T/app/usr/bin" "$T/app/usr/share/ytdlp-app" "$T/stub" "$T/home" "$T/data/yt-dlp-appimage"
    cp "$REPO/src/AppRun" "$T/app/AppRun"; chmod +x "$T/app/AppRun"
    cp "$REPO"/src/*.jq "$T/app/usr/share/ytdlp-app/"
    cp "$REPO/tests/fakes/yt-dlp" "$T/app/usr/bin/yt-dlp"
    cp "$REPO/tests/fakes/zenity" "$T/stub/zenity"
    chmod +x "$T/app/usr/bin/yt-dlp" "$T/stub/zenity"
    local t
    for t in ffmpeg ffprobe jq; do ln -s "$(command -v "$t")" "$T/app/usr/bin/$t"; done
    printf 'app_update_check=off\nupdate_check=off\n' >"$T/data/yt-dlp-appimage/prefs"
    mkdir -p "$T/Musica" "$T/Videos"
    printf '#!/bin/sh\ncase "$1" in MUSIC) echo "%s/Musica" ;; VIDEOS) echo "%s/Videos" ;; *) echo "%s" ;; esac\n' "$T" "$T" "$T/home" >"$T/stub/xdg-user-dir"
    printf '#!/bin/sh\nexit 0\n' >"$T/stub/xdg-open"
    chmod +x "$T/stub/xdg-user-dir" "$T/stub/xdg-open"
    ZQ="$T/zq"; ZLOG="$T/z.log"; ZRULES="$T/zrules"; ZTEXT="$T/ztext"; ZCHECK="$T/zcheck"; ZPID="$T/app.pid"; ZERRTXT="$T/zerr.txt"
    FAKE_LOG="$T/fake.log"; FAKE_STATE="$T/fakestate"; : >"$ZQ"; : >"$ZLOG"; : >"$ZRULES"; : >"$FAKE_LOG"
}
t_cleanup() { [ -n "${T:-}" ] && rm -rf "$T"; }

zq() { printf '%s\n' "$@" >>"$ZQ"; }   # enfileira respostas do zenity falso (usadas se nenhuma regra casar)
zrule() { printf '%s\t%s\n' "$1" "$2" >>"$ZRULES"; }   # regra: regex (casa com os argumentos do zenity) -> resposta
zrule_basic() { zrule 'Baixar (com estas|[0-9]+ itens)' y; zrule 'Pronto' n; }   # confirma o download; fecha o resumo sem converter
zcheck() { printf '%s\n' "$@" >"$ZCHECK"; }             # ids que o zenity falso marca nas listas de marcar
set_links() { printf '%s\n' "$@" >"$ZTEXT"; }          # links "colados" na janela de links

run_app() {   # roda o AppRun de teste sem terminal (força a interface de janelas); guarda saída em $T/out.log
    ( cd "$T" && env HOME="$T/home" XDG_DATA_HOME="$T/data" XDG_CONFIG_HOME="$T/home/.config" \
        DISPLAY=:99 WAYLAND_DISPLAY= PATH="$T/stub:$PATH" \
        ZQ="$ZQ" ZLOG="$ZLOG" ZRULES="$ZRULES" ZTEXT="$ZTEXT" ZCHECK="$ZCHECK" ZPID="$ZPID" ZERRTXT="$ZERRTXT" \
        FAKE_LOG="$FAKE_LOG" FAKE_STATE="$FAKE_STATE" ZAPT_RETRY_PAUSE=0 "${RUN_ENV[@]}" \
        bash -c 'echo $$ >"$ZPID"; exec timeout 120 bash "$@"' _ "$T/app/AppRun" "$@" </dev/null >"$T/out.log" 2>&1 )
    local u
    while IFS= read -r u; do bad "janela sem regra no zenity falso: ${u:0:160}"; done < <(grep -a '^SEM-REGRA' "$ZLOG" | sort -u)
    return 0
}

mk_video() {   # caminho -> vídeo mkv/H.264 de 1 s (precisa ser convertido para caber em MP4/H.264 do preset)
    ffmpeg -hide_banner -loglevel error -y -f lavfi -i "testsrc=duration=1:size=160x120:rate=10" \
        -c:v libx264 -pix_fmt yuv420p "$1"
}

ok() { PASS=$((PASS + 1)); printf '  ok   %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf '  FALHA %s\n' "$1"; }
check() {   # descrição comando...
    local d="$1"; shift
    if "$@" >/dev/null 2>&1; then ok "$d"; else bad "$d"; fi
}
finish() { printf '%s: %d ok, %d falha(s)\n' "$(basename "$0")" "$PASS" "$FAIL"; [ "$FAIL" -eq 0 ]; }

# Ajudantes para os testes de download
dl_calls() { grep -a '^CALL ' "$FAKE_LOG" | grep -ac -- '--print-to-file'; }   # quantas vezes o yt-dlp falso baixou
dl_has() { grep -a '^CALL ' "$FAKE_LOG" | grep -a -- '--print-to-file' | grep -aq -- "$1"; }   # algum download usou a opção
has_file() { test -s "$1"; }
no_file() { ! test -e "$1"; }
