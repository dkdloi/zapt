#!/usr/bin/env bash
# Remonta criar-zapt-appimage.sh a partir de src/.  Uso: ./build.sh [saida]
# Edite SEMPRE os arquivos de src/ e rode este script; não edite o script gerado.
set -euo pipefail
cd "$(dirname "$0")"
OUT="${1:-criar-zapt-appimage.sh}"
T="$(mktemp)"
{
    cat src/header.sh
    printf '%s\n' "cat > \"\$APPDIR/AppRun\" <<'APPRUN_EOF'"
    cat src/AppRun
    printf '%s\n\n' "APPRUN_EOF"
    printf '%s\n' "cat > \"\$APPDIR/usr/share/ytdlp-app/rows.jq\" <<'ROWS_JQ_EOF'"
    cat src/rows.jq
    printf '%s\n\n' "ROWS_JQ_EOF"
    printf '%s\n' "cat > \"\$APPDIR/usr/share/ytdlp-app/baudio.jq\" <<'BAUDIO_JQ_EOF'"
    cat src/baudio.jq
    printf '%s\n\n' "BAUDIO_JQ_EOF"
    printf '%s\n' "cat > \"\$APPDIR/usr/share/ytdlp-app/items.jq\" <<'ITEMS_JQ_EOF'"
    cat src/items.jq
    printf '%s\n\n' "ITEMS_JQ_EOF"
    printf '%s\n' "cat > \"\$APPDIR/zapt.desktop\" <<'DESKTOP_EOF'"
    cat src/zapt.desktop
    printf '%s\n\n' "DESKTOP_EOF"
    printf '%s\n' "cat > \"\$APPDIR/usr/share/ytdlp-app/zapt.svg\" <<'SVG_EOF'"
    cat src/zapt.svg
    printf '%s\n\n' "SVG_EOF"
    printf '%s\n' "base64 -d > \"\$APPDIR/zapt.png\" <<'PNG_EOF'"
    base64 src/zapt.png
    printf '%s\n' "PNG_EOF"
    printf '%s\n' "base64 -d > \"\$APPDIR/zapt-ui.png\" <<'PNG_UI_EOF'"
    base64 src/zapt-ui.png
    printf '%s\n' "PNG_UI_EOF"
    cat src/footer.sh
} > "$T"
bash -n "$T"; bash -n src/AppRun
chmod +x "$T"; mv "$T" "$OUT"
echo "Gerado: $OUT"
