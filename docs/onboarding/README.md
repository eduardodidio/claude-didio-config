# Onboarding Guide -- claude-didio-config

This guide walks a new team through adopting the claude-didio-config framework,
from zero to running your first autonomous feature pipeline.

---

## Prerequisites

Before you begin, make sure you have:

| Requirement | Why | Check |
|---|---|---|
| **Claude Code CLI** | Core agent runtime | `claude --version` |
| **Bash shell** | All scripts are bash. On Windows use Git Bash or WSL | `bash --version` |
| **Python 3.x** | Board server (`didio board`) uses Python stdlib | `python3 --version` |
| **Git** | Version control, learnings history | `git --version` |
| **jq** (recommended) | Config validation, JSON processing | `jq --version` |
| **Node.js** (optional) | Only needed for the Tauri desktop app (F32) | `node --version` |

---

## Quick Start (5 minutes)

### Step 1: Clone the framework

```bash
git clone https://github.com/eduardodidio/claude-didio-config.git
cd claude-didio-config
```

Or install into an existing project:

```bash
curl -sSL https://raw.githubusercontent.com/eduardodidio/claude-didio-config/main/install.sh | bash
cd your-project && claude
> /install-claude-didio-framework
```

### Step 2: Set up DIDIO_HOME

```bash
export DIDIO_HOME="$HOME/.claude-didio-config"
# Add to your shell profile (~/.bashrc or ~/.zshrc) for persistence:
echo 'export DIDIO_HOME="$HOME/.claude-didio-config"' >> ~/.bashrc
```

Optionally install the Second Brain (cross-project memory):

```bash
didio install-second-brain
```

### Step 3: Create didio.config.json

If you installed via the bootstrap, this is already done. Otherwise, copy the
example config provided in this directory:

```bash
cp docs/onboarding/example-didio-config.json didio.config.json
```

See [example-didio-config.json](example-didio-config.json) for a fully
annotated configuration file.

### Step 4: Verify the Live Board

```bash
didio board
```

This starts a Python HTTP server on port 8844 and opens your browser. You
should see the two-board system: **War Room** (tactical) and **Standard Board**
(strategic). If you see the board, your setup is working.

### Step 5: Create your first feature

Inside Claude Code:

```
/create-feature F01 Add user authentication endpoint
```

Or from the terminal with the full pipeline:

```bash
didio run-pipeline F01 "Add user authentication endpoint"
```

This triggers the full autonomous pipeline: Handler -> Architect -> Readiness
-> TEA -> Developer Waves -> TechLead -> QA -> Post-Review.

---

## Configuration Guide

The framework is configured via `didio.config.json` in your project root. Here
are the key sections:

### Pipeline Settings

```json
{
  "pipeline": {
    "autonomous": true,
    "monitor_poll_interval_secs": 5,
    "signal_dir": "logs/agents/signals",
    "stale_timeout_minutes": 30
  }
}
```

- `autonomous`: when true, `didio run-pipeline` runs all stages without prompts
- `stale_timeout_minutes`: pipelines idle longer than this are marked stale

### Model Assignment

Each agent role can be assigned a model tier:

```json
{
  "models": {
    "architect": { "model": "opus", "fallback": "sonnet" },
    "developer": { "model": "sonnet", "fallback": "haiku", "effort": "medium" },
    "techlead":  { "model": "sonnet", "fallback": "haiku", "effort": "medium" },
    "qa":        { "model": "sonnet", "fallback": "haiku", "effort": "medium" }
  }
}
```

For token-conscious teams, enable economy mode: set `"economy": true` at the
top level to use the `models_economy` block (defaults to Haiku for most roles).

### Meta-Agents (Handler + GateKeeper)

These are the strategic decision layer. **Recommended for new teams: start with
both enabled.**

```json
{
  "meta_agents": {
    "handler":    { "enabled": true, "auto_governance": true },
    "gatekeeper": { "enabled": true, "review_mode": "post-decision" }
  }
}
```

