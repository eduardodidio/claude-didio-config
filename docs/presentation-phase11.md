# claude-didio-config

## Framework Opinativo para Orquestracao de Agentes com Claude Code

**Eduardo Rutkoski Didio | Dezembro 2026**

---

## O Problema

Usar Claude Code direto num projeto grande gera:

- Contexto poluido entre tarefas (agente "esquece" ou mistura)
- Sem paralelismo (uma coisa de cada vez)
- Sem aprendizado (repete os mesmos erros entre features)
- Sem governanca (quem aprovou? quem revisou?)
- Sem metricas (quantos tokens gastou? quanto tempo levou?)

**O que falta e uma camada de orquestracao.**

---

## A Solucao: claude-didio-config

Framework que instala em 1 linha e traz:

```
Claude, instale o framework de
https://github.com/eduardodidio/claude-didio-config
no meu projeto atual.
```

Resultado: projeto ganha workflow de 4 agentes, dashboard, guardrails,
retrospectiva, benchmark e 60+ comandos CLI.

---

## Numeros do Projeto

| Metrica | Valor |
|---------|-------|
| Features entregues | **85** (F25-F113) |
| Testes E2E | **1000+** (TAP protocol) |
| Agentes NATO | **16** (Alpha -> Papa) |
| Scripts Bash (lib/) | **63** |
| Diagramas Mermaid | **207** |
| Prompts de agente | **22** |
| Linhas de codigo (shell) | **92.000+** |
| DOB Benchmark Score | **100.0/120 (83.3%)** |
| Commits | **135** |
| Fases concluidas | **11 de 11** |

---

## Arquitetura: 4 Agentes em Waves

```
Operador
  |
  v
+-------------------------------------------+
|           PIPELINE POR FEATURE            |
|                                           |
|  1. ARCHITECT                             |
|     Decompoe feature em tasks minimas     |
|     Agrupa em Waves paralelas             |
|     Wave 0 = setup/deps (front-loaded)    |
|                                           |
|  2. DEVELOPER (x N em paralelo)           |
|     Cada task roda em processo isolado     |
|     claude -p (headless, JSONL log)       |
|     Wave N: tasks com arquivos disjuntos  |
|                                           |
|  3. TECH LEAD                             |
|     Revisa arquitetura, testes, diagramas |
|     APPROVED / REJECTED (nunca bypass)    |
|                                           |
|  4. QA                                    |
|     Valida ponta-a-ponta                  |
|     Cria testes que faltam                |
|     Retrospectiva -> agent-learnings      |
+-------------------------------------------+
```

**Cada agente roda em processo bash isolado.** Zero contaminacao.
Tudo logado em JSONL para auditoria.

---

## Hierarquia de Agentes NATO

```
Black Hawk (desktop assistant + strategic command)
  |
  +-- Alpha (interface com operador)
  |     |
  |     +-- Handler (decisoes taticas)
  |     |     +-- GateKeeper (governanca, vieses)
  |     |
  |     +-- Pipeline: Architect, Developer, TechLead, QA
  |
  +-- Bravo     CI/CD intelligence
  +-- Charlie   Framework monitoring
  +-- Delta     Security scanning (OWASP)
  +-- Echo      Communications (reports)
  +-- Foxtrot   Engineering (code health)
  +-- Golf      Logistics (token budget)
  +-- Hotel     Advanced security
  +-- India     Analytics (velocity, bottlenecks)
  +-- Juliet    Quality gates
  +-- Kilo      Documentation freshness
  +-- Lima      Observability (flame charts)
  +-- Mike      Cost optimization
  +-- November  Cross-project learning
  +-- Oscar     System health dashboard
  +-- Papa      Remote sync (command center)
```

Cada agente tem modelo configuravel (opus/sonnet/haiku),
fallback automatico, e economy mode.

---

## Two-Board System

```
+------------------+          +------------------+
|   WAR ROOM       |  triage  |   STANDARD       |
|   (tatico)       | -------> |   (estrategico)  |
|                  |          |                  |
|  Cards raw text  |          |  Kanban com      |
|  Black Hawk      |          |  prioridades     |
|  Alpha tria      |          |  Pipeline executa|
+------------------+          +------------------+
```

- **War Room**: ideias, impedimentos, alertas
- **Standard Board**: features priorizadas, em execucao
- Alpha decide promocao War Room -> Standard
- `didio board` serve ambos no browser (porta 8844)
- Command Center com approve/dismiss inline

---

## DOB Benchmark: Medindo Qualidade Objetivamente

**DOB = Didio Orchestrator Benchmark**

12 dimensoes, K=3 runs, escala 0-10 cada:

