#!/bin/bash
# Conversão de pasta com nomes difíceis: "|", TAB e começando com "-" (auditoria, item 1).
. "$(dirname "$0")/../lib.sh"
t_setup
dir="$T/media"; mkdir -p "$dir"
tab=$'\t'
names=("normal.mkv" "a|b.mkv" "tab${tab}nome.mkv" "-inicio.mkv")
for n in "${names[@]}"; do mk_video "$dir/$n"; done

# respostas: subpastas? n | destino dos vídeos: discord | converter? y | abrir pasta? n
zq n discord y n
run_app --converter-pasta "$dir"

echo "== conversão de pasta com nomes difíceis"
for n in "${names[@]}"; do
    check "gerou a saída de '${n//$tab/<TAB>}'" test -s "$dir/${n%.mkv} (discord).mp4"
done
check "nenhuma opção inválida chegou ao zenity" bash -c '! grep -q "^ERRO-OPCAO" "$1"' _ "$ZLOG"
check "o resumo não lista falhas" bash -c '! grep -q "Falharam" "$1"' _ "$ZLOG"
check "o resumo diz 4 de 4" grep -q "4 de 4 arquivo" "$ZLOG"
check "os originais continuam lá" bash -c 'for f in "$@"; do test -s "$f" || exit 1; done' _ "${names[@]/#/$dir/}"
finish
