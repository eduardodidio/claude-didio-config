# claude-didio-config

Framework opinativo pro Claude Code. Instala num projeto em segundos,
traz workflow de 4 agentes (Architect → Developer → TechLead → QA) em
Waves paralelas, dashboard de monitoramento (**Didio Agents Dash**),
guardrails de segurança e cerimônia de retrospectiva que faz os agentes
aprenderem com o que deu certo e errado. 85 features, 16 agentes NATO
(Alpha → Papa), DOB benchmark score 100/120, 1000+ testes E2E.

**Copyright © 2026 Eduardo Rutkoski Didio.**

---

## Instalação em 1 linha (recomendado)

Dentro do projeto onde você quer instalar, abra o Claude Code e cole:

```
Claude, instale o framework de https://github.com/eduardodidio/claude-didio-config
no meu projeto atual.
```

Pronto. O Claude clona o repo, roda o `install.sh`, executa o bootstrap
interativo (`/install-claude-didio-framework`), cria `CLAUDE.md`, docs/,
tasks/, agents/, `.claude/`, `memory/agent-learnings/` e te mostra o menu
inicial.

### Instalação manual (avançado)

```bash
curl -sSL https://raw.githubusercontent.com/eduardodidio/claude-didio-config/main/install.sh | bash
cd meu-projeto && claude
> /install-claude-didio-framework
```

---

## Rodando o dashboard localmente

O dashboard é servido por `didio dashboard` a partir de `dashboard/dist/`,
com um symlink `state.json → logs/agents/state.json` gerado pelo watcher.
Essa é a forma correta — `npm run dev` (Vite) **não funciona direto**
porque o fallback SPA do Vite devolve `index.html` pra `./state.json`,
quebrando o parse e travando o carregamento.

```bash
# build único (quando os arquivos do dashboard mudarem)
cd dashboard && npm install && npm run build && cd ..

# subir o dashboard (porta default 7777)
./bin/didio dashboard
# ou noutra porta:
./bin/didio dashboard 8080
```

Abra http://localhost:7777/. O watcher regenera `logs/agents/state.json`
a cada 1s a partir dos JSONL — a UI faz polling e atualiza sozinha.

Se a porta já estiver ocupada (`Address already in use`), provavelmente
já tem um `didio dashboard` rodando. Use `lsof -iTCP:7777 -sTCP:LISTEN`
pra confirmar antes de matar o processo.

---

## Inspirações e refinamentos

Concepts like elicitation, readiness audit, and sharding were inspired by
the **BMAD methodology**, but each strategy was adapted to the specific
needs of downstream projects (`blind-warrior`, `escudo-do-mestre-v1`,
`access-play-create`, `mellon-magic-maker`). The intent is not to port
BMAD verbatim -- it is to distill what works and integrate it into the
existing Architect → Developer → TechLead → QA workflow.

Naming personas (Gandalf/Saruman, T-800/T-1000) are available as optional
themes inspired by Lord of the Rings and Terminator. The operational code
uses the neutral names **Handler** and **GateKeeper**.

Estratégias adotadas e em estudo:

- **Output isolation** (`claude-didio-out/`) — F09 `[ativo]` —
  rascunhos, brainstorms e research vão pra um diretório efêmero,
  gitignored, fora do scan automático dos agentes.
- **Arquivamento de features concluídas** (`archive/`) — F09
  `[ativo]` — feature QA-aprovada migra de `tasks/features/` para
  `archive/features/`; aprendizado fica em `memory/retrospectives/`.
  Reduz custo de descoberta dos próximos agentes spawnados.
- **PRD elicitation antes de planejar** — F11 `[em planejamento]` —
  comando interativo que coleta requisitos com o usuário antes de
  invocar o Architect, gerando rascunhos em
  `claude-didio-out/prd-drafts/`.
- **Readiness audit pré-Wave** — F10 `[em planejamento]` — checa o
  brief antes de disparar Waves; impede execução de tasks com
  contexto incompleto.
- **Sharding de briefs grandes** — F12 `[backlog]` — quebra briefs
  longos em pedaços focados antes do Architect, espelhando a prática
  BMAD de dividir PRDs em épicos.

Cada item linka, quando ativo, para o `_brief.md` da feature
correspondente em `tasks/features/` ou `archive/features/`.

---

## Primeiros passos — menu `/didio`

Depois de instalado, dentro do Claude Code:

```
/didio
```

O menu te dá 1-clique pra:

- 🆕 **Criar feature** — dispara Architect → Waves → TechLead → QA
- 🐛 **Corrigir bug** — feature curta com 1 Wave
- 🔍 **Revisar código** — só o TechLead sobre os commits da branch
- 📊 **Status** — mostra runs recentes e feature atual
- 🖥️ **Abrir dashboard** — `didio dashboard` no navegador
- 📚 **Ver docs** — `docs/`, ADRs, PRDs, diagramas
- 🎓 **Retrospectiva manual** — consolida learnings dos agentes

No terminal, o equivalente é `didio menu` (ou `didio` sem argumentos).

### 💡 Dica: economize tokens usando o menu do terminal

O `/didio` dentro do Claude Code carrega ~260 linhas de prompt no contexto
**antes** de você escolher a opção — e ainda usa `AskUserQuestion`, que é
um round-trip do modelo. Para a maioria das ações (status, dashboard,
listar features, toggles de config) você não precisa do LLM.

**Zero tokens — rode no terminal:**

```bash
didio          # abre o menu (TUI puro em bash)
didio menu     # idem
```

O menu dispara a ação direto (ex: `didio dashboard`, abre docs, toggles)
e só invoca o Claude quando a ação **realmente** precisa de LLM (criar
feature, revisar branch, retro).

**Atalho de dentro do Claude Code:** digite `!didio` no prompt — o
prefixo `!` executa o shell direto na sessão. Mais barato que `/didio`,
mas a saída ainda entra no contexto do modelo. Use `/didio` apenas quando
a próxima ação já é LLM-heavy.

---

## Prompts pré-configurados (copie e cole)

### Criar nova feature

```
Claude, leia CLAUDE.md e crie a feature F0X: <descrição curta>.
Use o workflow didio: Architect → Waves → TechLead → QA.
Ao terminar, atualize o README.md do projeto com o que foi entregue.
```

### Corrigir um bug

```
Claude, temos um bug: <descrição + passos pra reproduzir>.
Crie uma feature curta com 1 Wave. Rode Developer, TechLead e QA.
```

### Revisar código (só TechLead)

```
Claude, rode apenas o agente TechLead sobre os commits desta branch
e me dê um verdict com issues BLOCKING / IMPORTANT / MINOR acionáveis.
```

### Planejar antes de codar (plan mode)

```
Claude, entre em plan mode e explore <área/feature>. Quero um plano com:
contexto, arquivos críticos, passos numerados, verificação end-to-end
e riscos. Não implemente nada ainda.
```

### Retrospectiva manual de feature

```
Claude, rode cerimônia de retrospectiva da feature F0X.
Consolide learnings por role em memory/agent-learnings/<role>.md
e escreva tasks/features/F0X/retrospective.md.
```

### Atualizar diagramas

```
Claude, atualize os diagramas Mermaid em docs/diagrams/ pra refletir
o estado atual do código. Inclua arquitetura e jornada do usuário (BPMN).
```

> ⚠️ **Importante:** antes de iniciar uma nova feature, rode `/clear`
> pra limpar o contexto. Contexto contaminado leva a decisões ruins e
> queima tokens à toa.

---

## O que você ganha

- **Workflow de 4 agentes em Waves paralelas**
  Architect decompõe a feature em tasks mínimas agrupadas em Waves.
  Wave 0 front-loada setup/deps. Waves 1..N rodam Developer em paralelo.
  TechLead revisa. QA valida ponta-a-ponta.

- **Contexto isolado por agente**
  Cada agente é lançado em um novo processo bash (`claude -p`). Zero
  poluição de contexto entre Waves. Tudo streamado em JSONL pra auditoria.

- **Dashboard de monitoramento — Didio Agents Dash**
  Vite + React + shadcn/ui dark obsidian. Mostra Waves, agentes rodando,
  duração, frases temáticas por franquia. Clique numa linha do agente
  pra abrir o log em tempo real estilo terminal. `didio dashboard`.

- **Cerimônia de retrospectiva por feature**
  Ao fim de cada feature, QA consolida aprendizagens por role em
  `memory/agent-learnings/<role>.md`. Cada agente lê o próprio arquivo
  de aprendizagens ao iniciar — os agentes literalmente melhoram a cada
  feature que passa.

- **Guardrails de segurança no CLAUDE.md**
  Sem `rebase` em branches compartilhadas, sem `--force`, sem
  `--no-verify`, sem `git add -A`, sem commitar secrets. Regras claras
  que o Claude Code segue sem precisar lembrar toda vez.

- **Diagramas obrigatórios por feature**
  Architect gera pelo menos 2 diagramas Mermaid por feature:
  **arquitetura** (component/data-flow) e **jornada de usuário**
  (BPMN-style). Ficam em `docs/diagrams/` como documentação viva.

- **README auto-atualizado**
  Toda feature que entrega valor atualiza o `README.md` do projeto
  automaticamente. Você nunca mais esquece de documentar.

- **Easter eggs temáticos por franquia**
  Cada role tem uma franquia padrão: Architect = Star Wars,
  Developer = Senhor dos Anéis, TechLead = Naruto, QA = Pokémon.
  Totalmente customizável em `easter-eggs.json`.

- **Rate-limit auto-resume (F22)**
  `didio spawn-agent` detecta rate-limit da Anthropic no JSONL e suspende
  o agente em vez de falhar. Use `--on-rate-limit=wait|schedule|fail-fast`
  e `DIDIO_CI=1` pra controlar o comportamento. `didio resume-pending`
  ou `didio spawn-agent --help` pra ver todas as flags.

- **Meta-agents: Handler + GateKeeper (opt-in)**
  Handler toma decisoes estrategicas (prioridade, sequenciamento, go/no-go).
  GateKeeper revisa decisoes com checklist de vieses cognitivos. Ambos
  desabilitados por default. Habilite em `didio.config.json` →
  `meta_agents.handler/gatekeeper.enabled`.

- **Highlander mode (opt-in)** — _equivalente a Auto Mode on_
  Ativa o Auto Mode nativo do Claude Code via
  `permissions.defaultMode: "auto"` e mantém um allow-list liberal como
  fallback. Waves rodam sem prompts. Só use em projetos sandboxed.

- **DOB Benchmark (F33)**
  Framework para comparacao objetiva de orquestradores de agentes e modelos LLM.
  12 dimensoes de avaliacao (decomposicao, paralelismo, isolamento, tokens,
  cobertura, diagramas, guardrails, resiliencia, aprendizado, autonomia, tempo,
  retrabalho), K=3 runs por configuracao, regression gate para CI.
  `didio dob-run`, `didio dob-score`, `didio dob-regression`.
  Ver `docs/dob-protocol.md` para a metodologia completa.

