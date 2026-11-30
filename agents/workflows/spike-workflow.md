# Spike Workflow — {{PROJECT_NAME}}

## Pipeline

```
Research question or technical uncertainty identified
  |
Architect investigates
  - Research the problem space
  - Evaluate options and trade-offs
  - Prototype if needed (throwaway code)
  - Produce ADR with findings and recommendation
  |
ADR delivered — no implementation
  |
TechLead reviews ADR (optional)
  - Validates technical accuracy
  - Confirms recommendation is sound
  |
Post-Work Review (Handler + GateKeeper)
  - Reviews ADR quality and completeness
  - Approved: spike complete, ADR filed
  - Escalated: needs more research
```

## Stages

- **Architect**: REQUIRED (primary stage)
- **Developer**: SKIP (no implementation)
- **TechLead**: OPTIONAL (ADR review)
- **QA**: SKIP (no implementation to test)
- **Readiness**: SKIP
- **TEA**: SKIP

## Waves

- **Wave 0**: Architect research and ADR production

## Output

The spike produces an ADR under `docs/adr/` with:
1. Context — what question or uncertainty prompted this spike
2. Options evaluated — at least 2 alternatives with pros/cons
3. Decision — recommended approach with rationale
4. Consequences — what changes if we follow the recommendation

## PRD Requirement

**No PRD required.** A research question or problem statement is sufficient.

## Testing Gate

**No tests required.** Spikes produce knowledge, not code.
Any prototype code is explicitly throwaway.

## Diagram Gate

**Diagrams optional.** Include diagrams in the ADR if they help explain
the architecture options being evaluated.

## Post-Review Gate

**Handler/GateKeeper reviews ADR quality.** The review confirms the ADR
is complete, well-reasoned, and actionable.
