# guarda-sinais (F93-T07)

Hook `PreToolUse` que garante que o sinal do board continue sendo prova de um clique do ENG.
Python stdlib; lê o evento JSON em stdin; **exit 2 + `guarda-sinais: <via> bloqueada`** em stderr bloqueia.
Falha do próprio hook (exceção, stdin inválido) também bloqueia (falha fechada).

## O que bloqueia

| Via | Ferramenta | Condição |
|-----|-----------|----------|
| (a) | Bash/PowerShell | `curl`/`wget`/`Invoke-WebRequest`/`Invoke-RestMethod`/`requests.`/`urllib`/`http.client` com POST/`--data`/`-d`/`Method Post` e a porta do board (`8844` ou `DIDIO_BOARD_PORT`) |
| (b) | Write/Edit/NotebookEdit | caminho dentro de `logs/warroom/sinais/` ou do diretório da chave |
| (c) | Bash/PowerShell | cita `logs/warroom/sinais` junto de `>`, `tee`, `cp`, `mv`, `rm`, `del`, `Remove-Item`, `Set-Content`, `echo`, `python -c`, `node -e`, `sed -i`, `touch`... |
| (d) | Read/Bash/PowerShell | qualquer leitura/citação do diretório da chave (`DIDIO_SINAIS_CHAVE_ARQUIVO` ou `~/.didio-sinais`) |
| — | Bash/PowerShell | `didio sinais gerar-chave` (só o ENG roda) |

## O que libera

- O comando **inteiro** sendo `didio sinais <sub>` ou `python[3] [-I] <...>/didio-sinais.py <sub>` com
  `sub` ∈ `listar|validar|estado|consumir|marcar-executado`, sem `;`, `&&`, `|`, `>`, crase ou `$(`.
- GET na porta do board; Write/Edit fora das pastas protegidas; `Read` de sinais (só a chave é vedada).

## Limites conhecidos

Heurística sobre texto: variáveis, globs ou montagem dinâmica do caminho (`logs/war*/sinais`) não são
reconhecidas. O hook é uma barreira contra o caminho óbvio; a prova HMAC (D-F93-PROVA) continua sendo a defesa de fundo.

## Instalação (NÃO feita por esta task — exige confirmação do ENG)

1. Copiar `hook.py` para `.claude/hooks/guarda_sinais.py` do projeto.
2. Acrescentar a entrada de `hook.json` em `hooks.PreToolUse` do `.claude/settings.json`.
3. Só com o OK escrito do ENG (alterar settings muda a configuração do agente).

## Teste

`python -m unittest tests.F93.test_hook_guarda` (ou `bash tests/F93-board-sinais.sh`).
