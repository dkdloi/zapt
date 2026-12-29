# Changelog

O número da versão é a data (`ano.mês.dia`). O arquivo `VERSION` guarda a versão mais recente;
o Zapt confere esse arquivo de vez em quando e avisa quando há uma nova.

## 2026.12.28
- **Janelas com visual parecido com o Windows 11 (WinUI/Fluent):** o Zapt agora aplica
  um tema próprio às janelas do `zenity`, com a mesma paleta do app do Windows (fundo,
  cartões, bordas, textos e botões), cantos arredondados, fonte no estilo Segoe UI com
  reservas do sistema e botão principal na cor de destaque. O tema segue automaticamente
  o modo claro/escuro e a cor de destaque do sistema (portal do GNOME e `gsettings`); se
  não conseguir descobrir, usa o modo claro e o azul padrão do Windows. Funciona com o
  `zenity` 4 (GTK4) e, como melhor esforço, com o `zenity` 3 (GTK3). O CSS fica numa
  pasta temporária usada só pelo `zenity`, sem alterar o `~/.config/gtk-*` nem as
  preferências do usuário; se não for possível criar o tema, as janelas abrem como antes.
  Os diálogos de informação e de texto longo passam a usar o botão "Fechar".

## 2026.12.20
- **Volta a abrir com o zenity 4 (GTK4) e no Wayland:** o zenity 4.2, que vem em
  atualizações recentes do sistema, retirou as opções `--class`/`--name` e recusava a
  janela com "opção não disponível"; o app passava essas opções sempre e fechava na hora
  em que era aberto. Agora o app detecta o que o zenity instalado aceita: no zenity 4 as
  janelas continuam se identificando como `zapt` pelo nome do processo, o ícone vai por
  `--icon` e, em sessões Wayland com XWayland, o zenity roda no X11 para o ícone aparecer
  na barra de tarefas mesmo sem atalho instalado. No zenity 3 nada muda.

## 2026.12.19.2
- **Ícone das janelas em 128x128:** a janela agora usa uma cópia 128x128 do ícone para o
  `zenity`. O PNG de 256 que o app já trazia estoura o limite de um pedido do servidor X; o
  `zenity`/GTK não conseguia definir `_NET_WM_ICON` e em alguns ambientes a janela ficava sem
  ícone na barra de tarefas e no Alt+Tab. A versão fixa só vale para builds novos (releases a
  partir da 2026.12.19.2).

## 2026.12.19.1
- **Ícone do Zapt nas janelas:** as janelas do app agora mostram o ícone do Zapt na barra
  de tarefas, no Alt+Tab e na barra de título (antes o sistema via as janelas como sendo do
  `zenity`, que só desenha a interface, e mostrava o ícone genérico dele). O atalho na área
  de trabalho continua com o ícone certo. Os atalhos criados pelo app também passam a declarar
  a classe da janela (`StartupWMClass=zapt`) para o sistema associar a janela aberta ao Zapt.

## 2026.12.19
- **Várias janelas do Zapt ao mesmo tempo:** as preferências, o histórico de tamanhos e a fila de
  downloads pendente agora são gravados com segurança quando você abre vários arquivos de uma vez
  (por exemplo, "Abrir com" em vários arquivos no gerenciador de arquivos). Antes, uma janela podia
  apagar a gravação da outra; agora nenhuma alteração se perde e os arquivos não ficam corrompidos.
  Em sistemas sem a ferramenta `flock`, o app continua funcionando normalmente.

## 2026.12.06.1
- **Gear Lever reconhece a origem sozinho:** o AppImage agora traz embutido o endereço de atualização do
  GitHub (`gh-releases-zsync|dkdloi|zapt|latest|Zapt-*-x86_64.AppImage.zsync`). Quem adiciona o AppImage
  no Gear Lever não precisa mais preencher repositório e nome do arquivo à mão.
- O release passa a publicar também o arquivo `.zsync`; é dele que o Gear Lever lê a identificação da
  versão para saber se há uma nova.
