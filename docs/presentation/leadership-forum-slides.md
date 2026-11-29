---
marp: true
theme: default
paginate: true
title: "claude-didio-config -- Multi-Agent Orchestration Framework"
author: Eduardo Rutkoski Didio
---

# claude-didio-config

## Multi-Agent Orchestration for Claude Code

**Architecture / Leadership Forum**

Eduardo Rutkoski Didio | 2026

<!-- Speaker notes:
Hook: "What if your AI agents could learn from every project they've ever worked on,
coordinate as a squad, and autonomously triage work -- with safety guardrails baked in?"
This framework turns Claude Code from a single-shot tool into an orchestrated
team of specialized agents that improve with every feature shipped.
58 features delivered. This is the full story.
-->

---

# The Problem

- Claude Code is powerful but **stateless** -- no memory between sessions
- Complex features need **multiple specialized roles** working together
- No governance -- who reviews the AI's architectural decisions?
- No visibility -- what are the agents doing right now?
- Knowledge stays **trapped in one project** -- same mistakes repeated across portfolio
- No corporate integration -- Jira, multi-LLM, remote execution all disconnected

<!-- Speaker notes:
Every team using Claude Code hits these walls. The framework solves all six.
-->

---

# The Solution: 4-Agent Workflow

```
Architect  -->  Developer x N  -->  TechLead  -->  QA
  (plan)        (implement)         (review)      (validate)
```

- **Architect** decomposes features into minimal tasks grouped in parallel Waves
- **Developer** implements each task in an isolated bash context
- **TechLead** reviews architecture, tests, diagrams
- **QA** validates end-to-end and fills test gaps
- **Retrospective** after every feature -- agents literally learn

<!-- Speaker notes:
Wave 0 front-loads setup. Waves 1..N run Developers in parallel.
Each agent is a separate `claude -p` process -- zero context pollution.
596 lines of accumulated learnings across 12 agent roles.
-->

---

# Agent Hierarchy: Black Hawk Squad

```
Black Hawk (strategic command + desktop assistant)
+-- Alpha (primary agent -- operator interface)
|   +-- Handler (tactical orchestration)
|   |   +-- GateKeeper (governance, bias detection)
|   +-- Pipeline: Architect, Developer, TechLead, QA, Readiness, TEA
|   +-- Bravo  (CI/CD intelligence)
|   +-- Charlie (framework health monitoring)
|   +-- Delta  (security scanning)
|   +-- Echo   (communications + stale card detection)
```

**Naming:** NATO phonetic alphabet + special operations terminology

<!-- Speaker notes:
Full NATO squad: Alpha through Echo. Each agent follows the same pattern:
scanner -> aggregator -> War Room card. Alpha triages everything.
Handler and GateKeeper negotiate up to 3 rounds before escalating.
-->

---

# The NATO Squad -- Specialized Agents

| Agent | Role | Scans | Interval |
|-------|------|-------|----------|
| **Alpha** | Strategic command, triage | War Room cards | On demand |
| **Bravo** | CI/CD intelligence | Pipeline health, flags, tokens, governance | 15 min |
| **Charlie** | Framework monitoring | Spawn rates, velocity, learnings, watchers | 15 min |
| **Delta** | Security scanning | Secrets, dangerous patterns, guardrails | 30 min |
| **Echo** | Communications | Cross-scanner reports, stale cards | 15 min |

**Squad Orchestrator** (`didio squad scan`) runs all scanners with cross-correlation.

<!-- Speaker notes:
5 compound risk patterns detected by cross-scanner correlation:
pipeline+shell, spawn+state, secret+auto, token+multi, guardrails+shell.
Each agent can raise War Room cards autonomously.
-->

---

# Two-Board System

| War Room Board | Standard Board |
|----------------|---------------|
| Tactical, raw cards | Strategic, Kanban |
| Unstructured items | Prioritized features |
| Black Hawk Alpha triages | Handler executes |

```
Operator/Agent adds card --> Alpha triages --> Promote / Defer / Archive
                                                  |
                                                  v
                                          Standard Board feature
                                                  |
                                                  v
                                          Pipeline executes it
```

