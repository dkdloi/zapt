#!/usr/bin/env bash
# Tema visual WinUI/Fluent das janelas: detecção de claro/escuro e acento,
# CSS GTK4/GTK3 válido, pasta isolada só para o zenity e limpeza ao sair.
cd "$(dirname "$0")/../.." || exit 1
. tests/lib.sh

make_stubs() {   # gdbus/gsettings falsos controlados por variáveis FAKE_*
    cat >"$T/stub/gdbus" <<'EOF'
#!/bin/bash
key="${!#}"
case "$key" in
    color-scheme) [ -n "${FAKE_PORTAL_SCHEME:-}" ] && { printf '%s\n' "$FAKE_PORTAL_SCHEME"; exit 0; } ;;
    accent-color) [ -n "${FAKE_PORTAL_ACCENT:-}" ] && { printf '%s\n' "$FAKE_PORTAL_ACCENT"; exit 0; } ;;
esac
exit 1
EOF
    cat >"$T/stub/gsettings" <<'EOF'
#!/bin/bash
key="${!#}"
val=""
case "$key" in
    color-scheme) val="${FAKE_GS_SCHEME:-}" ;;
    accent-color) val="${FAKE_GS_ACCENT:-}" ;;
    gtk-theme) val="${FAKE_GS_GTK_THEME:-}" ;;
esac
[ -n "$val" ] || exit 1
printf "'%s'\n" "$val"
EOF
    chmod +x "$T/stub/gdbus" "$T/stub/gsettings"
}

unit() {   # roda código com as funções do AppRun carregadas (sem abrir janela)
    mkdir -p "$T/css"
    env HOME="$T/home" XDG_DATA_HOME="$T/data" XDG_CONFIG_HOME="$T/home/.config" \
        DISPLAY=:99 WAYLAND_DISPLAY= PATH="$T/stub:$PATH" YTDLP_APP_LIB=1 \
        ZLOG="$ZLOG" ZQ="$ZQ" ZRULES="$ZRULES" UNIT_CSS="$T/css" \
        bash -c '. "$1"; shift; eval "$1"' _ "$T/app/AppRun" "$1"
}

echo "== cores iguais às do tema do Windows"
t_setup
check "mistura de hover" test "$(unit 'zapt_color_blend "#0078d4" "#ffffff" 0.12')" = "#1f88d9"
check "mistura de pressionado" test "$(unit 'zapt_color_blend "#0078d4" "#000000" 0.14')" = "#0067b6"
check "mistura de seleção" test "$(unit 'zapt_color_blend "#0078d4" "#f3f3f3" 0.62')" = "#97c4e7"
check "texto branco sobre acento escuro" test "$(unit 'zapt_color_text "#0078d4"')" = "#ffffff"
check "texto preto sobre acento claro" test "$(unit 'zapt_color_text "#60cdff"')" = "#000000"

