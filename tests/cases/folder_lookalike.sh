#!/bin/bash
# "a|b.mkv" e "a¦b.mkv" aparecem com os nomes reais (diferentes) na lista, e a seleção volta por ÍNDICE,
# não pelo texto: escolher um não mexe no outro.
. "$(dirname "$0")/../lib.sh"
t_setup
rules() { : >"$ZRULES"; zrule 'Incluir tamb' n; zrule 'Para onde v' discord; zrule 'Converter [0-9]' y; zrule 'Pronto' n; }
dir="$T/media"; mkdir -p "$dir"
mk_video "$dir/a|b.mkv"; mk_video "$dir/a¦b.mkv"

echo "== a lista mostra os dois nomes reais, diferentes um do outro, com ids diferentes"
rules
zcheck 1          # só o 2º da lista (a ordem é a dos bytes: "a|b" vem antes de "a¦b")
run_app --converter-pasta "$dir"
rows="$(grep -a '^list:check' "$ZLOG" | grep -ao 'TRUE.*')"
check "a lista tem 2 linhas (TRUE = marcada)" test "$(printf '%s' "$rows" | grep -o 'TRUE' | wc -l)" -eq 2
# no log o bash escreve o "|" como "\|" (printf %q)
check "a linha 0 mostra o nome real 'a|b.mkv' (com |)" bash -c 'printf "%s" "$1" | grep -qF "TRUE 0 a\\|b.mkv"' _ "$rows"
check "a linha 1 mostra 'a¦b.mkv' (com ¦)" bash -c 'printf "%s" "$1" | grep -qF "TRUE 1 a¦b.mkv"' _ "$rows"
check "os dois textos são diferentes" bash -c 'a=$(printf "%s" "$1" | grep -oF "a\\|b.mkv" | head -1); b=$(printf "%s" "$1" | grep -oF "a¦b.mkv" | head -1); [ -n "$a" ] && [ -n "$b" ] && [ "$a" != "$b" ]' _ "$rows"
check "nenhum \x1f (separador interno) vazou para a janela" bash -c '! printf "%s" "$1" | grep -qa $'"'"'\x1f'"'"'' _ "$rows"

echo "== escolher só o id 1 converte só o 'a¦b'"
check "converteu o 'a¦b.mkv'" has_file "$dir/a¦b (discord).mp4"
check "não converteu o 'a|b.mkv'" no_file "$dir/a|b (discord).mp4"
check "os dois originais continuam lá" bash -c 'test -s "$1/a|b.mkv" && test -s "$1/a¦b.mkv"' _ "$dir"

echo "== escolher os dois converte cada um para a sua saída"
rm -f "$dir"/*discord*; rules; : >"$ZLOG"; rm -f "$ZCHECK"
run_app --converter-pasta "$dir"
check "saída do 'a|b'" has_file "$dir/a|b (discord).mp4"
check "saída do 'a¦b'" has_file "$dir/a¦b (discord).mp4"
check "resumo: 2 de 2" grep -aq '2 de 2 arquivo' "$ZLOG"
finish
