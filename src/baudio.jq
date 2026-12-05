# Melhor áudio original disponível (sem reconverter).
# Uso: jq -r -f baudio.jq info.json
# Saída (uma linha, ou nada se o site não tem áudio separado):
#   id|extensão|kbps|codec|bytes

# Mesma ideia do yt-dlp: primeiro a faixa de áudio ORIGINAL (language_preference maior;
# dublagens vêm abaixo), depois a que não é versão "DRC" (volume comprimido), depois a de
# maior taxa de bits. Em empate, a primeira da lista.
def arank: [ (.language_preference // -1), (((.format_id // "") | test("drc")) | not), (.abr // .tbr // 0) ];

(.duration // 0) as $dur
| [ (.formats // [])[]
    | select(.vcodec == "none" and ((.acodec // "x") != "none")) ]
| to_entries
| sort_by([(.value | arank), -.key])
| last
| select(. != null)
| .value
| (.filesize // .filesize_approx
   // (if ((.tbr // 0) > 0 and $dur > 0) then (.tbr * 125 * $dur) else null end)) as $sz
| [ .format_id,
    .ext,
    ((.abr // .tbr // 0) | floor),
    (.acodec // ""),
    (if $sz == null then "" else ($sz | floor) end) ]
| join("|")
