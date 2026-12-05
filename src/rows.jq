# Opções de qualidade de vídeo para um contêiner.
# Uso: jq -r --arg cont mp4|mkv|webm -f rows.jq info.json
# Saída, uma linha por qualidade (a mais alta primeiro):
#   altura|rótulo|bytes|id_video|id_audio
# "bytes" vem vazio quando o site não informa tamanho nem taxa de bits.
# "id_audio" vem vazio quando o formato de vídeo já traz o som junto.

def fsize($dur):
  (.filesize // .filesize_approx //
   (if ((.tbr // 0) > 0 and $dur > 0) then (.tbr * 125 * $dur) else null end));

# taxa de bits só do vídeo (tira a parte do áudio nos formatos combinados)
def vbr_eff:
  (.vbr // ((.tbr // 0) - (if (.acodec // "x") != "none" then (.abr // 96) else 0 end)));

# na mesma resolução, prefere VP9 (eficiente e tocável), depois AV1, depois H.264
def codec_rank:
  ((.vcodec // "") | if test("^vp0?9") then 3 elif test("^av01") then 2 else 1 end);

# MP4 só com vídeo compatível (H.264); AV1 e VP9 ficam para MKV/WEBM
def ok_video($c):
  if $c == "mp4" then
    (.ext == "mp4" and (((.vcodec // "") | test("^(av01|vp0?9)")) | not))
  elif $c == "webm" then (.ext == "webm")
  else true end;

# áudio: faixa ORIGINAL primeiro (como o yt-dlp; dublagens têm language_preference menor),
# sem versões "DRC", depois maior taxa de bits; em empate, a primeira da lista
def arank: [ (.language_preference // -1), (((.format_id // "") | test("drc")) | not), (.abr // .tbr // 0) ];

def ok_audio($c):
  if $c == "mp4" then (.ext == "m4a")
  elif $c == "webm" then (.ext == "webm")
  else true end;

(.duration // 0) as $dur
| (.formats // []) as $f
| ($f | map(select(.vcodec != "none" and ((.height // 0) > 0) and ok_video($cont)))) as $vids
| ($f | map(select(.vcodec == "none" and ((.acodec // "x") != "none") and ok_audio($cont)))
      | to_entries | sort_by([(.value | arank), -.key]) | last | .value) as $a
| $vids
| group_by([.height, ((.fps // 30) >= 50)])
| map(sort_by([codec_rank, vbr_eff]) | last)
| map(
    . as $v
    | (if ((.acodec // "x") == "none") then $a else null end) as $aud
    | select(((.acodec // "x") != "none") or ($aud != null))
    | ($v | fsize($dur)) as $vsz
    | (if $aud then ($aud | fsize($dur)) else 0 end) as $asz
    | { h: $v.height,
        hi: (($v.fps // 30) >= 50),
        v: $v.format_id,
        a: ($aud.format_id // ""),
        size: (if ($vsz != null and $asz != null) then (($vsz + $asz) | floor) else null end) }
  )
| sort_by(-.h, (if .hi then 0 else 1 end))
| .[]
| [ .h, ("\(.h)p" + (if .hi then "60" else "" end)), (.size // ""), .v, .a ]
| join("|")