---

## Layout do projeto depois do bootstrap

```
meu-projeto/
├── CLAUDE.md                       (instruções + guardrails)
├── README.md                       (auto-atualizado por feature)
├── docs/
│   ├── adr/                        Architecture Decision Records
│   ├── prd/                        Product Requirements Documents
│   ├── diagrams/                   Mermaid (arquitetura + jornada)
│   └── README.md
├── tasks/
│   └── features/                   Manifests + task files por feature
├── agents/
│   ├── orchestrator.md
│   ├── workflows/
│   └── prompts/                    architect, developer, techlead, qa
├── memory/
│   └── agent-learnings/            ← aprendizagens por role (retro)
├── logs/agents/                    (gitignored) JSONL + meta.json
└── .claude/
    ├── settings.json
    ├── commands/                   /didio, /create-feature, /dashboard
    └── agents/
```

---

## Customizando as franquias dos easter eggs

Edite `easter-eggs.json` na raiz do projeto (criado no bootstrap).
Defaults:

| Role       | Franquia padrão      |
|------------|----------------------|
| Architect  | Star Wars            |
| Developer  | Senhor dos Anéis     |
| TechLead   | Naruto               |
| QA         | Pokémon              |

Pra trocar, edite `role_mapping`:

```json
"role_mapping": {
  "architect": ["dragon_ball_z"],
  "developer": ["mario", "one_piece"],
  "techlead":  ["dnd"],
  "qa":        ["kimetsu_no_yaiba"]
}
```

Cada role pode ter 1 ou mais franquias — o sistema escolhe aleatório
dentro da lista. Desabilita geral com `export DIDIO_EASTER_EGGS=0`.

---

## Status

85 features shipped (F25-F113), 1000+ E2E tests, DOB score 100.0/120.

**Phase 1 (backbone)** ✅ install, spawn-agent, run-wave, templates,
prompts, slash commands, project models, Highlander mode.

**Phase 2 (Didio Agents Dash)** ✅ dashboard Vite+React+shadcn com
polling de `state.json`, view de agentes com log modal terminal-style,
view de phrases por franquia.

**Phase 3 (polish + guardrails + UX)** ✅ menu `/didio`, guardrails no
CLAUDE.md, cerimônia de retrospectiva, diagramas obrigatórios (arq +
jornada BPMN), prompts pré-configurados, rebranding "Didio Agents Dash".

**Phase 4-9** ✅ Governance, Scale, Intelligence, Polish, Ops, Web UI.

**Phase 10 (Remote Command Center)** ✅ Next.js command center, mobile UI,
voice control, Agent Papa sync.

**Phase 11 (Performance & Autonomy)** ✅ DOB self-benchmark 86.67 → 100.0/120,
prompt cache, adaptive parallelism, guardrail enforcement, rework prevention.

### Phase 4 — Governance & Automation (F29A-F45)

**F29A (corporate rename)** ✅ Replaced all operational persona names
(T-800/T-1000, Gandalf/Saruman) with neutral names (Handler/GateKeeper).
Config keys, CLI subcommands, filenames, and documentation updated.
Persona themes kept as optional easter-egg content.

**F30 (Kanban Board + Governance Dashboard)** ✅ Visual Kanban board with
5-column pipeline visualization (Backlog, Planning, Running, Review, Done).
Zero-prompt action system: click to unblock, approve, skip, pause, resume,
or cancel features directly from the dashboard. Flag panel with severity
tabs and action buttons. Governance view with active pipelines table,
token budget summary (with 80%+ warnings), flag analytics, and decision
history. Action listener (`didio action-listener`) polls for operator
actions and executes them. Flag library (`didio-flags-lib.sh`) for agents
to raise/resolve flags programmatically. Shared learnings protocol with
JSON schema, export (`didio learnings-export`), import
(`didio learnings-import`), and bidirectional sync
(`didio learnings-sync`) for cross-project knowledge sharing.

**F31 (War Room + Black Hawk Alpha)** ✅ Strategic triage system with two-board
architecture. War Room board (`/warroom` dashboard view) with 5 columns
(Incoming, Triaging, Promoted, Deferred, Archived) for capturing and
managing unstructured strategic items. Black Hawk Alpha meta-agent sits above
Handler/GateKeeper in the agent hierarchy -- observes but does not
override. CLI commands: `didio warroom add|list|show|move` for card
management, `didio blackhawk triage` for AI-assisted card assessment,
`didio blackhawk promote|defer` for card disposition, `didio blackhawk
monitor` for governance pattern detection. Cards are file-based JSON
(`logs/warroom/cards/`) -- git-friendly and dependency-free. Promoted
cards bridge to the Standard Board as feature stubs. Black Hawk Alpha config
in `didio.config.json` under `blackhawk` section.

**F32 (Black Hawk Desktop)** ✅ Tauri v2 native desktop app for Black Hawk
Alpha. System tray icon (green/red/muted), 4-tab mini GUI: Chat (operator
talks to Alpha, action buttons inline), Board (compact Standard Board with
progress bars and blockage indicators), Alerts (severity-grouped with
active/resolved sections), Settings (silent mode, auto-launch, triage
interval, window position, avatar). Rust backend shells out to `didio
blackhawk` CLI for triage/promote/defer. File watcher (notify crate) pushes
real-time board/alert/chat updates to the frontend. Chat persistence via
JSONL (`logs/overlord/chat-*.jsonl`). OS notifications via
tauri-plugin-notification. 18 component tests passing.

**F29B (pipeline automation)** ✅ Autonomous pipeline execution with
state tracking and external control:
- **3-round negotiation loop:** Handler and GateKeeper now negotiate up to
  `negotiation.max_rounds` rounds (default 3) before escalating. Each round
  logged to `logs/governance/G-<id>-round-<N>.json`.
- **Post-work review gate:** After QA, Handler + GateKeeper review completed
  feature output. Same negotiation loop applies.
- **Autonomous pipeline:** `didio run-pipeline <FXX>` executes the full
  pipeline with state tracking, signal-based pause/resume/cancel, and
  token budget integration.
- **Control commands:** `didio pipeline-status`, `didio pipeline-pause`,
  `didio pipeline-resume` for observing and controlling running pipelines.
- **Token budget monitor:** `didio token-monitor` tracks token usage and
  suggests scheduling for pipeline resumption when budget runs low.
- **Install flow:** Persona setup (custom Handler/GateKeeper names),
  machine-aware parallelism suggestion, feature toggle confirmation.

**F33 (DOB Benchmark + BMAD Purge)** ✅ DOB (Didio Orchestrator Benchmark)
framework with 12 evaluation dimensions, K=3 runs per configuration. Runner
(`didio dob-run`), scorer (`didio dob-score`), and regression gate
(`didio dob-regression`) scripts. 4 fixture profiles (example, baseline-v1,
degraded, minimal) for synthetic benchmarking. Smoke test (14 checks) and
integration test (26 checks) passing. Completed BMAD purge: removed remaining
operational references from 5 files (tea.md prompts, didio.md menus), deleted
4 obsolete F27 test files. Historical BMAD docs preserved as reference.
ADR-0011 documenting DOB design and BMAD purge rationale.

**F44 (Live Kanban Board)** ✅ Standalone `didio board` command serving a
zero-dependency Kanban board (Python 3 stdlib HTTP server + single HTML file).
Two alternatable views: War Room (card triage columns) and Standard Board
(pipeline status columns). Dark/light mode with localStorage persistence,
auto-refresh every 10s from live project JSON data, card detail panel.
JSON APIs: `/api/warroom`, `/api/pipelines`, `/api/features`. 8 E2E tests.

**F43 (DOB Benchmark Stress + Edge Cases)** DOB benchmark validation under
adversarial conditions: 13 extreme-value stress tests and 10 edge-case tests
covering all 12 dimensions. Boundary testing for scoring algorithms, handling
of missing/malformed fixture data, NaN/infinity inputs, and dimension weight
extremes. 23 E2E tests.

**F45 (Black Hawk Autonomous Card Advancement)** ✅ Black Hawk Alpha operates
autonomously in a loop: triages incoming War Room cards, auto-promotes high-confidence
recommendations (>= 0.8 threshold), creates alerts for low-confidence or ambiguous
decisions, and surfaces pipeline failures to the operator via the Command Center.
Alert engine (`lib/alert-engine.sh`) manages the full alert lifecycle
(create/approve/reject/expire) with file-based JSON storage in
`logs/warroom/alerts/`. Config keys `blackhawk.auto_advance`,
`auto_confidence_threshold`, `auto_interval_minutes`, `auto_max_promotions_per_cycle`
control loop behavior. CLI: `didio blackhawk auto [--once] [--dry-run]`.
Alert schema (`schemas/alert.schema.json`) validates alert format. Server endpoints
`/api/alerts`, `/api/alerts/approve`, `/api/alerts/reject`, `/api/alerts/approve-all`
enable operator actions from the HTML board. 10 E2E tests covering alert CRUD,
confidence gating, and server endpoints.

### Phase 5 — Scale & Enterprise (F46-F75)

**F46 (Race Condition Fixes + File Locking)** ✅ Python-based file locking
(`lib/didio_filelock.py`) for concurrent card and alert writes. Eliminates
race conditions in multi-agent scenarios where Bravo, Charlie, Delta, and Echo
may write to the same card/alert files simultaneously. 12 E2E tests.

**F47 (Schema Validation on Card/Alert Creation)** ✅ JSON schema enforcement
on card and alert creation. Cards and alerts are validated against
`schemas/card.schema.json` and `schemas/alert.schema.json` before writing.
Invalid payloads produce actionable error messages. 9 E2E tests.

**F48 (Re-promotion Guard + Assessment Parse Robustness)** ✅ Prevents
double-promotion of already-promoted War Room cards. Assessment parser handles
malformed JSON and partial responses gracefully. Guards the promote pipeline
from edge cases discovered in production use.

**F49 (Config Validation at Startup)** ✅ `didio.config.json` is now validated
on every command invocation before subcommand dispatch. Missing required keys
(`models`, `models.architect`, `providers`) produce errors and exit 1; type
mismatches (boolean/number/string/array) and unknown top-level keys produce
warnings. Single `jq` invocation for performance. Bypass with
`--skip-validation` flag or `DIDIO_SKIP_VALIDATION=1` env var. `help` and
`version` are always exempt. 14 E2E tests.

**F50 (Stale Pipeline State Detection + Cleanup)** ✅ Detects abandoned
pipeline state files (older than `stale_timeout_minutes`) and marks them for
cleanup. `didio pipeline-status` now shows stale indicators. Prevents the
Standard Board from showing ghost pipelines.

