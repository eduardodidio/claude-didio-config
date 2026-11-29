# Quick Reference Card -- claude-didio-config

## Core Commands

| Command | Description | Example |
|---|---|---|
| `didio` | Open interactive menu (TUI) | `didio` |
| `didio menu` | Same as above | `didio menu` |
| `didio help` | Show full help text | `didio help` |
| `didio version` | Print framework version | `didio version` |

## Pipeline Lifecycle

| Command | Description | Example |
|---|---|---|
| `didio run-pipeline <FXX> <brief>` | Run full autonomous pipeline | `didio run-pipeline F01 "Add login"` |
| `didio spawn-agent <role> <FXX> <task>` | Launch a single agent | `didio spawn-agent developer F01 tasks/features/F01-login/F01-T02.md` |
| `didio run-wave <FXX> <N>` | Run all tasks in a Wave | `didio run-wave F01 1` |
| `didio pipeline-status` | List all active pipelines | `didio pipeline-status` |
| `didio pipeline-status <FXX>` | Detailed status for one pipeline | `didio pipeline-status F01` |
| `didio pipeline-pause <FXX>` | Pause after current stage | `didio pipeline-pause F01` |
| `didio pipeline-resume <FXX>` | Resume a paused pipeline | `didio pipeline-resume F01` |
| `didio pipeline-cleanup` | Clean up stale pipeline states | `didio pipeline-cleanup` |

### Pipeline Flags

| Command | Description | Example |
|---|---|---|
| `didio run-pipeline ... --skip-handler` | Skip Handler gate | `didio run-pipeline F01 "brief" --skip-handler` |
| `didio run-pipeline ... --skip-readiness` | Skip Readiness check | |
| `didio run-pipeline ... --skip-tea` | Skip TEA review | |
| `didio run-pipeline ... --skip-post-review` | Skip post-work review | |

### Rate-Limit Recovery

| Command | Description | Example |
|---|---|---|
| `didio resume-pending` | Re-spawn rate-limited jobs | `didio resume-pending` |
| `didio resume-pending --feature F01` | Resume only for one feature | `didio resume-pending --feature F01` |
| `didio resume-pending --dry-run` | Preview without executing | `didio resume-pending --dry-run` |

### Agent Spawn Flags

| Flag | Values | Default |
|---|---|---|
| `--on-rate-limit=<mode>` | `wait`, `schedule`, `fail-fast` | `wait` (interactive), `fail-fast` (CI) |
| `--max-retries=<N>` | Any positive integer | `3` |

## Meta-Agents

| Command | Description | Example |
|---|---|---|
| `didio handler <FXX> <brief>` | Spawn Handler (strategic decisions) | `didio handler F01 "Login feature brief"` |
| `didio gatekeeper --decision <id>` | Review a specific decision | `didio gatekeeper --decision D-20261129-001` |
| `didio gatekeeper --pending` | Review all pending decisions | `didio gatekeeper --pending` |
| `didio decisions --recent 5` | List recent decisions | `didio decisions --recent 5` |
| `didio decisions --status approved` | Filter by status | `didio decisions --status approved` |
| `didio decisions --detail <id>` | Show decision detail | `didio decisions --detail D-20261129-001` |
| `didio meta-metrics` | Compute Handler/GateKeeper KPIs | `didio meta-metrics` |
| `didio post-review <FXX>` | Run post-work review gate | `didio post-review F01` |

## Board Commands

| Command | Description | Example |
|---|---|---|
| `didio board` | Start Live Board on port 8844 | `didio board` |
| `didio board --port 9000` | Use custom port | `didio board --port 9000` |
| `didio board --no-open` | Start without opening browser | `didio board --no-open` |
| `didio dashboard` | Start monitoring dashboard (port 7777) | `didio dashboard` |

## War Room

