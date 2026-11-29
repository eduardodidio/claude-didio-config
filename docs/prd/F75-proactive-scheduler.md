# PRD: Black Hawk Proactive Scheduler (Work-Stealing Loop)

**Feature ID:** F75
**Status:** approved
**Owner:** @eduardodidio
**Date:** 2026-11-29

## Problem

The current Black Hawk orchestrator is **reactive** -- it only advances work when
the operator explicitly triggers actions (via CLI, board, or terminal). If the
operator doesn't approve a plan, the entire pipeline stalls. If a feature fails,
nothing else moves forward. This creates idle time and wastes available compute.

**Users affected:** Any team using the framework in autonomous/semi-autonomous mode.

## Goal

Black Hawk runs a **cron-like proactive loop** that continuously scans the backlog,
plans everything it can, creates features from approved plans, advances in-progress
work, retries failed items, and **never idles when there's actionable work** --
skipping blocked items to process the next one.

## Scope

### In scope

- **Proactive cron loop** (`didio blackhawk proactive`) with configurable interval
- **Work-stealing scheduler**: scan backlog, classify by state, dispatch next action
- **Non-blocking workflow**: if item X is blocked (pending approval), skip to item X+1
- **Batch planning**: plan multiple backlog items in parallel without waiting for
  individual approvals
- **Batch approval**: `didio approve <FXX>`, `didio approve --all-plans`,
  `didio approve --all`
- **Failure tolerance**: mark failed items, move to next, retry later (max retries)
- **Scheduler state file**: `logs/agents/scheduler-state.json` with full queue
  visibility
- **Board integration**: scheduler queue panel, inline approve buttons, activity
  indicator
- **Signal control**: pause/resume/stop the scheduler via signal files (same pattern
  as pipeline control)
- **Kill switch**: `blackhawk.proactive.enabled: false` stops the loop
- **Backoff on empty**: when nothing is actionable, increase sleep interval up to max
- **E2E tests**: full lifecycle coverage
- **Diagrams**: architecture + user journey

### Out of scope

- Automatic plan approval without operator consent (unless explicitly configured
  with `auto_approve_plans: true` + high confidence threshold)
- Multi-machine coordination (covered by F71 Remote Agent Pools)
- Token cost prediction per item (covered by F65 Golf agent)
- UI redesign of the board (incremental additions only)

## Architecture

### Scheduler Loop (pseudo-code)

```
loop:
  1. SCAN: read all items from backlog + board + pipeline states
  2. CLASSIFY: group by state (backlog, planning, pending-approval,
     creating, in-progress, failed, done)
  3. PLAN BATCH: for each "backlog" item without plan:
     - spawn architect (up to max_parallel_plans)
     - mark as "planning"
  4. CREATE BATCH: for each "plan-ready" + "approved" item:
     - spawn pipeline (up to max_parallel_pipelines)
     - mark as "creating"
  5. ADVANCE: for each "in-progress" item:
     - check if current wave is done
     - if yes, advance to next wave/stage
  6. RETRY: for each "failed" item with retries < max:
     - attempt recovery
     - increment retry count
  7. REPORT: update scheduler-state.json + board
  8. SLEEP: wait interval (with backoff if nothing was actionable)
  goto loop
```

### Item State Machine

```
backlog
  |--[scheduler picks up]--> planning
                                |--[architect done]--> plan-ready
                                                        |--[operator approves]--> approved
                                                        |--[auto-approve threshold met]--> approved
                                                      approved
                                                        |--[scheduler picks up]--> creating
                                                                                    |--[pipeline starts]--> in-progress
                                                                                                             |--[wave N done]--> in-progress (next wave)
                                                                                                             |--[all waves done]--> review
                                                                                                                                    |--[QA pass]--> done
                                                                                                             |--[failure]--> failed
                                                                                                                             |--[retry < max]--> in-progress
                                                                                                                             |--[retry >= max]--> blocked
planning
  |--[architect fails]--> failed
```

### CLI Commands

```bash
# Scheduler control
didio blackhawk proactive                   # start cron loop (foreground)
didio blackhawk proactive --daemon          # start as background daemon
didio blackhawk proactive --interval 30     # custom scan interval (seconds)
didio blackhawk proactive --dry-run         # show what would happen
didio blackhawk proactive --once            # single cycle, then exit

# Approval commands
didio approve <FXX>                         # approve a specific plan
didio approve --all-plans                   # approve all pending plans
didio approve --all                         # approve everything pending

# Queue visibility
didio blackhawk status                      # scheduler status (running/stopped/paused)
didio blackhawk queue                       # show all items and their states
didio blackhawk queue --state pending-approval  # filter by state
```

### Configuration

