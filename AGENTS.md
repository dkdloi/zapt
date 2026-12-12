# AGENTS.md — Zapt

Instruções para agentes de IA (OpenCode, Claude Code etc.) que trabalham neste repositório.
Leia tudo antes de mexer. Respostas ao usuário em **português do Brasil**.

## 1. O que é o Zapt
AppImage para Linux (Ubuntu/Zorin x86_64) que baixa música/vídeo (yt-dlp), converte arquivos
(ffmpeg) e atualiza o yt-dlp. Embute yt-dlp + ffmpeg + Deno + jq. Interface: zenity (janelas) ou
terminal. Repositório público: https://github.com/dkdloi/zapt

Funcionalidades já prontas: música/vídeo com escolha de formato/qualidade e estimativa de tamanho;
playlists e fila (retomável); recorte (clip); comparação de tamanho/histórico; conversão com
presets (Discord/WhatsApp/redes) e conversão de pasta inteira; aceleração VAAPI; legendas (só as
do autor; automáticas são ignoradas de propósito); relatório de erro com botão copiar; retry
automático; cookies do navegador; pastas de destino por tipo; modelo de nome de arquivo;
limpeza de metadados de música; normalizar volume/cortar silêncio; atalho + "Abrir com"/Nautilus;
aviso de nova versão do yt-dlp e do próprio Zapt.

## 2. Estrutura do repositório (IMPORTANTE)
```
src/                     FONTES (edite aqui)
  AppRun                   o app inteiro (bash, ~2900 linhas)
  header.sh footer.sh      início e fim do script gerado (dependências, cache, appimagetool)
  rows.jq baudio.jq items.jq   filtros jq usados pelo app
  zapt.desktop zapt.svg zapt.png   entrada de menu e ícones (o PNG é embutido em base64)
build.sh                 remonta criar-zapt-appimage.sh a partir de src/
criar-zapt-appimage.sh   GERADO por build.sh (é o que o usuário baixa e roda); nunca edite à mão
packaging/deb.sh         monta o .deb a partir do AppImage (não mexe no script gerado)
packaging/licenses/      textos de licença de terceiros (GPL do ffmpeg)
THIRD_PARTY_NOTICES.md   licenças e fontes das ferramentas embutidas nos pacotes
tests/                   testes de integração (ver seção 5)
windows/                 app separado para Windows (Python + Tkinter; ver windows/README.md)
  zapt/                  núcleo (prefs, tools, ytdlp, convert, fila, cli, gui)
  tests/                 testes do núcleo (unittest)
  zapt_cli.py zapt_gui.py  entradas usadas pelo PyInstaller
  installer.iss zapt.ico  instalador Inno Setup e ícone
  VERSION CHANGELOG.md README.md
.github/workflows/tests.yml     a Action que roda os testes no GitHub
.github/workflows/release.yml   a Action que monta AppImage + .deb e anexa ao Release
.github/workflows/windows.yml   monta .exe portátil, .exe de CLI e instalador no windows-latest
VERSION CHANGELOG.md README.md LICENSE zapt.svg AGENTS.md AUDITORIA.md
```
**Fluxo de trabalho:** edite `src/…` → `bash build.sh` (rode com `bash`; em alguns ambientes a pasta não aceita
executar direto) → `bash tests/run.sh`. A Action falha se `criar-zapt-appimage.sh` não for idêntico ao que
`build.sh` gera, então **sempre rode o build e entregue os dois** (`src/` e o script gerado).
O script gerado baixa as dependências (cache em `~/.cache/zapt`; opções `--sem-cache`, `--limpar-cache`,
`--sem-deno`, `--sem-ffmpeg`, `--so-dependencias`), escreve o app por heredocs com aspas (nada é expandido)
e roda o `appimagetool`. `AUDITORIA.md` guarda os achados de segurança/concorrência/idempotência (itens 2 a 9
ainda abertos; o item 1 foi corrigido em 2026.12.05). Na lista de conversão de pasta o nome real aparece
(inclusive com `|`): a coluna usa `\x1f` no lugar de `|` e o `ui_checklist` desfaz isso ao mostrar.

