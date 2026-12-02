---
marp: true
theme: default
paginate: true
backgroundColor: #0d1117
color: #c9d1d9
style: |
  section {
    font-family: 'Segoe UI', system-ui, -apple-system, sans-serif;
    background-color: #0d1117;
    color: #c9d1d9;
  }
  h1 {
    color: #58a6ff;
    border-bottom: 2px solid #30363d;
    padding-bottom: 8px;
  }
  h2 {
    color: #58a6ff;
  }
  h3 {
    color: #7ee787;
  }
  strong {
    color: #f0f6fc;
  }
  code {
    background-color: #161b22;
    color: #7ee787;
    padding: 2px 6px;
    border-radius: 4px;
  }
  pre {
    background-color: #161b22 !important;
    border: 1px solid #30363d;
    border-radius: 8px;
  }
  pre code {
    color: #c9d1d9;
  }
  table {
    font-size: 0.85em;
  }
  th {
    background-color: #161b22;
    color: #58a6ff;
    border-bottom: 2px solid #58a6ff;
  }
  td {
    border-bottom: 1px solid #30363d;
  }
  a {
    color: #58a6ff;
  }
  blockquote {
    border-left: 4px solid #58a6ff;
    color: #8b949e;
    background-color: #161b22;
    padding: 8px 16px;
    border-radius: 4px;
  }
  section.lead h1 {
    font-size: 2.5em;
    text-align: center;
    border: none;
    color: #58a6ff;
  }
  section.lead h2 {
    text-align: center;
    color: #8b949e;
    font-weight: 400;
  }
  section.lead p {
    text-align: center;
  }
  .columns {
    display: grid;
    grid-template-columns: 1fr 1fr;
    gap: 24px;
  }
  .highlight {
    color: #7ee787;
    font-weight: bold;
  }
  .metric {
    font-size: 2.5em;
    font-weight: bold;
    color: #58a6ff;
  }
  .metric-label {
    font-size: 0.9em;
    color: #8b949e;
  }
  footer {
    color: #484f58;
    font-size: 0.7em;
  }
---

<!-- _class: lead -->

# claude-didio-config

## Framework Opinativo para Orquestracao de Agentes com Claude Code

**Eduardo Rutkoski Didio**
Dezembro 2026

---

# O Problema

Usar Claude Code direto num projeto grande gera:

- **Contexto poluido** entre tarefas (agente "esquece" ou mistura)
- **Sem paralelismo** (uma coisa de cada vez)
- **Sem aprendizado** (repete os mesmos erros entre features)
- **Sem governanca** (quem aprovou? quem revisou?)
- **Sem metricas** (quantos tokens gastou? quanto tempo levou?)

> O que falta e uma **camada de orquestracao**.

---

# A Solucao

Framework que instala em **1 linha** dentro de qualquer projeto:

```
Claude, instale o framework de
https://github.com/eduardodidio/claude-didio-config
no meu projeto atual.
```

Resultado: projeto ganha **workflow de 4 agentes**, dashboard,
guardrails, retrospectiva, benchmark e **60+ comandos CLI**.

---

# Em Numeros

<div class="columns">
<div>

<span class="metric">85</span>
<span class="metric-label">Features entregues (F25-F113)</span>

<span class="metric">1000+</span>
<span class="metric-label">Testes E2E (TAP protocol)</span>

<span class="metric">16</span>
<span class="metric-label">Agentes NATO (Alpha -> Papa)</span>

</div>
<div>

<span class="metric">100/120</span>
<span class="metric-label">DOB Benchmark Score (83.3%)</span>

<span class="metric">207</span>
<span class="metric-label">Diagramas Mermaid</span>

<span class="metric">92K+</span>
<span class="metric-label">Linhas de codigo (shell)</span>

</div>
</div>

---

# Arquitetura: 4 Agentes em Waves

