# Migration Workflow — {{PROJECT_NAME}}

## Pipeline

```
Migration scope defined (PRD required)
  |
Architect plans phased rollout
  - Phase 1: Preparation (dual-write, feature flags)
  - Phase 2: Migration execution
  - Phase 3: Validation and cutover
  - Each phase has explicit rollback checkpoint
  |
Developer implements Phase 1 — Preparation
  - Setup dual-write or compatibility layer
  - Feature flags for gradual rollout
  - Rollback script/procedure
  - Tests: forward AND rollback paths
  |
  CHECKPOINT: Rollback test passes before proceeding
  |
Developer implements Phase 2 — Migration
  - Execute data/schema/API migration
  - Maintain backward compatibility
  - Tests: migration correctness + rollback
  |
  CHECKPOINT: Rollback test passes before proceeding
  |
Developer implements Phase 3 — Cutover
  - Remove compatibility layer
  - Clean up old code/data paths
  - Tests: new paths fully covered
  |
TechLead reviews
  - Architecture alignment
  - Rollback procedures verified
  - Data integrity checks
  |
QA validates
  - Full test suite — zero regressions
  - Migration path exercised end-to-end
  - Rollback path exercised end-to-end
  |
Post-Work Review (Handler + GateKeeper)
  - Reviews completed migration
  - Rollback readiness confirmed
  - Approved: migration ships
  - Escalated: pipeline pauses for human review
```

## Stages

- **Architect**: REQUIRED
- **Developer**: REQUIRED (phased)
- **TechLead**: REQUIRED
- **QA**: REQUIRED
- **Readiness**: REQUIRED
- **TEA**: REQUIRED

## Waves

- **Wave 0**: Architect plans phases + rollback strategy
- **Wave 1**: Developer Phase 1 (preparation + rollback scripts)
- **Wave 2**: Developer Phase 2 (migration execution)
- **Wave 3**: Developer Phase 3 (cutover + cleanup)
- **Wave 4**: TechLead + QA validation

## Rollback Checkpoints

**Every phase must have a tested rollback procedure.** Migration does not
advance to the next phase until the current phase's rollback test passes.

## PRD Requirement

**PRD required.** Migration scope, phases, and rollback strategy must be
documented before Architect runs.

## Testing Gate

**Both forward and rollback paths must have passing tests at every phase.**

## Diagram Gate

**Diagrams required.** Architecture and data flow diagrams must reflect
both pre-migration and post-migration states.

## Post-Review Gate

**No migration ships without Handler/GateKeeper post-work approval** (when
enabled). Rollback readiness is a mandatory review criterion.
