#!/bin/bash
# Concorrência entre instâncias do Zapt nos arquivos de estado:
# preferências, histórico de tamanhos e fila pendente.
. "$(dirname "$0")/../lib.sh"

# Roda um trecho com as funções do AppRun carregadas (YTDLP_APP_LIB=1), sem abrir janela.
unit() {
    env HOME="$T/home" XDG_DATA_HOME="$T/data" YTDLP_APP_LIB=1 PATH="$T/stub:$PATH" \
        bash -c '. "$1"; shift; eval "$1"' _ "$T/app/AppRun" "$1"
}

# Inicia um processo em segundo plano que espera a barreira ($1) antes de rodar o código ($2).
lib_bg() {
    env HOME="$T/home" XDG_DATA_HOME="$T/data" YTDLP_APP_LIB=1 PATH="$T/stub:$PATH" \
        bash -c '. "$1"; : >"$2/$$.ready"; while [ ! -e "$2/go" ]; do :; done; eval "$3"' \
        _ "$T/app/AppRun" "$1" "$2" &
}

# Espera $2 processos ficarem prontos em $1, solta a barreira e espera todos terminarem.
barrier() {
    local i n
    mkdir -p "$1"
    for ((i = 0; i < 1000; i++)); do
        n="$(find "$1" -maxdepth 1 -name '*.ready' 2>/dev/null | wc -l)"
        [ "$n" -ge "$2" ] && break
        sleep 0.01
    done
    : >"$1/go"
    wait
}

echo "== preferências: 20 processos gravando chaves diferentes ao mesmo tempo"
t_setup
P="$T/data/yt-dlp-appimage/prefs"
B="$T/bar-prefs"
for i in $(seq 1 20); do
    lib_bg "$B" "pref_set chave$i valor$i"
done
barrier "$B" 20
check "as 20 chaves existem com o valor certo" bash -c 'for i in $(seq 1 20); do grep -qx "chave$i=valor$i" "$1" || exit 1; done' _ "$P"
check "pref_get lê um dos valores gravados" test "$(unit 'pref_get chave17')" = valor17
check "nenhuma chave duplicada" bash -c '! cut -d= -f1 "$1" | sort | uniq -d | grep -q .' _ "$P"
check "nenhuma linha quebrada" bash -c '! grep -avE "^[a-z0-9_]+=[A-Za-z0-9_]+$" "$1" | grep -q .' _ "$P"
check "o arquivo tem as 22 linhas esperadas (2 iniciais + 20)" test "$(wc -l <"$P")" -eq 22

echo "== histórico: 20 chamadas simultâneas de record_size perto da rotação"
t_setup
H="$T/data/yt-dlp-appimage/estimativas.log"
B="$T/bar-hist"
for i in $(seq 1 495); do
    printf '2026-01-01 00:00|musica|antigo%03d|1000|900|+0.0\n' "$i"
done >"$H"
for i in $(seq 1 20); do
    lib_bg "$B" "record_size musica hst$i 1000 900"
done
barrier "$B" 20
check "nenhum dos 20 registros simultâneos foi perdido" bash -c 'for i in $(seq 1 20); do grep -qF "|hst$i|" "$1" || exit 1; done' _ "$H"
check "todas as linhas do histórico têm 6 campos" awk -F'|' 'NF != 6 { bad = 1 } END { exit bad }' "$H"
check "o histórico fica com no máximo 500 linhas" test "$(wc -l <"$H")" -le 500

echo "== fila: duas instâncias gravando a fila pendente ao mesmo tempo"
t_setup
QF="$T/data/yt-dlp-appimage/fila-pendente.sh"
qcode() {   # $1 = A|B, $2 = host, $3 = qtd, $4 = pasta de destino
    local label="Lista A" pref="A "
    if [ "$1" = B ]; then label="Lista B"; pref="B bem maior "; fi
    printf 'QMODE=musica; DEST=%q; SEL_LABEL=%q; YARGS=(--no-playlist -x); QSEL=(); ITEM_URL=(); ITEM_TITLE=(); ITEM_GROUP=(); for ((i = 0; i < %d; i++)); do QSEL+=("$i"); ITEM_URL+=("https://%s/$i"); ITEM_TITLE+=("%s$i"); ITEM_GROUP+=(""); done; queue_save_pending %q' \
        "$4" "$label" "$3" "$2" "$pref" "$T/nao-existe"
}
qload() {   # $1 = arquivo da fila: precisa ter um conjunto coerente de A ou B (80 itens)
    bash -c '
        . "$1" || exit 1
        case "$Q_LABEL" in
            "Lista A") host=a.test; pref="A " ;;
            "Lista B") host=servidor-b.exemplo.test; pref="B bem maior " ;;
            *) exit 1 ;;
        esac
        n=80
        [ "${#Q_URL[@]}" -eq "$n" ] || exit 1
        [ "${#Q_TITLE[@]}" -eq "$n" ] || exit 1
        [ "${#Q_GROUP[@]}" -eq "$n" ] || exit 1
        [ "${#Q_YARGS[@]}" -eq 2 ] || exit 1
        [ "${Q_YARGS[*]}" = "--no-playlist -x" ] || exit 1
        [ -n "$Q_DEST" ] || exit 1
        for ((i = 0; i < n; i++)); do
            [ "${Q_URL[$i]}" = "https://$host/$i" ] || exit 1
            [ "${Q_TITLE[$i]}" = "$pref$i" ] || exit 1
            [ -z "${Q_GROUP[$i]}" ] || exit 1
        done
    ' _ "$1"
}
for r in $(seq 1 10); do
    rm -f "$QF"
    B="$T/bar-q$r"
    lib_bg "$B" "$(qcode A a.test 80 "$T/A")"
    lib_bg "$B" "$(qcode B servidor-b.exemplo.test 80 "$T/B")"
    barrier "$B" 2
    check "ronda $r: a fila final é um script bash válido" test -s "$QF" -a "$(bash -n "$QF" 2>&1)" = ""
    check "ronda $r: a fila carrega com um conjunto coerente de uma instância" qload "$QF"
done

finish