## 3. Regras de trabalho
- Sempre rode `bash -n` no AppRun e no script gerado; use `shellcheck` se disponível.
- A cada mudança de comportamento do app Linux: aumentar `ZAPT_VERSION` (no AppRun), `VERSION` e uma entrada
  no topo de `CHANGELOG.md` (formato `ano.mês.dia[.n]`, texto em português). O app Windows tem versão própria
  em `windows/VERSION` (e `windows/zapt/version.py`) e changelog em `windows/CHANGELOG.md`; mudança só nele
  não mexe no `VERSION` da raiz.
- Textos da interface e mensagens ficam em português.
- zenity sempre com `--no-markup`. Nunca interpolar título/URL/nome de arquivo em comando de shell,
  expressão jq ou markup sem tratar.
- Não use `pkill -f padrão` dentro de comando que contenha esse padrão (já matou o próprio shell).
- O usuário não é especialista em git: ele sobe os arquivos manualmente pelo site do GitHub.
  Entregue um zip com os arquivos alterados e sugira a mensagem de commit em português.
- Não afirme que algo funciona sem teste. Nunca foi testado contra o YouTube real, GPU real,
  zenity real ou navegadores reais — só offline com falsos + ffmpeg/yt-dlp/appimagetool reais.
- **Upload pelo site do GitHub:** o usuário envia arquivos arrastando para a página do repositório, e esse
  upload **ignora a pasta `.github`**. Toda mudança em workflows deve vir acompanhada do conteúdo completo do
  arquivo, em bloco de código, para ele criar à mão em "Add file → Create new file" (digitando o caminho
  `.github/workflows/tests.yml` no campo do nome).
- **Formato do zip entregue:** os arquivos ficam **na raiz do zip, sem pasta envolvendo** (criar com
  `cd <repositório> && zip -r ../saida.zip .`), para o usuário descompactar e arrastar o conteúdo direto.
  Entregue o repositório inteiro (ou diga exatamente quais arquivos mudaram).

## 4. Armadilhas técnicas já descobertas
1. **Nome de arquivo no Linux = 255 BYTES por componente.** Letras "matemáticas" (𝐀𝐫𝐜𝐭𝐢𝐜) têm 4 bytes.
   `--trim-filenames` conta caracteres, não bytes. Usamos `%(title).190B` (`.NB` = bytes) e sobram
   ~26 bytes para sufixos (`.f232.mp4.part-Frag27.part`, marca de recorte, `.pt-BR.vtt`).
   Fallback: se aparecer "File name too long", `ydl_try` refaz com `%(title).60B [%(id)s]`.
   `%(title)+U` (NFKC) não combina com `.NB`.
2. yt-dlp troca `?` por `？` (largura total) nos nomes.
3. ffmpeg novo aplica `-pass 2` a todos os encoders → usar `-pass:v`.
4. appimagetool "continuous" exige `.DirIcon` em **PNG** (SVG dá erro).
5. Legendas: pedir legenda automática causa HTTP 429 no YouTube → só legendas do autor; se der
   429 nas legendas (`subs_err`), o `ydl_once` vai **direto** para o vídeo sem legendas (2 tentativas, sem o plano
   B de formato) e avisa. Falhas que não são de legenda ainda usam o plano B de formato.
6. Prefs: arquivo `$DATA_DIR/prefs` (`chave=valor`) via `pref_get/pref_set`. Chaves: memory,
   last_*/fixed_*, update_check, app_update_check, app_update_seen, update_seen, hw, cookies,
   dir_musica, dir_video, dest_ask, name_tpl (titulo|canal|data|artista), meta_clean,
   last_aadj, last_subs/subs_mode.
