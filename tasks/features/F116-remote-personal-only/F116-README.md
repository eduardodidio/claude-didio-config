# F116 — Remote Command Center: Personal Use Disclaimer

**Status:** planned
**Phase:** 12 (Desktop Refinement)

## Problem

O Command Center remoto (Phase 10, didio-command-center) permite controle
via browser de qualquer lugar. Porem, em ambiente corporativo isso pode
violar politicas de seguranca (dados de pipeline expostos externamente).

Precisa ficar EXPLICITO que:
- Publicacao externa e **funcao secundaria e opcional**
- **NAO recomendada** em ambiente corporativo
- Apenas para **uso pessoal** do desenvolvedor

## Requirements

1. **Warning no installer**: quando `didio install` detecta config do command
   center, exibir warning amarelo
2. **Warning no README**: secao clara sobre riscos
3. **Warning no startup**: quando `didio papa sync` inicia, logar warning
4. **Config flag**: `command_center.personal_use_acknowledged: false` —
   precisa ser `true` para funcionar (operador confirma ciencia)
5. **Docs update**: atualizar PRDs e README com disclaimer

## Approach

### Wave 0 — Disclaimers e config
- T01: Adicionar `command_center` section no didio.config.json com
  `enabled: false`, `personal_use_acknowledged: false`,
  `deploy_target: "local"` (default nao publica)
- T02: Criar `lib/command-center-guard.sh` que verifica o acknowledge
  antes de permitir sync/deploy
- T03: Atualizar README com secao "Remote Command Center — Personal Use Only"

### Wave 1 — Integration
- T04: Wire guard no `lib/agent-papa.sh` (sync) e no deploy flow
- T05: Warning visual no mini-panel quando command center esta ativo
- T06: Teste TAP validando guard + warnings

## Acceptance Criteria

- [ ] AC1: `command_center.personal_use_acknowledged` deve ser true para sync funcionar
- [ ] AC2: Warning amarelo no startup do papa sync
- [ ] AC3: README tem secao explicita "Personal Use Only"
- [ ] AC4: Default config: enabled=false, nao publica nada
- [ ] AC5: Guard bloqueia deploy se acknowledged=false
- [ ] AC6: Mini-panel mostra badge "Personal" quando CC ativo
