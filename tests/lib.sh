# Funções comuns dos testes. Use: . "$(dirname "$0")/../lib.sh"
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PASS=0; FAIL=0

t_setup() {   # cria um AppDir de teste isolado em $T (HOME, dados e fila de respostas próprios)
    T="$(mktemp -d)"
    trap 't_cleanup' EXIT
    mkdir -p "$T/app/usr/bin" "$T/app/usr/share/ytdlp-app" "$T/stub" "$T/home" "$T/data/yt-dlp-appimage"
    cp "$REPO/src/AppRun" "$T/app/AppRun"; chmod +x "$T/app/AppRun"
    cp "$REPO"/src/*.jq "$T/app/usr/share/ytdlp-app/"
    cp "$REPO/tests/fakes/yt-dlp" "$T/app/usr/bin/yt-dlp"
    cp "$REPO/tests/fakes/zenity" "$T/stub/zenity"
    chmod +x "$T/app/usr/bin/yt-dlp" "$T/stub/zenity"
    local t
    for t in ffmpeg ffprobe jq; do ln -s "$(command -v "$t")" "$T/app/usr/bin/$t"; done
    printf 'app_update_check=off\nupdate_check=off\n' >"$T/data/yt-dlp-appimage/prefs"
    ZQ="$T/zq"; ZLOG="$T/z.log"; : >"$ZQ"; : >"$ZLOG"
}
t_cleanup() { [ -n "${T:-}" ] && rm -rf "$T"; }

zq() { printf '%s\n' "$@" >>"$ZQ"; }   # enfileira respostas do zenity falso

run_app() {   # roda o AppRun de teste sem terminal (força a interface de janelas); guarda saída em $T/out.log
    ( cd "$T" && env HOME="$T/home" XDG_DATA_HOME="$T/data" DISPLAY=:99 PATH="$T/stub:$PATH" \
        ZQ="$ZQ" ZLOG="$ZLOG" ZAPT_RETRY_PAUSE=0 timeout 120 bash "$T/app/AppRun" "$@" </dev/null >"$T/out.log" 2>&1 )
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