7. Variáveis de ambiente para teste: `ZAPT_GH_BASE`, `ZAPT_RAW_BASE`, `ZAPT_RETRY_PAUSE`, `ZAPT_DRI`.
8. Modo de linha de comando: `--musica`, `--video`, `--converter`, `--converter-pasta`,
   `--gui-musica`, `--gui-video`, `--gui-converter-pasta`; um caminho de arquivo/pasta solto abre
   o fluxo de conversão. Sem argumentos abre o menu principal.

## 5. Testes
Rodar tudo: `bash tests/run.sh` (precisa de `ffmpeg` com libx264, `ffprobe` e `jq`). Cada arquivo de
`tests/cases/*.sh` é um caso independente, com AppDir, HOME e dados isolados (`t_setup`), e imprime
`N ok, M falha(s)`. Os testes usam `src/AppRun` direto, sem o AppImage.
```
tests/run.sh             roda todos os casos
tests/lib.sh             t_setup, run_app, zrule, zq, zcheck, set_links, check/ok/bad/finish, dl_calls, dl_has…
tests/fakes/zenity       zenity falso (aproximação; recusa argumento solto começando com "-", como o GOption)
tests/fakes/yt-dlp       yt-dlp falso: --version, -J (vídeo e playlist) e download
tests/cases/             folder_names, folder_lookalike, music, video, playlist_queue, retry, prefs
```
**zenity falso.** Responde por **regras**: `zrule 'regex' resposta` (o regex casa com todos os argumentos da
chamada; vale a primeira que casar). Sem regra: usa a fila `zq`. Sem fila: lista de escolha única (radiolist) = a
opção já marcada (como clicar em "Continuar") e checklist = tudo (ou os ids de `zcheck`); já **pergunta, campo de
texto, seletor de arquivo e menu sem regra FALHAM de propósito**: o zenity falso grava `SEM-REGRA …` no log, mata o app
(responder "não" faria o app repetir a pergunta para sempre) e o `run_app` registra uma FALHA com o texto da janela.
Para uma pergunta nova, acrescente a regra (`zrule_basic` cobre "Baixar … ?" = sim e "Pronto!" = não).
Links colados: `set_links URL…`. O texto da janela de erro
vai para `$ZERRTXT`. Prefira regras à fila: respostas sobrando na fila desalinham o teste seguinte.
O `tests/lib.sh` **fixa `LC_ALL=C.UTF-8`** (e aborta se esse locale não existir). O `$ZLOG` grava os argumentos com
`%q`, e o `%q` do bash escreve acentos de forma diferente conforme o locale (`a¦b` em UTF-8, `a\302\246b` em `C`):
foi isso que fez um teste passar localmente e falhar na Action. Mesmo com o locale fixo, prefira procurar no log
trechos sem acento sempre que der.
**yt-dlp falso.** Variáveis: `FAKE_SUBS=manual|auto|none`, `FAKE_SUBS429`, `FAKE_FAIL_ID` (erro definitivo),
`FLAKY_N` (as N primeiras tentativas dão 429), `FAKE_FAIL_PRIMARY` (o formato principal falha; testa o plano B de formato), `FAKE_PLAYLIST_N`, `FAKE_VER`. Passe com `RUN_ENV=(VAR=valor)`
antes de `run_app`. Todas as chamadas vão para `$FAKE_LOG` (`dl_calls` conta os downloads). O arquivo criado
usa o último `-P`/`-o`, como o yt-dlp de verdade. Ids de teste: `m1` (música), `v1…v4`, `r1…r3`, playlist `p1…p3`.
**Como acrescentar um caso:** copie `tests/cases/music.sh`, ajuste `set_links`/`zrule`/`RUN_ENV`, rode
`run_app --gui-musica` (ou `--gui-video`, `--converter-pasta DIR`) e use `check "descrição" comando…`.
Confira que o teste **falha** quando o app está errado (mutação) antes de confiar nele.
**Ainda sem teste:** conversão de arquivo único e presets de áudio, recorte, cookies, VAAPI, atualização do
yt-dlp, atalho/"Abrir com", nome longo (fallback `ydl_try`), modo terminal (sem zenity), o AppImage em si.
Nada disso foi exercitado com zenity, YouTube, GPU ou navegador reais.
**Erros de teste comuns que NÃO são bugs do app:** fila de respostas desalinhada; pergunta de legendas ou de
recorte que só aparece em certos casos; cache de atualização consumindo resposta (o `t_setup` já desliga
`update_check` e `app_update_check`); `grep` em texto com acento no `$ZLOG` (depende do locale); e vídeo falso sem formato válido
(o yt-dlp falso grava bytes quaisquer, não um vídeo de verdade).
**Action (`.github/workflows/tests.yml`)**, a cada push/PR: `bash -n`; shellcheck só em erros (`-S error`: o
`AppRun` ainda tem 8 avisos antigos no nível `warning`, e **não deve ganhar nenhum novo**); `build.sh` ==
script publicado; `bash tests/run.sh`; e um teste rápido do `.deb` com um AppImage falso (sem montar o AppImage).
**Action de release (`.github/workflows/release.yml`)**: dispara em tag `v*` ou `workflow_dispatch` com a tag.
Confere que a tag bate com `VERSION`, roda os testes, monta o AppImage com `criar-zapt-appimage.sh`, monta o
`.deb` com `packaging/deb.sh`, gera `SHA256SUMS` e anexa tudo ao Release com `gh` (cria rascunho se não existir).
O AppImage publicado **não** foi testado em Ubuntu real pela Action; ela só monta e empacota.
**Windows (`windows/`)**: rode `cd windows && python3 -m unittest discover -s tests -v` (não precisa de tkinter
nem de rede). A Action `.github/workflows/windows.yml` roda esses testes no `windows-latest`, monta `Zapt.exe`,
`zapt-cli.exe` e o instalador Inno Setup. O `.exe` **não** é montado no Linux; o teste em Windows real ainda
está pendente. Dá para adiantar no Linux com Wine (seção "Testando no Wine" do `windows/README.md`): interface,
fila e conversão funcionam, mas o `yt-dlp.exe` oficial a partir de 2026.11.23 aborta no Wine por falha do
bootloader do PyInstaller; use o 2026.10.26 com `ZAPT_NO_DOWNLOAD=1`. Isso não substitui o teste em Windows real.

