#!/bin/bash
# shellcheck disable=SC2034  # RUN_ENV é lido por run_app, em tests/lib.sh
# Retry automático: erros passageiros (429) são repetidos (até 3 tentativas); erros definitivos, não.
. "$(dirname "$0")/../lib.sh"

t_setup; set_links "https://x.test/watch?v=r1"; zrule 'Pronto' n; RUN_ENV=(FLAKY_N=2)
run_app --gui-musica
echo "== falha passageira que passa na 3ª tentativa"
check "baixou no fim" has_file "$T/Musica/Titulo r1.mp3"
check "foram 3 tentativas" test "$(dl_calls)" -eq 3

t_setup; set_links "https://x.test/watch?v=r2"; zrule 'Pronto' n; RUN_ENV=(FLAKY_N=9)
run_app --gui-musica
echo "== falha passageira que não passa"
check "desistiu depois de 3 tentativas" test "$(dl_calls)" -eq 3
check "não baixou" no_file "$T/Musica/Titulo r2.mp3"
check "mostrou a janela de erro com a dica" grep -aq 'DICA: erros 403' "$ZERRTXT"

t_setup; set_links "https://x.test/watch?v=r3"; zrule 'Pronto' n; RUN_ENV=(FAKE_FAIL_ID=r3)
run_app --gui-musica
echo "== erro definitivo (vídeo indisponível)"
check "tentou uma vez só" test "$(dl_calls)" -eq 1
check "mostrou a janela de erro" test -s "$ZERRTXT"
finish
