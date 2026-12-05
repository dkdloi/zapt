#!/bin/bash
# Preferências: funções pref_* e a memória das últimas escolhas do download.
. "$(dirname "$0")/../lib.sh"
t_setup
P="$T/data/yt-dlp-appimage/prefs"
unit() {   # roda código de shell com as funções do AppRun carregadas (sem abrir nenhuma janela)
    env HOME="$T/home" XDG_DATA_HOME="$T/data" YTDLP_APP_LIB=1 PATH="$T/stub:$PATH" bash -c '. "$1"; shift; eval "$1"' _ "$T/app/AppRun" "$1"
}
echo "== funções pref_*"
check "valor padrão quando a chave não existe" test "$(unit 'pref_get nada padrao')" = padrao
unit 'pref_set cor azul'
check "grava e lê" test "$(unit 'pref_get cor')" = azul
unit 'pref_set cor verde'
check "sobrescreve sem duplicar a chave" test "$(grep -c '^cor=' "$P")" -eq 1 -a "$(unit 'pref_get cor')" = verde
unit 'pref_set co x'
check "chave parecida não se confunde (cor/co)" test "$(unit 'pref_get co')" = x -a "$(unit 'pref_get cor')" = verde
unit 'pref_set multi "a
b"'
check "quebra de linha no valor vira espaço" test "$(unit 'pref_get multi')" = "a b"
unit 'pref_set last_um 1; pref_set last_dois 2; pref_del_prefix last_'
check "apaga por prefixo e preserva o resto" test -z "$(unit 'pref_get last_um')" -a "$(unit 'pref_get cor')" = verde

echo "== memória das últimas escolhas"
t_setup; P="$T/data/yt-dlp-appimage/prefs"
set_links "https://x.test/watch?v=pf1"; zrule 'Pronto' n
zrule 'qualidade \(mp3\)' 128
run_app --gui-musica
check "baixou com 128K" dl_has "--audio-quality 128K"
check "guardou a qualidade" grep -q '^last_audio_q=128$' "$P"
check "guardou o formato" grep -q '^last_audio_fmt=mp3$' "$P"
: >"$FAKE_LOG"; : >"$ZRULES"; zrule 'Pronto' n
set_links "https://x.test/watch?v=pf2"
run_app --gui-musica
check "na vez seguinte, sem escolher, repete 128K" dl_has "--audio-quality 128K"
finish
