#!/usr/bin/env bash
# Icone nas janelas (barra de tarefas/Alt+Tab): o zenity precisa se identificar como Zapt
# (--class/--name) e receber o icone (--window-icon) quando ele existe no AppDir.
cd "$(dirname "$0")/../.." || exit 1
. tests/lib.sh

zlines() { grep -a -v -e '^ERRO-OPCAO' -e '^SEM-REGRA' -e '^GDK_BACKEND=' "$ZLOG"; }
all_have() {   # termo -> 0 se houve chamadas e todas as do $ZLOG contem o termo
    local linhas
    linhas="$(zlines)"
    [ -n "$linhas" ] || return 1
    grep -aFq -- "$1" <<<"$linhas" && ! grep -aFvq -- "$1" <<<"$linhas"
}
none_has() {   # termo -> 0 se houve chamadas e nenhuma contem o termo
    local linhas
    linhas="$(zlines)"
    [ -n "$linhas" ] || return 1
    ! grep -aFq -- "$1" <<<"$linhas"
}

# 1) Com o zapt-ui.png no AppDir: todas as janelas se identificam como Zapt e usam o icone 128
t_setup
cp "$REPO/src/zapt.png" "$T/app/zapt.png"
cp "$REPO/src/zapt-ui.png" "$T/app/zapt-ui.png"
set_links "https://x.test/watch?v=m1"; zrule_basic
run_app --gui-musica
check "janelas usam --class=zapt" all_have "--class=zapt"
check "janelas usam --name=zapt" all_have "--name=zapt"
check "janelas recebem --window-icon com zapt-ui.png" all_have "--window-icon=$T/app/zapt-ui.png"

# 1b) O icone da janela e 128x128 (256 estoura o pedido X e o zenity nao define _NET_WM_ICON)
dims="$(od -An -tu1 -j16 -N8 "$REPO/src/zapt-ui.png" | tr -s ' ' | sed 's/^ //')"
check "src/zapt-ui.png e 128x128" test "$dims" = "0 0 0 128 0 0 0 128"

# 1b) zenity 4 (GTK4) no Wayland com XWayland: --class/--name nao existem mais (sai 255 e o app
# nem abre); tem de abrir sem eles, usando --icon e rodando o zenity no X11 para o icone valer.
t_setup
cp "$REPO/src/zapt.png" "$T/app/zapt.png"
cp "$REPO/src/zapt-ui.png" "$T/app/zapt-ui.png"
set_links "https://x.test/watch?v=m1"; zrule_basic
RUN_ENV=(ZAPT_FAKE_ZENITY_V4=1 WAYLAND_DISPLAY=wayland-0 ZLOG_GDK=1)
run_app --gui-musica
check "zenity 4: janelas abrem sem --class" none_has "--class=zapt"
check "zenity 4: janelas abrem sem --name" none_has "--name=zapt"
check "zenity 4: janelas recebem --icon com zapt-ui.png" all_have "--icon=$T/app/zapt-ui.png"
check "zenity 4: nao passa --window-icon (descontinuada)" none_has "--window-icon"
check "Wayland com XWayland: zenity roda no X11 (GDK_BACKEND=x11)" grep -aq '^GDK_BACKEND=x11$' "$ZLOG"

# 1c) Wayland sem XWayland (sem DISPLAY): nao forca X11, mas continua abrindo sem --class/--name
t_setup
cp "$REPO/src/zapt-ui.png" "$T/app/zapt-ui.png"
set_links "https://x.test/watch?v=m1"; zrule_basic
RUN_ENV=(ZAPT_FAKE_ZENITY_V4=1 WAYLAND_DISPLAY=wayland-0 DISPLAY= ZLOG_GDK=1)
run_app --gui-musica
check "zenity 4 sem XWayland: janelas recebem --icon com zapt-ui.png" all_have "--icon=$T/app/zapt-ui.png"
check "sem DISPLAY nao forca GDK_BACKEND=x11" bash -c '! grep -aq "^GDK_BACKEND=x11$" "$1"' _ "$ZLOG"

# 2) Sem o zapt-ui.png mas com zapt.png: usa o zapt.png como reserva
t_setup
cp "$REPO/src/zapt.png" "$T/app/zapt.png"
set_links "https://x.test/watch?v=m1"; zrule_basic
run_app --gui-musica
check "so com zapt.png usa ele como icone" all_have "--window-icon=$T/app/zapt.png"

# 3) Sem nenhum icone: continua se identificando como Zapt, sem passar um icone inexistente
t_setup
set_links "https://x.test/watch?v=m1"; zrule_basic
run_app --gui-musica
check "sem icone as janelas ainda usam --class=zapt" all_have "--class=zapt"
check "sem icone nao passa --window-icon" none_has "--window-icon"

# 4) Atalhos (.desktop) declaram a classe da janela para o sistema casar o icone
t_setup
RUN_ENV=(APPIMAGE=/opt/zapt/zapt.AppImage)
run_app --instalar-atalho
check "atalho declara StartupWMClass=zapt" grep -aq '^StartupWMClass=zapt$' "$T/data/applications/zapt.desktop"
check "conversor declara StartupWMClass=zapt" grep -aq '^StartupWMClass=zapt$' "$T/data/applications/zapt-converter.desktop"
check "src/zapt.desktop declara StartupWMClass=zapt" grep -aq '^StartupWMClass=zapt$' "$REPO/src/zapt.desktop"

finish
