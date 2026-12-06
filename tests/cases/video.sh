#!/bin/bash
# shellcheck disable=SC2034  # RUN_ENV é lido por run_app, em tests/lib.sh
# Vídeo: sem legendas, com legenda do autor, só legenda automática (ignorada) e legenda com erro 429.
. "$(dirname "$0")/../lib.sh"
subs_rules() { zrule 'Como guardar as legendas' file; zrule 'Quer legendas junto' pt; zrule_basic; }

t_setup; set_links "https://x.test/watch?v=v1"; zrule_basic
run_app --gui-video
echo "== vídeo sem legendas"
check "baixou o vídeo na pasta de vídeos" has_file "$T/Videos/Titulo v1.mp4"
check "não pediu legendas" bash -c '! grep -a "^CALL" "$1" | grep -aq -- "--write-subs"' _ "$FAKE_LOG"
check "pediu mesclar em mp4" dl_has "--merge-output-format mp4"

t_setup; set_links "https://x.test/watch?v=v2"; subs_rules; RUN_ENV=(FAKE_SUBS=manual)
run_app --gui-video
echo "== vídeo com legenda do autor"
check "baixou o vídeo" has_file "$T/Videos/Titulo v2.mp4"
check "pediu a legenda em português" dl_has "--write-subs"
check "só do idioma escolhido" dl_has "--sub-langs pt.*"
check "gerou o arquivo de legenda" has_file "$T/Videos/Titulo v2.pt-BR.srt"

t_setup; set_links "https://x.test/watch?v=v3"; subs_rules; RUN_ENV=(FAKE_SUBS=auto)
run_app --gui-video
echo "== vídeo só com legenda automática (ignorada)"
check "baixou o vídeo" has_file "$T/Videos/Titulo v3.mp4"
check "não pediu legenda automática" bash -c '! grep -a "^CALL" "$1" | grep -aq -- "--write-subs\|--write-auto-subs"' _ "$FAKE_LOG"

t_setup; set_links "https://x.test/watch?v=v4"; subs_rules; RUN_ENV=(FAKE_SUBS=manual FAKE_SUBS429=1)
run_app --gui-video
echo "== erro 429 nas legendas: vai direto para o vídeo sem legendas"
check "baixou o vídeo mesmo assim" has_file "$T/Videos/Titulo v4.mp4"
check "fez só 2 tentativas (com legendas e sem legendas)" test "$(dl_calls)" -eq 2
check "a 1ª pediu legendas e a 2ª não" bash -c 'a=$(grep -a "^CALL" "$1" | grep -a -- "--print-to-file"); n() { printf "%s\n" "$a" | sed -n "$1p" | grep -c -- --write-subs; }; [ "$(n 1)" = 1 ] && [ "$(n 2)" = 0 ]' _ "$FAKE_LOG"
check "a 2ª tentativa usou o mesmo formato (não gastou o plano B de formato)" bash -c 'a=$(grep -a "^CALL" "$1" | grep -a -- "--print-to-file"); [ "$(printf "%s\n" "$a" | grep -c -- "-f 136+140")" = 2 ] && ! printf "%s\n" "$a" | grep -q -- "136+ba"' _ "$FAKE_LOG"
check "avisou que as legendas foram perdidas" grep -aq 'consegui as legendas' "$ZLOG"

t_setup; set_links "https://x.test/watch?v=v5"; subs_rules; RUN_ENV=(FAKE_FAIL_PRIMARY=1)
run_app --gui-video
echo "== falha que NÃO é de legenda: o plano B de formato continua valendo"
check "baixou o vídeo" has_file "$T/Videos/Titulo v5.mp4"
check "fez 2 tentativas" test "$(dl_calls)" -eq 2
check "a 2ª usou o formato do plano B" bash -c 'grep -a "^CALL" "$1" | grep -a -- "--print-to-file" | sed -n 2p | grep -q -- "-f 136+ba"' _ "$FAKE_LOG"
finish
