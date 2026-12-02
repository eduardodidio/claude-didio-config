# F113 — DOB Gap Closer (Guardrails + Rework)

**Status:** done
**Result:** 97.0 -> **100.0/120 (83.3%)** — both gaps closed, 0 regressions
**Phase:** 11 (Performance & Autonomy)
**Target:** DOB score 97.0 -> 105+/120
**Gaps:** guardrail_compliance (8.67 -> 10.0), rework_rate (7.67 -> 9.0)

## Tasks

- **Wave 0**: T01, T02, T03 (parallel) — Guardrail enforcement
- **Wave 1**: T04, T05, T06 (parallel) — Rework prevention
- **Wave 2**: T07 — DOB v3 re-assessment + test suite

## Acceptance Criteria

- [x] AC1: Pre-commit hook blocks secrets (.env, *.pem, *.key, sk-*, tokens)
- [x] AC2: Pre-commit hook blocks force-push patterns in scripts
- [x] AC3: Pre-push hook warns on --force/--force-with-lease
- [x] AC4: Guardrail scanner validates CLAUDE.md rules programmatically
- [x] AC5: TechLead prompt rejects APPROVED_WITH_FOLLOWUP for BLOCKING items
- [x] AC6: QA reads anti-pattern index and blocks known recurring patterns
- [x] AC7: Rework tracker integrated into QA report
- [x] AC8: DOB v3 scores 100.0/120 with 0 regressions vs v2