**F51 (TAP Standardization)** ✅ Standardized all test scripts to TAP (Test
Anything Protocol) output format. Shared helpers (`tests/tap-helpers.sh`)
provide setup, teardown, tap_plan, tap_pass, tap_fail, tap_skip. Upgraded
F35-F42 test suites to use shared helpers. 10 E2E tests.

**F52 (DOB Dimension Validation + Real-World Benchmark)** ✅ Enforces [0,10]
range on all DOB dimension scores. Real-world benchmark run on baseline-v1
scored 99/120 (82.5%). Validation prevents out-of-range scores from corrupting
benchmark history.

**F53 (Board Drag-and-Drop Card Movement)** ✅ HTML5 drag-and-drop in the
Live Kanban Board. Cards can be dragged between columns with server-side
persistence. Visual feedback during drag with drop zone highlighting. 8 E2E
tests.

**F54 (Board Impediment Notifications)** ✅ Browser push notifications, toast
messages, and audio alerts for impediments detected in pipelines. Notification
API with graceful fallback. Configurable notification preferences. 6 E2E tests.

**F55 (Black Hawk Echo -- Communications Agent)** ✅ Fifth NATO phonetic squad
agent. Echo monitors cross-scanner communications, generates inter-agent
reports, and detects stale cards (deferred > 7 days). CLI: `didio echo scan
[--once|--continuous|--dry-run]`. Completes the Alpha-through-Echo NATO squad.
8 E2E tests.

**F56 (MCP Jira Connector)** ✅ Bidirectional sync between War Room cards and
Jira issues. Status mapping (incoming/triaging/promoted/deferred/archived to
Jira statuses) configurable in `didio.config.json`. Sync interval: 15 minutes.
CLI: `didio jira status`, `didio jira sync`. Custom field mapping for War Room
card IDs.

**F57 (Multi-LLM Provider Abstraction)** ✅ Provider abstraction layer
supporting Claude, OpenAI, and Gemini. Each agent role can be assigned a
different provider in `didio.config.json`. Provider validation ensures
referenced providers have valid binaries. CLI: `didio llm list`.

**F58 (External VM Resource Management)** ✅ SSH-based remote agent execution
on external VMs. VM pool configuration in `didio.config.json` with per-VM
capabilities and agent limits. File sync via rsync with configurable excludes.
CLI: `didio vm list`, `didio vm sync`, `didio vm exec`.

**F59 (Presentation Package v2)** Updated leadership presentation materials
covering features through Phase 4. Slide deck, executive summary, and demo
script refreshed with new agent roster and autonomy features.

**F42 (Squad Dashboard)** ✅ Visual health panel in Black Hawk Desktop app.
5th tab "Squad" shows per-scanner status (Bravo/Charlie/Delta) with color-coded
indicators, correlation alerts, and scan trigger button. React hook
`useSquadHealth` polls squad-report JSON. 14 structural E2E tests. ADR-0020.

**F41 (Squad Orchestrator)** ✅ Coordinated Bravo+Charlie+Delta scanning via
single command `didio squad scan`. Cross-scanner correlation detects 5 compound
risk patterns (pipeline+shell, spawn+state, secret+auto, token+multi,
guardrails+shell). Combined squad report with per-scanner enable/disable.
7 E2E tests. ADR-0019.

**F40 (Black Hawk Delta -- Security Agent)** ✅ Fourth NATO phonetic squad agent.
Delta scans for secrets (.env, *.pem, API keys), dangerous shell patterns
(eval, rm -rf, curl|bash, chmod 777), guardrail completeness in CLAUDE.md,
and overly permissive .claude/settings.json. CLI: `didio delta scan
[--once|--continuous|--dry-run]`. 11 E2E tests. ADR-0018. Completes the core
squad: Alpha (strategy), Bravo (CI/CD), Charlie (monitoring), Delta (security).

**F39 (Black Hawk Charlie -- Monitoring Agent)** ✅ Third NATO phonetic squad
agent. Charlie monitors framework operational health: agent spawn success rates,
feature velocity, learnings growth, and watcher liveness. Same scanner ->
aggregator -> card pattern as Bravo. CLI: `didio charlie monitor
[--once|--continuous|--dry-run]`. 12 E2E tests. ADR-0017.

**F38 (Leadership Forum Presentation)** ✅ Marp-compatible slide deck (14 slides)
covering the full framework journey: 4-agent workflow, Black Hawk squad, two-board
system, DOB benchmark, Bravo intelligence, Knowledge Mesh, guardrails, and roadmap.
Live demo script with 8 steps + contingency fallbacks. Speaker notes embedded.
ADR-0016.

**F37 (Knowledge Mesh cross-project)** ✅ Cross-project knowledge sharing via
mesh registry. `didio mesh register <path>` adds projects to the mesh.
`didio mesh sync` broadcasts learnings from each project to all siblings using
the existing export/import infrastructure. `didio mesh query <keywords>` searches
learnings across all registered projects with role/project filters. Registry at
`~/.didio/mesh-registry.json` (user-level). 15 E2E tests. ADR-0015.