<!-- Speaker notes:
War Room = inbox for unstructured ideas from any source (operator, agents, Jira).
Alpha decides what becomes a feature. Promotion creates the exact directory
structure the Architect expects.
-->

---

# Autonomous Card Advancement

**Black Hawk Alpha operates autonomously:**

- Triages incoming War Room cards without human intervention
- **Auto-promotes** high-confidence recommendations (>= 0.8 threshold)
- Creates **alerts** for low-confidence or ambiguous decisions
- Surfaces pipeline failures via the **Command Center**

```bash
didio blackhawk auto           # start autonomous loop
didio blackhawk auto --dry-run # preview without acting
didio blackhawk auto --once    # single cycle
```

**Safety:** Kill switch in config, signal-based pause/resume/stop, alert expiry.

<!-- Speaker notes:
Confidence gating is the key innovation. High confidence = auto-act.
Low confidence = alert the operator. The operator can approve/reject from
the browser-based Command Center. No tokens spent on obvious decisions.
-->

---

# Live Kanban Board

**`didio board`** -- zero-dependency browser UI (Python 3 stdlib + single HTML)

- **Two views:** War Room (triage columns) + Standard Board (pipeline columns)
- **Drag-and-drop** card movement between columns
- **Impediment notifications:** browser push + toast + audio alerts
- **Command Center:** confidence bars, approve/dismiss alerts, color-coded severity
- **Dark/light mode**, auto-refresh every 10 seconds
- JSON APIs: `/api/warroom`, `/api/pipelines`, `/api/features`, `/api/alerts`

<!-- Speaker notes:
No npm install. No build step. `didio board` and open the browser.
Drag-and-drop uses HTML5 drag API with server-side persistence.
Impediment notifications use the Notification API + audio fallback.
-->

---

# The Journey: F01 to F58

| Phase | Features | What shipped |
|-------|----------|-------------|
| **Backbone** | F01-F15 | Dashboard, spawn-agent, run-wave, guardrails, readiness, TEA |
| **Polish** | F16-F28 | Meeting-to-POC, meta-agents, rate-limit resume, multi-provider |
| **Corporate** | F29A-F34 | Rename, Kanban board, War Room, Desktop app, pipeline automation |
| **Intelligence** | F35-F45 | Promote fix, Bravo/Charlie/Delta, Squad orchestrator, Autonomy |
| **Hardening** | F46-F50 | Race conditions, schema validation, config validation, stale detection |
| **Integration** | F51-F58 | TAP tests, DOB validation, drag-drop, notifications, Echo, Jira, Multi-LLM, VM |

**58 features shipped.** Each with TechLead review, QA validation, and retrospective.

<!-- Speaker notes:
Walk through the highlights. The hardening wave (F46-F50) was planned and
executed in parallel -- 5 features shipped in a single session.
F51-F58 brought corporate integrations and completed the NATO squad.
-->

---

# Hardening Wave (F46-F50)

Shipped in a single planning pass -- 5 features in parallel:

| Feature | Problem Solved |
|---------|---------------|
| **F46** Race Condition Fixes | File locking (`didio_filelock.py`) for concurrent card/alert writes |
| **F47** Schema Validation | JSON schema enforcement on card and alert creation |
| **F48** Re-promotion Guard | Prevents double-promotion of already-promoted cards |
| **F49** Config Validation | Validates `didio.config.json` on every command invocation |
| **F50** Stale Pipeline Detection | Detects and cleans up abandoned pipeline state files |

<!-- Speaker notes:
This wave demonstrates the framework's maturity. We identified 5 reliability
issues from production use and shipped fixes for all of them in one batch.
14 E2E tests for config validation alone.
-->

---

# Corporate Integrations

| Integration | Feature | Status |
|-------------|---------|--------|
| **Jira Connector** | F56 | Bidirectional War Room <-> Jira sync |
| **Multi-LLM** | F57 | Claude + OpenAI + Gemini provider abstraction |
| **External VM** | F58 | SSH-based remote agent execution |
| **Knowledge Mesh** | F37 | Cross-project learnings broadcast |
| **Graphify** | F28 | Knowledge graph via tree-sitter AST |
| **RTK** | F28 | Context compression (up to 90% reduction) |

