# Windows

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