| # | Dimensao | O que mede |
|---|----------|-----------|
| 1 | Task Decomposition | Qualidade da decomposicao do Architect |
| 2 | Parallel Efficiency | Aproveitamento real do paralelismo |
| 3 | Context Isolation | Zero contaminacao entre agentes |
| 4 | Token Efficiency | Tokens por LOC entregue |
| 5 | Test Coverage Delta | Cobertura adicionada por feature |
| 6 | Diagram Accuracy | Diagramas refletem implementacao |
| 7 | Guardrail Compliance | Regras de seguranca seguidas |
| 8 | Recovery Resilience | Recuperacao de rate-limits e falhas |
| 9 | Learning Retention | Aprendizados aplicados corretamente |
| 10 | Pipeline Autonomy | Execucao sem intervencao humana |
| 11 | Time to Feature | Tempo wall-clock por feature |
| 12 | Rework Rate | Taxa de rejeicao TechLead/QA |

**Score maximo: 120/120**

---

## Evolucao DOB: De 86.67 para 100.0

```
Score/120
  |
  |                                              100.0 ****
  |                                 97.0 ****  /
  |                                /           /
  |                               /           /
  |     86.67 ****               /           /
  |    /                        /           /
  |   /                        /           /
  +--/------------------------/-----------/------
     v1 (baseline)            v2 (F112)   v3 (F113)
     Pre-optimization         14 tasks    7 tasks
                              4 waves     3 waves
```

### Maiores ganhos:

| Dimensao | Antes | Depois | Ganho |
|----------|-------|--------|-------|
| Guardrail Compliance | 7.67 | 9.67 | **+26%** |
| Rework Rate | 6.67 | 8.67 | **+30%** |
| Token Efficiency | 5.67 | 7.33 | **+29%** |
| Pipeline Autonomy | 5.67 | 7.33 | **+29%** |
| Parallel Efficiency | 6.67 | 8.00 | **+20%** |

**Zero regressoes** em todas as 12 dimensoes.

---

## O que Otimizamos (F112 + F113)

### Token Efficiency: -30% de desperdicio

- **Prompt cache**: role prompts compilados uma vez por feature, reutilizados
- **Wave context extractor**: developer recebe so ACs pendentes, nao o task inteiro
- **Token dashboard**: `didio token-report F112` mostra consumo por role

### Parallel Efficiency: Wave 0 agora e paralelo

- **Auto-parallelism**: detecta arquivos disjuntos, spawna tudo simultaneo
- **Backoff exponencial**: substitui `sleep 1` spinlock, elimina thundering herd
- **Adaptive scaling**: auto-detecta CPU cores, cap em 8

### Guardrail Compliance: De convencao para enforcement

- **Pre-commit hook**: bloqueia secrets, .env, .pem, .key, --no-verify
- **Pre-push hook**: bloqueia force-push em main/master/develop
- **Guardrail scanner**: valida todas as regras do CLAUDE.md programaticamente

### Rework Rate: Prevencao > Correcao

- **TechLead hardened**: REJECTS se qualquer finding e BLOCKING
- **Anti-pattern gate**: QA verifica index de patterns recorrentes
- **Learning promoter**: anti-patterns com 2+ ocorrencias viram BLOCKING automaticamente

---

## Pipeline Autonomy: Do Manual ao Autonomo

```
ANTES (manual):
  Operador -> cria feature -> Architect -> Developer -> TechLead -> QA
  (cada passo: intervencao humana)

AGORA (semi-autonomo):
  Proactive Scheduler (dry-run)
    |-> detecta backlog
    |-> planeja batch
    |-> approval chain (confianca >= 0.9: auto-approve)
    |-> executa pipeline
    |-> safety limits (3 features/hora, pause on failure)
    |-> autonomy gate (90% test pass required)

TRANSICAO:
  didio blackhawk proactive --activate
  (requer 3 dry-runs bem-sucedidos)
```

---

## Retrospectiva: Agentes que Aprendem

```
Feature N                      Feature N+1
  |                               |
  QA roda retro                   Architect le learnings
  |                               |
  v                               v
  memory/agent-learnings/         "Na F36 aprendemos que
    architect.md (114 linhas)      INDEX.md precisa de grep
    developer.md (173 linhas)      automatico. Aplicar."
    techlead.md  (158 linhas)
    qa.md        (141 linhas)
```

**618 linhas de learnings substanciais** across 12 roles.

Novo: **Learning Promoter** auto-tagueia patterns com 2+ recorrencias
como BLOCKING. 6 patterns detectados e indexados.

---

## CLI: 60+ Comandos

### Pipeline
```bash
didio spawn-agent <role> <FXX> <task>  # spawna agente isolado
didio run-wave <FXX> <N>              # roda Wave inteira em paralelo
didio run-pipeline <FXX>              # pipeline completo automatico
didio pipeline-status                 # status de todos os pipelines
```

### Board & Autonomy
```bash
didio board                           # abre War Room + Standard no browser
didio blackhawk auto                  # loop autonomo (confidence 0.8)
didio blackhawk proactive             # scheduler proativo (dry-run)
didio approve <FXX>                   # aprova plano/feature
```

