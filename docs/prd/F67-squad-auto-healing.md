# PRD: F67 -- Squad Auto-Healing

## Overview

F67 adds self-healing capabilities to the Black Hawk squad. Agents can detect
stuck pipelines, health degradation, and self-recover without operator
intervention for safe actions. Dangerous actions (pipeline restart) require
operator approval via War Room cards.

## Problem

Pipelines can get stuck for several reasons: rate limits, crashes, zombie
processes, or orphan lock files. Currently, detecting and recovering from
these states requires manual operator intervention. As the squad grows and
runs autonomously, this becomes a bottleneck.

## Solution

A cross-cutting auto-healing engine (`lib/auto-healing.sh`) that:

1. **Detects** stuck pipelines, zombie signals, orphan locks, and agent health degradation
2. **Recovers** safely by marking stale pipelines as failed, removing orphan locks, and marking zombie pipelines as stopped
3. **Reports** all actions taken via healing log and JSON reports
4. **Recommends** operator action (restart) via War Room cards -- never auto-restarts

## Key Design Decisions

- **Conservative recovery**: Only safe, non-destructive actions are automated
- **Never auto-restart**: Pipeline restarts require operator approval
- **Rate limiting**: Max N recoveries per hour (configurable)
- **Append-only healing log**: Full audit trail of all healing actions
- **Card deduplication**: Existing cards with same title are not duplicated

## Components

| Component | Path | Purpose |
|-----------|------|---------|
| Library | `lib/auto-healing.sh` | Core auto-healing engine (source-only) |
| CLI | `bin/didio-heal.sh` | CLI entry point |
| Config | `didio.config.json` | `auto_healing` configuration block |
| Integration | `lib/squad-orchestrator.sh` | Post-scan healing step |
| Tests | `tests/F67-squad-auto-healing.sh` | 14 TAP tests |

## Configuration

```json
"auto_healing": {
  "enabled": true,
  "stale_pipeline_minutes": 30,
  "health_check_interval_minutes": 15,
  "max_auto_recoveries_per_hour": 5,
  "auto_restart_pipelines": false,
  "notify_on_heal": true,
  "healing_log_max_entries": 500
}
```

## CLI

```
didio heal scan      # Detect stuck pipelines and health issues
didio heal heal      # Detect + attempt automatic recovery
didio heal status    # Show human-readable healing status report
```

## Scanners

1. **Stuck Pipelines** (`_heal_scan_stuck`): Detects stale running pipelines, zombie signals, orphan locks
2. **Agent Health** (`_heal_scan_health`): Aggregates squad agent report statuses, detects critical streaks
3. **Recovery** (`_heal_attempt_recovery`): Performs safe recovery actions
4. **Verification** (`_heal_verify_recovery`): Re-scans to confirm recovery success

## Success Criteria

- 14/14 TAP tests pass
- Stuck pipelines detected and marked as failed
- Orphan locks removed automatically
- War Room cards created for operator review
- Healing log preserved across runs
- No pipeline auto-restarts
- Integrated into squad orchestrator scan