## 6. Plano combinado (ordem)
1. Testes de integração no repositório (`tests/` + Action). **Concluído** (2026.12.05; Action verde).
2. Passada de segurança nas entradas externas (títulos/URLs/nomes em comandos e jq; verificação do
   que é baixado nas atualizações; cookies fora do relatório e com permissão 600).
3. Escrita atômica (arquivo temporário + `mv`) e `flock` em prefs/histórico/fila (duas instâncias).
4. Auditoria de idempotência (retry, retomar fila, converter de novo sem duplicar/sobrescrever).
5. Modularizar o AppRun (só depois dos testes).
**Concluído em 2026.12.06:** publicar o AppImage pronto (e um `.deb`) nos Releases do GitHub por Action.
**Iniciado em 2026.12.07 (a pedido do usuário):** porte para Windows em `windows/` (Python + Tkinter, separado).
Decidido: versão portátil + instalador, ferramentas baixadas na 1ª execução e testador externo arranjado pelo
usuário. A tag de release é `windows-*` e o release fica em rascunho/pré-release (nunca “latest”, senão quebra o
Gear Lever do Linux, que procura o release latest). Só publicar como estável depois de paridade testada em
Windows real. Mac vem depois. O Linux continua com a versão própria dele.
Primeiro faça uma **auditoria só de leitura** dos itens 2–4 e liste achados antes de alterar.
