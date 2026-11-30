# PRD: F65 -- Golf Agent (Logistics)

## Summary

Golf is the seventh member of the Black Hawk NATO phonetic squad, specializing in logistics: token budget tracking, resource scheduling, cost projection, and historical analytics. Golf provides visibility into operational costs and capacity, enabling data-driven decisions about pipeline scheduling and budget management.

## Problem

The framework has no centralized view of token consumption, cost trends, or resource utilization across pipeline runs. Operators cannot answer basic questions like:
- How much have pipelines cost so far?
- What will the remaining backlog cost?
- Are resources being used efficiently?
- When is the best time to schedule pipelines?

## Solution

A logistics scanner agent (Golf) that:
1. Tracks token usage across all pipeline state files
2. Monitors resource utilization against configured capacity
3. Projects costs for backlog items based on historical data
4. Analyzes timing patterns to recommend optimal scheduling

## Scanners

### 1. Token Budget Scanner
- Source: `logs/agents/pipeline-*.state.json`, `logs/session-budget.json`
- Metrics: total tokens, avg per feature, budget usage percentage
- Alerts: warning at 70% budget, critical at 90%
- Flags individual features consuming >2x average

### 2. Resource Utilization Scanner
- Source: pipeline state files, `didio.config.json` (max_parallel)
- Metrics: active/queued/total pipelines, max concurrent seen
- Alerts: under-utilization (queued but no active), overload (queued > max_parallel)

### 3. Cost Projection Scanner
- Source: historical token data, DOB results (size categories), tasks/features/
- Metrics: historical cost, projected backlog cost, avg by feature size
- Alerts: projected cost > 2x historical spend

### 4. Schedule Optimization Scanner
- Source: pipeline start/end timestamps
- Metrics: avg duration, peak hours, pipeline count
- Recommendations: batch small features, spread peak-hour load

## CLI

```
didio golf scan [--dry-run] [--continuous] [--once]
didio golf budget
didio golf cost
```

## Configuration

```json
"blackhawk_golf": {
  "enabled": true,
  "monitoring_interval_minutes": 30,
  "token_budget_warning_pct": 70,
  "token_budget_critical_pct": 90,
  "cost_per_1k_tokens": 0.015,
  "track_historical": true
}
```

## Success Criteria

- All 4 scanners run without errors on empty and populated data
- JSON reports written with correct schema
- War Room cards created for warning/critical findings with dedup
- CLI responds to help, scan, budget, cost subcommands
- Squad orchestrator includes Golf in coordinated scans
- 12 E2E tests passing