```
Operador
  |
  v
+-----------------------------------------------+
|            PIPELINE POR FEATURE               |
|                                               |
|  1. ARCHITECT     Decompoe em tasks minimas   |
|                   Agrupa em Waves paralelas   |
|                   Wave 0 = setup (front-load) |
|                                               |
|  2. DEVELOPER     x N em paralelo por Wave    |
|     (isolado)     claude -p (headless, JSONL) |
|                   Arquivos disjuntos por Wave  |
|                                               |
|  3. TECH LEAD     Revisa arq + testes + diag  |
|                   APPROVED / REJECTED          |
|                                               |
|  4. QA            Valida ponta-a-ponta        |
|                   Cria testes que faltam       |
|                   Retrospectiva -> learnings   |
+-----------------------------------------------+
```

**Cada agente roda em processo bash isolado.** Zero contaminacao.

---

# Hierarquia de Agentes NATO

```
Black Hawk (desktop assistant + strategic command)
  |
  +-- Alpha (interface com operador)
  |     +-- Handler (decisoes taticas)
  |     |     +-- GateKeeper (governanca)
  |     +-- Pipeline: Architect -> Developer -> TechLead -> QA
  |
  +-- Bravo      CI/CD intelligence
  +-- Charlie    Framework monitoring
  +-- Delta      Security scanning (OWASP)
  +-- Echo       Communications (reports)
  +-- Foxtrot    Engineering (code health)
  +-- Golf       Logistics (token budget)
  +-- Hotel      Advanced security
  +-- India      Analytics (velocity)
  +-- Juliet     Quality gates
  +-- Kilo       Documentation freshness
  +-- Lima       Observability (flame charts)
  +-- Mike       Cost optimization
  +-- November   Cross-project learning
  +-- Oscar      System health dashboard
  +-- Papa       Remote sync (command center)
```

---

# Two-Board System

```
+--------------------+   triage   +--------------------+
|    WAR ROOM        | ---------> |    STANDARD        |
|    (tatico)        |            |    (estrategico)   |
|                    |            |                    |
|  Cards raw text    |            |  Kanban com        |
|  Ideias, alertas   |            |  prioridades       |
|  Black Hawk Alpha  |            |  Pipeline executa  |
|  tria e promove    |            |  o que entra aqui  |
+--------------------+            +--------------------+
```

- `didio board` serve ambos no browser (porta 8844)
- Command Center com **approve/dismiss inline**
- Dark/light mode, auto-refresh 10s

---

# DOB Benchmark

### Didio Orchestrator Benchmark

12 dimensoes, K=3 runs, escala 0-10 cada:

| # | Dimensao | O que mede |
|---|----------|-----------|
| 1 | Task Decomposition | Qualidade da decomposicao |
| 2 | Parallel Efficiency | Aproveitamento do paralelismo |
| 3 | Context Isolation | Zero contaminacao entre agentes |
| 4 | Token Efficiency | Tokens por LOC entregue |
| 5 | Test Coverage Delta | Cobertura adicionada por feature |
| 6 | Diagram Accuracy | Diagramas refletem implementacao |

---

# DOB Benchmark (cont.)

| # | Dimensao | O que mede |
|---|----------|-----------|
| 7 | Guardrail Compliance | Regras de seguranca seguidas |
| 8 | Recovery Resilience | Recuperacao de rate-limits |
| 9 | Learning Retention | Aprendizados aplicados |
| 10 | Pipeline Autonomy | Execucao sem intervencao |
| 11 | Time to Feature | Tempo wall-clock por feature |
| 12 | Rework Rate | Taxa de rejeicao TechLead/QA |

**Score maximo: 120/120**

> DOB responde: "O framework A e melhor que o B para
> orquestracao multi-agente, e por quanto?"

---

# Evolucao DOB: 86.67 -> 100.0

```
Score
  |
  |                                                 100.0
  |                                    97.0        *****
  |                                   *****       *
  |     86.67                        *           *
  |    *****                        *           *
  |   *                            *           *
  |  *                            *           *
  +--*---------------------------*-----------*--------
     v1 (baseline)               v2 (F112)   v3 (F113)
     Pre-optimization            14 tasks    7 tasks
                                 4 waves     3 waves
```

