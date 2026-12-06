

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
