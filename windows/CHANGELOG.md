# Windows

## 2026.12.19
- **Ícone do Zapt nas janelas:** a janela principal, a janela de progresso, a
  barra de tarefas e o Alt+Tab agora mostram o ícone do Zapt; antes o Tkinter
  usava o ícone padrão dele. O ícone vai embutido no executável, sem depender
  de nenhum arquivo ao lado.

## 2026.12.13.1
- Interface refeita no estilo WinUI (Windows 11): menu lateral no lugar das
  abas, cartões com borda, tipografia Segoe UI Variable, ícones do Segoe
  Fluent Icons (quando existir) e botão principal na cor de destaque.
- Tema claro, escuro ou "seguir o sistema" nas Preferências (vale ao reiniciar).
  O app lê o tema e a cor de destaque do Windows; no Windows 11 a janela ganha
  cantos arredondados e, no tema escuro, barra de título escura.
- A janela de progresso do primeiro download também segue o tema.

## 2026.12.13
- Na primeira abertura, o app agora baixa o yt-dlp e o ffmpeg sozinho, com uma
  janela de progresso, em vez de só na hora do primeiro download/conversão.
- Aviso de versão nova do yt-dlp, com opção de atualizar na hora (paridade com
  o app Linux). A consulta usa a página do release e não gasta a cota da API.
- Aviso de versão nova do próprio Zapt: lê o feed dos releases do GitHub
  (inclui as pré-versões `windows-*`), no máximo a cada 12 horas, e abre a
  página da versão nova para baixar o instalador. A aba Sobre ganhou o botão
  "Verificar atualizações" e as Preferências ganharam o aviso correspondente.
- A verificação manual (aba Sobre e `--verificar-atualizacoes`) agora avisa
  quando não conseguiu consultar o GitHub, em vez de dizer que o app já está
  na versão mais recente.

## 2026.12.12.1
- Quando a API do GitHub recusa a consulta por limite de uso (`HTTP 403` ou
  `429`, "rate limit exceeded"), o app agora descobre a versão e o SHA-256 do
  arquivo pela página do release e continua a primeira execução normalmente.
  A API anônima só aceita 60 consultas por hora por IP, e um IP compartilhado
  (rede da empresa, VM atrás do NAT) pode chegar no limite sem o usuário saber.

## 2026.12.12
- Corrigido o erro de certificado ao consultar os releases do GitHub em Windows
  sem as raízes novas (`unable to get local issuer certificate`). O app agora
  leva o pacote de certificados públicos do `certifi` junto com o `.exe` e soma
  essas raízes às do Windows. Sem isso, a primeira execução não baixava o
  yt-dlp nem o ffmpeg em uma VM/instalação com o repositório de raízes antigo.

## 2026.12.11
- No Wine, quando o `yt-dlp.exe` oficial falha na validação de segurança do
  PyInstaller, o app agora explica o motivo em vez de mostrar o erro cru.
- README ganhou a seção "Testando no Wine", com o yt-dlp 2026.10.26 e
  `ZAPT_NO_DOWNLOAD=1` para testar interface, fila e conversão.

## 2026.12.07
- Início do port para Windows em Python + Tkinter, separado do AppImage de Linux.
- Núcleo: preferências, ferramentas com conferência de SHA-256, yt-dlp (música/vídeo,
  playlists, legendas do autor, cookies), conversão com presets, pasta, recorte,
  normalização e corte de silêncio, fila retomável e histórico.
- Interface com abas e linha de comando.
- Workflow `windows.yml` monta `.exe` portátil, `.exe` de linha de comando e
  instalador Inno Setup; release fica como rascunho de pré-release.
- Ainda não testado em Windows real.
