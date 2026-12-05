#!/usr/bin/env bash
# Roda todos os testes: bash tests/run.sh   (precisa de ffmpeg com libx264, ffprobe e jq)
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 1
rc=0
for t in tests/cases/*.sh; do
    echo "### $t"
    bash "$t" || rc=1
done
[ "$rc" -eq 0 ] && echo "TUDO OK" || echo "HÁ FALHAS"
exit "$rc"
