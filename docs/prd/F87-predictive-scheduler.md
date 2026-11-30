# PRD: F87 -- Predictive Scheduler (Forecast-Based Work Planning)

## Summary

Extend F75's proactive scheduler with forecast-based planning capabilities.
The predictive scheduler estimates pipeline durations, creates schedules
respecting parallelism limits, detects conflicts, generates calendar views,
and compares predictions against actual outcomes to improve over time.

## Problem

The proactive scheduler (F75) executes work reactively -- it scans the
backlog and advances items as they become ready. There is no visibility
into *when* features will complete, whether the schedule has conflicts,
or how accurate past estimates were. Operators cannot plan ahead or
identify capacity bottlenecks before they occur.

## Solution

A predictive scheduling layer that:

1. **Estimates duration** for each feature based on task count and size
   classification (small/medium/large) using configurable defaults.
2. **Creates a schedule** ordering features with estimated start/end times,
   respecting the configured max_parallel_features limit.
3. **Detects conflicts** where features overlap or large features compete
   for agent time simultaneously.
4. **Generates a calendar** showing a day-by-day view of planned work.
5. **Compares predictions** with actual outcomes to compute accuracy
   metrics (MAE, % within target threshold).

## Architecture

- Library: `lib/predictive-scheduler.sh` (source-only, `_pred_` prefix)
- CLI: `bin/didio-schedule.sh` with subcommands: scan, plan, calendar,
  conflicts, accuracy
- Config: `didio.config.json` under `predictive_scheduler`
- Data: `logs/agents/predicted-schedule.json`
- Reports: `logs/agents/pred-report-*.json`
- War Room cards for warnings (deduped by title)

## Size Categories

| Category | Task Count | Default Duration |
|----------|-----------|-----------------|
| Small    | <= 3      | 30 minutes      |
| Medium   | 4-6       | 60 minutes      |
| Large    | > 6       | 120 minutes     |

## Scanners

1. **Schedule** -- Reads predicted schedule, reports totals and flags
   large features as at-risk.
2. **Conflicts** -- Detects parallel overlaps and large feature contention.
3. **Accuracy** -- Compares predicted vs actual duration, computes MAE
   and % of predictions within the accuracy target.
4. **Capacity** -- Computes peak parallelism, utilization percentage,
   and suggests parallelism adjustments.

## Configuration

```json
"predictive_scheduler": {
  "enabled": false,
  "default_duration_minutes": { "small": 30, "medium": 60, "large": 120 },
  "size_threshold_tasks": { "small": 3, "medium": 6 },
  "max_parallel_features": 2,
  "accuracy_target_pct": 20,
  "calendar_days_ahead": 14,
  "conflict_buffer_minutes": 10
}
```

## CLI

```
didio schedule scan        # Run all 4 scanners
didio schedule plan        # Create predicted schedule
didio schedule calendar    # Show day-by-day calendar
didio schedule conflicts   # Detect scheduling conflicts
didio schedule accuracy    # Show prediction accuracy
```

Options: `--dry-run`, `--json`

## Success Criteria

- 12 E2E tests passing
- Duration estimation handles missing plans gracefully
- Schedule respects parallelism limits
- Calendar view is human-readable
- Accuracy comparison works with completed features
- Card dedup prevents duplicate War Room entries

## Dependencies

- F75 (Proactive Scheduler) -- extends scheduling capabilities
- F49 (Config Validation) -- predictive_scheduler in known keys
- didio_filelock.py -- atomic card creation
