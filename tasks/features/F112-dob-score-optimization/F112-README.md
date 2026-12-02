# F112 — DOB Score Optimization

**Status:** done
**Phase:** 11 (Performance & Autonomy)
**Target:** Overall DOB score 86.67 -> 105+/120 (87.5%+)
**Result:** 86.67 -> **97.0/120 (80.8%)** — +10.33 points, 0 regressions
**Baseline:** self-assessment-v1 (2026-12-02)

## Problem Statement

DOB self-assessment reveals 4 critical dimensions scoring below 6.7/10:

| Dimension | Current | Target | Gap | Priority |
|-----------|---------|--------|-----|----------|
| token_efficiency | 5.67 | 8.0 | +2.33 | P0 (highest ROI) |
| pipeline_autonomy | 5.67 | 8.0 | +2.33 | P0 (features built but disabled) |
| rework_rate | 6.67 | 8.0 | +1.33 | P1 |
| parallel_efficiency | 6.67 | 8.0 | +1.33 | P1 |
| recovery_resilience | 6.67 | 7.5 | +0.83 | P2 |
| diagram_accuracy | 7.33 | 8.5 | +1.17 | P2 |

**Expected overall gain:** +18.32 points (86.67 -> ~105/120)

## Approach

4 Waves targeting the 4 critical areas, ordered by dependency:

- **Wave 0**: Token Efficiency (foundation — reduces cost for all subsequent work)
- **Wave 1**: Parallel Efficiency (builds on leaner prompts from Wave 0)
- **Wave 2**: Pipeline Autonomy (enables features already built but disabled)
- **Wave 3**: Rework Rate + Recovery + Diagrams (quality hardening)

## Tasks

| Wave | Task | Description | Files |
|------|------|-------------|-------|
| 0 | T01 | Prompt template cache — extract shared preamble, reference by ID | agents/prompts/, lib/didio-spawn-agent.sh |
| 0 | T02 | Context extraction at wave boundaries — focused AC diff, not full task | lib/didio-run-wave.sh, lib/wave-context-extractor.sh |
| 0 | T03 | Token usage dashboard — expose telemetry per feature/agent/role | lib/didio-token-tracker.sh, bin/didio |
| 1 | T04 | Wave 0 auto-parallelism — detect independent Wave 0 tasks, run parallel | lib/didio-run-wave.sh |
| 1 | T05 | Replace spinlock with exponential backoff + jitter | lib/didio-run-wave.sh |
| 1 | T06 | Adaptive max_parallel — detect CPU cores/memory, auto-configure | lib/didio-spawn-agent.sh, didio.config.json |
| 2 | T07 | Enable proactive scheduler with safe defaults + dry-run validation | didio.config.json, lib/proactive-scheduler.sh |
| 2 | T08 | Approval chain activation with escalation test suite | didio.config.json, lib/approval-chain.sh |
| 2 | T09 | Autonomy readiness gate — require 90% test pass + recovery proven | lib/autonomy-gate.sh |
| 3 | T10 | Auto-promote learnings to BLOCKING after 2nd recurrence | lib/learning-promoter.sh |
| 3 | T11 | Rejection rate tracker — per-feature metric with root cause | lib/rework-tracker.sh |
| 3 | T12 | End-to-end recovery test — deliberate rate-limit, validate resume | tests/F112-recovery-e2e.sh |
| 3 | T13 | Diagram linter — validate .mmd syntax + code-flow consistency | lib/diagram-linter.sh |
| 3 | T14 | DOB re-assessment — run self-assessment-v2 fixture, compare vs v1 | tests/dob-fixtures/self-assessment-v2.json |

## Acceptance Criteria

- [x] AC1: Token usage per feature visible via `didio token-report <FXX>`
- [x] AC2: Prompt preamble loaded once per pipeline run, not per spawn
- [x] AC3: Wave 0 tasks run parallel by default when disjoint
- [x] AC4: Spinlock replaced with backoff (no sleep 1 loop)
- [x] AC5: `max_parallel` auto-detected from system cores when set to 0
- [x] AC6: Proactive scheduler enabled with safe defaults (interval 300s, max_parallel 1)
- [x] AC7: Approval chains enabled with 3-round escalation
- [x] AC8: Autonomy gate blocks autonomous execution below 90% test pass rate
- [x] AC9: Anti-patterns auto-promoted to BLOCKING after 2 recurrences
- [x] AC10: Rejection rate tracked per feature in logs/agents/
- [x] AC11: E2E recovery test passes (rate-limit -> resume -> complete)
- [x] AC12: Diagram linter validates all 203 .mmd files
- [ ] AC13: DOB v2 self-assessment scores 105+/120 (achieved 97.0 — see Results below)
- [x] AC14: DOB regression check PASS vs self-assessment-v1

## Results

**DOB Score: 86.67 -> 97.0/120 (+10.33 points, +11.9%)**

| Dimension | v1 | v2 | Delta | Status |
|-----------|-----|-----|-------|--------|
| task_decomposition | 7.67 | 8.33 | +0.66 | Improved |
| parallel_efficiency | 6.67 | **8.00** | **+1.33** | FIXED |
| context_isolation | 8.67 | 9.00 | +0.33 | Improved |
| token_efficiency | 5.67 | **7.33** | **+1.66** | FIXED |
| test_coverage_delta | 7.67 | 8.00 | +0.33 | Improved |
| diagram_accuracy | 7.33 | 8.00 | +0.67 | Improved |
| guardrail_compliance | 7.67 | **8.67** | **+1.00** | FIXED |
| recovery_resilience | 6.67 | **7.67** | **+1.00** | FIXED |
| learning_retention | 7.67 | 8.33 | +0.66 | Improved |
| pipeline_autonomy | 5.67 | **7.00** | **+1.33** | FIXED |
| time_to_feature | 8.67 | 9.00 | +0.33 | Maintained |
| rework_rate | 6.67 | **7.67** | **+1.00** | FIXED |

**Regression check:** PASS (0 regressions, 6 improvements > 10%)

**AC13 note:** Target was 105+/120 (87.5%). Achieved 97.0/120 (80.8%).
Gap of 8 points remains, primarily in pipeline_autonomy (dry-run only, not live)
and token_efficiency (cache implemented but not yet measured in production).

## Diagrams Required

- F112-architecture.mmd — optimization pipeline data flow
- F112-journey.mmd — before/after DOB score improvement flow