- **Handler**: Makes strategic decisions before the pipeline runs (priority,
  sequencing, go/no-go). Produces decision records in `logs/decisions/`.
- **GateKeeper**: Reviews Handler decisions for cognitive biases (sunk cost,
  anchoring, scope creep). Can challenge up to `negotiation.max_rounds` (default 3).
- **auto_governance**: When true, GateKeeper is automatically spawned after every
  Handler decision.

### Negotiation Settings

```json
{
  "negotiation": {
    "max_rounds": 3,
    "post_work_review": true,
    "escalation_summary": true
  }
}
```

- `max_rounds`: How many challenge rounds Handler/GateKeeper can negotiate before
  escalating to the human operator.
- `post_work_review`: After QA passes, Handler+GateKeeper review the finished
  feature before it ships.

### Black Hawk (Autonomous Triage)

```json
{
  "blackhawk": {
    "enabled": true,
    "auto_advance": true,
    "auto_confidence_threshold": 0.8,
    "auto_interval_minutes": 5
  }
}
```

New teams can leave `auto_advance: false` initially and use manual triage via
`didio blackhawk triage` until comfortable with the system.

### Parallelism

Run `didio machine-scan` to detect your hardware and get a recommendation:

```bash
didio machine-scan --write
```

This updates `max_parallel` in your config. Setting `max_parallel: 0` means
auto-detect (uses CPU count).

### Recommended Defaults for New Teams

| Setting | Recommended Value | Why |
|---|---|---|
| `turbo` | `false` | Turbo skips some quality gates |
| `economy` | `false` | Use full-tier models initially |
| `max_parallel` | `0` (auto) | Let machine-scan decide |
| `meta_agents.handler.enabled` | `true` | Strategic decisions improve quality |
| `meta_agents.gatekeeper.enabled` | `true` | Governance catches blind spots |
| `negotiation.max_rounds` | `3` | Enough for meaningful negotiation |
| `negotiation.post_work_review` | `true` | Final quality gate before shipping |
| `blackhawk.auto_advance` | `false` | Start with manual triage |
| `tea.enabled` | `true` | Test architecture review is valuable |

---

## Your First Feature Pipeline

### What happens when you run a pipeline

```
didio run-pipeline F01 "Add user login endpoint"
```

The pipeline executes these stages in order:

1. **Handler Gate** -- Handler analyzes the request, considers options, writes a
   decision record. GateKeeper reviews for biases. If challenged, they negotiate
   up to 3 rounds.

2. **Architect** -- Decomposes the feature into minimal, independent tasks grouped
   in parallel Waves. Wave 0 is always setup/scaffolding. Output goes to
   `tasks/features/F01-*/F01-README.md`.

3. **Readiness Check** -- Validates that the Architect's plan is complete enough
   for Developers to execute without ambiguity.

4. **TEA (Test Architecture)** -- Reviews the test strategy before coding begins.

5. **Developer Waves** -- Wave 0 runs first (setup). Then Waves 1..N run with
   tasks executing in parallel within each wave. Each task is a separate
   `didio spawn-agent developer` process.

6. **TechLead Review** -- Reviews architecture, code quality, test coverage, and
   diagram accuracy. Can reject if gaps are found.

7. **QA Validation** -- Runs the full test suite, fills test gaps, exercises the
   feature end-to-end. Runs the retrospective ceremony.

8. **Post-Review** -- Handler + GateKeeper review the finished feature. Same
   negotiation protocol as step 1.

### Reading pipeline status

While a pipeline runs:

```bash
# List all active pipelines
didio pipeline-status

# Detailed status for one pipeline
didio pipeline-status F01
```

### Controlling a running pipeline

```bash
# Pause after current stage completes
didio pipeline-pause F01

# Resume a paused pipeline
didio pipeline-resume F01
```

You can also create signal files directly:

```bash
# Cancel a pipeline immediately
touch logs/agents/signals/F01.cancel
```

### Pipeline exit codes

