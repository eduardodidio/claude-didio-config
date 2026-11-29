# F75 — Black Hawk Proactive Scheduler (Work-Stealing Loop)

**Status:** planned
**PRD:** [`docs/prd/F75-proactive-scheduler.md`](../../../docs/prd/F75-proactive-scheduler.md)

## Goal

Transform Black Hawk from reactive to proactive: a cron-like loop that
continuously scans the backlog, plans everything it can, skips blocked items,
advances in-progress work, retries failures, and never idles when there's
actionable work.

## Architecture Impact

- **bin/didio-blackhawk-proactive.sh** — new CLI subcommand (scheduler loop)
- **bin/didio-approve.sh** — new CLI subcommand (batch approval)
- **lib/scheduler-engine.sh** — core scheduling logic (scan, classify, dispatch)
- **lib/scheduler-state.sh** — state file management (read/write/update)
- **bin/didio** — new dispatch entries (`blackhawk proactive`, `approve`)
- **bin/didio-board-server.py** — new API endpoints for scheduler
- **board HTML** — scheduler panel, approval buttons, status indicator
- **didio.config.json** — new `blackhawk.proactive` config block
- **schemas/scheduler-state.schema.json** — JSON schema for state file

## Waves

- **Wave 0**: F75-T01 (config schema + state file structure + dispatch wiring)
- **Wave 1**: F75-T02, F75-T03 (scheduler engine + approval CLI)
- **Wave 2**: F75-T04, F75-T05 (board integration + signal control)
- **Wave 3**: F75-T06, F75-T07 (E2E tests + diagrams)

## Tasks

### F75-T01: Scaffolding + Config + State Schema
- Add `blackhawk.proactive` block to config validation
- Create `schemas/scheduler-state.schema.json`
- Wire `blackhawk proactive` and `approve` dispatch in `bin/didio`
- Create empty script stubs

### F75-T02: Scheduler Engine
- Implement `lib/scheduler-engine.sh` with scan/classify/dispatch cycle
- Implement `bin/didio-blackhawk-proactive.sh` (foreground, --daemon, --once, --dry-run, --interval)
- State tracking in `logs/agents/scheduler-state.json`
- Batch planning: spawn architects up to `max_parallel_plans`
- Batch creating: spawn pipelines up to `max_parallel_pipelines`
- Wave advancement detection
- Failure detection + retry logic (up to `max_retries`)
- Backoff on empty (exponential up to `backoff_max_seconds`)

### F75-T03: Approval CLI
- Implement `bin/didio-approve.sh`
- `didio approve <FXX>` — approve one plan
- `didio approve --all-plans` — approve all pending plans
- `didio approve --all` — approve everything pending
- Update scheduler-state.json on approval
- Auto-approve logic (if `auto_approve_plans: true` + confidence >= threshold)

### F75-T04: Board Integration
- Scheduler status indicator in top bar (pulsing green/yellow/red/gray)
- Pending approvals panel with inline Approve/Reject buttons
- Queue view table (state, retries, time-in-state)
- API endpoints: `/api/scheduler/status`, `/api/scheduler/approve/<FXX>`,
  `/api/scheduler/approve-all`, `/api/scheduler/pause`, `/api/scheduler/resume`

### F75-T05: Signal Control
- Signal files: `scheduler.pause`, `scheduler.resume`, `scheduler.stop`
- Scheduler checks signals at start of each cycle
- Graceful pause (complete current actions before pausing)
- Status reporting via `didio blackhawk status` and `didio blackhawk queue`

### F75-T06: E2E Tests
- Scheduler lifecycle: start → scan → plan → approve → create → advance → done
- Non-blocking: blocked item doesn't prevent others from advancing
- Batch planning: multiple items planned in parallel
- Batch approval: approve-all works
- Failure + retry: failed item retried, then skipped after max retries
- Backoff: interval increases when nothing is actionable
- Signal control: pause/resume/stop
- Kill switch: `proactive.enabled: false` prevents start
- State file: valid JSON, updated each cycle

### F75-T07: Diagrams + Documentation
- `docs/diagrams/F75-architecture.mmd` — scheduler components + data flow
- `docs/diagrams/F75-journey.mmd` — operator onboarding with proactive scheduler
- ADR for proactive scheduler design decision
- Update README.md with F75 description

## Global Acceptance Criteria

- [ ] Scheduler runs continuously without manual intervention
- [ ] Blocked items are skipped, not blocking
- [ ] Batch approval works (single, all-plans, all)
- [ ] Board shows real-time scheduler state
- [ ] Signal control works (pause/resume/stop)
- [ ] Kill switch stops everything
- [ ] Backoff prevents CPU waste
- [ ] E2E tests cover full lifecycle
- [ ] Diagrams updated
- [ ] README updated

## Diagrams

- `docs/diagrams/F75-architecture.mmd`
- `docs/diagrams/F75-journey.mmd`