### Quality & Metrics
```bash
didio token-report <FXX>              # consumo de tokens por role
didio rework-report --all             # taxa de rejeicao por feature
didio learnings scan                  # detecta anti-patterns recorrentes
didio lint-diagrams                   # valida 207 diagramas Mermaid
didio guardrail-scan                  # compliance com CLAUDE.md
didio autonomy-check                  # gate de prontidao autonoma
didio pre-review <FXX>               # checks automaticos pre-TechLead
```

### Benchmark
```bash
didio dob-run --fixture <name> --k 3  # roda benchmark K=3
didio dob-score <results-dir>         # calcula score
didio dob-regression <base> <current> # regression gate
didio dob-multi --fixtures a,b,c      # compara fixtures
didio dob-chart <comparison-dir>      # gera HTML com graficos
```

---

## Teste Suite: 1000+ Testes

Todos em **TAP protocol** (parseable, CI-friendly):

```
$ bash tests/F112-dob-optimization-suite.sh
ok 1 - T01-1: spawn-agent has PROMPT_CACHE_DIR
ok 2 - T01-2: _file_mtime() portable mtime function exists
...
ok 80 - CC-5: All 5 new CLI commands in didio dispatch
ok 81 - CC-6: F112 feature dir has 15 files
1..81
TAP: 81/81 passed, 0 failed
# PASS: all F112 DOB optimization tests passed
```

| Suite | Tests | Status |
|-------|-------|--------|
| F112 DOB Optimization | 81/81 | PASS |
| F112 Recovery E2E | 6/6 | PASS |
| F113 Gap Closer | 37/37 | PASS |
| Features F25-F111 | 878+ | PASS |
| **Total** | **1000+** | **ALL GREEN** |

---

## Remote Command Center (Phase 10)

Aplicacao separada em Next.js 16 para controle remoto:

- **5 tabs mobile-first**: Board, Pipeline, Agents, Alerts, Settings
- **Command palette** (Ctrl+K) com fuzzy search
- **Text-to-speech** para status announcements
- **Google OAuth** via NextAuth.js
- **Agent Papa** sincroniza estado local -> remoto via REST

Deploy target: Render (render.yaml pronto).

---

## Velocidade de Entrega

| Sessao | Features | Destaque |
|--------|----------|----------|
| 27-Nov | 10 | F35-F44 (governance + boards) |
| 29-Nov | 16 | F46-F60+F72 (hardening + demo) |
| 30-Nov | 33 | F64-F101 (intelligence + ops) |
| 02-Dez | 2 | F112-F113 (DOB optimization) |

**81 features em 6 meses.** Pico de 33 features em uma unica sessao.

Cada feature passa por: Architect -> Developer -> TechLead -> QA -> Retro.
Nenhuma feature shipped sem review e testes.

---

## Stack Tecnico

| Camada | Tecnologia |
|--------|------------|
| Orquestracao | Bash + Python3 inline |
| Agentes | Claude Code (`claude -p` headless) |
| Modelos | Opus (planning), Sonnet (dev), Haiku (economy) |
| Dashboard | Vite + React + shadcn/ui |
| Unified UI | Python HTTP + single-page HTML |
| Command Center | Next.js 16 + Tailwind + NextAuth.js |
| Desktop | Tauri + TypeScript |
| Testes | TAP protocol (bash) |
| Diagramas | Mermaid (.mmd) |
| Benchmark | DOB v1.0 (12 dims, K=3) |
| Logs | JSONL + meta.json per spawn |

---

## Roadmap: O Que Vem Depois

| Prioridade | Item | Impacto |
|------------|------|---------|
| P0 | Proactive scheduler live (sair do dry-run) | Autonomia real |
| P0 | Deploy command center em Render | Controle remoto |
| P1 | DOB V1 live mode (medir features reais, nao sintetico) | Benchmark real |
| P1 | Token efficiency em producao (medir cache hit rate) | Economia |
| P2 | Multi-projeto dashboard (gerenciar N projetos) | Escala |
| P2 | Plugin marketplace com quality gate | Ecossistema |

---

## Resumo Executivo

**claude-didio-config** e um framework que transforma Claude Code de
uma ferramenta de chat em uma **linha de montagem de software**:

1. **Decompoe** features em tasks paralelas (Architect)
2. **Executa** N developers em paralelo com contexto isolado
3. **Revisa** com TechLead (BLOCKING = REJECTED, sem excecao)
4. **Valida** com QA ponta-a-ponta + retro que alimenta proxima feature
5. **Monitora** com 16 agentes NATO especializados
6. **Mede** com DOB benchmark (12 dimensoes, 100/120 atual)
7. **Protege** com guardrails automatizados (hooks + scanner + gates)
8. **Aprende** com cada feature via retrospectiva + anti-pattern promoter

**85 features. 1000+ testes. 100/120 no benchmark. Zero regressoes.**

---

*Copyright 2026 Eduardo Rutkoski Didio. Todos os direitos reservados.*
