#!/usr/bin/env bash
# Icone nas janelas (barra de tarefas/Alt+Tab): o zenity precisa se identificar como Zapt
# (--class/--name) e receber o icone (--window-icon) quando ele existe no AppDir.
cd "$(dirname "$0")/../.." || exit 1
. tests/lib.sh

zlines() { grep -a -v -e '^ERRO-OPCAO' -e '^SEM-REGRA' "$ZLOG"; }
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

# 1) Com o zapt.png no AppDir: todas as janelas se identificam como Zapt e usam o icone
t_setup
cp "$REPO/src/zapt.png" "$T/app/zapt.png"
set_links "https://x.test/watch?v=m1"; zrule_basic
run_app --gui-musica
check "janelas usam --class=zapt" all_have "--class=zapt"
check "janelas usam --name=zapt" all_have "--name=zapt"
check "janelas recebem --window-icon com zapt.png" all_have "--window-icon=$T/app/zapt.png"

# 2) Sem o zapt.png: continua se identificando como Zapt, sem passar um icone inexistente
t_setup
set_links "https://x.test/watch?v=m1"; zrule_basic
run_app --gui-musica
check "sem zapt.png as janelas ainda usam --class=zapt" all_have "--class=zapt"
check "sem zapt.png nao passa --window-icon" none_has "--window-icon"

# 3) Atalhos (.desktop) declaram a classe da janela para o sistema casar o icone
t_setup
RUN_ENV=(APPIMAGE=/opt/zapt/zapt.AppImage)
run_app --instalar-atalho
check "atalho declara StartupWMClass=zapt" grep -aq '^StartupWMClass=zapt$' "$T/data/applications/zapt.desktop"
check "conversor declara StartupWMClass=zapt" grep -aq '^StartupWMClass=zapt$' "$T/data/applications/zapt-converter.desktop"
check "src/zapt.desktop declara StartupWMClass=zapt" grep -aq '^StartupWMClass=zapt$' "$REPO/src/zapt.desktop"

finish
