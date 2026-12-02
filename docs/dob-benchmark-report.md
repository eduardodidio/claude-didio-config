# DOB Benchmark Report -- Full Comparison

Generated: 2026-12-02
Framework: claude-didio-config v0.9.0+
Features: 85 (F25-F113)
Methodology: DOB v1.0 -- 12 dimensions, K=3 runs, equal weight

## Score Evolution

| Version | Score | Pct | Delta | Feature | Tasks |
|---------|-------|-----|-------|---------|-------|
| v1 (baseline) | 86.67/120 | 72.2% | -- | Pre-optimization | -- |
| v2 (F112) | 97.00/120 | 80.8% | +10.33 | DOB Score Optimization | 14 |
| v3 (F113) | 100.00/120 | 83.3% | +3.00 | DOB Gap Closer | 7 |
| **NET** | **100.00/120** | **83.3%** | **+13.33** | **21 tasks total** | |

## Dimension Comparison

| Dimension | v1 | v2 | v2-v1 | v3 | v3-v2 | v3-v1 |
|-----------|-----|-----|-------|-----|-------|-------|
| Pipeline Autonomy | 5.67 | 7.00 | +1.33 | 7.33 | +0.33 | **+1.66** |
| Token Efficiency | 5.67 | 7.33 | +1.66 | 7.33 | +0.00 | **+1.66** |
| Parallel Efficiency | 6.67 | 8.00 | +1.33 | 8.00 | +0.00 | **+1.33** |
| Recovery Resilience | 6.67 | 7.67 | +1.00 | 7.67 | +0.00 | **+1.00** |
| Rework Rate | 6.67 | 7.67 | +1.00 | 8.67 | +1.00 | **+2.00** |
| Diagram Accuracy | 7.33 | 8.00 | +0.67 | 8.00 | +0.00 | **+0.67** |
| Guardrail Compliance | 7.67 | 8.67 | +1.00 | 9.67 | +1.00 | **+2.00** |
| Learning Retention | 7.67 | 8.33 | +0.66 | 8.67 | +0.34 | **+1.00** |
| Task Decomposition | 7.67 | 8.33 | +0.66 | 8.33 | +0.00 | **+0.66** |
| Test Coverage Delta | 7.67 | 8.00 | +0.33 | 8.33 | +0.33 | **+0.66** |
| Context Isolation | 8.67 | 9.00 | +0.33 | 9.00 | +0.00 | **+0.33** |
| Time To Feature | 8.67 | 9.00 | +0.33 | 9.00 | +0.00 | **+0.33** |
| **TOTAL** | **86.67** | **97.00** | **+10.33** | **100.00** | **+3.00** | **+13.33** |

## Visual Scores (0-10 scale)

```
  Pipeline Autonomy       v1 [.....     ] 5.67
                          v2 [ooooooo   ] 7.00
                          v3 [#######   ] 7.33

  Token Efficiency        v1 [.....     ] 5.67
                          v2 [ooooooo   ] 7.33
                          v3 [#######   ] 7.33

  Parallel Efficiency     v1 [......    ] 6.67
                          v2 [oooooooo  ] 8.00
                          v3 [########  ] 8.00

  Recovery Resilience     v1 [......    ] 6.67
                          v2 [ooooooo   ] 7.67
                          v3 [#######   ] 7.67

  Rework Rate             v1 [......    ] 6.67
                          v2 [ooooooo   ] 7.67
                          v3 [########  ] 8.67

  Diagram Accuracy        v1 [.......   ] 7.33
                          v2 [oooooooo  ] 8.00
                          v3 [########  ] 8.00

  Guardrail Compliance    v1 [.......   ] 7.67
                          v2 [oooooooo  ] 8.67
                          v3 [######### ] 9.67

  Learning Retention      v1 [.......   ] 7.67
                          v2 [oooooooo  ] 8.33
                          v3 [########  ] 8.67

  Task Decomposition      v1 [.......   ] 7.67
                          v2 [oooooooo  ] 8.33
                          v3 [########  ] 8.33

  Test Coverage Delta     v1 [.......   ] 7.67
                          v2 [oooooooo  ] 8.00
                          v3 [########  ] 8.33

  Context Isolation       v1 [........  ] 8.67
                          v2 [ooooooooo ] 9.00
                          v3 [######### ] 9.00

  Time To Feature         v1 [........  ] 8.67
                          v2 [ooooooooo ] 9.00
                          v3 [######### ] 9.00

```

