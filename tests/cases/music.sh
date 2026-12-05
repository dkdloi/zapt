#!/bin/bash
# Música: um link, formato e qualidade padrão (MP3 192), confirmação e resumo.
. "$(dirname "$0")/../lib.sh"
t_setup
set_links "https://x.test/watch?v=m1"; zrule 'Pronto' n
run_app --gui-musica
echo "== música (MP3)"
check "baixou o arquivo na pasta de músicas" has_file "$T/Musica/Titulo m1.mp3"
check "pediu só o áudio em MP3 192K" dl_has "-x --audio-format mp3 --audio-quality 192K"
check "usou a pasta de músicas" dl_has "-P $T/Musica"
check "usou o modelo de nome em bytes" dl_has "-o %(title).190B.%(ext)s"
check "baixou uma vez só" test "$(dl_calls)" -eq 1
check "mostrou o resumo 'Pronto!'" grep -aq 'Pronto!' "$ZLOG"
check "anotou o histórico de tamanhos" has_file "$T/data/yt-dlp-appimage/estimativas.log"
finish
