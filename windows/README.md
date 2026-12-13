# Zapt para Windows

Versão independente do AppImage de Linux: Python + Tkinter, com yt-dlp e ffmpeg
baixados do GitHub na primeira execução.

**Estado:** em teste. Já baixou ferramentas e vídeo em um Windows real (VM
WinBoat, 2026.12.12); conversão, caminhos longos e permissões ainda não foram
exercitados lá. Não publique como versão estável antes desse teste.

## O que já existe

- Janela no estilo WinUI (Windows 11), com menu lateral **Baixar**,
  **Converter**, **Fila**, **Preferências** e **Sobre**. Tema claro, escuro ou
  "seguir o sistema" (aplicado ao reiniciar), lendo o tema e a cor de destaque
  do Windows.
- Linha de comando (`zapt-cli.exe` ou `python zapt_cli.py`):
  `--musica`, `--video`, `--converter`, `--converter-pasta`, `--fila`,
  `--retomar`, `--version`/`--versao`, `--sobre`, `--atualizar-ferramentas`,
  `--verificar-atualizacoes`.
  Um caminho solto (arquivo ou pasta) também abre a conversão, o que ajuda em
  "Abrir com" e em atalhos.
- Música em MP3 (320/192/128 ou melhor) e vídeo em MP4 (melhor/1080p/720p/480p/360p).
- Playlists, fila retomável (o "Retomar" tenta de novo, uma vez, os itens que
  falharam), legendas do autor (nunca automáticas), cookies do navegador.
- Presets de conversão (Discord, WhatsApp, X/Twitter, Instagram, MP3 e M4A).
- Conversão de pasta, normalização de volume, corte de silêncio e recorte.
- Ferramentas conferidas por SHA-256 (pelo digest da API do GitHub ou pelo
  arquivo de checksums do release, quando a API está no limite de consultas).
- Na primeira abertura, baixa yt-dlp e ffmpeg sozinho, com janela de progresso.
- Aviso de versão nova do yt-dlp (com opção de atualizar na hora) e do próprio
  Zapt (abre a página do release `windows-*` para baixar o instalador). A
  consulta é feita no máximo a cada 12 horas e pode ser desligada nas
  Preferências.
- Preferências em JSON gravadas de forma atômica.

## O que falta para paridade com o Linux

- Comparação de tamanho/histórico na interface (o histórico já é gravado).
- Atalho/"Abrir com" no Explorer (o instalador cria atalhos no menu e na área de trabalho).
- Aceleração VAAPI (no Windows o equivalente seria D3D11/QSV; precisa de teste real).
- Teste em Windows real de conversão, caminhos longos e permissões.
- Conferir a interface WinUI no Windows real: ela só foi montada com um
  tkinter falso no Linux (sem janela de verdade), então cores, fontes e
  espaçamentos ainda precisam ser vistos no Windows.

## Rodar dos fontes

```powershell
cd windows
python -m zapt                 # abre a janela
python zapt_cli.py --version   # linha de comando
```

Requer Python 3.10+ com Tkinter (o instalador oficial do python.org já inclui).
Instale o pacote de certificados usado nas consultas ao GitHub:

```powershell
python -m pip install certifi
```

## Pastas de dados

- Instalado: `%LOCALAPPDATA%\Zapt`
- Portátil: `ZaptData` ao lado do `.exe` (crie `portable.txt` ao lado do executável)
- Ferramentas: `%LOCALAPPDATA%\Zapt\tools`
- Preferências: `%LOCALAPPDATA%\Zapt\prefs.json`

## Testes

```powershell
cd windows
python -m unittest discover -s tests -v
```

Os testes usam arquivos falsos e `file://`; não baixam nada da internet.

## Build

O `.exe` não é gerado no Linux. Quem monta é o workflow
`.github/workflows/windows.yml` no GitHub Actions (`windows-latest`), que produz:

- `Zapt-<versão>-windows-x86_64.exe` (portátil, sem console)
- `zapt-cli-<versão>-windows-x86_64.exe` (console)
- `Zapt-<versão>-setup.exe` (instalador Inno Setup por usuário)
- `SHA256SUMS.txt`

Também dá para rodar o workflow à mão em **Actions → Windows → Run workflow**.
Ao empurrar uma tag `windows-*`, o workflow cria um **rascunho de pré-release**
com esses arquivos.

> **Importante:** o release do Windows deve continuar como *pré-release* (ou
> rascunho) até ser testado. O Gear Lever do Linux procura o release marcado como
> *latest*; se um release só de Windows virar “latest”, a atualização do AppImage
> quebra.

## Testando no Wine

Dá para abrir o Zapt no Linux com Wine para conferir a interface, a fila e a
conversão. O que **não** funciona é o `yt-dlp.exe` oficial baixado pelo app: a
partir da versão 2026.11.23, o bootloader do PyInstaller (compilado com o
runtime MinGW) aborta no Wine com
`Security validation failure: unexpected name of application's home directory!`.
A 2026.10.26 funciona. É uma falha do Wine, não do Zapt (veja
[pyinstaller#9590](https://github.com/pyinstaller/pyinstaller/issues/9590) e
[yt-dlp#18149](https://github.com/yt-dlp/yt-dlp/issues/18149)); o mesmo
`yt-dlp.exe` funciona no Windows de verdade; por isso este teste **não**
substitui o teste em Windows real.

Enquanto o yt-dlp não publicar um build corrigido, use a versão 2026.10.26
(que funciona no Wine) e impeça o app de baixar a atual:

```bash
curl -L -o /tmp/yt-dlp-2026.10.26.exe \
  https://github.com/yt-dlp/yt-dlp/releases/download/2026.10.26/yt-dlp.exe
cp /tmp/yt-dlp-2026.10.26.exe \
  ~/.wine/drive_c/users/$USER/AppData/Local/Zapt/tools/yt-dlp.exe
ZAPT_NO_DOWNLOAD=1 wine \
  ~/.wine/drive_c/users/$USER/AppData/Local/Programs/Zapt/Zapt.exe
```

- `ZAPT_NO_DOWNLOAD=1` usa as ferramentas já baixadas, sem consultar o GitHub.
  O botão "Atualizar ferramentas" volta a baixar a versão quebrada.
- A 2026.10.26 é de outubro: downloads do YouTube podem falhar por defasagem.
  Para testar o resto do aplicativo, serve.
- Desde a versão 2026.12.11, quando isso acontece o app mostra uma explicação
  sobre o Wine em vez do erro cru do PyInstaller.

## Assinatura

O `.exe` e o instalador saem sem assinatura digital nesta fase. O Windows vai
mostrar o aviso do SmartScreen; para remover isso seria preciso um certificado
de assinatura de código (pago).
