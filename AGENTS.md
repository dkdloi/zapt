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
Arquivos: `criar-zapt-appimage.sh`, `VERSION`, `CHANGELOG.md`, `README.md`, `LICENSE`, `zapt.svg`.

**`criar-zapt-appimage.sh` é um arquivo GERADO** e hoje é a única fonte de verdade. Ele baixa as
dependências, escreve o app por dentro de heredocs com aspas (nada é expandido) e roda o
`appimagetool`. Mapa aproximado (linhas mudam):
- ~1–165: cabeçalho, checagem de dependências, `fetch`/cache em `~/.cache/zapt`
  (`--sem-cache`, `--limpar-cache`, `--sem-deno`, `--sem-ffmpeg`, `--so-dependencias`)
- ~170–3093: `cat > "$APPDIR/AppRun" <<'APPRUN_EOF'` … `APPRUN_EOF` → **o app inteiro (bash, ~2900 linhas)**
- depois: `rows.jq`, `baudio.jq`, `items.jq`, `zapt.desktop`, `zapt.svg`, ícone PNG em base64 (`PNG_EOF`)
- fim: copia o PNG para `.DirIcon` e chama o appimagetool.

Os arquivos-fonte originais (AppRun, gen.sh, header.sh, footer.sh, jq) existiam separados e
foram perdidos; só o script gerado foi publicado. **Primeira tarefa sugerida:** extrair o conteúdo
dos heredocs para `src/` (AppRun, *.jq, zapt.desktop, ícone) e criar um `build.sh`/`gen.sh` que
remonte `criar-zapt-appimage.sh` a partir deles. Depois disso, edite sempre `src/` e regenere.
Enquanto isso não existir, edite dentro do heredoc sem alterar as linhas marcadoras (`*_EOF`).

## 3. Regras de trabalho
- Sempre rode `bash -n` no AppRun e no script gerado; use `shellcheck` se disponível.
- A cada mudança de comportamento: aumentar `ZAPT_VERSION` (no AppRun), `VERSION` e uma entrada
  no topo de `CHANGELOG.md` (formato `ano.mês.dia[.n]`, texto em português).
- Textos da interface e mensagens ficam em português.
- zenity sempre com `--no-markup`. Nunca interpolar título/URL/nome de arquivo em comando de shell,
  expressão jq ou markup sem tratar.
- Não use `pkill -f padrão` dentro de comando que contenha esse padrão (já matou o próprio shell).
- O usuário não é especialista em git: ele sobe os arquivos manualmente pelo site do GitHub.
  Entregue um zip com os arquivos alterados e sugira a mensagem de commit em português.
- Não afirme que algo funciona sem teste. Nunca foi testado contra o YouTube real, GPU real,
  zenity real ou navegadores reais — só offline com falsos + ffmpeg/yt-dlp/appimagetool reais.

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
   429 nas legendas, baixa o vídeo sem elas e avisa.
6. Prefs: arquivo `$DATA_DIR/prefs` (`chave=valor`) via `pref_get/pref_set`. Chaves: memory,
   last_*/fixed_*, update_check, app_update_check, app_update_seen, update_seen, hw, cookies,
   dir_musica, dir_video, dest_ask, name_tpl (titulo|canal|data|artista), meta_clean,
   last_aadj, last_subs/subs_mode.
7. Variáveis de ambiente para teste: `ZAPT_GH_BASE`, `ZAPT_RAW_BASE`, `ZAPT_RETRY_PAUSE`, `ZAPT_DRI`.
8. Modo de linha de comando: `--musica`, `--video`, `--converter`, `--converter-pasta`,
   `--gui-musica`, `--gui-video`, `--gui-converter-pasta`; um caminho de arquivo/pasta solto abre
   o fluxo de conversão. Sem argumentos abre o menu principal.

## 5. Testes (o maior ponto fraco)
Existia um harness só no ambiente de trabalho (perdido). Recriar em `tests/` e rodar por GitHub Action:
- **zenity falso** no `PATH`: lê respostas de uma fila (um arquivo, uma resposta por linha) e grava
  tudo o que foi perguntado num log.
- **yt-dlp falso**: emite JSON de info e arquivos pequenos; variáveis para simular falhas
  (`FAKE_FAIL_ID`, `FAKE_SLEEP`, `FLAKY_N`, `FAKE_SUBS429`, `FAKE_COOKIE_OK`, `FAKE_VER`) e o erro
  "File name too long" quando o `-o` não é o nome curto.
- Rodar o AppRun com `HOME`/`XDG_DATA_HOME` isolados e prefs com `app_update_check=off` e
  `update_check=off` (senão a checagem de atualização consome respostas da fila).
- Casos mínimos: música, vídeo (com/sem legendas), recorte, playlist, retry, relatório de erro,
  retomar fila, nome longo (+ fallback), conversão (presets e pasta), prefs.
- Erros de teste comuns que NÃO são bugs do app: fila de respostas desalinhada (a pergunta
  "inteiro/recorte" só aparece para item único; qualidade é um índice; pode haver pergunta de
  legendas), cache de atualização consumindo resposta.

## 6. Plano combinado (ordem)
1. Testes de integração no repositório (`tests/` + Action).
2. Passada de segurança nas entradas externas (títulos/URLs/nomes em comandos e jq; verificação do
   que é baixado nas atualizações; cookies fora do relatório e com permissão 600).
3. Escrita atômica (arquivo temporário + `mv`) e `flock` em prefs/histórico/fila (duas instâncias).
4. Auditoria de idempotência (retry, retomar fila, converter de novo sem duplicar/sobrescrever).
5. Modularizar o AppRun (só depois dos testes).
Ideias ainda não iniciadas (só se o usuário pedir): publicar o AppImage pronto nos Releases do
GitHub por Action; porte para Windows.
Primeiro faça uma **auditoria só de leitura** dos itens 2–4 e liste achados antes de alterar.