| Code | Meaning |
|---|---|
| 0 | Success -- all stages passed |
| 1 | Failed -- a stage failed |
| 2 | Escalated -- Handler/GateKeeper escalation (needs human) |
| 3 | Paused -- token budget exhausted |
| 4 | Cancelled -- via signal file |

---

## Understanding the Board System

The framework uses a **two-board architecture**:

### War Room (Tactical)

The War Room is where raw ideas, requests, and signals land. Cards flow through
5 columns:

```
Incoming -> Triaging -> Promoted -> Deferred -> Archived
```

- **Incoming**: New cards added via `didio warroom add "title"` or the board UI
- **Triaging**: Black Hawk Alpha is assessing the card
- **Promoted**: Card approved and converted to a feature stub
- **Deferred**: Card postponed with rationale
- **Archived**: Card completed or no longer relevant

### Standard Board (Strategic)

The Standard Board shows pipeline execution status:

```
Backlog -> Planning -> Running -> Review -> Done
```

Each card represents a feature pipeline and shows real-time stage progress.

### How cards flow

1. Add a card: `didio warroom add "Need caching layer for API"`
2. Triage: `didio blackhawk triage` (AI assesses all incoming cards)
3. Promote: `didio blackhawk promote WR-YYYYMMDD-NNN` (creates feature stub)
4. Execute: `didio run-pipeline FXX "description"` on the promoted feature
5. The Standard Board reflects pipeline progress automatically

### Command Center

The board UI includes a Command Center that shows:

- Active alerts with confidence scores
- Impediment notifications
- Action buttons (approve, reject, dismiss)

Access it at `http://localhost:8844` after running `didio board`.

---

## Agent Hierarchy

```
Black Hawk (desktop assistant + strategic command)
  |
  +-- Alpha (primary agent -- operator interface)
  |     |
  |     +-- Handler (tactical orchestration / decisions)
  |     |     |
  |     |     +-- GateKeeper (governance / bias review)
  |     |
  |     +-- Pipeline:
  |           Architect -> Developer x N -> TechLead -> QA
  |           (also: Readiness, TEA)
  |
  +-- Bravo (CI/CD intelligence -- monitors pipeline health)
  +-- Charlie (framework monitoring -- operational health)
  +-- Delta (security scanning -- secrets, dangerous patterns)
  +-- Echo (communications -- delivery reports, digests)
```

### Role summary

| Agent | Purpose | CLI |
|---|---|---|
| **Handler** | Strategic decisions, priority, sequencing | `didio handler` |
| **GateKeeper** | Governance review, bias detection | `didio gatekeeper` |
| **Architect** | Decompose features into Wave tasks | `didio spawn-agent architect` |
| **Developer** | Implement individual tasks | `didio spawn-agent developer` |
| **TechLead** | Review code, architecture, tests | `didio spawn-agent techlead` |
| **QA** | Validate end-to-end, fill test gaps | `didio spawn-agent qa` |
| **Readiness** | Pre-wave plan completeness check | `didio spawn-agent readiness` |
| **TEA** | Test architecture review | `didio spawn-agent tea` |
| **Bravo** | CI/CD intelligence scanning | `didio bravo monitor` |
| **Charlie** | Framework health monitoring | `didio charlie monitor` |
| **Delta** | Security scanning | `didio delta scan` |
| **Echo** | Communications and reports | `didio echo scan` |

---

## Customization

### Adding agent learnings

Agent learnings live in `memory/agent-learnings/<role>.md`. Each agent reads its
own file at the start of every run. QA's retrospective ceremony adds new lessons
automatically.

To add a manual lesson:

```markdown
## Manual Lesson -- 2026-11-29

- Always validate JSON schema before writing card files
- Check for existing feature stubs before creating new ones
```

Append it to the appropriate role file (e.g., `memory/agent-learnings/developer.md`).

### Creating custom slash commands

Slash commands live in `.claude/commands/`. Each is a Markdown file:

