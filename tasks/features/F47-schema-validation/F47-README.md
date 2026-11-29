# F47 — Schema Validation on Card/Alert Creation

**Status:** planned

## Feature Goal

Add JSON schema validation at the creation boundary for War Room cards, alerts,
and card moves. Malformed data must be rejected with clear error messages in both
CLI and HTTP paths, while maintaining full backward compatibility with existing
data.

## Architecture Impact

| Layer | File(s) | Change |
|-------|---------|--------|
| New module | `lib/didio_schema.py` | Schema definitions + validate functions |
| CLI | `bin/didio-warroom.sh` | Call validation before card create/move |
| CLI/lib | `lib/alert-engine.sh` | Call validation before alert create |
| HTTP server | `bin/didio-board-server.py` | Call validation on POST endpoints |
| Tests | `tests/F47-schema-validation.sh` | E2E validation tests |
| Diagrams | `docs/diagrams/F47-*.mmd` | Architecture + journey diagrams |

## Wave Manifest

- **Wave 0**: F47-T01, F47-T02        (schema module + diagrams)
- **Wave 1**: F47-T03, F47-T04, F47-T05  (HTTP integration, CLI integration, E2E tests)

## Global Acceptance Criteria

- AC1: Card creation rejects missing `title` field
- AC2: Card creation rejects invalid `priority` values (must be low/medium/high/max or null)
- AC3: Card creation rejects invalid `status` values
- AC4: Alert creation rejects missing `type` or `title` fields
- AC5: Alert creation rejects invalid `type` values
- AC6: HTTP endpoints return 400 with error details on validation failure
- AC7: CLI commands print error and exit 1 on validation failure
- AC8: All existing cards/alerts pass validation (backward compatible)
- AC9: Card move rejects invalid target status
- AC10: E2E tests covering happy path + all rejection cases

## Diagrams

- `docs/diagrams/F47-architecture.mmd` — data-flow showing validation layer
- `docs/diagrams/F47-journey.mmd` — user journey for card/alert creation with validation gates