## Top Improvements (v1 -> v3)

1. **Guardrail Compliance** 7.67 -> 9.67 (+2.00, +26%)
1. **Rework Rate** 6.67 -> 8.67 (+2.00, +30%)
1. **Pipeline Autonomy** 5.67 -> 7.33 (+1.66, +29%)
1. **Token Efficiency** 5.67 -> 7.33 (+1.66, +29%)
1. **Parallel Efficiency** 6.67 -> 8.00 (+1.33, +20%)
1. **Learning Retention** 7.67 -> 8.67 (+1.00, +13%)
1. **Recovery Resilience** 6.67 -> 7.67 (+1.00, +15%)
1. **Diagram Accuracy** 7.33 -> 8.00 (+0.67, +9%)
1. **Task Decomposition** 7.67 -> 8.33 (+0.66, +9%)
1. **Test Coverage Delta** 7.67 -> 8.33 (+0.66, +9%)
1. **Context Isolation** 8.67 -> 9.00 (+0.33, +4%)
1. **Time To Feature** 8.67 -> 9.00 (+0.33, +4%)

## Regression Checks

| Check | Verdict |
|-------|---------|
| v1 -> v2 | PASS (0 regressions) |
| v2 -> v3 | PASS (0 regressions) |
| v1 -> v3 | PASS (0 regressions) |

## Consistency (stddev)

| Version | Avg Stddev | Max Stddev |
|---------|-----------|-----------|
| v1 | 0.470 | 0.470 |
| v2 | 0.235 | 0.470 |
| v3 | 0.313 | 0.470 |

## What Changed

### F112 -- DOB Score Optimization (v1 -> v2, +10.33)

- Prompt template cache (spawn-agent reuses compiled prompts per feature)
- Wave context extractor (27% smaller context at wave boundaries)
- Token usage dashboard (`didio token-report`)
- Wave 0 auto-parallelism (file overlap detection)
- Exponential backoff + jitter (replaces sleep 1 spinlock)
- Adaptive max_parallel (CPU core auto-detection, cap 8)
- Proactive scheduler enabled (dry_run=true, safety limits)
- Approval chains enabled (3-tier confidence routing)
- Autonomy readiness gate (3-check validation)
- Learning promoter (auto-promote anti-patterns to BLOCKING)
- Rework tracker (rejection rate per feature)
- Recovery E2E test (6/6 TAP)
- Diagram linter (syntax + staleness for 203 .mmd files)

### F113 -- DOB Gap Closer (v2 -> v3, +3.0)

- Pre-commit hook (blocks secrets, .env, .pem, .key, --no-verify)
- Pre-push hook (blocks force-push to main/master/develop)
- Guardrail scanner (validates all CLAUDE.md rules programmatically)
- TechLead prompt hardened (REJECTED if ANY BLOCKING finding)
- QA prompt hardened (anti-pattern gate, rework report)
- Pre-review checks (automated guardrail + diagram + anti-pattern gate)

## Test Coverage

| Suite | Tests | Status |
|-------|-------|--------|
| F112-dob-optimization-suite.sh | 81/81 | PASS |
| F112-recovery-e2e.sh | 6/6 | PASS |
| F113-gap-closer-suite.sh | 37/37 | PASS |
| **Total** | **124/124** | **ALL PASS** |