```bash
didio jira status          # show Jira sync state
didio llm list             # list configured providers
didio vm list              # show available VMs
didio mesh query "caching" # search across all projects
```

<!-- Speaker notes:
Jira connector maps War Room statuses to Jira statuses bidirectionally.
Multi-LLM means the same agent prompts work across Claude, OpenAI, and Gemini.
External VM enables offloading heavy agent work to remote machines.
-->

---

# DOB Benchmark

**Didio Orchestrator Benchmark** -- objective comparison framework

- **12 evaluation dimensions** across quality, efficiency, and governance
- **K=3 runs** per configuration for statistical significance
- **Regression gate** for CI -- blocks if score drops >10%
- **Real-world validation:** baseline-v1 scored **99/120 (82.5%)**

| Dimension | Score | | Dimension | Score |
|-----------|-------|-|-----------|-------|
| Context isolation | 10/10 | | Recovery resilience | 8/10 |
| Task decomposition | 9/10 | | Test coverage | 8/10 |
| Rework rate | 9/10 | | Time to feature | 8/10 |
| Guardrail compliance | 10/10 | | Diagram accuracy | 8/10 |
| Parallel efficiency | 8/10 | | Learning retention | 7/10 |
| Token efficiency | 7/10 | | Pipeline autonomy | 7/10 |

<!-- Speaker notes:
Perfect scores on context isolation and guardrail compliance.
Lowest scores on token efficiency and pipeline autonomy -- known areas for improvement.
F52 added dimension validation ensuring all scores stay in [0,10] range.
-->

---

# Test Infrastructure

**94 test files** | **TAP-standardized output** | **Shared helpers**

- F51 standardized all tests to TAP (Test Anything Protocol) format
- Shared test helpers: `tests/tap-helpers.sh` (setup, teardown, assertions)
- Every feature ships with E2E tests -- no exceptions
- DOB regression gate blocks score-degrading changes

```
Feature    Tests   Feature    Tests   Feature    Tests
F35          3     F41          7     F49         14
F36         18     F42         14     F51         10
F37         15     F45         10     F53          8
F39         12     F46         12     F54          6
F40         11     F47          9     F55          8
```

<!-- Speaker notes:
TAP standardization means all tests produce machine-parseable output.
The shared helpers eliminate boilerplate: mktemp, trap cleanup, assertions.
286+ individual test assertions across the suite.
-->

---

# Guardrails

**Non-negotiable safety rules baked into CLAUDE.md:**

- Never `git rebase` on shared branches
- Never `git push --force` without asking
- Never `git add -A` -- stage file by file
- Never commit secrets (`.env`, `*.pem`, `*.key`)
- Never disable auth/validation "just to make it work"
- Never modify CI/CD without explicit confirmation
- Never run `rm -rf`, `DROP TABLE` without confirmation

**Validated by Delta (security agent) on every scan.**
**When in doubt: stop and ask the operator.**

<!-- Speaker notes:
Delta scans for: exposed secrets, dangerous shell patterns (eval, rm -rf,
curl|bash, chmod 777), guardrail completeness in CLAUDE.md, and overly
permissive settings.json. Guardrails are enforced, not just documented.
-->

---

# Knowledge Mesh: Cross-Project Intelligence

```bash
didio mesh register ~/project-a
didio mesh register ~/project-b
didio mesh sync      # broadcast learnings to all siblings
didio mesh query "caching pattern"  # search across all projects
```

- **596 lines** of accumulated agent learnings across 12 roles
- Agents on Project A learn from Project B's mistakes
- No MCP required -- reads files directly, works offline
- Auto-sync on retrospective ceremony

<!-- Speaker notes:
This is the foundation for corporate-wide intelligence.
Every retrospective automatically broadcasts new learnings to all mesh siblings.
The mesh registry is user-level (~/.didio/mesh-registry.json).
-->

---

# Desktop App: Black Hawk

**Tauri v2 native desktop app** -- system tray + mini GUI

- **Chat tab:** operator talks to Alpha, action buttons inline
- **Board tab:** compact Standard Board with progress bars
- **Alerts tab:** severity-grouped with active/resolved sections
- **Squad tab:** per-scanner health (Bravo/Charlie/Delta/Echo)
- **Settings:** silent mode, auto-launch, triage interval, avatar

