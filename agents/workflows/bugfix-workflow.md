# Bugfix Workflow — {{PROJECT_NAME}}

## Pipeline

```
Bug report received
  |
Skip Architect — no task planning needed
  |
Developer implements fix
  - Reproduce bug first (failing test)
  - Implement minimal fix
  - Tests mandatory: regression test + edge cases
  - No diagrams required unless architecture changed
  |
QA validates
  - Runs full test suite
  - Confirms original bug is fixed
  - Confirms no regressions
  |
Post-Work Review (Handler + GateKeeper)
  - Reviews completed fix
  - Same negotiation loop as Handler Gate (up to max_rounds)
  - Approved: bugfix ships
  - Escalated: pipeline pauses for human review
```

## Stages

- **Architect**: SKIP
- **Developer**: REQUIRED
- **TechLead**: SKIP
- **QA**: REQUIRED
- **Readiness**: SKIP
- **TEA**: OPTIONAL

## Waves

Single wave — no parallelism needed for bugfixes.

## PRD Requirement

**No PRD required.** Bug reports are sufficient context.

## Testing Gate

**No bugfix ships without a regression test proving the bug is fixed.**

## Diagram Gate

**Diagrams optional.** Only update if the fix changes architecture.

## Post-Review Gate

**No bugfix ships without Handler/GateKeeper post-work approval** (when
enabled). Disable with `negotiation.post_work_review: false` in
`didio.config.json` or `--skip-post-review` flag.
