#!/usr/bin/env bash
# Monta um pacote .deb do Zapt a partir do AppImage já gerado.
#
# Uso:
#   bash packaging/deb.sh [appimage] [versao] [pasta-de-saida]
#
# Exemplos:
#   bash packaging/deb.sh zapt-x86_64.AppImage
#   bash packaging/deb.sh dist/Zapt-2026.12.06-x86_64.AppImage 2026.12.06 dist
#
# Para só montar a árvore do pacote (sem dpkg-deb), use:
#   ZAPT_DEB_DRY_RUN=1 bash packaging/deb.sh ...
#
# O .deb instala o AppImage em /opt/zapt, um atalho "zapt" em /usr/bin,
# a entrada de menu, os ícones e os avisos de licença. O app continua sendo
# o mesmo AppImage; o pacote só facilita instalar com duplo clique.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

APPIMAGE="${1:-zapt-x86_64.AppImage}"
VERSION="${2:-$(tr -d '[:space:]' < VERSION)}"
OUT="${3:-dist}"
DRY_RUN="${ZAPT_DEB_DRY_RUN:-0}"

if [ ! -s "$APPIMAGE" ]; then
    echo "AppImage não encontrado: $APPIMAGE" >&2
    echo "Gere primeiro com: bash criar-zapt-appimage.sh" >&2
    exit 1
fi
if ! [[ "$VERSION" =~ ^[0-9][A-Za-z0-9.+~]*$ ]]; then
    echo "Versão inválida para .deb: $VERSION" >&2
    echo "Use apenas números, letras, ponto, mais e til (ex.: 2026.12.06)." >&2
    exit 1
fi
for f in src/zapt.desktop src/zapt.png src/zapt.svg THIRD_PARTY_NOTICES.md LICENSE CHANGELOG.md; do
    [ -s "$f" ] || { echo "Arquivo necessário não encontrado: $f" >&2; exit 1; }
done

# Caminho absoluto do AppImage (o script pode ser chamado de outra pasta)
APPIMAGE="$(cd "$(dirname "$APPIMAGE")" && pwd)/$(basename "$APPIMAGE")"
mkdir -p "$OUT"
OUT="$(cd "$OUT" && pwd)"
PKG="$(mktemp -d "${TMPDIR:-/tmp}/zapt-deb.XXXXXX")"
trap 'rm -rf "$PKG"' EXIT

install -d "$PKG/opt/zapt" \
    "$PKG/usr/bin" \
    "$PKG/usr/share/applications" \
    "$PKG/usr/share/icons/hicolor/256x256/apps" \
    "$PKG/usr/share/icons/hicolor/scalable/apps" \
    "$PKG/usr/share/doc/zapt" \
    "$PKG/DEBIAN"

# O AppImage em si
install -m 755 "$APPIMAGE" "$PKG/opt/zapt/zapt.AppImage"

# Launcher: usa FUSE quando existe; senão extrai e executa (mais lento, mas funciona)
cat > "$PKG/usr/bin/zapt" <<'LAUNCHER'
#!/bin/sh
APP=/opt/zapt/zapt.AppImage
LDCFG="$(command -v ldconfig 2>/dev/null || true)"
if [ -z "$LDCFG" ] && [ -x /sbin/ldconfig ]; then LDCFG=/sbin/ldconfig; fi
if [ -n "$LDCFG" ] && "$LDCFG" -p 2>/dev/null | grep -q 'libfuse\.so\.2'; then
    exec "$APP" "$@"
fi
exec "$APP" --appimage-extract-and-run "$@"
LAUNCHER
chmod 755 "$PKG/usr/bin/zapt"

install -m 644 src/zapt.desktop "$PKG/usr/share/applications/zapt.desktop"
install -m 644 src/zapt.png "$PKG/usr/share/icons/hicolor/256x256/apps/zapt.png"
install -m 644 src/zapt.svg "$PKG/usr/share/icons/hicolor/scalable/apps/zapt.svg"

