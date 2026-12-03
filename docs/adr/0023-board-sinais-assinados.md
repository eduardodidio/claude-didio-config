# 0023 — Sinais assinados do board e coluna `published` (F93)

**Status:** Proposto (Aceito quando o ENG der o push e o PR for mesclado) · **Data:** 2026-12-03 ·
**Feature:** F93 · Espelha o ADR 0036 do projeto de uso, com foco no framework.

## Contexto
Os botões do `didio board` só trocavam o `status` de arquivos JSON; nada consumia o clique. Queremos que a aprovação
de um alerta deixe um sinal que uma sessão orquestradora confere e consome, sem que o board execute algo, e uma
coluna `published` para o status Jira "em produção".

## Decisão
1. `POST /api/alerts/approve` grava `logs/warroom/sinais/SIG-*.json` assinado com HMAC-SHA256; os demais endpoints
   não emitem. O servidor nunca executa comando.
2. Chave fora do workspace (`didio sinais gerar-chave`, só o operador); sem chave ou chave dentro do workspace,
   falha fechada.
3. Lista fechada de portões (`schemas/sinais-portoes.json`) e exclusões que sempre exigem frase digitada e vencem a
   lista; `exige_conferencia_responsavel: true` em todo sinal.
4. Consumo pela CLI `didio sinais`, uso único atômico (replay, corrida, expiração, nonce, ts no futuro).
5. Flag `board_sinais.consumo_ligado` desligada por padrão; ligar é decisão do ENG (decisão explícita do ENG).
6. Hook `PreToolUse` `guarda-sinais` como template, instalação manual.
7. Coluna `published` no schema do War Room, `didio_schema`, servidor e `board.html`.
8. Correção dos defeitos de `didio blackhawk` (`PROJECT_ROOT`, `DIDIO_HOME`) e favicon do falcão.

## Consequências
- O clique vira prova de intenção do ENG, mas só após essa decisão e texto aprovado no CLAUDE.md do projeto.
- **Risco residual:** agente e board rodam com o mesmo usuário do SO; quem contorna o hook pode ler a chave e forjar
  sinal. Defesa em camadas, não isolamento forte; isolamento maior (usuário de SO separado, DPAPI) fica como pendência.
- O vigia do projeto chama `<didio> sinais listar --json`; `--didio` deve ser o `didio` real.
- Aprovar o mesmo alerta duas vezes gera dois sinais; `scheduler/approve` e `warroom/move` seguem sem sinal;
  o servidor ainda faz bind em `0.0.0.0` (pendências registradas).

## Alternativas
Sinal sem assinatura (forjável por qualquer escrita); executar no servidor (viola "clique não executa").