**+13.33 pontos (+11.1%). Zero regressoes.**

---

# Top 5 Melhorias

| Dimensao | Antes | Depois | Ganho |
|----------|:-----:|:------:|:-----:|
| **Rework Rate** | 6.67 | 8.67 | **+30%** |
| **Token Efficiency** | 5.67 | 7.33 | **+29%** |
| **Pipeline Autonomy** | 5.67 | 7.33 | **+29%** |
| **Guardrail Compliance** | 7.67 | 9.67 | **+26%** |
| **Parallel Efficiency** | 6.67 | 8.00 | **+20%** |

Nenhuma dimensao regrediu. Todas as 12 subiram.

---

# Token Efficiency: -30% de desperdicio

### Problema
Cada agent spawn recarregava o prompt inteiro (100+ linhas x N developers)

### Solucao

- **Prompt cache** -- compila role prompt uma vez por feature,
  reutiliza nos spawns seguintes
- **Wave context extractor** -- developer recebe so ACs pendentes,
  nao o task inteiro (~27% menor)
- **Token dashboard** -- `didio token-report F112` mostra
  consumo por role

---

# Parallel Efficiency: Wave 0 agora e paralelo

### Problema
Wave 0 rodava sequencial; spinlock `sleep 1` causava thundering herd

### Solucao

- **Auto-parallelism** -- detecta arquivos disjuntos entre tasks,
  spawna todos simultaneamente
- **Backoff exponencial + jitter** -- substitui `sleep 1`,
  comeca em 0.1s, dobra ate 5s, random jitter
- **Adaptive scaling** -- auto-detecta CPU cores via `nproc`,
  cap em 8 para evitar rate-limit storms

---

# Guardrail Compliance: De convencao para enforcement

### Antes
Regras no CLAUDE.md, agentes seguiam "na boa vontade"

### Agora: 3 camadas de enforcement

**1. Pre-commit hook** (`.githooks/pre-commit`)
Bloqueia secrets, `.env`, `.pem`, `.key`, `--no-verify`

**2. Pre-push hook** (`.githooks/pre-push`)
Bloqueia force-push em `main`/`master`/`develop`

**3. Guardrail scanner** (`didio guardrail-scan`)
Valida TODAS as regras do CLAUDE.md programaticamente

Ativacao opt-in: `didio install-hooks`

---

# Rework Rate: Prevencao > Correcao

### Antes
TechLead podia dar `APPROVED_WITH_FOLLOWUP` para itens BLOCKING
(feature shipped com problemas, rework depois)

### Agora: 3 portoes de qualidade

**1. TechLead hardened**
Se qualquer finding e BLOCKING -> **REJECTED** (sem excecao)

**2. Anti-pattern gate no QA**
Le index de patterns recorrentes, bloqueia se nao enderecar

**3. Learning promoter**
Anti-patterns com 2+ ocorrencias auto-promovidos a BLOCKING

---

# Pipeline Autonomy

```
MANUAL                    SEMI-AUTONOMO
-----------               ------------------
Operador cria feature     Proactive Scheduler detecta backlog
Operador roda Architect   Approval Chain valida (confianca >= 0.9)
Operador espera           Safety limits (3/hora, pause on fail)
Operador roda TechLead    Autonomy gate (90% test pass)
Operador roda QA          --activate apos 3 dry-runs OK
```

Transicao: `didio blackhawk proactive --activate`
(requer 3 ciclos dry-run bem-sucedidos)

---

# Retrospectiva: Agentes que Aprendem

```
Feature N                        Feature N+1
  |                                 |
  QA roda retro                     Architect le learnings
  |                                 |
  v                                 v
  memory/agent-learnings/           "Na F36 aprendemos que
    architect.md  (114 linhas)       INDEX.md precisa de grep
    developer.md  (173 linhas)       automatico. Aplicar."
    techlead.md   (158 linhas)
    qa.md         (141 linhas)
```

**618 linhas** de learnings substanciais across 12 roles.

