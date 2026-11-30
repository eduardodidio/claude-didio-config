# PRD: F76 -- India Analytics & Forecasting Agent

## Summary

India is the ninth NATO phonetic squad member in the Black Hawk agent hierarchy.
It provides predictive analytics: velocity forecasting, bottleneck detection,
trend analysis, and sprint forecasting based on operational data from pipeline
state files and task directories.

## Problem

Teams operating the didio framework generate rich operational data (pipeline
states, stage durations, feature completion timestamps) but lack automated
analysis of delivery health. Without analytics, velocity declines,
bottlenecks, and scope creep go undetected until they cause visible problems.

## Solution

A dedicated analytics agent (call sign: India) that runs 4 scanners:

1. **Velocity Scanner** -- Computes features/week over configurable rolling
   windows (7d, 14d, 30d). Detects acceleration or deceleration by comparing
   short-term vs long-term velocity.

2. **Bottleneck Scanner** -- Extracts stage durations from pipeline states,
   ranks stages by average duration, and flags any stage exceeding a
   configurable multiplier (default 2x) of the median duration.

3. **Trend Scanner** -- Applies numpy-free linear regression (manual
   least-squares) to cycle time and throughput data. Reports trend direction,
   percentage change, and R-squared fit quality.

4. **Forecast Scanner** -- Counts incomplete backlog items vs current velocity
   to project sprints remaining and estimated completion date. Alerts on scope
   creep when backlog grows faster than delivery.

## CLI

```
didio india scan          # all 4 scanners
didio india forecast      # human-readable velocity + forecast report
didio india bottlenecks   # human-readable bottleneck ranking
didio india trends        # human-readable trend analysis
```

Options: `--dry-run`, `--json`, `--once`

## Configuration

```json
"blackhawk_india": {
  "enabled": true,
  "monitoring_interval_minutes": 30,
  "velocity_windows_days": [7, 14, 30],
  "bottleneck_threshold_multiplier": 2.0,
  "trend_min_datapoints": 5,
  "forecast_sprint_days": 7
}
```

## Squad Integration

India participates in coordinated squad scans. The Squad Orchestrator includes
a cross-scanner correlation: velocity decreasing + bottleneck detected =
delivery risk (warning severity).

## Success Criteria

- 12 E2E tests passing
- Velocity scanner handles 0 to N pipelines gracefully
- Bottleneck scanner correctly identifies stages >2x median
- Trend scanner computes linear regression without numpy
- Forecast scanner projects completion dates from real backlog data
- War Room cards deduplicated by title
- JSON reports capped at 50 with auto-pruning
