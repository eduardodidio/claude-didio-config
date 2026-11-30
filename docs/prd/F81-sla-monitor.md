# PRD: F81 -- SLA Monitor

## Problem

Pipeline stages have no time targets. When a stage takes too long, there is no
automated detection, no alerting, and no historical visibility into latency
trends. Teams discover performance problems only through manual observation.

## Solution

An SLA monitoring system that:

1. **Defines time targets** per pipeline stage (architect, developer, qa, etc.)
   in `didio.config.json`.
2. **Detects breaches** by comparing actual stage durations against targets,
   with warning at a configurable percentage (default 80%) and critical at 100%.
3. **Tracks compliance** over a rolling window (default 14 days), computing
   per-stage compliance rates and flagging stages below threshold.
4. **Computes latency percentiles** (P50/P90/P99) per stage type from
   historical pipeline data, flagging when P90 exceeds the target.
5. **Validates target coverage**, identifying pipeline stages that have no
   SLA target defined and suggesting targets based on historical P90 data.
6. **Alerts via War Room cards** with `[SLA]` prefix and deduplication.

## User Stories

- As a **tech lead**, I want to see which pipeline stages are exceeding their
  time budgets so I can investigate bottlenecks.
- As an **operator**, I want P50/P90/P99 latency metrics per stage so I can
  set informed SLA targets.
- As a **project manager**, I want compliance reports showing what percentage
  of stages meet their SLA over time.

## Acceptance Criteria

1. `lib/sla-monitor.sh` with 4 scanners following echo-communications pattern
2. CLI via `didio sla scan|report|breaches|latency`
3. Config in `didio.config.json` under `sla` key (disabled by default)
4. War Room card creation with `[SLA]` prefix and deduplication
5. Reports capped at 50 with auto-pruning
6. 12 E2E tests passing
7. Architecture and journey diagrams

## Non-Goals

- Real-time alerting (Slack/email) -- handled by existing integrations
- Automatic SLA adjustment -- manual configuration only
- Stage-level instrumentation -- relies on existing duration_minutes in state

## Configuration

```json
"sla": {
  "enabled": false,
  "targets_minutes": {
    "architect": 10,
    "developer": 30,
    "techlead": 15,
    "qa": 15,
    "readiness": 5,
    "tea": 10
  },
  "warning_pct": 80,
  "compliance_window_days": 14,
  "min_compliance_pct": 80
}
```