**Learning Promoter**: auto-tagueia patterns com 2+ recorrencias
como BLOCKING. **6 patterns** detectados e indexados.

---

# CLI: 60+ Comandos

<div class="columns">
<div>

### Pipeline
```bash
didio spawn-agent <role> <F> <task>
didio run-wave <FXX> <N>
didio run-pipeline <FXX>
didio pipeline-status
```

### Board & Autonomy
```bash
didio board
didio blackhawk auto
didio blackhawk proactive
didio approve <FXX>
```

</div>
<div>

### Quality & Metrics
```bash
didio token-report <FXX>
didio rework-report --all
didio learnings scan
didio lint-diagrams
didio guardrail-scan
didio autonomy-check
didio pre-review <FXX>
```

### Benchmark
```bash
didio dob-run --fixture <name>
didio dob-score <results-dir>
didio dob-regression <a> <b>
```

</div>
</div>

---

# Test Suite: 1000+ Testes

Todos em **TAP protocol** (parseable, CI-friendly):

```
$ bash tests/F112-dob-optimization-suite.sh
ok 1 - T01-1: spawn-agent has PROMPT_CACHE_DIR
ok 2 - T01-2: _file_mtime() portable mtime function
...
ok 81 - CC-6: F112 feature dir has 15 files
1..81
TAP: 81/81 passed, 0 failed
# PASS: all F112 DOB optimization tests passed
```

| Suite | Tests | Status |
|-------|:-----:|:------:|
| F112 DOB Optimization | 81/81 | **PASS** |
| F112 Recovery E2E | 6/6 | **PASS** |
| F113 Gap Closer | 37/37 | **PASS** |
| Features F25-F111 | 878+ | **PASS** |
| **Total** | **1000+** | **ALL GREEN** |

---

# Remote Command Center (Phase 10)

Aplicacao separada em **Next.js 16** para controle remoto:

- **5 tabs mobile-first**: Board, Pipeline, Agents, Alerts, Settings
- **Command palette** (Ctrl+K) com fuzzy search
- **Text-to-speech** para status announcements
- **Google OAuth** via NextAuth.js
- **Agent Papa** sincroniza estado local -> remoto via REST

Deploy target: **Render** (render.yaml pronto)

---

# Velocidade de Entrega

| Sessao | Features | Destaque |
|:------:|:--------:|----------|
| 27-Nov | **10** | F35-F44 (governance + boards) |
| 29-Nov | **16** | F46-F60+F72 (hardening + demo) |
| 30-Nov | **33** | F64-F101 (intelligence + ops) |
| 02-Dez | **2** | F112-F113 (DOB optimization) |

**85 features em 6 meses.** Pico de **33 features** em uma sessao.

Cada feature passa por:
Architect -> Developer -> TechLead -> QA -> Retro

**Nenhuma feature shipped sem review e testes.**

---

# Stack Tecnico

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

# Roadmap

| Prioridade | Item | Impacto |
|:----------:|------|---------|
| **P0** | Proactive scheduler live | Autonomia real |
| **P0** | Deploy command center | Controle remoto |
| **P1** | DOB V1 live mode | Benchmark com features reais |
| **P1** | Token cache hit rate | Economia medida em producao |
| **P2** | Multi-projeto dashboard | Gerenciar N projetos |
| **P2** | Plugin marketplace | Ecossistema extensivel |

---

<!-- _class: lead -->

# Resumo

**claude-didio-config** transforma Claude Code
de uma ferramenta de chat em uma
**linha de montagem de software**

---

<!-- _class: lead -->

<span class="metric">85</span> features
<span class="metric">1000+</span> testes
<span class="metric">100/120</span> benchmark
<span class="metric">0</span> regressoes

**Framework opinativo. Resultados objetivos.**

---

<!-- _class: lead -->

# Obrigado

**Eduardo Rutkoski Didio**
github.com/eduardodidio/claude-didio-config

*Copyright 2026 Eduardo Rutkoski Didio. Todos os direitos reservados.*