| Command | Description | Example |
|---|---|---|
| `didio warroom add "title"` | Add a new card | `didio warroom add "Need caching layer"` |
| `didio warroom add "title" --body "text"` | Add card with body | `didio warroom add "API fix" --body "details..."` |
| `didio warroom add "title" --tags "a,b"` | Add card with tags | `didio warroom add "Bug" --tags "urgent,api"` |
| `didio warroom add "title" --priority high` | Set priority | `didio warroom add "Critical" --priority high` |
| `didio warroom list` | List active cards | `didio warroom list` |
| `didio warroom list --all` | List all cards (including archived) | `didio warroom list --all` |
| `didio warroom list --status incoming` | Filter by status | `didio warroom list --status incoming` |
| `didio warroom list --format json` | Output as JSON | `didio warroom list --format json` |
| `didio warroom show <card_id>` | Show card detail | `didio warroom show WR-20261129-001` |
| `didio warroom move <card_id> <status>` | Move card to status | `didio warroom move WR-20261129-001 archived` |

## Black Hawk Commands

| Command | Description | Example |
|---|---|---|
| `didio blackhawk triage` | AI-assisted card assessment | `didio blackhawk triage` |
| `didio blackhawk triage --dry-run` | Preview triage without writing | `didio blackhawk triage --dry-run` |
| `didio blackhawk promote <card_id>` | Promote card to feature | `didio blackhawk promote WR-20261129-001` |
| `didio blackhawk defer <card_id>` | Defer card with rationale | `didio blackhawk defer WR-20261129-002` |
| `didio blackhawk monitor` | Run governance pattern detection | `didio blackhawk monitor` |
| `didio blackhawk auto` | Start autonomous advancement loop | `didio blackhawk auto` |
| `didio blackhawk auto --once` | Run single cycle then exit | `didio blackhawk auto --once` |
| `didio blackhawk auto --dry-run` | Preview without executing | `didio blackhawk auto --dry-run` |

## Squad Agents

| Command | Description | Example |
|---|---|---|
| `didio squad scan` | Run all scanners (Bravo+Charlie+Delta) | `didio squad scan` |
| `didio bravo monitor` | Run Bravo CI/CD intelligence | `didio bravo monitor` |
| `didio charlie monitor` | Run Charlie health monitoring | `didio charlie monitor` |
| `didio delta scan` | Run Delta security scanning | `didio delta scan` |
| `didio echo scan` | Run Echo communications scanner | `didio echo scan` |
| `didio echo report` | Generate delivery report | `didio echo report` |
| `didio echo digest` | Generate learnings digest | `didio echo digest` |

## DOB Benchmark

| Command | Description | Example |
|---|---|---|
| `didio dob-run` | Run DOB benchmark | `didio dob-run` |
| `didio dob-score` | Score benchmark results | `didio dob-score` |
| `didio dob-regression` | Check for quality regression | `didio dob-regression` |

## Knowledge and Learnings

| Command | Description | Example |
|---|---|---|
| `didio learnings-export` | Export learnings to JSON | `didio learnings-export` |
| `didio learnings-import <file>` | Import shared learnings | `didio learnings-import shared.json` |
| `didio learnings-sync <repo>` | Bidirectional sync | `didio learnings-sync ~/shared-learnings` |
| `didio mesh register <path>` | Register project in mesh | *via mesh subcommand* |
| `didio mesh sync` | Sync learnings across projects | *via mesh subcommand* |

## Infrastructure

| Command | Description | Example |
|---|---|---|
| `didio install-second-brain` | Install Second Brain MCP | `didio install-second-brain` |
| `didio machine-scan` | Detect hardware, suggest parallelism | `didio machine-scan` |
| `didio machine-scan --write` | Auto-update config with suggestion | `didio machine-scan --write` |
| `didio sync-project <path>` | Sync framework into a project | `didio sync-project ~/my-project` |
| `didio sync-all` | Sync all registered projects | `didio sync-all` |
| `didio compile-skills` | Compile skills to provider format | `didio compile-skills` |
| `didio providers list` | List configured providers | `didio providers list` |
| `didio providers validate` | Validate provider binaries | `didio providers validate` |

## Multi-LLM Provider

