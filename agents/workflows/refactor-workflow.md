# Refactor Workflow — {{PROJECT_NAME}}

## Pipeline

```
Refactoring scope identified
  |
TechLead reviews scope and approves approach
  - Architecture impact analysis
  - Risk assessment
  - Defines boundaries (what changes, what must NOT change)
  |
Developer implements refactoring
  - Follow TechLead-approved approach
  - Tests mandatory: all existing tests must pass
  - Add tests for any new abstractions
  - Diagrams updated if architecture changes
  |
TechLead reviews implementation
  - Architecture alignment
  - Code quality improvement confirmed
  - No behavior changes (unless intentional)
  - Test coverage maintained or improved
  |
QA validates
  - Runs full test suite — zero regressions
  - Exercises refactored paths
  |
Post-Work Review (Handler + GateKeeper)
  - Reviews completed refactoring
  - Same negotiation loop as Handler Gate (up to max_rounds)
  - Approved: refactoring ships
  - Escalated: pipeline pauses for human review
```

## Stages

- **Architect**: SKIP
- **Developer**: REQUIRED
- **TechLead**: REQUIRED (runs FIRST and LAST)
- **QA**: REQUIRED
- **Readiness**: SKIP
- **TEA**: OPTIONAL

## Waves

- **Wave 0**: TechLead scope review
- **Wave 1**: Developer implementation
- **Wave 2**: TechLead + QA validation

## PRD Requirement

**No PRD required.** TechLead scope approval is sufficient.

## Testing Gate

**All existing tests must pass. Zero regressions allowed.**

## Diagram Gate

**Update diagrams only if architecture changes.** Refactoring that
preserves structure does not require diagram updates.

## Post-Review Gate

**No refactoring ships without Handler/GateKeeper post-work approval**
(when enabled). Disable with `negotiation.post_work_review: false` in
`didio.config.json` or `--skip-post-review` flag.
