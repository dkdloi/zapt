#!/bin/bash
# shellcheck disable=SC2034  # RUN_ENV é lido por run_app, em tests/lib.sh
# Playlist de 3 faixas; a 2ª falha. A fila pendente guarda só ela e a retomada baixa o que faltou.
. "$(dirname "$0")/../lib.sh"
Q() { echo "$T/data/yt-dlp-appimage/fila-pendente.sh"; }
P() { echo "$T/Musica/Lista Teste/Titulo $1.mp3"; }

t_setup; set_links "https://x.test/playlist?list=PL1"; zrule 'Pronto' n; RUN_ENV=(FAKE_FAIL_ID=p2)
run_app --gui-musica
echo "== playlist com uma faixa que falha"
check "baixou a faixa 1 (em subpasta com o nome da lista)" has_file "$(P p1)"
check "baixou a faixa 3" has_file "$(P p3)"
check "não baixou a faixa 2" no_file "$(P p2)"
check "guardou a fila pendente" has_file "$(Q)"
check "a fila tem só a faixa 2" bash -c 'grep -q "v=p2" "$1" && ! grep -q "v=p1\|v=p3" "$1"' _ "$(Q)"
check "o resumo avisa 1 falha" grep -aq 'Pronto! 2 de 3' "$ZLOG"
check "o app já tinha tentado a faixa que falha só uma vez (erro definitivo não repete)" test "$(grep -a '^CALL' "$FAKE_LOG" | grep -a -- '--print-to-file' | grep -ac 'v=p2')" -eq 1

echo "== retomada da fila"
rm -f "$ZTEXT"; : >"$FAKE_LOG"; : >"$ZLOG"; : >"$ZRULES"
zrule 'Ficou uma fila' continuar; zrule 'Pronto' n; RUN_ENV=()
run_app --gui-musica
check "baixou a faixa 2" has_file "$(P p2)"
check "só baixou a que faltava" test "$(dl_calls)" -eq 1
check "apagou a fila pendente" no_file "$(Q)"

echo "== descartar a fila"
t_setup; set_links "https://x.test/playlist?list=PL1"; zrule 'Pronto' n; RUN_ENV=(FAKE_FAIL_ID=p2)
run_app --gui-musica
rm -f "$ZTEXT"; : >"$FAKE_LOG"; : >"$ZRULES"; zrule 'Ficou uma fila' descartar; RUN_ENV=()
run_app --gui-musica
check "descartou a fila" no_file "$(Q)"
check "não baixou nada" test "$(dl_calls)" -eq 0
finish
