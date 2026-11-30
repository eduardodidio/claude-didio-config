# Hotfix Workflow — {{PROJECT_NAME}}

## Pipeline

```
Critical issue reported (production impact)
  |
Single-wave emergency pipeline
  |
Developer implements hotfix
  - Minimal change to fix the critical issue
  - Regression test mandatory
  - No scope creep — fix ONLY the reported issue
  |
QA validates
  - Targeted validation of the fix
  - Regression test confirms fix
  - Smoke test of affected area
  |
Ship immediately
  - Post-work review is DEFERRED (not skipped)
  - Review happens async after deployment
```

## Stages

- **Architect**: SKIP
- **Developer**: REQUIRED
- **TechLead**: SKIP (deferred to post-deploy)
- **QA**: REQUIRED (fast-track)
- **Readiness**: SKIP
- **TEA**: SKIP

## Waves

**Single wave.** All work happens in one wave for maximum speed.

- **Wave 0**: Developer fix + QA validation (sequential, same wave)

## PRD Requirement

**No PRD required.** Incident report or bug ticket is sufficient.

## Testing Gate

**Regression test mandatory.** The fix must include a test that would have
caught the original issue.

## Diagram Gate

**Diagrams not required.** Hotfixes should be minimal and not change
architecture. If architecture changes, upgrade to a migration workflow.

## Post-Review Gate

**Post-review is DEFERRED, not skipped.** The Handler/GateKeeper review
happens after deployment to avoid blocking critical fixes. Use
`didio post-review <FXX>` after the hotfix ships.

## Emergency Protocol

- Maximum pipeline duration: 1 wave
- No scope creep — fix only the reported issue
- If the fix requires architectural changes, escalate to migration workflow
- Document the incident after the fix ships