System tray icon: green (OK) / red (critical alert) / muted (silent mode)

<!-- Speaker notes:
Launches at machine startup. Shells out to `didio blackhawk` CLI for all actions.
File watcher pushes real-time updates to the React frontend.
Chat persistence via JSONL. OS notifications for critical alerts.
-->

---

# Architecture Overview

```
+----------------------------------------------------------+
|                   Black Hawk Desktop (Tauri)              |
|  [Chat] [Board] [Alerts] [Squad] [Settings]              |
+----------------------------------------------------------+
        |                    |                    |
        v                    v                    v
+----------------+  +-----------------+  +----------------+
| didio CLI      |  | Live Board      |  | Alert Engine   |
| (bash + python)|  | (HTTP + HTML)   |  | (file-based)   |
+----------------+  +-----------------+  +----------------+
        |                    |                    |
        v                    v                    v
+----------------------------------------------------------+
|                   Agent Pipeline                          |
| Architect -> Developer x N -> TechLead -> QA             |
+----------------------------------------------------------+
        |           |           |           |
        v           v           v           v
+----------+ +----------+ +----------+ +----------+
|  Bravo   | | Charlie  | |  Delta   | |  Echo    |
| (CI/CD)  | | (health) | | (security)| | (comms) |
+----------+ +----------+ +----------+ +----------+
        |           |           |           |
        v           v           v           v
+----------------------------------------------------------+
|              Squad Orchestrator (correlation)             |
+----------------------------------------------------------+
        |                              |
        v                              v
+-------------------+    +---------------------------+
| War Room Board    |    | Corporate Integrations    |
| (file-based JSON) |    | Jira | Multi-LLM | VM    |
+-------------------+    +---------------------------+
```

<!-- Speaker notes:
Everything is file-based and git-friendly. No database, no external services
required. Corporate integrations are opt-in overlays.
-->

---

# Key Numbers

| Metric | Value |
|--------|-------|
| Features shipped | **58** |
| Agent roles | **14** (architect, developer, techlead, qa, readiness, tea, handler, gatekeeper, alpha, bravo, charlie, delta, echo + squad orchestrator) |
| Test files | **94** |
| DOB score (baseline-v1) | **99/120 (82.5%)** |
| Evaluation dimensions | **12** |
| Guardrail rules | **14** |
| Mermaid diagrams | **103** |
| ADRs | **22+** |
| Agent learnings | **596 lines** across 12 roles |
| Providers supported | **3** (Claude, OpenAI, Gemini) |

---

# What's Next

| Item | Priority |
|------|----------|
| **Corporate rollout** | Deploy to 3+ internal projects |
| **MCP integrations** | Confluence, Slack, Teams connectors |
| **DOB cross-model comparison** | Claude vs OpenAI vs Gemini benchmark |
| **Foxtrot agent** | Next NATO phonetic -- TBD specialization |
| **Presentation to leadership** | This deck + live demo |
| **External VM production use** | Offload heavy workloads |

<!-- Speaker notes:
The framework is production-ready for internal use.
Next step is deploying to 3 internal projects and measuring real-world impact.
The DOB benchmark will compare frameworks AND models side by side.
-->

---

# Live Demo

## Full Platform Walkthrough

1. Framework structure + config
2. War Room card lifecycle
3. Autonomous triage (dry-run)
4. Live Kanban board (browser)
5. Squad scan + correlation
6. Corporate integrations
7. DOB benchmark results

**See: `docs/presentation/demo-script.md`**

<!-- Speaker notes:
Switch to terminal. Follow the demo script step by step.
Total demo time: ~8 minutes. Each step has contingency fallbacks.
-->

---

# Thank You

**claude-didio-config**
github.com/eduardodidio/claude-didio-config

58 features | 14 agent roles | 94 test files | 99/120 DOB score

Eduardo Rutkoski Didio

<!-- Speaker notes:
Q&A time. Have the demo terminal ready for follow-up questions.
Mention that the framework is open source and can be installed in one line.
Key selling point: agents that learn, coordinate, and self-govern.
-->