echo "== detecção do tema do sistema"
t_setup
make_stubs
check "portal manda: prefer-dark vence gsettings claro" test "$(unit 'export FAKE_PORTAL_SCHEME="(<<uint32 1>>,)" FAKE_GS_SCHEME="prefer-light"; zapt_is_dark && echo dark || echo light')" = dark
check "portal manda: prefer-light vence gsettings escuro" test "$(unit 'export FAKE_PORTAL_SCHEME="(<<uint32 2>>,)" FAKE_GS_SCHEME="prefer-dark"; zapt_is_dark && echo dark || echo light')" = light
check "portal sem resposta: gsettings prefer-dark" test "$(unit 'export FAKE_GS_SCHEME="prefer-dark"; zapt_is_dark && echo dark || echo light')" = dark
check "portal sem resposta: gsettings prefer-light" test "$(unit 'export FAKE_GS_SCHEME="prefer-light"; zapt_is_dark && echo dark || echo light')" = light
check "tema escuro do GTK como reserva" test "$(unit 'export FAKE_GS_SCHEME=default FAKE_GS_GTK_THEME=Yaru-dark; zapt_is_dark && echo dark || echo light')" = dark
check "sem informação nenhuma: claro" test "$(unit 'zapt_is_dark && echo dark || echo light')" = light
check "override ZAPT_UI_DARK" test "$(unit 'export ZAPT_UI_DARK=1; zapt_is_dark && echo dark || echo light')" = dark
check "acento em RGB do portal" test "$(unit 'export FAKE_PORTAL_ACCENT="((0.92941176891326904, 0.35686275362968445, 0.0),)"; zapt_detect_accent')" = "#ed5b00"
check "acento pelo nome do gsettings" test "$(unit 'export FAKE_GS_ACCENT=orange; zapt_detect_accent')" = "#ed5b00"
check "acento do portal inválido cai no gsettings" test "$(unit 'export FAKE_PORTAL_ACCENT="()" FAKE_GS_ACCENT=purple; zapt_detect_accent')" = "#9141ac"
check "override ZAPT_UI_ACCENT aceita nome" test "$(unit 'export ZAPT_UI_ACCENT=red; zapt_detect_accent')" = "#e62d42"
check "override ZAPT_UI_ACCENT aceita hexadecimal" test "$(unit 'export ZAPT_UI_ACCENT="#123abc"; zapt_detect_accent')" = "#123abc"

echo "== geração e validade do CSS"
t_setup
make_stubs
dir_claro="$(unit 'export ZAPT_UI_DARK=0 ZAPT_UI_ACCENT=orange; ui_theme_init; cp "$ZAPT_UI_DIR/gtk-4.0/gtk.css" "$UNIT_CSS/claro4.css"; cp "$ZAPT_UI_DIR/gtk-3.0/gtk.css" "$UNIT_CSS/claro3.css"; printf "%s" "$ZAPT_UI_DIR"')"
check "gerou a pasta temporária" test -n "$dir_claro"
check "a pasta temporária é apagada ao sair" test ! -e "$dir_claro"
check "CSS GTK4: fundo claro do palette" grep -q -- '--window-bg-color: #f3f3f3;' "$T/css/claro4.css"
check "CSS GTK4: acento laranja" grep -q -- '--accent-bg-color: #ed5b00;' "$T/css/claro4.css"
check "CSS GTK4: texto do palette" grep -q -- '--window-fg-color: #1b1b1b;' "$T/css/claro4.css"
check "CSS GTK4: seleção calculada como no Windows" grep -q -- 'background-color: #f1b997;' "$T/css/claro4.css"
check "CSS GTK4: fonte com reservas do sistema" grep -q -- 'Segoe UI Variable Text", "Segoe UI", "Inter", "Noto Sans", "Ubuntu Sans"' "$T/css/claro4.css"
check "CSS GTK4: botões e listas estilizados" grep -q -- 'button.default,' "$T/css/claro4.css"
check "CSS GTK4: colunas estilizadas" grep -q -- 'columnview > header > button' "$T/css/claro4.css"
check "CSS GTK3: fundo claro" grep -q -- '@define-color theme_bg_color #f3f3f3;' "$T/css/claro3.css"
check "CSS GTK3: acento laranja" grep -q -- '#ed5b00' "$T/css/claro3.css"
check "CSS GTK3: fonte com reservas" grep -q -- 'Segoe UI Variable Text' "$T/css/claro3.css"
check "CSS GTK3 sem sintaxe exclusiva do GTK4" bash -c '! grep -qE "var\(|color-mix|:focus-within|:focus-visible|outline-offset" "$1"' _ "$T/css/claro3.css"

