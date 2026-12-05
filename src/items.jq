# Entrada: JSON de um link (vídeo ou playlist, lido com --flat-playlist). Variável: $u = link original.
# Saída: uma linha por item, separada por tab:  url  título  duração(s)  pasta
# "pasta" é o nome da playlist (próprio para nome de pasta) ou "-" quando o item é um link solto.
def clean: gsub("[\\x01-\\x1f]"; " ");
if (._type // "video") == "playlist" then
    ((.title // "playlist") | tostring | clean | gsub("[/\\\\:*?\"<>|]"; "_") | gsub("^[. ]+"; "") | .[0:80]) as $g
    | (if $g == "" then "playlist" else $g end) as $g
    | (.entries // [])[]
    | select(. != null)
    | [ (.url // .webpage_url // "-"),
        ((.title // "sem título") | tostring | clean),
        ((.duration // 0) | tonumber? // 0 | tostring),
        $g ]
    | @tsv
else
    [ $u,
      ((.title // "sem título") | tostring | clean),
      ((.duration // 0) | tonumber? // 0 | tostring),
      "-" ]
    | @tsv
end
