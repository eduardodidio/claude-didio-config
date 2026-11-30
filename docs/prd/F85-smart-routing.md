# PRD: F85 -- Smart Routing

## Summary

AI-driven task routing based on agent performance metrics. Collects pipeline
stage data (success rate, speed, rework rate) and computes a composite 0-100
score per agent role, enabling data-driven routing decisions.

## Problem

All pipeline stages are assigned to fixed agent roles regardless of historical
performance. There is no feedback loop from pipeline outcomes to routing
decisions. Underperforming agents continue receiving the same workload, and
work distribution imbalances go undetected.

## Solution

### Score Engine

Analyze `pipeline-*.state.json` files to compute per-agent scores:
- **Success rate** (weight: 40%) -- percentage of successful pipeline completions
- **Speed** (weight: 30%) -- average duration vs target time per stage
- **No-rework** (weight: 30%) -- inverse of feature rework rate

Scores are written to `logs/agents/routing-scores.json`.

### Recommender

Given a task type, query the scores file and return the best-performing agent
role. Falls back to round-robin when insufficient data exists.

### History Tracker

Log every routing decision to `logs/agents/routing-history.json` with
timestamp, task type, chosen agent, score, and confidence.

### Scanners (4)

1. **Scores** -- Rank agents, flag underperformers below threshold (default 50)
2. **Patterns** -- Detect repeated routing (same task always goes to same agent),
   recurring failures
3. **Efficiency** -- Compare routed vs unrouted pipeline cycle times
4. **Fairness** -- Check work distribution balance, flag agents exceeding
   fairness threshold (default 60%)

### CLI

```
didio routing scan          # Run all 4 scanners
didio routing scores        # Show performance scoreboard
didio routing recommend qa  # Get recommendation for task type
didio routing history       # Show routing decision log
didio routing update        # Recompute scores from pipeline data
```

## Configuration

```json
"routing": {
  "enabled": false,
  "strategy": "performance-weighted",
  "score_weights": { "success_rate": 40, "speed": 30, "no_rework": 30 },
  "min_datapoints": 3,
  "underperformer_threshold": 50,
  "fairness_max_pct": 60,
  "fallback": "round-robin",
  "history_max_entries": 500
}
```

## Files

- `lib/smart-routing.sh` -- Core library (scanners, score engine, recommender)
- `bin/didio-routing.sh` -- CLI entry point
- `bin/didio` -- Registered `routing)` command block
- `didio.config.json` -- `routing` configuration block
- `tests/F85-smart-routing.sh` -- 12 E2E tests (TAP format)
- `docs/diagrams/F85-architecture.mmd` -- Component diagram
- `docs/diagrams/F85-journey.mmd` -- User journey diagram

## Success Criteria

- Score computation produces values in 0-100 range
- Recommender returns highest-scoring agent for given task type
- All 4 scanners produce valid findings
- Card creator deduplicates War Room cards
- 12 E2E tests passing