unit 'export ZAPT_UI_DARK=1; unset ZAPT_UI_ACCENT; ui_theme_init; cp "$ZAPT_UI_DIR/gtk-4.0/gtk.css" "$UNIT_CSS/escuro4.css"' >/dev/null
check "CSS escuro: fundo e cartão do palette" bash -c 'grep -q -- "--window-bg-color: #202020;" "$1" && grep -q -- "--card-bg-color: #2b2b2b;" "$1"' _ "$T/css/escuro4.css"
check "CSS escuro sem acento: azul claro do Windows" grep -q -- '--accent-bg-color: #60cdff;' "$T/css/escuro4.css"
check "CSS escuro sem acento: texto preto no acento claro" grep -q -- '--accent-fg-color: #000000;' "$T/css/escuro4.css"

unit 'export ZAPT_UI_DARK=0; unset ZAPT_UI_ACCENT; ui_theme_init; cp "$ZAPT_UI_DIR/gtk-4.0/gtk.css" "$UNIT_CSS/padrao4.css"' >/dev/null
check "CSS claro sem acento: azul padrão do Windows" grep -q -- '--accent-bg-color: #0078d4;' "$T/css/padrao4.css"

echo "== isolamento do ~/.config"
t_setup
make_stubs
mkdir -p "$T/home/.config/gtk-4.0" "$T/home/.config/gtk-3.0" "$T/home/.config/dconf"
printf 'USER-CSS\n' >"$T/home/.config/gtk-4.0/gtk.css"
printf 'USER-GTK3-CSS\n' >"$T/home/.config/gtk-3.0/gtk.css"
printf '[Settings]\n' >"$T/home/.config/gtk-4.0/settings.ini"
printf 'file:///tmp\n' >"$T/home/.config/gtk-3.0/bookmarks"
printf 'db\n' >"$T/home/.config/dconf/user"
dir_iso="$(unit 'export ZAPT_UI_DARK=0 ZAPT_UI_ACCENT=blue; ui_theme_init; [ -n "$ZAPT_UI_DIR" ] || exit 1; cp "$ZAPT_UI_DIR/gtk-4.0/gtk.css" "$UNIT_CSS/iso4.css"; [ -L "$ZAPT_UI_DIR/gtk-4.0/settings.ini" ] && [ -L "$ZAPT_UI_DIR/gtk-3.0/bookmarks" ] && [ -L "$ZAPT_UI_DIR/dconf" ] && printf "%s" "$ZAPT_UI_DIR"')"
check "mantém settings.ini, bookmarks e dconf do usuário" test -n "$dir_iso"
check "não carrega o gtk.css antigo do usuário" bash -c '! grep -q USER-CSS "$1"' _ "$T/css/iso4.css"
check "CSS do usuário continua intacto" grep -q USER-CSS "$T/home/.config/gtk-4.0/gtk.css"
check "nenhum arquivo novo no ~/.config do usuário" test "$(find "$T/home/.config" -type f | wc -l)" -eq 5
check "pasta temporária apagada depois do uso" test ! -e "$dir_iso"

echo "== fallback quando não dá para criar a pasta temporária"
t_setup
make_stubs
out_tmp="$(unit 'export TMPDIR=/nao-existe-zapt-tema; ui_theme_init; printf "%s" "$ZAPT_UI_DIR"')"
check "sem pasta temporária o tema é ignorado sem travar" test -z "$out_tmp"