| Command | Description | Example |
|---|---|---|
| `didio llm list` | List providers with status | `didio llm list` |
| `didio llm test <provider>` | Test provider readiness | `didio llm test claude` |
| `didio llm validate` | Validate all model mappings | `didio llm validate` |

## Demo Environment

| Command | Description | Example |
|---|---|---|
| `didio demo setup` | Seed demo data | `didio demo setup` |
| `didio demo start` | Setup + launch board | `didio demo start` |
| `didio demo teardown` | Remove demo data only | `didio demo teardown` |
| `didio demo reset` | Teardown + setup | `didio demo reset` |
| `didio demo status` | Show demo status | `didio demo status` |

## Other

| Command | Description | Example |
|---|---|---|
| `didio log-watcher` | Aggregate JSONL into state.json | `didio log-watcher` |
| `didio easter-egg <role> <code>` | Print thematic one-liner | `didio easter-egg architect 0` |
| `didio poc-from-minutes <ata>` | Generate POC from meeting notes | `didio poc-from-minutes meeting.md` |
| `didio token-monitor` | Check token budget | `didio token-monitor` |
| `didio token-monitor --check-only` | Quick budget status | `didio token-monitor --check-only` |
| `didio action-listener` | Poll and process operator actions | `didio action-listener` |
| `didio flag list` | List all flags | `didio flag list` |
| `didio flag list --unresolved` | List unresolved flags | `didio flag list --unresolved` |

## Signal Control

Pipelines can be controlled via signal files in `logs/agents/signals/`:

| Signal File | Effect |
|---|---|
| `<FXX>.pause` | Pipeline pauses after current stage |
| `<FXX>.resume` | Removes pause, pipeline continues |
| `<FXX>.cancel` | Pipeline stops with exit code 4 |

Create signals manually: `touch logs/agents/signals/F01.pause`

Or use CLI commands: `didio pipeline-pause F01`

## Environment Variables

| Variable | Default | Description |
|---|---|---|
| `DIDIO_HOME` | `~/.claude-didio-config` | Framework install directory |
| `DIDIO_CI` | `0` | CI mode (forces fail-fast on rate-limit) |
| `DIDIO_ON_RATE_LIMIT` | `wait` | Default rate-limit behavior |
| `DIDIO_MAX_RETRIES` | `3` | Retry budget per spawn |
| `DIDIO_PLAN_ONLY` | `0` | Architect planning only (no Developer) |
| `DIDIO_EASTER_EGGS` | `1` | Set to `0` to disable easter eggs |
| `DIDIO_SKIP_VALIDATION` | `0` | Skip config validation at startup |
| `DIDIO_SECOND_BRAIN_HOME` | (unset) | Path to Second Brain checkout |

## Configuration Quick-Ref

| Config Key | Type | Default | Purpose |
|---|---|---|---|
| `turbo` | bool | `false` | Skip some quality gates |
| `economy` | bool | `false` | Use cheaper model tier |
| `max_parallel` | int | `0` (auto) | Max parallel agent spawns |
| `pipeline.autonomous` | bool | `true` | Full autonomous execution |
| `pipeline.stale_timeout_minutes` | int | `30` | Stale pipeline detection |
| `meta_agents.handler.enabled` | bool | `true` | Enable Handler |
| `meta_agents.gatekeeper.enabled` | bool | `true` | Enable GateKeeper |
| `negotiation.max_rounds` | int | `3` | Handler/GateKeeper rounds |
| `negotiation.post_work_review` | bool | `true` | Post-QA review gate |
| `blackhawk.enabled` | bool | `true` | Enable Black Hawk Alpha |
| `blackhawk.auto_advance` | bool | `true` | Autonomous card advancement |
| `blackhawk.auto_confidence_threshold` | float | `0.8` | Min confidence for auto-promote |
| `tea.enabled` | bool | `true` | Enable TEA (test architecture) |
| `dob.enabled` | bool | `false` | Enable DOB benchmarking |
| `dob.k` | int | `3` | Runs per benchmark config |