```bash
# .claude/commands/my-custom-check.md
Run the following checks on the current project:
1. Verify all test files pass
2. Check diagram freshness
3. Validate config schema
```

After creating the file, the command is available as `/my-custom-check` in
Claude Code.

### Adjusting parallelism

```bash
# Auto-detect optimal parallelism
didio machine-scan --write

# Or set manually in didio.config.json
# "max_parallel": 4
```

### Easter eggs and personas

Optional thematic personas for agents:

```json
{
  "persona": {
    "theme": "default",
    "handler_name": "Handler",
    "gatekeeper_name": "GateKeeper"
  }
}
```

Available themes include Terminator (T-800/T-1000) and Lord of the Rings
(Gandalf/Saruman). Enable easter eggs per role in `easter-eggs.json`.

Disable globally: `export DIDIO_EASTER_EGGS=0`

---

## Troubleshooting

### Common Issues

**"didio.config.json not found"**

You are running a `didio` command outside your project root. `cd` into your
project directory first. The config file must be in the current working directory.

**Agent spawn exits with code 1**

1. Check the agent log: `ls logs/agents/*.jsonl | tail -1` then read it
2. Look for rate-limit: `grep -l "rate_limit\|hit your limit" logs/agents/*.jsonl`
3. If rate-limited, resume: `didio resume-pending`
4. If not rate-limited, read the full JSONL for the actual error

**Board server won't start ("Address already in use")**

Another `didio board` instance is running. Find and stop it:

```bash
# Linux/Mac
lsof -iTCP:8844 -sTCP:LISTEN

# Windows (Git Bash)
netstat -ano | grep 8844
```

**Pipeline stuck in "running" state**

Check for stale pipelines:

```bash
didio pipeline-status
# Look for entries marked [STALE]

# Clean up stale pipeline states
didio pipeline-cleanup
```

**Config validation errors at startup**

```bash
# See what's wrong
didio help  # bypasses validation

# Skip validation temporarily
didio --skip-validation <command>

# Or fix the config
# Common issues: missing "models" or "providers" keys
```

**GateKeeper keeps escalating**

The negotiation rounds may be too few, or the feature scope is genuinely
ambiguous. Options:

1. Increase `negotiation.max_rounds` (try 5)
2. Provide a more detailed brief to the Handler
3. Use `--skip-post-review` to bypass post-work review temporarily

### Reading logs

Agent logs are in `logs/agents/` with two files per run:

- `<role>-<feature>-<timestamp>.jsonl` -- streaming output (one JSON object per line)
- `<role>-<feature>-<timestamp>.meta.json` -- metadata (exit code, duration, model)

Pipeline state files:

- `logs/agents/pipeline-<FXX>.state.json` -- current pipeline stage and status

Decision/governance logs:

- `logs/decisions/D-YYYYMMDD-NNN.json` -- Handler decisions
- `logs/governance/G-<id>.json` -- GateKeeper verdicts

### Cleaning up

```bash
# Clean stale pipeline states
didio pipeline-cleanup

# View and manage flags
didio flag list --unresolved
didio flag resolve F01 blocked

# Archive old War Room cards
didio warroom move WR-20261129-001 archived
```

### Where to get help

- **Framework docs**: `docs/` directory (ADRs, PRDs, diagrams)
- **CLI help**: `didio help` or `didio <subcommand> --help`
- **Agent learnings**: `memory/agent-learnings/` for accumulated knowledge
- **GitHub**: https://github.com/eduardodidio/claude-didio-config

---

## Next Steps

After completing this guide, explore:

1. **DOB Benchmarking** -- Measure orchestrator quality: `didio dob-run`
2. **Knowledge Mesh** -- Share learnings across projects: `didio mesh sync`
3. **Squad Scanning** -- Run all intelligence agents: `didio squad scan`
4. **Demo Environment** -- Seed sample data for presentations: `didio demo setup`

See [quick-reference.md](quick-reference.md) for a complete command cheat sheet.
