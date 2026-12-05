

chmod +x "$APPDIR/AppRun" "$APPDIR/usr/bin/"*
cp -f "$APPDIR/zapt.png" "$APPDIR/.DirIcon"

echo "==> Gerando o AppImage..."
# --appimage-extract-and-run: funciona mesmo sem libfuse2 instalado
ARCH=x86_64 "$WORK/appimagetool" --appimage-extract-and-run \
    "$APPDIR" "$TMP_IMG" >/dev/null
chmod +x "$TMP_IMG"

# Guarda o AppImage anterior (se houver) em vez de exigir que você o apague
if [ -e "$FINAL" ]; then
    mv -f "$FINAL" "$FINAL.anterior"
    echo "O AppImage anterior foi guardado como: $FINAL.anterior"
fi
mv "$TMP_IMG" "$FINAL"

echo
echo "Pronto: $FINAL"
echo
echo "Abra o Zapt (duplo clique ou ./zapt-x86_64.AppImage) para ver o menu."
echo "Para ter o ícone no menu de aplicativos: Mais opções > Criar atalho."
echo "Depois de testar a nova versão, você pode apagar o arquivo .anterior."