- Nenhuma mudança no comportamento do app em si.

## 2026.12.06
- **AppImage e .deb prontos:** a Action de release monta os dois a cada tag `v...` e anexa na página de Releases. Quem quiser só baixar e clicar não precisa mais rodar o script no terminal.
- **`.deb`:** instala o Zapt no menu de aplicativos, com ícone, atalhos e os avisos de licença. O AppImage continua disponível para quem prefere não instalar.
- **Licenças:** os pacotes prontos trazem `THIRD_PARTY_NOTICES.md` e o texto da GPL do ffmpeg.
- Nenhuma mudança no comportamento do app.

## 2026.12.05.1
- Legenda com erro 429: o Zapt agora vai direto para o vídeo sem legendas, sem antes repetir o download com o formato alternativo. Uma tentativa a menos ao YouTube, que já está limitando os pedidos.
- Conversão de pasta: a lista mostra o nome real do arquivo, inclusive quando tem `|` (antes aparecia `¦`).

## 2026.12.05
- Corrige a conversão de pasta com arquivos cujo nome tem `|`: o caminho era cortado no `|`, o arquivo era tratado como música ou falhava. Agora os nomes ficam em arrays e a lista só troca `|` por `¦` na tela.
- Nomes com TAB ou começando com `-` também passam: na lista, o `-` ganha um `./` na frente para o zenity não tomar o nome por uma opção.
- Novo: pasta `tests/` com testes automáticos e uma GitHub Action (`.github/workflows/tests.yml`). Código-fonte em `src/` e `build.sh` para gerar o script.

## 2026.10.31.2
- Corrige o erro "File name too long" em vídeos cujo título tem letras especiais (negrito matemático, emojis etc.): o limite do Linux é de 255 *bytes* por nome, e essas letras ocupam 4 bytes cada. Agora os nomes são cortados por bytes.
- Se mesmo assim o nome ficar comprido demais, o Zapt tenta de novo sozinho com um nome curto (título cortado + id do vídeo).

## 2026.10.31.1

- **Correção**: a conversão para Discord/WhatsApp falhava com o ffmpeg mais recente ("Error reading log file
  ... for pass-2 encoding"), porque o modo de 2 passadas passou a valer também para o áudio.

## 2026.10.31

- **Correção**: o script de montagem voltou a gerar o AppImage com o `appimagetool` mais novo, que passou a
  exigir ícone em PNG (o erro era ".DirIcon is an SVG image").

## 2026.10.23

- **Cookies do navegador** para vídeos com restrição de idade, só para membros ou com verificação do YouTube
  (Firefox, Chrome, Chromium, Brave, Edge, Vivaldi, Opera). O Zapt oferece sozinho quando o erro pede login.
- **Pastas de destino** separadas para música e vídeo, ou perguntar a pasta a cada download.
- **Nome dos arquivos** configurável: Título, Artista - Título, Canal - Título, Data - Título.
- **Música**: opção de limpar o título ("(Official Video)", "[Lyrics]"...) e separar artista e título.
- **Conversão de áudio**: normalizar o volume e/ou cortar o silêncio do começo e do fim.
- **Converter uma pasta inteira** (com ou sem subpastas), escolhendo quais arquivos entram.
- **Aviso de versão nova do Zapt** (e número de versão no "Sobre" e no relatório de erro).

## 2026.10.22

- **Relatório de erro** com botão "Copiar relatório".
- **Tenta de novo sozinho** em erros passageiros (403, 429, rede).
- **Retoma a fila** de playlist interrompida ou com erro.
- Legendas só do autor (as automáticas são ignoradas para evitar o erro 429).
- Cache de downloads no script de montagem (`~/.cache/zapt`).

## Antes

- Playlists e fila de downloads, recorte de trecho, comparação do tamanho estimado com o real,
  legendas, preferências, aviso de versão do yt-dlp, aceleração por hardware (VAAPI),
  "Abrir com" no gerenciador de arquivos.
