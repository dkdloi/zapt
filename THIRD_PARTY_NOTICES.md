# Avisos de terceiros — Zapt

O código do Zapt está sob a licença MIT (veja [`LICENSE`](LICENSE)).

Os pacotes prontos (AppImage e `.deb`) incluem ferramentas de terceiros baixadas no momento do
build. O repositório não guarda esses binários; eles vêm das páginas oficiais abaixo.

| Ferramenta | Licença | Fonte |
| --- | --- | --- |
| yt-dlp | Unlicense | https://github.com/yt-dlp/yt-dlp |
| ffmpeg / ffprobe (build do projeto yt-dlp) | GPL-3.0-or-later | https://github.com/yt-dlp/FFmpeg-Builds e https://ffmpeg.org |
| Deno | MIT | https://github.com/denoland/deno |
| jq | MIT | https://github.com/jqlang/jq |
| appimagetool (usado no build) | MIT | https://github.com/AppImage/appimagetool |
| AppImage runtime (embutido no AppImage) | MIT | https://github.com/AppImage/type2-runtime |

O `zenity`, o `libfuse2` e o `xdg-utils` **não** são embutidos: são dependências do sistema,
instaladas pelo `.deb` ou já presentes na distribuição.

## ffmpeg (GPL)

O AppImage usa o build estático `ffmpeg-master-latest-linux64-gpl` do projeto
[yt-dlp/FFmpeg-Builds](https://github.com/yt-dlp/FFmpeg-Builds). Esse build é distribuído sob a
GNU General Public License, versão 3 ou posterior. O texto completo está em
[`packaging/licenses/GPL-3.0.txt`](packaging/licenses/GPL-3.0.txt) e também em
https://www.gnu.org/licenses/gpl-3.0.txt.

O Zapt não modifica o ffmpeg. O código-fonte correspondente pode ser obtido em:

- https://github.com/yt-dlp/FFmpeg-Builds (scripts de build e patches)
- https://ffmpeg.org/download.html (código oficial)
- https://github.com/FFmpeg/FFmpeg

Se você redistribuir o AppImage ou o `.deb`, mantenha estes avisos e ofereça o código-fonte
correspondente do ffmpeg.

## Isenção

As ferramentas são fornecidas "como estão", sem garantia. O Zapt não se responsabiliza pelo uso
do conteúdo baixado; respeite os termos dos serviços e as leis de direitos autorais.
