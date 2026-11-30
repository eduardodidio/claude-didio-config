# PRD: F77 -- Juliet Quality Intelligence Agent

## Summary

Juliet is the tenth NATO phonetic squad member (after India/analytics), providing
quality intelligence through test coverage analysis, flaky test detection, quality
gate enforcement, and regression prediction. Juliet integrates with the Squad
Orchestrator and creates War Room cards for actionable quality findings.

## Problem

As the codebase grows with 40+ features, quality visibility becomes critical:
- No automated way to know which modules lack test coverage
- Flaky tests cause false failures and erode confidence in the pipeline
- No quality gates to enforce minimum standards before shipping
- No regression prediction to flag risky changes early

## Solution

A quality intelligence agent with 4 scanners that run as part of the squad
scan or independently via `didio juliet`.

### Scanner 1: Coverage Analysis
- Scans `tests/F*-*.sh` and maps to `lib/*.sh` + `bin/*`
- Matching by naming convention and content grep
- Produces: total modules, tested count, coverage %, untested list

### Scanner 2: Flaky Test Detection
- Scans pipeline state files for multi-run features
- Detects features with both pass and fail results
- Produces: flaky test names, pass/fail counts

### Scanner 3: Quality Gates
- Reads thresholds from `meta_agents.blackhawk_juliet.gates`
- Gates: min_coverage_pct (70%), max_flaky_pct (5%), max_cycle_time_minutes (60), min_test_count (100)
- Produces: gate name, threshold, actual, pass/fail

### Scanner 4: Regression Prediction
- Analyzes recent pipeline states for changed_files
- Cross-references with test coverage and recent failures
- Produces: risk type, detail, affected files

## CLI

```
didio juliet scan [--dry-run] [--json] [--once]
didio juliet coverage
didio juliet gates        # exit 1 if any gate fails
didio juliet predict
```

## Configuration

```json
{
  "meta_agents": {
    "blackhawk_juliet": {
      "enabled": true,
      "observes": ["handler", "gatekeeper"],
      "can_raise_cards": true,
      "monitoring_interval_minutes": 30,
      "gates": {
        "min_coverage_pct": 70,
        "max_flaky_pct": 5,
        "max_cycle_time_minutes": 60,
        "min_test_count": 100
      },
      "regression_lookback_features": 5
    }
  }
}
```

## Squad Integration

- Included in `didio squad scan` via Squad Orchestrator
- Cross-scanner correlation: quality gate failure + decreasing velocity = quality-induced slowdown
- War Room cards with `[Juliet]` prefix and dedup by title

## Success Criteria

- 12 E2E tests passing
- Coverage scanner maps tests to source modules correctly
- Flaky scanner detects inconsistent results across runs
- Gates scanner enforces configurable thresholds
- Regression scanner flags changed modules without tests
- Report writer produces valid JSON with correct schema
- Card creator deduplicates by title