**F36 (Black Hawk Bravo -- Intelligence Agent)** ✅ First NATO phonetic squad
expansion. Bravo is a CI/CD intelligence sub-agent that scans pipeline health,
flag status, token budget, and governance drift. Four modular scanners detect
anomalies (stuck/failed pipelines, stale flags, blocked features, low
confidence, escalation spikes). Findings are aggregated into JSON reports
(`logs/agents/bravo-report-*.json`) and critical/warning anomalies automatically
raise War Room cards for Alpha's strategic triage. CLI: `didio bravo monitor
[--once|--continuous|--dry-run]`. 18 E2E tests with synthetic fixtures.
ADR-0014 documenting the intelligence agent architecture.

**F35 (War Room Live Fire)** ✅ Fixed the promote-to-pipeline bridge: `didio
blackhawk promote` now creates the directory structure
(`tasks/features/FXX-<slug>/FXX-README.md`) the Architect expects instead of a
loose temp file. Consolidated duplicated triage/promote logic from three
locations into a single source of truth in `bin/didio-blackhawk-promote.sh`.
E2E test validates the full card-create -> assess -> promote -> verify-directory
flow. Operational runbook covers complete card lifecycle.
ADR-0013 documenting the promotion fix and triage consolidation decisions.

**F34 (Desktop Wiring)** ✅ Wired every Black Hawk Desktop component to its
real backend data source. Chat spawns `claude -p` for AI responses with JSONL
persistence. Board reads `logs/agents/pipeline-*.state.json` for real pipeline
status. Alerts read from correct `logs/agents/flags/` path. Tray icon reflects
alert severity (red on critical, green when clear). File watcher pushes
real-time updates to the React frontend. Tauri v2 capabilities updated for
shell execution. ADR-0012 documenting the pipeline-state-as-board-data decision.

**F60 (Desktop E2E)** ✅ End-to-end validation suite for the Black Hawk
Desktop Tauri app. Added missing `get_squad_report` Rust command (was invoked
from TypeScript but had no Rust implementation). Fixed `notify` crate
cross-platform support (removed macOS-only `macos_kqueue` feature). Created
`bin/didio-desktop-build.sh` with `--check-only` validation mode. 15-assertion
TAP smoke test (`tests/F60-desktop-e2e.sh`) validates config schemas, source
integrity, dependency completeness, TS-to-Rust command parity, version
consistency, and icon assets.

**F63 (DOB Multi-Feature Benchmark K=3)** ✅ Multi-feature DOB benchmark
comparing 3 real delivered features across size categories: F47 (small -- Schema
Validation), F55 (medium -- Echo Agent), F46 (large -- Race Conditions). K=3
runs per fixture with statistical variance analysis. New CLI commands:
`didio dob-multi --fixtures F47-real,F55-real,F46-real --k 3` runs all fixtures
and produces `comparison.json` with per-fixture summaries, cross-fixture
dimension comparison, and size-category analysis. `didio dob-chart` generates an
HTML grouped bar chart (12 dimensions x 3 features) with summary cards, detail
table, and color-coded scores. Results confirm expected size ordering: small
features score higher than medium, medium higher than large. 18 E2E tests.

**F75 (Proactive Scheduler)** Black Hawk work-stealing loop that transforms the
agent from reactive to proactive. Cron-like scheduler continuously scans backlog,
plans everything it can, skips blocked items, advances in-progress work, retries
failures with exponential backoff, and never idles when there is actionable work.
Item state machine: backlog -> planning -> plan-ready -> [approval gate] ->
approved -> creating -> in-progress -> done/failed. Approval CLI
(`didio approve <FXX> | --all-plans | --all`), board API endpoints
(`/api/scheduler/status`, `/api/scheduler/approve`, `/api/scheduler/pause`,
`/api/scheduler/resume`), signal control (pause/resume/stop), daemon mode,
configurable parallelism limits and backoff. Disabled by default
(`blackhawk.proactive.enabled: false`). 20 E2E tests.

**F61 (Confluence MCP Connector)** Bidirectional sync between local
`docs/adr/*.md` and `docs/prd/*.md` files and Confluence spaces. Same
architectural pattern as the Jira connector (F56). Sidecar
`.confluence-meta.json` files track page linkage with page_id, version,
and last_sync timestamp. Markdown-to-Confluence storage format conversion.
CLI: `didio confluence status`, `didio confluence push`, `didio confluence
pull`, `didio confluence link`, `didio confluence sync`. Configurable via
`integrations.confluence` in `didio.config.json`. Supports token and PAT
authentication via environment variables. 15 E2E tests.

**F62 (Slack MCP Connector)** Send Black Hawk alerts to Slack channels and
receive commands via Slack mentions (@blackhawk scan, @blackhawk status). Same
architectural pattern as the Jira connector (F56). Webhook and Bot Token auth
support. Command polling extracts @blackhawk mentions from a commands channel
and routes them to didio CLI (scan, status, approve, queue, help). Alert
notifications are color-coded by type (red=failed_pipeline, yellow=low_confidence,
orange=escalation). CLI: `didio slack status`, `didio slack send`, `didio slack
test`, `didio slack listen [--once]`, `didio slack notify`. Configurable via
`integrations.slack` in `didio.config.json`. 16 E2E tests.

**F73 (Onboarding Guide)** Comprehensive step-by-step onboarding guide for new
teams adopting the framework. Main guide (`docs/onboarding/README.md`) covers 8
sections: prerequisites, quick start (5 min), configuration guide, first feature
pipeline walkthrough, board system, agent hierarchy, customization, and
troubleshooting. Quick reference card (`docs/onboarding/quick-reference.md`) with
all `didio` subcommands in tables. Annotated example config
(`docs/onboarding/example-didio-config.json`) with recommended defaults for new
teams. Architecture and onboarding journey Mermaid diagrams. 12 E2E tests.

**F68 (Multi-Project Dashboard)** Unified view across all projects registered in
the didio mesh registry. Scanner library (`lib/multi-project-dashboard.sh`)
following the echo-communications pattern with four scanners: project discovery
(reads mesh registry, classifies projects as active/stale/unknown), cross-project
velocity (features delivered per week over 14-day window), squad health aggregation
(reads latest squad reports per project), and War Room summary (card counts by
status across all projects). CLI (`didio multiproject` / `didio mp`) with
subcommands: `scan` (all scanners + JSON report + War Room cards), `overview`
(human-readable project summary), `dashboard` (generates and serves a
self-contained HTML dashboard on port 8855). Dashboard features: project inventory
table, velocity bar chart, health status grid, War Room summary, dark/light mode,
auto-refresh every 30 seconds, responsive layout. Configured via `multi_project`
block in `didio.config.json`. 12 E2E tests.

**F71 (Remote Agent Pools)** Fleet-level VM management extending F58's single-VM
execution. Library (`lib/agent-pool.sh`) with 4 scanners: capacity tracking
(total/used/available slots), health monitoring (healthy/degraded/offline per VM),
balance detection (flags imbalanced agent distribution), and auto-scaling
recommendations (scale-up when queue exceeds capacity, scale-down when idle).
Least-loaded allocation (`pool_allocate_balanced`) replaces round-robin, picking
the VM with the lowest running/max ratio. CLI (`didio pool`) with subcommands:
`scan`, `status`, `capacity`, `allocate`. War Room integration creates
`[AgentPool]` cards for actionable findings. Configure fleet behavior in
`didio.config.json` under `vm.fleet`. 12 E2E tests.

**F72 (Demo Environment)** Reproducible demo environment with synthetic data
seeding. `didio demo setup|start|teardown|reset|status` for quick demos.
Generates sample War Room cards, pipeline states, and board data.
Teardown cleans everything. 12 E2E tests.

**F70 (CI/CD Pipeline Integration)** GitHub Actions and Jenkins integration for
the didio pipeline. CLI (`didio cicd`) with subcommands: `status` (config
summary), `generate` (create GitHub Actions workflow YAML files from templates),
`results` (format pipeline state as markdown), `post-results` (post to PR via
`gh` CLI), `trigger` (fire Jenkins builds via webhook). Reusable base workflow
template (`templates/github-workflow-base.yml`) with didio setup, pipeline
execution, and results posting. Per-feature workflow template triggered on PR
path changes. Jenkins pipeline template (`templates/jenkins-pipeline.groovy`)
with parameterized builds and artifact archiving. DOB regression gate integration.
All tools degrade gracefully when `gh`/`curl` are unavailable. Configure in
`didio.config.json` under `cicd`. 15 E2E tests.

### Phase 6 — Intelligence & Enterprise Readiness (F76-F87)

**F76 (India Analytics Agent)** Ninth NATO phonetic squad member -- Analytics
specialist providing predictive delivery intelligence. Four scanners: Velocity
(features/week over rolling 7d/14d/30d windows with acceleration/deceleration
detection), Bottleneck (stage duration ranking with configurable threshold
flagging at >2x median), Trends (numpy-free linear regression on cycle time and
throughput with R-squared fit), Forecast (backlog vs velocity sprint projection
with scope creep detection). CLI (`didio india`) with subcommands: `scan` (all
scanners), `forecast` (velocity + completion projection), `bottlenecks` (stage
ranking), `trends` (regression analysis). Squad Orchestrator correlation:
velocity decreasing + bottleneck detected = delivery risk. War Room cards with
`[India]` prefix and deduplication. Configure in `didio.config.json` under
`meta_agents.blackhawk_india`. 12 E2E tests.

**F77 (Juliet Quality Intelligence Agent)** Tenth NATO phonetic squad member --
Quality specialist providing test coverage analysis, flaky test detection,
quality gate enforcement, and regression prediction. Four scanners: Coverage
(maps tests/F*-*.sh to source modules in lib/*.sh and bin/* by naming
convention and content grep), Flaky Detection (scans pipeline state files for
features with inconsistent pass/fail results across runs), Quality Gates
(configurable thresholds: min_coverage_pct, max_flaky_pct, max_cycle_time,
min_test_count with pass/fail reporting), Regression Prediction (flags changed
modules without tests and recently failed features). CLI (`didio juliet`) with
subcommands: `scan` (all scanners), `coverage` (human-readable coverage report),
`gates` (threshold check, exit 1 on failure), `predict` (regression risk report).
Squad Orchestrator correlation: quality gate failure + decreasing velocity =
quality-induced slowdown. War Room cards with `[Juliet]` prefix and
deduplication. Configure in `didio.config.json` under
`meta_agents.blackhawk_juliet`. 12 E2E tests.

**F78 (Kilo Documentation Automation Agent)** Eleventh NATO phonetic squad
member -- Documentation specialist providing doc freshness checks, API doc
generation, changelog generation, and doc coverage analysis. Four scanners:
Doc Freshness (compares PRD mtimes with source lib/bin files, flags stale
docs), API Doc Generation (inventories exported functions and CLI commands,
flags undocumented functions), Changelog Generation (builds structured
changelog from git history and pipeline state files grouped by feature),
Doc Coverage (checks per-feature existence of PRD, architecture diagram,
journey diagram, and README mention, computes coverage %). CLI (`didio kilo`)
with subcommands: `scan` (all scanners), `changelog` (human-readable
changelog), `api-docs` (API reference), `freshness` (staleness check).
Squad Orchestrator correlation: stale docs + new features = documentation
debt. War Room cards with `[Kilo]` prefix and deduplication. Configure in
`didio.config.json` under `meta_agents.blackhawk_kilo`. 12 E2E tests.

**F69 (Knowledge Mesh Live)** Extends the Knowledge Mesh (F37) from manual
export/import to real-time cross-project sync with pattern detection. Four
scanners: Sync Status (compares learnings file mtimes vs last sync timestamps
to detect out-of-sync projects), Pattern Detection (finds common lessons across
2+ projects via substring matching, recurring failure types, common techniques),
Drift Detection (identifies practices adopted by some projects but missing in
others, ranked by adoption ratio), and Recommendations (generates actionable
suggestions: drift adoption, pattern standardization, staleness alerts). Sync
executor (`mesh_live_sync_now`) copies new learnings sections between projects
and updates sync state. CLI (`didio mesh live`) with subcommands: `scan`
(detect sync needs + patterns), `sync` (perform live sync), `patterns`
(human-readable cross-project patterns report), `status` (sync status per
project). War Room cards created with `[MeshLive]` prefix and deduplication.
Reports capped at 50 with auto-pruning. Configure in `didio.config.json`
under `mesh.live`. 12 E2E tests.

**F64 (Foxtrot Engineering Agent)** Sixth NATO phonetic squad member --
Engineering specialist that merges Architect + Developer scanning for quick
tasks, fixes, and refactoring. Four scanners: Quick Fix Detection (scans War
Room cards + backlog for quick-fix/refactor/small items), Code Health (scans
`lib/*.sh`, `bin/*`, `agents/prompts/*.md` for TODO/FIXME/HACK/XXX patterns),
Plan Validation (validates architect plan.json files for missing references,
orphan dependencies, wave structure), and Implementation Readiness (checks
features with plans but no pipeline state, verifies prerequisites). CLI
(`didio foxtrot`) with subcommands: `scan` (all scanners), `health` (code
health report), `readiness` (implementation readiness report). Integrated
into Squad Orchestrator with cross-scanner correlation: quick-fix items +
code health issues = tech debt accumulating. Configurable patterns via
`meta_agents.blackhawk_foxtrot.codehealth_patterns`. 12 E2E tests.

**F65 (Golf Logistics Agent)** Seventh NATO phonetic squad member --
Logistics specialist handling token budget tracking, resource scheduling,
cost projection, and historical analytics. Four scanners: Token Budget
(tracks usage across pipeline state files, alerts at configurable thresholds
70%/90%), Resource Utilization (monitors parallelism vs configured capacity,
flags under-utilization and overload), Cost Projection (projects backlog cost
from historical token data, categorizes by feature size from DOB results or
task count), Schedule Optimization (analyzes pipeline timing patterns, peak
hours, recommends batching). CLI (`didio golf`) with subcommands: `scan`
(all scanners), `budget` (human-readable token budget report), `cost`
(cost projection report). Integrated into Squad Orchestrator with
cross-scanner correlation: token budget critical + multiple active
pipelines = cost overrun risk. Configurable via
`meta_agents.blackhawk_golf`. 12 E2E tests.

**F66 (Hotel Advanced Security Agent)** Eighth NATO phonetic squad member --
Advanced Security specialist that provides deep application security scanning
beyond Delta's basic hygiene. Four scanners: OWASP Top 10 (pattern-matches
code for injection, XSS, broken auth, sensitive data exposure, broken access
control, security misconfig, known vulnerable components, insufficient
logging), Dependency Vulnerabilities (scans package.json, requirements.txt,
Cargo.toml for known CVE patterns, missing lockfiles, unpinned deps),
Security Posture (aggregates Delta + Hotel findings into weighted 0-100
score with historical trend tracking), Remediation Engine (generates
specific fix suggestions with code examples and priority levels). CLI
(`didio hotel`) with subcommands: `scan` (all scanners), `owasp`
(human-readable OWASP report), `posture` (security posture report).
Integrated into Squad Orchestrator with cross-scanner correlations: OWASP
findings + Delta secrets = critical security posture; dependency
vulnerabilities + failed pipelines = supply chain risk. Configurable via
`meta_agents.blackhawk_hotel`. 12 E2E tests.

**F67 (Squad Auto-Healing)** Cross-cutting self-healing capability for the
Black Hawk squad. Detects stuck pipelines (stale running state past configurable
threshold), zombie signals (stop signal present but pipeline still running),
orphan lock files (lock with no active pipeline), and agent health degradation
(critical streaks across squad reports). Recovery is conservative: marks stale
pipelines as failed, removes orphan locks, marks zombie pipelines as stopped,
and creates War Room cards recommending restart -- never auto-restarts pipelines.
Rate-limited to max N recoveries per hour. Append-only healing log for full
audit trail. CLI (`didio heal`) with subcommands: `scan` (detect only), `heal`
(detect + recover), `status` (human-readable report). Integrated into Squad
Orchestrator as a post-scan step with correlation: stuck pipelines + critical
agent health = system degradation. Configurable via `auto_healing` block in
`didio.config.json`. 14 E2E tests.

**F74 (Video Demo Recorder)** Scriptable demo recorder for async stakeholder
sharing. Recorder library (`lib/demo-recorder.sh`) following the
echo-communications pattern with core functions: session init, step recording
with stdout/stderr/timing capture, narration attachment, screenshot markers,
session finalization with computed totals, markdown generation, and self-contained
HTML generation. HTML replay features animated terminal typing, play/pause/speed
controls, step navigation sidebar, dark terminal theme (green on black), and
zero external dependencies. Pre-built demo scripts: `full-walkthrough.sh`
(12-step comprehensive demo covering all major features) and `quick-demo.sh`
(5-step highlights for time-constrained presentations). CLI integrated into
existing `didio demo` subcommand: `didio demo record <script>`,
`didio demo replay <session>`, `didio demo list`. Scanner functions
(`_demo_scan_sessions`, `_demo_scan_coverage`) for squad integration.
Session data stored as JSON in `logs/demo-sessions/`. Configurable via
`demo` block in `didio.config.json`. 12 E2E tests.

**F79 (Audit Trail)** Enterprise-grade immutable audit trail with tamper-evident
hash chain. Every significant framework action (pipeline start/end, card
create/promote/defer, agent spawn/complete, config changes, approvals) is logged
to `logs/audit/audit-trail.jsonl` as one JSON object per line. Each entry
includes a SHA-256 hash computed from `seq + timestamp + actor + action + target
+ prev_hash`, creating a chain where any modification is detectable. Library
(`lib/audit-trail.sh`) following the echo-communications pattern with core
functions: `audit_log`, `audit_log_change`, `audit_verify_chain`,
`audit_get_session_id`. Four scanners: Integrity (walks the full chain
recomputing hashes, flags broken links), Activity (action counts per actor, top
actions, timeline), Compliance (checks paired actions -- every pipeline.start
needs a pipeline.end, every card.promote needs prior card.triage), Anomalies
(unknown actors, high action rate >100/minute, off-hours actions). Report
generators: compliance report and activity report. CLI (`didio audit`) with
subcommands: `scan` (all scanners), `log` (manual entry), `report` (compliance),
`verify` (hash chain check), `tail` (last N entries). War Room cards with
`[Audit]` prefix and deduplication. Reports capped at 50 with auto-pruning.
Configure in `didio.config.json` under `audit`. 14 E2E tests.

**F81 (SLA Monitor)** Pipeline time targets with breach alerts. Defines SLA
targets per pipeline stage (architect, developer, qa, etc.) in
`didio.config.json` under `sla`. Four scanners: Breaches (compares actual stage
durations against targets -- warning at 80%, critical at 100%+), Compliance
(computes % of stages within target over a rolling 14-day window, flags stages
below 80% compliance), Latency (P50/P90/P99 percentile metrics per stage type,
flags when P90 exceeds target), Targets (validates that all pipeline stages have
defined SLA targets, suggests targets from historical P90 for stages without
explicit targets). Library (`lib/sla-monitor.sh`) following the
echo-communications pattern. CLI (`didio sla`) with subcommands: `scan` (all
scanners), `report` (compliance), `breaches` (current breaches), `latency`
(percentile metrics). War Room cards with `[SLA]` prefix and deduplication.
Reports capped at 50 with auto-pruning. SLA is OFF by default
(`sla.enabled=false`). 12 E2E tests.

**F80 (RBAC)** Role-Based Access Control for squad actions. Four roles out of
the box: `operator` (full access), `developer` (pipelines, cards, boards,
agents), `viewer` (read-only), `auditor` (audit + reports). Library
(`lib/rbac.sh`) with core functions: `rbac_check` (permission gate),
`rbac_assign` (user-role mapping), `rbac_current_user` (identity resolution from
`DIDIO_USER` / `whoami` / default), `rbac_list_roles`, `rbac_list_users`. Four
scanners: Assignments (report user-role state, flag invalid roles), Permissions
(flag overly permissive setups where everyone is operator, detect uncovered
actions), Violations (cross-check audit trail for actions by unauthorized users),
Hygiene (stale users never seen in audit, empty roles, missing definitions). CLI
(`didio rbac`) with subcommands: `scan`, `assign`, `check`, `list`, `roles`,
`matrix`. RBAC is OFF by default (`rbac.enabled=false`, `rbac.enforce=false`).
When `enforce=false`, checks always pass but log advisory messages for would-be
denials. War Room cards with `[RBAC]` prefix and deduplication. Reports capped
at 50 with auto-pruning. Configure in `didio.config.json` under `rbac`. Wildcard
permissions supported (`audit.*` matches `audit.scan`, `audit.report`, etc.).
12 E2E tests.

**F82 (Plugin SDK)** Custom agent creation API. Library (`lib/plugin-loader.sh`)
with core functions: `plugin_discover` (scan `plugins/` for valid manifests),
`plugin_load` (validate + source scanner.sh), `plugin_create` (scaffold from
templates), `plugin_install` (copy external plugin), `plugin_remove`, `plugin_list`
(table with name/version/status), `plugin_validate` (check manifest structure).
Plugin manifest format (`plugin.json`) with name, version, description, scanners,
commands, config_schema, enabled flag. Four scanners: Installed (report all plugins
with version/status), Health (validate manifests + check scanner.sh syntax),
Updates (placeholder for registry comparison), Conflicts (detect duplicate scanner
or command names across plugins). Template files in `templates/plugin/` for
scaffolding. CLI (`didio plugin`) with subcommands: create, install, remove, list,
scan, validate. Configuration in `didio.config.json` under `plugins` (enabled, dir,
auto_load, allow_network_install, max_plugins). Report writer and War Room card
creator follow standard squad pattern. 12 E2E tests.

**F83 (Agent Marketplace)** Shared plugin registry for discovering, publishing,
installing, and rating plugins/agents across teams. Library (`lib/marketplace.sh`)
with core functions: `mkt_publish` (register plugin from `plugin.json` manifest),
`mkt_browse` (list plugins with version/rating/installs table), `mkt_search`
(find by name, description, or tags), `mkt_install` (copy from registry source
to local `plugins/` directory, increment install counter), `mkt_rate` (1-5 star
rating with rolling average), `mkt_info` (detailed plugin metadata). Four
scanners: Registry (total plugins, avg rating, most popular, recently published),
Installed (compare local vs registry -- detect custom, available, and outdated
plugins), Quality (check for README, tests, stable version, description),
Adoption (install counts, rating distributions, flag low-rated below threshold).
CLI (`didio marketplace` / `didio mkt`) with subcommands: browse, publish,
install, rate, search, info, scan. Registry at `~/.didio/marketplace-registry.json`
(shared across projects, created on first use). War Room cards with `[MKT]`
prefix for scanner issues. Configure in `didio.config.json` under `marketplace`.
12 E2E tests.

**F84 (Interactive TUI Dashboard)** Full-screen terminal dashboard built with
Python curses for real-time monitoring of pipelines, War Room cards, and squad
health directly in the terminal. Complements the browser-based board with a
lightweight, zero-dependency alternative that works over SSH and in headless
environments. Scanner library (`lib/tui-manager.sh`) with 4 scanners:
Environment (python3 + curses check), Data Sources (pipeline states, cards,
squad reports), Config (validate tui block), Sessions (active session check).
Python curses app (`lib/tui-dashboard.py`) with tabbed panels, auto-refresh,
dark/light themes, keyboard navigation (Tab between panels, r to refresh,
q to quit). CLI (`didio tui`) with subcommands: launch, scan, check.
Configure in `didio.config.json` under `tui`. 12 E2E tests.

**F85 (Smart Routing)** AI-driven task routing based on agent performance
metrics. Collects pipeline stage data (success rate, speed, rework rate) from
`pipeline-*.state.json` files and computes a composite 0-100 score per agent
role. Score engine uses configurable weights (default: success 40%, speed 30%,
no-rework 30%). Recommender picks the best-performing agent for a given task
type, with round-robin fallback when insufficient data exists. Four scanners:
Scores (rank agents, flag underperformers below threshold), Patterns (detect
repeated routing and recurring failures from history), Efficiency (compare
routed vs unrouted pipeline cycle times), Fairness (check work distribution
balance, flag agents exceeding max percentage threshold). CLI (`didio routing`)
with subcommands: scan, scores, recommend, history, update. Data files:
`routing-scores.json` and `routing-history.json` in `logs/agents/`. Configure
in `didio.config.json` under `routing`. Routing is OFF by default. 12 E2E tests.

**F86 (Self-Tuning Agents)** Advisory prompt optimization system where agents
analyze their own pipeline outcomes and suggest prompt improvements. Library
(`lib/self-tuning.sh`) following the echo-communications pattern with core
functions: `tune_analyze_outcomes` (compute success rate, avg duration, failure
patterns from pipeline states per role), `tune_suggest` (generate pending
suggestions with reasoning and expected impact), `tune_apply`/`tune_reject`
(track suggestion lifecycle), `tune_history` (show suggestion history filtered
by role). Four scanners: Outcomes (per-role success rates with declining
performance detection over last 5 features), Suggestions (pending count vs
max threshold), Effectiveness (before/after comparison for applied suggestions,
flags regressions), Prompts (staleness check -- flags prompts older than 14
days with pending suggestions). Report generators: suggestions report and
effectiveness report. CLI (`didio tune`) with subcommands: scan, analyze,
suggest, apply, reject, history. Data files: `tuning-analysis-<role>.json`
and `tuning-suggestions.json` in `logs/agents/`. War Room cards with
`[Tuning]` prefix and deduplication. Self-tuning is ADVISORY only -- suggests
changes, operator decides. Configure in `didio.config.json` under `tuning`.
Tuning is OFF by default. 12 E2E tests.

**F87 (Predictive Scheduler)** Forecast-based work planning that extends the
proactive scheduler (F75). Estimates pipeline durations based on task count and
size categories (small <= 3 tasks = 30min, medium 4-6 = 60min, large > 6 =
120min) using configurable defaults. Library (`lib/predictive-scheduler.sh`)
with core functions: `pred_estimate_duration` (task count -> size -> minutes),
`pred_plan_schedule` (read backlog, slot-based scheduling respecting
max_parallel_features), `pred_detect_conflicts` (find time overlaps and large
feature contention), `pred_generate_calendar` (day-by-day view with time
slots), `pred_compare_actual` (predicted vs actual duration with MAE and %
within target). Four scanners: Schedule (summary + risk flags for large
features), Conflicts (overlap detection), Accuracy (prediction quality
metrics), Capacity (peak parallelism and utilization analysis with adjustment
suggestions). CLI (`didio schedule`) with subcommands: scan, plan, calendar,
conflicts, accuracy. Data file: `predicted-schedule.json` in `logs/agents/`.
Reports: `pred-report-*.json`. War Room cards with `[PredScheduler]` prefix
and deduplication. Configure in `didio.config.json` under
`predictive_scheduler`. Predictive scheduling is OFF by default. 12 E2E tests.

### Phase 7 — Polish & Intelligence (F88-F93)

**F88 (Presentation Package v3)** Updated presentation covering all 62 features
across Phases 0-6. Includes 34-slide deck (`docs/presentation/slides-v3.md`),
executive summary, 15-step demo script, full feature matrix (64 entries),
squad roster (11 agents + cross-cutting systems), and ROI calculator.
Master architecture diagram showing all layers. 12 E2E tests.

**F89 (Full Regression Test Suite)** Master test runner that discovers and executes
all `tests/F*-*.sh` files in batch. Library (`lib/test-runner.sh`): discover,
run_one, run_all, generate_report (JSON + TAP), compare_history (detect regressions).
Scanners: coverage, history trends, flaky test detection, duration analysis.
CLI: `didio test all|report|history|coverage`. Config: `test_runner` block. 12 E2E tests.

**F90 (Agent Telemetry)** OpenTelemetry-style tracing across pipeline stages.
Every agent action produces a span with timing, parent-child relationships.
Library (`lib/telemetry.sh`): start/end span, events, trace retrieval,
waterfall view. Scanners: trace stats, P50/P90/P99 latency, errors, critical path.
CLI: `didio telemetry scan|trace|waterfall|stats`. Config: `telemetry` block. 12 E2E tests.

**F91 (Natural Language Board)** Create War Room cards and interact with the board
via natural language. 20 regex patterns across 7 action types (create, promote,
defer, archive, query, status, prioritize). Fuzzy keyword fallback. Library
(`lib/nl-board.sh`): parse_intent, execute_intent, suggest_completion.
CLI: `didio say <text>`, `didio nl scan|patterns|history`. Config: `nl_board` block.
12 E2E tests.

**F93 (Microsoft Teams MCP)** MCP connector for Microsoft Teams following the Slack
pattern (F62). Send messages and Adaptive Cards to channels, poll for @blackhawk
mentions. Mock server for testing. 3 Adaptive Card templates (alert, status, summary).
Scanners: config validation, connectivity, message stats, errors.
CLI: `didio teams send|scan|status|test`. Config: `integrations.teams` block. 12 E2E tests.

### Phase 8 — Operational Mastery (F94-F101)

**F94 (Telemetry Flame Chart — Lima)** Browser-based flame chart visualization
for pipeline traces. Self-contained HTML with CSS stacked bars, color-coded by
status (green/red/yellow), hover for span details. Lima agent scanners: trace
inventory, slow span detection, error rates, depth distribution.
CLI: `didio telemetry viz|list|summary`, `didio lima scan`. 12 E2E tests.

**F95 (Intelligent Cost Optimizer — Mike)** Agent that monitors token usage and
auto-selects cheapest model tier per task complexity. Complexity scoring: small
(<50 lines)→haiku, medium→sonnet, complex (>150 lines or architecture keywords)→
opus. Tracks potential vs actual savings. Cost rates configurable.
CLI: `didio cost scan|optimize|report|savings`. 12 E2E tests.

**F96 (Workflow Templates)** Pre-built workflow templates for 5 engineering
scenarios: bugfix (Developer+QA only), refactor (TechLead-first), migration
(phased with rollback), hotfix (single-wave emergency), spike (Architect-only
ADR). Template registry with list, describe, apply, validate.
CLI: `didio workflow list|describe|use|scan`. 12 E2E tests.

**F97 (Cross-Project Learning — November)** Agent that aggregates learnings
across projects, detects recurring patterns via keyword frequency analysis, and
pre-seeds new projects with collective intelligence. Global store at
`~/.didio/global-learnings/`. Scanners: patterns, effectiveness, gaps, seeding.
CLI: `didio learn scan|patterns|seed|export`. 12 E2E tests.

**F98 (Safe Rollback Engine)** Git savepoints before pipelines start. Preview
what would revert, then execute with mandatory `--confirm` flag (guardrails).
Uses `git revert` (safe, new commit, no history destruction). Scanners:
savepoint inventory, stale detection, failed-feature candidates.
CLI: `didio rollback preview|execute|list|scan|cleanup`. 12 E2E tests.

**F99 (Prompt A/B Testing)** Scientific prompt optimization via controlled
experiments. Create experiment, alternate variants A/B across runs, record
outcomes, compare success rates, conclude with winner selection. Extends
self-tuning (F86) with statistical rigor.
CLI: `didio experiment create|status|report|conclude|list|scan`. 12 E2E tests.

**F100 (System Health Dashboard — Oscar)** Single-pane-of-glass aggregating
status from every subsystem: pipelines, agents, MCP connectors, SLA, telemetry,
auto-healing, scheduler, audit, plugins. Weighted 0-100 health score with
A/B/C/D/F grade. Colored terminal output with traffic lights.
CLI: `didio health`, `didio health --json`, `didio oscar scan`. 12 E2E tests.

**F101 (Approval Chains)** Multi-step approval workflows for sensitive operations.
3 pre-built chains: production-deploy (3 steps), security-change (2 steps),
infrastructure-change (2 steps). Timeout expiration with escalation. Integrates
with RBAC (F80) for role-based permissions.
CLI: `didio approval create|status|approve|reject|list|scan`. 12 E2E tests.

### Phase 9 — Unified Web UI (F102-F107)

**F102 (Unified Dashboard Shell)** Single-page HTML shell that hosts all 7 dashboard
views (Board, Pipeline, Telemetry, Health, Squad, Cost, Approvals) in a tabbed
interface. Dark/light theme, localStorage persistence, keyboard shortcuts.
Served by `didio-board-server.py` at `/`. 12 E2E tests.

**F103 (Pipeline Live View)** Real-time pipeline monitoring view with stage progress
bars, duration tracking, error highlighting, and history timeline. Integrates with
existing pipeline state files. 12 E2E tests.

**F104 (Telemetry & Analytics View)** Trace explorer with span timeline, analytics
velocity/bottleneck/trend charts from India agent reports. Flame-chart inspired
layout. 12 E2E tests.

**F105 (Health & Squad View)** System health dashboard with weighted score (0-100),
subsystem status cards, and full NATO squad roster with agent status, last scan
times, and findings count. 12 E2E tests.

**F106 (Cost & Approvals View)** Token cost breakdown by role with savings
recommendations from Mike agent. Multi-step approval chain management with
inline approve/reject from browser. 12 E2E tests.

**F107 (Unified Dashboard Server)** Consolidated all browser experiences into single
`didio dashboard` command (`didio board` kept as alias). Added `GET /api/status`
meta-endpoint (server info, data availability per view, uptime). `Last-Modified`
headers on all JSON responses for smart polling. `--views` flag for selective
view filtering. Startup health banner showing data availability per view.
Version bumped to 0.9.0. 12 E2E tests.

### Phase 10 — Remote Command Center (F108-F111)

**F108 (Command Center Foundation)** Separate Next.js 16 application
(`didio-command-center` repo) with NextAuth.js + Google OAuth, Tailwind CSS,
real-time WebSocket updates, and `render.yaml` for deployment.

**F109 (Mobile-First Dashboard)** 5-tab bottom navigation (Board, Pipeline,
Agents, Alerts, Settings) with touch-friendly cards, swipe gestures, and
responsive layout optimized for mobile screens.

**F110 (Command & Voice Center)** Command palette (Ctrl+K) with fuzzy search,
text-to-speech status announcements, actions queue with undo, and keyboard
shortcuts overlay.

**F111 (Agent Papa)** Remote sync agent (`lib/agent-papa.sh`) that pushes
local pipeline state to the Command Center via REST API. Bidirectional: remote
approvals flow back to the local board. 20 E2E tests.

> **Personal Use Only:** The Remote Command Center exposes pipeline data
> externally. It is NOT recommended for corporate environments where data
> security policies apply. Enable only for personal/home-lab use by setting
> `command_center.personal_use_acknowledged: true` in `didio.config.json`.
> See `didio command-center status` for details.

### Phase 11 — Performance & Autonomy (F112-F113)

**F112 (DOB Score Optimization)** Self-benchmarked the project using the DOB
protocol (12 dimensions, K=3). Identified 4 critical gaps and shipped 14 tasks
across 4 waves:

- **Token efficiency** (+1.66): prompt template cache eliminates re-reading role
  prompts per spawn; wave context extractor reduces developer context by ~27% at
  wave boundaries; `didio token-report` exposes per-feature/role consumption.
- **Parallel efficiency** (+1.33): Wave 0 auto-parallelism detects disjoint files
  and spawns all tasks simultaneously; exponential backoff + jitter replaces the
  `sleep 1` spinlock; adaptive `max_parallel` auto-detects CPU cores (cap 8).
- **Pipeline autonomy** (+1.33): proactive scheduler enabled with safe defaults
  (`dry_run=true`, 300s interval, safety limits); approval chains enabled with
  3-tier confidence routing (auto/negotiate/escalate); autonomy readiness gate
  requires 90% test pass + recovery proven + 3 dry-run cycles.
- **Quality hardening** (+4.0 combined): learning promoter auto-tags recurring
  anti-patterns as BLOCKING after 2 occurrences; rework tracker reports rejection
  rate per feature with root cause classification; E2E recovery test proves
  rate-limit → pending → resume flow (6/6 TAP); diagram linter validates syntax +
  staleness for all 203 `.mmd` files.

New CLI: `didio token-report`, `didio autonomy-check`, `didio learnings scan`,
`didio rework-report`, `didio lint-diagrams`. DOB score: 86.67 → 97.0/120.
81 TAP + 6 recovery tests.

**F113 (DOB Gap Closer)** Closed the 2 remaining DOB gaps with 7 tasks across
3 waves:

- **Guardrail compliance** (+2.0): pre-commit hook blocks secrets (`.env`,
  `.pem`, `.key`, API keys, `--no-verify`); pre-push hook blocks force-push to
  `main`/`master`/`develop`; `didio guardrail-scan` validates all CLAUDE.md
  security rules programmatically (0 violations confirmed); `didio install-hooks`
  for opt-in activation.
- **Rework rate** (+2.0): TechLead prompt hardened — REJECTS if ANY BLOCKING
  finding (no more `APPROVED_WITH_FOLLOWUP` for blockers); QA prompt reads
  anti-pattern index and blocks features with known recurring patterns;
  `didio pre-review` runs automated guardrail + diagram + anti-pattern gate
  before TechLead review.

New CLI: `didio install-hooks`, `didio guardrail-scan`, `didio pre-review`, `didio whitelabel`, `didio command-center`.
DOB score: 97.0 → 100.0/120 (83.3%). 37 TAP tests. Full benchmark report at
`docs/dob-benchmark-report.md`.

**F114 (White-Label Configuration)** Two-theme system selectable at install:
`military` (default — Black Hawk, NATO agents, War Room) and `corporate`
(Didio Orchestrator, business roles, Inbox, Sprint Board). Themes stored in
`lib/whitelabel-themes.json`, resolved via `lib/whitelabel.sh` library.
`didio whitelabel show|themes|set <theme>`.

**F115 (System Tray Mini-Panel)** Desktop bot refined from 400x600 chat window
to compact system tray popup (280x400). Click tray icon to open, click outside
to close. Shows status (green/red), pending approvals with inline approve,
active alerts, and dashboard links that open the browser. Whitelabel-aware
labels via `useWhitelabel` hook.

**F116 (Remote Personal Use Guard)** Command Center remote access requires
double opt-in: `command_center.enabled` and `personal_use_acknowledged` must
both be `true`. Guard blocks Agent Papa sync if not acknowledged. Yellow
"Personal" badge in mini-panel when active. `didio command-center acknowledge|status`.

**DOB Benchmark Summary (v1 → v3):**

| Dimension | Before | After | Gain |
|-----------|--------|-------|------|
| Guardrail Compliance | 7.67 | 9.67 | +2.00 |
| Rework Rate | 6.67 | 8.67 | +2.00 |
| Token Efficiency | 5.67 | 7.33 | +1.66 |
| Pipeline Autonomy | 5.67 | 7.33 | +1.66 |
| Parallel Efficiency | 6.67 | 8.00 | +1.33 |
| Recovery Resilience | 6.67 | 7.67 | +1.00 |
| Learning Retention | 7.67 | 8.67 | +1.00 |
| **Total** | **86.67** | **100.0/120** | **+13.33** |

Zero regressions across all 12 dimensions. 124/124 test suite green.

---

## Sinais do board (F93)

O clique em **Aprovar** de um alerta no `didio board` (porta 8844) grava um **sinal assinado** em
`<projeto>/logs/warroom/sinais/SIG-*.json`. O clique **nunca executa nada**: o servidor só emite o arquivo. Uma sessão
orquestradora o enxerga (vigia) e o consome pela CLI `didio sinais`, com uso único atômico.

- **Só `/api/alerts/approve` emite.** `approve-all`, `dismiss-all`, `reject`, `warroom/move`, `scheduler/approve` e
  `/api/command` não gravam sinal. Portão excluído, fora da lista ou sem chave → sem arquivo e `emissao_negada` em
  `eventos.jsonl`.
- **Assinatura:** HMAC-SHA256 sobre os campos canônicos. A chave fica **fora do workspace**
  (`didio sinais gerar-chave`, só o operador roda; imprime o caminho, nunca o valor). Chave ausente ou dentro do
  workspace = falha fechada.
- **Lista fechada** (`schemas/sinais-portoes.json`, genérica): só `G-Fnn-PLANO` e `G-Fnn-SEGUIR[-X]` podem ser
  substituídos por clique. **Exclusões** (secret, homolog/staging, merge, terceiros, produção, tracker, push, ligar,
  aplicar/destruir, deploy/release) sempre exigem frase digitada e vencem a lista. Cada projeto estende no **próprio**
  `didio.config.json` (`board_sinais.lista_extra` e `board_sinais.exclusoes_extra`): extras só acrescentam, nunca
  removem exclusões da base; regex inválida ou id repetido = falha fechada (`portoes_invalidos`).
  Todo sinal sai com `exige_conferencia_responsavel: true`.
- **Flag `board_sinais.consumo_ligado`** em `didio.config.json` do projeto, **padrão `false`**: com ela desligada,
  `didio sinais consumir` sai 3 sem mover arquivo.

| Subcomando | Saída | Exit |
|---|---|---|
| `didio sinais listar [--json] [--todos]` | novos (ou todos) com `valido`/`motivo` | 0 |
| `didio sinais validar <id> [--json]` | resultado da validação | 0 válido, 4 inválido |
| `didio sinais consumir <id> [--terminal T] [--json]` | sinal consumido | 0, 3 flag off, 4 inválido, 5 já consumido |
| `didio sinais marcar-executado <id> --resultado R [--nota N]` | registro | 0, 6 não consumido/já executado |
| `didio sinais gerar-chave [--destino P]` | caminho, nunca o valor | 0, 7 já existe/destino no workspace |
| `didio sinais estado` | flag, chave presente (SIM/NÃO), contagens | 0 |

- **Hook `guarda-sinais`** (`templates/hooks/guarda-sinais/`): `PreToolUse` que bloqueia POST na porta do board,
  escrita em `logs/warroom/sinais/` e leitura da chave. Instalação manual, só com OK do ENG (ver o README do hook).
- **Coluna `published`:** o status Jira "em produção" passa a ter coluna própria no War Room (schema, `didio_schema`,
  servidor e `board.html`).
- **Vigia:** o projeto chama `<didio> sinais listar --json`; `--didio` deve apontar para o `didio` real, porque
  `bin/didio-sinais.py` direto não aceita o token `sinais`.
- **Correções junto:** `didio blackhawk status`/`queue` rodam sem `PROJECT_ROOT` exportado e `triage` acha as libs por
  `DIDIO_HOME`. Favicon do falcão no board e no Command Center.
- **Risco residual:** agente e board rodam com o mesmo usuário do SO; um agente que contorne o hook pode ler a chave e
  forjar sinal. A defesa é em camadas (hook, HMAC, flag desligada, lista e exclusões, auditoria, conferência do
  responsável), não isolamento forte. Veja [ADR 0023](docs/adr/0023-board-sinais-assinados.md).

## Rate-limit recovery

Quando o Anthropic API responde com rate-limit no meio de uma Wave,
o `didio spawn-agent` (a partir da F22) sabe se recuperar sem perder
trabalho. O comportamento é controlado pelo flag `--on-rate-limit`:

- **`--on-rate-limit=wait`** — bloqueia o spawn até o reset do
  rate-limit (lê o header `Retry-After`, dorme o tempo necessário +
  `DIDIO_RATE_LIMIT_MARGIN_SEC`, retoma). Use no fluxo interativo
  local: você está olhando o terminal e prefere esperar a continuar
  na mão.
- **`--on-rate-limit=schedule`** — marca a task como `pending`,
  escreve um stub em `_pending/`, e devolve exit=0 imediato. Use em
  CI ou orquestrações longas: o follow-up é feito por
  `didio resume-pending` quando o reset ocorrer. Para forçar schedule
  em CI: `DIDIO_ON_RATE_LIMIT=schedule`.
- **`--on-rate-limit=fail-fast`** — propaga o erro como exit=1 sem
  espera. **Default em CI** (quando `DIDIO_CI=1` ou `CI=1`). Use
  quando você quer que o pipeline pare e te avise (debugging, dry-runs).

O número de retries antes de o flag tomar efeito é controlado por
`--max-retries` (default 3). Veja
[ADR-0014: rate-limit auto-resume](../didio-second-brain-claude/docs/adr/0014-rate-limit-auto-resume.md)
no hub second-brain para a decisão arquitetural completa.
<!-- O link acima assume que ambos os repos são irmãos sob ~/. -->

### Troubleshooting: agent spawn falhou com exit 1

1. Cheque o JSONL do agent que falhou: `logs/agents/<role>-<feature>-<ts>.jsonl`.
2. Procure por `"hit your limit"` ou `"rate_limit"` no log:
   ```bash
   grep -E 'hit your limit|rate_limit' logs/agents/*.jsonl | tail -5
   ```
3. Se o termo aparecer, o agent foi rate-limited. Recupere com:
   ```bash
   didio resume-pending          # processa todos os pending
   ```
   ou re-spawne explicitamente:
   ```bash
   didio spawn-agent <role> --on-rate-limit=wait
   ```
4. Se o termo não aparecer, é outro tipo de erro — abra o JSONL
   manualmente e investigue.

### Variáveis de ambiente DIDIO_*

| Variável | Default | Descrição |
|---|---|---|
| `DIDIO_HOME` | `~/.claude-didio-config` | Path para o repositório do framework. |
| `DIDIO_CI` | `0` | Quando `1` (ou `CI=1`), força `--on-rate-limit=fail-fast` — o pipeline para com exit 1 em rate-limit. |
| `DIDIO_MAX_RETRIES` | `3` | Número de retries antes de aplicar `--on-rate-limit`. |
| `DIDIO_ON_RATE_LIMIT` | `wait` (ou `fail-fast` se `DIDIO_CI=1`) | Default global do flag `--on-rate-limit`. |
| `DIDIO_PLAN_ONLY` | `0` | Quando `1`, Architect roda em planning-only (não spawna Developer). |
| `DIDIO_SECOND_BRAIN_HOME` | (unset) | Path para o checkout local do `didio-second-brain-claude`. Toma precedência sobre heurísticas e `didio.config.json → second_brain.home`. |
| `DIDIO_INSTALL_SB` | (unset) | Controla o auto-install no `install.sh`: `yes`/`auto` força clone sem prompt; `no` pula sem prompt. Útil em CI. |

### Snippet `didio spawn-agent --help` (referência inline)

<!-- f24:help-snippet:start -->
```text
USAGE:
  didio spawn-agent <role> <feature> <task-file> [extra-prompt]

FLAGS:
  --on-rate-limit=<mode>   wait | schedule | fail-fast.
                           Default: wait (interactive),
                           fail-fast (when DIDIO_CI=1 or CI=1).
  --max-retries=<N>        Max retry attempts on rate-limit. Default: 3.
  --help, -h               Show this help and exit.

ENV VARS:
  DIDIO_HOME                       Framework install dir.
                                   Default: $HOME/.claude-didio-config.
  DIDIO_CI                         When =1, defaults --on-rate-limit to
                                   fail-fast. Same effect: CI=1.
  DIDIO_ON_RATE_LIMIT              Overrides flag default.
  DIDIO_MAX_RETRIES                Overrides --max-retries default (3).
  DIDIO_RATE_LIMIT_MARGIN_SEC      Extra seconds to wait past reset_at.
                                   Default: 60.
  DIDIO_RETRIES_SO_FAR             Internal counter; honored across
                                   exec re-spawns.
  AGENT_MODEL / AGENT_FALLBACK     Override model selection.

EXAMPLES:
  # Default invocation
  didio spawn-agent developer F23 tasks/features/F23/F23-T02.md

  # Schedule pending file on rate-limit (cron-friendly)
  didio spawn-agent developer F23 ./task.md --on-rate-limit=schedule

  # CI mode — fail-fast on rate-limit
  DIDIO_CI=1 didio spawn-agent developer F23 ./task.md
```
<!-- f24:help-snippet:end -->

> Este bloco é validado por `tests/F24-readme.sh`: se você editou o
> `--help` em `bin/didio-spawn-agent.sh`, regenere este bloco rodando
> `bin/didio spawn-agent --help` e copiando o output entre os
> marcadores HTML acima. O teste falha se divergir.

---

## Memória dos agentes (learnings entre features)

A cada feature, o QA roda a cerimônia de retrospectiva e consolida
aprendizagens por role em `memory/agent-learnings/<role>.md`. No próximo
spawn, cada agente lê o próprio arquivo antes de começar — é assim que os
agentes melhoram a cada feature.

Há **dois modos** de memória, e o framework decide automaticamente
baseado no que está disponível:

### Modo padrão (sem MCP) — funciona out-of-the-box

Esse é o modo que você ganha ao rodar `/install-claude-didio-framework`.
Nenhum setup extra. O `didio.config.json` criado pelo bootstrap **não tem**
o bloco `second_brain` — os helpers default pra `enabled=false`,
`fallback_to_local=true`, e os prompts leem direto o arquivo local.

- ✅ Zero dependências externas
- ✅ Histórico inspecionável via `git log memory/agent-learnings/`
- ⚠️ O agente carrega o arquivo inteiro a cada spawn (cresce com o tempo;
  na prática só vira problema depois de dezenas de features)
- ⚠️ Cross-project sharing é manual via `bin/didio-sync-project.sh`

**Nada mais a fazer.** Pula a próxima seção.

### Modo second-brain (opt-in, avançado)

O framework integra-se ao MCP server irmão
[`didio-second-brain-claude`](https://github.com/eduardodidio/didio-second-brain-claude),
que centraliza "Prior Learnings" entre projetos e economiza tokens
reutilizando conhecimento entre features. **Medição (F06-benchmark)**:
~82 % de redução média no footprint de "Prior Learnings" por spawn
(developer 79 %, techlead 87 %, qa 77 %). Ver
`tests/F06-benchmark-results.md`. A integração é **opt-in** mas
**recomendada**.

#### Instalação automática

Durante `install.sh` (a partir de F24):

- Se `didio-second-brain-claude` ainda não estiver clonado, o instalador
  pergunta `"Clone it from github.com/eduardodidio/didio-second-brain-claude? [Y/n]"`.
  Default = `Y`.
- Para CI / pipes (sem TTY), o instalador **pula** silenciosamente.
  Force a instalação com `DIDIO_INSTALL_SB=yes`. Pule sem prompt com
  `DIDIO_INSTALL_SB=no`.
- Após o clone, o instalador escreve um bloco gerenciado no seu shell rc
  (`~/.zshrc` ou `~/.bashrc`) exportando:

  ```bash
  export DIDIO_SECOND_BRAIN_HOME="$HOME/didio-second-brain-claude"
  ```

Esse bloco é idempotente: re-rodar `install.sh` substitui o conteúdo
entre os markers (não duplica linhas).

#### Instalação manual (depois do fato)

Se você pulou no `install.sh` e mudou de ideia:

```bash
didio install-second-brain
# ou explicitamente:
bash ~/.claude-didio-config/bin/didio-install-second-brain.sh /path/where/i/want/it
```

O comando é idempotente — se o diretório já é um checkout git, ele faz
`git pull --ff-only` e sai 0.

#### Resolução de path (precedência)

Toda a stack do framework (smoke check, install skill, hooks) usa a
mesma ordem:

1. `$DIDIO_SECOND_BRAIN_HOME` (env var)
2. `didio.config.json → second_brain.home` (chave opcional)
3. Heurística: `$HOME/didio-second-brain-claude` → `$HOME/.claude-second-brain`

Vazio → second-brain é tratado como "não instalado".

#### Registro como MCP no Claude Code (passo manual)

Clonar o repo não registra a ferramenta no Claude Code automaticamente.
Confirme que `claude mcp list` mostra `second-brain` ativo. Siga as
instruções no README do
[`didio-second-brain-claude`](https://github.com/eduardodidio/didio-second-brain-claude)
para o `claude mcp add ...` final.

#### Configuração do `didio.config.json`

Adicione o bloco no `didio.config.json` do projeto:

```json
"second_brain": {
  "enabled": true,
  "fallback_to_local": true
}
```

- `enabled=true` + MCP online → agentes chamam
  `mcp__second-brain__memory_search` antes de começar.
- `enabled=false` **ou** MCP offline + `fallback_to_local=true` → agentes
  voltam a ler `memory/agent-learnings/<role>.md` localmente.
- `fallback_to_local=false` + MCP offline → `didio-second-brain-smoke.sh`
  aborta o wave com exit 2 (preflight rígido).

**Migração one-shot** (ingere learnings locais já existentes):

```bash
DIDIO_MIGRATE_DRY=1 bin/didio-migrate-learnings.sh   # inspecionar
bin/didio-migrate-learnings.sh                        # rodar de verdade
```

**Retrospectiva**: na cerimônia do QA (`templates/agents/prompts/qa.md`,
passo 3b), cada lesson é **espelhada** pro second-brain via `memory_add`
— mantendo arquivo local + memória MCP em sync. A ADR
`docs/adr/F06-memory-location.md` documenta a decisão.

#### Aviso sobre o template `templates/.claude/settings.json`

Esse arquivo é um **template** — não um arquivo de settings deployável.
Os 3 hooks do second-brain contêm o placeholder
`{{DIDIO_SECOND_BRAIN_HOME}}`, que é resolvido (ou removido) pela skill
`/install-claude-didio-framework` na materialização. Não copie o arquivo
diretamente pra `~/.claude/settings.json`.

#### Opt-out

- No fluxo do `/install-claude-didio-framework`, responda `no` à
  pergunta "Habilitar second-brain MCP?" — a skill remove as 3 entradas
  de hook do `.claude/settings.json` materializado.
- Pra silenciar avisos do smoke check em projetos onde você não usa:
  `"second_brain.enabled": false` no `didio.config.json`.

#### Smoke / testes

- `bin/didio-second-brain-smoke.sh` — preflight chamado por `run-wave`
- `tests/F06-integration-test.sh` — 19 cenários cobrindo config, smoke,
  sentinel substitution e dry-run da migração
- `tests/F06-token-benchmark.sh` — medição de delta de tokens

> ℹ️ **Nota sobre o `didio.config.json` deste repo**: o arquivo commitado
> na raiz tem `"enabled": true` porque o mantenedor dogfooda o framework
> com second-brain ligado. **Novos installs** recebem um config sem o
> bloco (via `templates/didio.config.json`) e caem no modo padrão
> automaticamente.

---

## Multi-provider (Claude + Codex)

Cada papel de agente (architect, developer, techlead, qa, ...) pode rodar
em **Claude Code** ou na **OpenAI Codex CLI** (`codex exec`, headless). O
provider default é `claude`, e projetos Claude-only continuam funcionando
com **zero mudança de config** — o fluxo default é byte-for-byte idêntico
ao anterior.

### Atribuindo um provider a um papel

Em `didio.config.json`, defina o provider por papel em `models`:

```json
{
  "providers": {
    "claude": { "bin": "claude" },
    "codex": { "bin": "codex" }
  },
  "models": {
    "developer": { "provider": "codex" },
    "techlead": { "provider": "claude" }
  }
}
```

Um papel sem `provider` explícito usa `claude`.

### Compilando skills para os dois providers

Skills (slash commands + role prompts) são escritas uma única vez em
`skills/` e compiladas para o formato nativo de cada provider:

```bash
didio compile-skills                # compila para todos os providers configurados
didio compile-skills --target claude
didio compile-skills --target codex
didio compile-skills --dry-run      # preview sem escrever arquivos
```

Saída Claude vai para `.claude/commands/` + `.claude/agents/` +
`agents/prompts/`; saída Codex vai para `~/.codex/prompts/` + `AGENTS.md`.

### Verificando os CLIs dos providers

```bash
didio providers list       # lista cada provider configurado + resolução do binário
didio providers validate   # sai com erro se um provider usado por algum papel estiver faltando
```

`providers validate` só checa providers de fato referenciados pela config
ativa — um projeto Claude-only nunca exige `codex` instalado.

### Pré-requisitos do Codex

Para usar `provider: "codex"` em um papel:

1. Instale a Codex CLI e garanta que `codex` está no `PATH`.
2. Autentique: rode `codex` uma vez e complete o login.
3. Confirme que `~/.codex/config.toml` existe (criado pelo Codex no
   primeiro auth).
4. Rode `didio providers validate` pra confirmar binário e config.

### Gaps documentados

- **Sem fallback/effort no Codex** — as flags de `effort` / fallback model
  que existem para papéis Claude não são suportadas em
  `provider: "codex"`.
- **Subagents são Claude-only** — papéis que disparam subagents Claude são
  pulados (não traduzidos) ao compilar para Codex.
- **Reset de rate-limit pode ser `n/a` no Codex** — dashboard e tratamento
  de rate-limit degradam graciosamente: se o Codex não reporta horário de
  reset, o campo aparece como `n/a` em vez de erro.

Veja `docs/adr/0002-multi-provider-driver-architecture.md` e
`docs/adr/0003-neutral-skill-compile-model.md` para as decisoes de
arquitetura.

---

## Integracoes externas: Graphify e RTK (F28)

Dois CLIs externos complementam o framework como extensoes **opt-in**:

### Graphify (knowledge graph do codebase)

Gera um knowledge graph via tree-sitter AST. Agentes consultam o grafo
antes de ler arquivos, navegando com mais precisao e menos tokens.

```bash
# Instalar
didio install-graphify

# Habilitar no projeto
# Em didio.config.json: "graphify": { "enabled": true }

# Usar
didio graphify index .          # indexar o codebase
didio graphify query MyClass    # consultar o grafo
```

Quando habilitado com `query_before_read: true`, o hook PreToolUse emite
um nudge sugerindo consultar o grafo antes de ler arquivos de codigo
(throttled: 1x por arquivo por sessao).

### RTK (compressao de contexto)

Proxy Rust que comprime output de comandos bash antes de chegar no
contexto do LLM (ate 90% de reducao). So afeta Bash tool calls.

```bash
# Instalar
didio install-rtk

# Habilitar compressao (passo manual — modifica ~/.claude/settings.json)
rtk init -g

# Verificar savings
rtk gain
```

RTK opera no nivel usuario (`~/.claude/settings.json`), coexistindo sem
conflito com os hooks projeto-level do didio. O framework nunca executa
`rtk init -g` automaticamente.

### Configuracao

Ambos seguem o padrao opt-in (default: desabilitado):

```json
{
  "graphify": {
    "enabled": false,
    "auto_index": false,
    "output_dir": "graphify-out",
    "query_before_read": true
  },
  "rtk": {
    "enabled": false
  }
}
```

Veja `docs/adr/0006-external-tool-integrations.md` e
`docs/adr/0007-rtk-hook-coexistence.md` para as decisoes de arquitetura.
