# Auditoria de leitura do Zapt (2026.10.31.2) — 2026-12-05

Escopo: entradas externas, race conditions e idempotência. **Nada foi alterado no app.**
Método: leitura dirigida do `src/AppRun` (grep por `eval`, `source`, `jq`, escritas em arquivos de
estado, rede) e leitura completa das funções citadas. Não li as ~2.900 linhas linha a linha e
**não executei** nada para provar os achados: são conclusões de leitura.

## Achados (do mais para o menos relevante)

| # | Gravidade | Onde | Problema | Cenário |
|---|---|---|---|---|
| 1 | Média (**corrigido em 2026.12.05**) | `flow_convert_folder`, `folder_scan_job` (`folder.tsv` com `\|` como separador; `awk -F'\|' ... print $2`) | Arquivo com `\|` no nome tem o caminho cortado no primeiro `\|`. | Pasta com `Artista \| Música.mp4`: o ffprobe falha no caminho cortado e o arquivo conta como "falhou". (Arquivos baixados pelo Zapt são poupados, porque o yt-dlp troca `\|` por `｜`.) |
| 2 | Média | `queue_save_pending` (`$QUEUE_FILE.new` fixo, arquivo único `fila-pendente.sh`) | Duas instâncias do Zapt gravam a mesma fila. | Dois downloads de playlist ao mesmo tempo: o último a gravar sobrescreve a fila pendente do outro, e só uma é retomada. |
| 3 | Média | `pref_set`, `pref_del_prefix`, `record_size` (`$PREFS_FILE.tmp`, `$f.tmp` fixos, sem trava) | Ler-alterar-gravar sem `flock`; o `.tmp` tem o mesmo nome nas duas instâncias. | Duas janelas gravando preferência juntas: perde uma alteração ou deixa o arquivo misturado. |
| 4 | Média | `out_path` + `encode_video_cpu`/`encode_audio` (`${out%.*}.parcial.mp4` fixo; `ff -y`; `mv -f`) | Verifica se o nome está livre e só depois usa (TOCTOU); o temporário tem nome fixo. | Converter o mesmo arquivo duas vezes ao mesmo tempo: os dois escolhem o mesmo nome, escrevem no mesmo `.parcial` e um sobrescreve o outro. |
| 5 | Baixa | `flow_convert_folder` | Não é idempotente: rodar de novo na mesma pasta reconverte originais que ainda passam do limite e cria `(discord 1)`, `(discord 2)`… (Correção: os resultados antigos, com `(discord)` etc. no nome, já são ignorados na lista; o problema é só reconverter os originais.) | Usuário repete a conversão da pasta depois de um erro. |
| 6 | Baixa | `make_report` | O relatório inclui os links completos (podem ter `?si=`, listas privadas etc.) e `sed "s\|$HOME\|~\|g"` trata `$HOME` como regex. | Usuário cola o relatório num fórum sem revisar. |
| 7 | Baixa | `http_location`, `http_get` (fallback `deno eval "...fetch('$u')..."`) | URL interpolada dentro de código JavaScript. Só roda se não houver `curl` nem `wget`, e a URL vem de constantes ou de `ZAPT_GH_BASE`/`ZAPT_RAW_BASE`. | Não explorável hoje; é frágil se esses valores um dia vierem de fora. |
| 8 | Baixa | `latest_known`, `app_latest_known` (`$((now - t))` com `t` lido do cache) | `t` não é validado como número. Exigiria alterar o cache do próprio usuário. | Cache corrompido: comportamento estranho, sem risco real. |
| 9 | Baixa | `.parcial.mp4` | Se o Zapt for morto (não só cancelado) no meio da conversão, o temporário fica na pasta. | Fechar o terminal durante uma conversão. |

## O que já está bom (confirmado na leitura)
- Versões lidas da rede passam por regex estrita antes de uso (`^[0-9]{4}\.[0-9]{2}\.[0-9]{2}...`).
- `eval "$(jq ...)"` em `probe_file` usa `@sh`, então os valores vêm entre aspas.
- `fila-pendente.sh` é escrita com `%q` e trocada com `mv` atômico (o `.new` é o problema do item 2).
- Preferências, histórico e fila gravam em arquivo temporário e fazem `mv` (falta só a trava e o nome único).
- zenity sempre sem markup; os cookies guardados são só o nome do navegador, nunca o conteúdo.
- `yt-dlp -U` faz a própria verificação das atualizações; o Zapt só avisa da versão nova do Zapt e abre a página.

## Correções propostas (pequenas, uma de cada vez, com teste)
1. Itens 2–4: `flock` num arquivo de trava em `$DATA_DIR` + temporários com `mktemp` no mesmo diretório; `out_path` reservando o nome com `set -o noclobber` (criar o arquivo vazio de forma atômica).
2. Item 1: trocar o separador de `folder.tsv` por TAB (ou índice → arrays em memória).
3. Item 5: ignorar na pasta arquivos com o sufixo dos presets e avisar quando já existir saída.
4. Itens 6–8: pedir confirmação antes de copiar o relatório com links; passar a URL ao deno por argumento (`Deno.args`); validar `t` como número.
5. Item 9: `trap` para apagar `.parcial` em SIGTERM/SIGHUP.

## Não verificado
Fluxos de atalho/"Abrir com" (`install_shortcut`), tratamento de caminhos relativos começando com `-`, e o conteúdo de `YARGS` salvo na fila para opções sensíveis além de `--cookies-from-browser`.