```json
{
  "blackhawk": {
    "proactive": {
      "enabled": true,
      "interval_seconds": 60,
      "max_parallel_plans": 3,
      "max_parallel_pipelines": 2,
      "max_retries": 2,
      "auto_approve_plans": false,
      "auto_approve_confidence_threshold": 0.9,
      "backoff_on_empty": true,
      "backoff_max_seconds": 300,
      "backoff_multiplier": 2.0
    }
  }
}
```

### Scheduler State File

`logs/agents/scheduler-state.json`:

```json
{
  "status": "running",
  "pid": 12345,
  "started_at": "2026-11-29T10:00:00Z",
  "last_scan": "2026-11-29T10:05:00Z",
  "current_interval": 60,
  "cycle_count": 42,
  "queue": [
    {
      "id": "F76",
      "state": "planning",
      "entered_state_at": "...",
      "retries": 0,
      "last_error": null
    },
    {
      "id": "F77",
      "state": "pending-approval",
      "entered_state_at": "...",
      "plan_file": "tasks/features/F77-.../F77-README.md"
    },
    {
      "id": "F78",
      "state": "in-progress",
      "current_wave": 2,
      "total_waves": 4
    }
  ],
  "pending_approvals": ["F77", "F79"],
  "stats": {
    "planned_this_session": 5,
    "created_this_session": 3,
    "completed_this_session": 2,
    "failed_this_session": 1,
    "retried_this_session": 1
  }
}
```

### Board Integration

New elements in the Live Board HTML:

1. **Scheduler Status Indicator** (top bar): pulsing green = active,
   yellow = backoff/idle, red = stopped, gray = disabled
2. **Pending Approvals Panel**: list of items awaiting approval with
   inline "Approve" / "Reject" buttons and "Approve All" batch button
3. **Queue View**: table showing all scheduler items with state, retries,
   time-in-state
4. **Server endpoints**:
   - `GET /api/scheduler/status` -- scheduler state
   - `POST /api/scheduler/approve/<FXX>` -- approve one item
   - `POST /api/scheduler/approve-all` -- approve all pending
   - `POST /api/scheduler/pause` -- pause scheduler
   - `POST /api/scheduler/resume` -- resume scheduler

### Signal Control

Same pattern as pipeline signals (`logs/agents/signals/`):

| Signal file | Effect |
|---|---|
| `scheduler.pause` | Scheduler pauses after current cycle |
| `scheduler.resume` | Removes pause; scheduler continues |
| `scheduler.stop` | Scheduler stops gracefully |

### Safety Guarantees

- `auto_approve_plans: false` by default -- operator controls approval
- If `auto_approve_confidence_threshold: 0.9`, only auto-approves plans
  where the architect's confidence score >= 0.9
- Kill switch: `blackhawk.proactive.enabled: false` stops everything
- Signal files (`pause`, `stop`) halt the scheduler immediately
- Never runs destructive actions without explicit approval
- Full audit log of every scheduler decision
- Max retries prevent infinite failure loops
- Backoff prevents CPU waste when idle

## User Flows

### Flow 1: Operator seeds backlog and walks away

```
Operator adds 9 features to backlog via War Room cards
  -> Scheduler picks up all 9
  -> Plans 3 at a time (max_parallel_plans)
  -> 3 plans ready, waiting approval
  -> Scheduler moves to next 3 (plans in parallel)
  -> Operator returns, sees 6 plans ready
  -> `didio approve --all-plans`
  -> Scheduler immediately starts creating pipelines (2 at a time)
  -> Features flow through: architect -> waves -> techlead -> qa -> done
  -> Failed features get retried automatically (up to max_retries)
  -> Operator checks board: 7 done, 1 retrying, 1 pending-approval
```

### Flow 2: Mixed approval workflow

```
Scheduler plans F76, F77, F78 in parallel
  -> F76 plan ready (simple) -- operator approves immediately
  -> F77 plan ready (needs adjustment) -- operator does NOT approve
  -> F78 plan ready (OK) -- operator approves
  -> Scheduler creates F76 and F78 pipelines
  -> F77 stays in pending-approval, scheduler skips it every cycle
  -> F76 fails at Wave 2 -- scheduler marks failed, starts F78
  -> Operator fixes F77 plan, approves
  -> Scheduler picks up F77, also retries F76
  -> All 3 complete
```

## Success Metrics

- Scheduler can manage 10+ concurrent items without manual intervention
- Zero idle time when actionable items exist
- Blocked items do not prevent other items from advancing
- Approval latency is the only human bottleneck (by design)
- E2E tests cover: plan batch, approve, create, advance, fail, retry, backoff
- Board shows real-time scheduler state

## Open Questions

- Should the scheduler auto-create War Room cards for items it can't advance
  after N cycles? (Recommendation: yes, with a "scheduler-blocked" alert type)
- Should there be a "priority" field on queue items so the operator can
  influence execution order? (Recommendation: yes, inherit from War Room card
  priority)
- Maximum queue depth before the scheduler refuses new items?
  (Recommendation: configurable, default unlimited)