install -m 644 THIRD_PARTY_NOTICES.md "$PKG/usr/share/doc/zapt/THIRD_PARTY_NOTICES.md"
install -m 644 LICENSE "$PKG/usr/share/doc/zapt/LICENSE"
install -m 644 README.md "$PKG/usr/share/doc/zapt/README.md"
install -m 644 packaging/licenses/GPL-3.0.txt "$PKG/usr/share/doc/zapt/GPL-3.0.txt"
gzip -9n -c CHANGELOG.md > "$PKG/usr/share/doc/zapt/changelog.gz"
chmod 644 "$PKG/usr/share/doc/zapt/changelog.gz"

cat > "$PKG/usr/share/doc/zapt/copyright" <<'COPYRIGHT'
Zapt — https://github.com/dkdloi/zapt

Copyright (c) 2026 dkdloi

O código do Zapt está sob a licença MIT; o texto completo está em
/usr/share/doc/zapt/LICENSE.

O AppImage embutido inclui ferramentas de terceiros. As licenças, os
direitos autorais e os links para o código-fonte estão em
/usr/share/doc/zapt/THIRD_PARTY_NOTICES.md e /usr/share/doc/zapt/GPL-3.0.txt.
COPYRIGHT
chmod 644 "$PKG/usr/share/doc/zapt/copyright"

# Atualiza os caches do menu/ícones ao instalar e ao remover
cat > "$PKG/DEBIAN/postinst" <<'POSTINST'
#!/bin/sh
set -e
if command -v update-desktop-database >/dev/null 2>&1; then
    update-desktop-database -q /usr/share/applications || true
fi
if command -v gtk-update-icon-cache >/dev/null 2>&1; then
    gtk-update-icon-cache -q -t -f /usr/share/icons/hicolor || true
fi
exit 0
POSTINST
chmod 755 "$PKG/DEBIAN/postinst"

cat > "$PKG/DEBIAN/postrm" <<'POSTRM'
#!/bin/sh
set -e
if command -v update-desktop-database >/dev/null 2>&1; then
    update-desktop-database -q /usr/share/applications || true
fi
if command -v gtk-update-icon-cache >/dev/null 2>&1; then
    gtk-update-icon-cache -q -t -f /usr/share/icons/hicolor || true
fi
exit 0
POSTRM
chmod 755 "$PKG/DEBIAN/postrm"

INSTALLED_SIZE="$(du -sk "$PKG" | awk '{print $1}')"
cat > "$PKG/DEBIAN/control" <<CONTROL
Package: zapt
Version: $VERSION
Section: video
Priority: optional
Architecture: amd64
Maintainer: dkdloi <dkdloi@users.noreply.github.com>
Installed-Size: $INSTALLED_SIZE
Depends: zenity
Recommends: libfuse2t64 | libfuse2, xdg-utils
Homepage: https://github.com/dkdloi/zapt
Description: baixador e conversor de vídeos e músicas com janelas simples
 O Zapt baixa música e vídeo com yt-dlp, converte arquivos para compartilhar
 (Discord, WhatsApp e redes) com ffmpeg e atualiza o yt-dlp. Este pacote
 instala o AppImage do Zapt, um atalho no menu e os ícones.
CONTROL
chmod 644 "$PKG/DEBIAN/control"

if [ "$DRY_RUN" = 1 ]; then
    echo "Árvore do pacote montada em: $PKG"
    find "$PKG" -maxdepth 5 -type f -printf '%m %s %p\n' | sort
    trap - EXIT
    exit 0
fi

if ! command -v dpkg-deb >/dev/null 2>&1; then
    echo "dpkg-deb não encontrado. Use ZAPT_DEB_DRY_RUN=1 para só montar a árvore." >&2
    exit 1
fi

DEB="$OUT/zapt_${VERSION}_amd64.deb"
DPKG_HELP="$(dpkg-deb --help 2>&1 || true)"
if grep -q -- '--root-owner-group' <<< "$DPKG_HELP"; then
    dpkg-deb --root-owner-group --build "$PKG" "$DEB"
else
    dpkg-deb --build "$PKG" "$DEB"
fi
echo "Gerado: $DEB"