echo "== janelas recebem o tema (zenity 4)"
t_setup
make_stubs
set_links "https://x.test/watch?v=m1"; zrule_basic
RUN_ENV=(ZAPT_UI_DARK=0 ZAPT_UI_ACCENT=orange ZLOG_THEME="$T/tema.css")
run_app --gui-musica
check "todas as janelas receberam gtk.css e gtk-3.css" grep -aq '^TEMA-CSS=1$' "$ZLOG"
check "nenhuma janela ficou sem tema" bash -c '! grep -aq "^TEMA-CSS=0$" "$1"' _ "$ZLOG"
check "CSS GTK4 com acento laranja chegou ao zenity" grep -q -- '--accent-bg-color: #ed5b00;' "$T/tema.css"
check "CSS GTK3 também chegou ao zenity" grep -q -- '#ed5b00' "$T/tema.css.3"
xdirs="$(grep -a '^XDG_CONFIG_HOME=' "$ZLOG" | cut -d= -f2- | sort -u)"
check "todas as janelas usam a mesma pasta temporária de tema" test "$(printf '%s\n' "$xdirs" | grep -c .)" -eq 1
check "a pasta de tema não é o ~/.config do usuário" bash -c '[ -n "$1" ] && [ "${1#"$2"}" = "$1" ]' _ "$xdirs" "$T/home/.config"
check "pasta temporária do tema é apagada ao sair" test ! -e "$xdirs"
check "não cria ~/.config/gtk-4.0" test ! -e "$T/home/.config/gtk-4.0"
check "não cria ~/.config/gtk-3.0" test ! -e "$T/home/.config/gtk-3.0"

echo "== tema automático pelo portal/gsettings dentro do app"
t_setup
make_stubs
set_links "https://x.test/watch?v=m1"; zrule_basic
RUN_ENV=(FAKE_PORTAL_SCHEME='(<<uint32 1>>,)' FAKE_GS_ACCENT='purple' ZLOG_THEME="$T/tema.css")
run_app --gui-musica
check "tema escuro do portal aplicado no CSS" grep -q -- '--window-bg-color: #202020;' "$T/tema.css"
check "acento roxo do gsettings aplicado no CSS" grep -q -- '--accent-bg-color: #9141ac;' "$T/tema.css"
check "texto branco sobre roxo" grep -q -- '--accent-fg-color: #ffffff;' "$T/tema.css"
check "seleção do roxo no fundo escuro" grep -q -- 'background-color: #4b2d55;' "$T/tema.css"

echo "== zenity 3 (GTK3)"
t_setup
make_stubs
set_links "https://x.test/watch?v=m1"; zrule_basic
RUN_ENV=(ZAPT_FAKE_ZENITY_V4=0 ZAPT_UI_DARK=0 ZAPT_UI_ACCENT=blue ZLOG_THEME="$T/tema.css")
run_app --gui-musica
check "zenity 3 também recebe o tema isolado" grep -aq '^TEMA-CSS=1$' "$ZLOG"
check "CSS do zenity 3 é o GTK3" grep -q -- 'theme_selected_bg_color #3584e4' "$T/tema.css.3"

echo "== rótulos pontuais em português"
t_setup
: >"$ZLOG"
mkdir -p "$T/css"
printf 'texto de teste\n' >"$T/css/x.txt"
unit 'UI=gui; ui_info "Oi"' >/dev/null
check "ui_info usa o botão Fechar" grep -aq -- '--ok-label=Fechar' "$ZLOG"
: >"$ZLOG"
unit 'UI=gui; ui_text "Título" "$UNIT_CSS/x.txt"' >/dev/null
check "ui_text usa o botão Fechar" grep -aq -- '--ok-label=Fechar' "$ZLOG"
: >"$ZLOG"; zq "/tmp/video.mp4"
out_file="$(unit 'UI=gui; ui_pick_file' 2>/dev/null)"
check "ui_pick_file devolve o caminho escolhido" test "$out_file" = "/tmp/video.mp4"
check "seletor de arquivo não usa rótulos que o zenity 4 recusa" bash -c '! grep -aq -- "--ok-label\|--cancel-label" "$1"' _ "$ZLOG"
: >"$ZLOG"; zq "/tmp"
out_dir="$(unit 'UI=gui; ui_pick_dir "Escolha a pasta" "/tmp"' 2>/dev/null)"
check "ui_pick_dir devolve a pasta escolhida" test "$out_dir" = "/tmp"
check "seletor de pasta não usa rótulos que o zenity 4 recusa" bash -c '! grep -aq -- "--ok-label\|--cancel-label" "$1"' _ "$ZLOG"

finish
