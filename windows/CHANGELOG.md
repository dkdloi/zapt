# Windows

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
