# PRD: F86 -- Self-Tuning Agents

## Summary

Self-Tuning Agents is an advisory system where agents analyze their own
pipeline outcomes and suggest prompt improvements. The system is ADVISORY
only: it suggests changes, the operator decides.

## Problem

Agent prompts accumulate drift over time. As the codebase evolves,
prompts that once worked well may become suboptimal. There is no
systematic way to detect declining agent performance or recommend
prompt adjustments based on actual outcome data.

## Solution

A scanner library (`lib/self-tuning.sh`) that:

1. **Analyzes outcomes** per agent role from pipeline state files
2. **Detects declining performance** (success rate dropping over last 5 features)
3. **Generates suggestions** for prompt adjustments with reasoning
4. **Tracks suggestion lifecycle** (pending -> applied/rejected)
5. **Measures effectiveness** of applied suggestions (before/after comparison)
6. **Flags stale prompts** that have pending suggestions but no updates

## Data Flow

```
pipeline-*.state.json -> tune_analyze_outcomes -> tuning-analysis-<role>.json
tuning-analysis-<role>.json -> tune_suggest -> tuning-suggestions.json
tuning-suggestions.json -> tune_apply/reject -> status update
tune_scan_all -> tuning-report-*.json + War Room cards
```

## Scanners

| Scanner | What it checks | Warning threshold |
|---------|---------------|-------------------|
| Outcomes | Per-role success rates | Declining >10% over 5 features |
| Suggestions | Pending count | Exceeds max_pending (20) |
| Effectiveness | Applied suggestion results | Performance worse after apply |
| Prompts | Prompt file staleness | >14 days old with pending suggestions |

## CLI

```
didio tune scan              # Run all scanners
didio tune analyze <role>    # Analyze outcomes for role
didio tune suggest <role>    # Generate suggestions
didio tune apply <id>        # Mark suggestion applied
didio tune reject <id>       # Mark suggestion rejected
didio tune history [role]    # View suggestion history
```

## Configuration

```json
"tuning": {
  "enabled": false,
  "auto_suggest": false,
  "min_features_for_analysis": 3,
  "declining_threshold_pct": 10,
  "max_pending_suggestions": 20,
  "prompt_staleness_days": 14
}
```

## Non-Goals

- Automatic prompt modification (always manual)
- LLM-based suggestion generation (uses rule-based heuristics)
- Cross-project tuning (single project scope)

## Acceptance Criteria

- 12 TAP tests passing
- Library follows echo-communications.sh pattern
- CLI integrates via `didio tune`
- Config block in didio.config.json
- Diagrams and PRD created
- README updated
