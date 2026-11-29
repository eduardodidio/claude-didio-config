# F47: Schema Validation on Card/Alert Creation

## Problem

War Room cards and alerts are created without schema validation. Malformed JSON
(missing required fields, wrong types, extra unknown fields) can enter the system
and cause downstream failures in triage, promotion, and board rendering.

## Goal

Add JSON schema validation at the creation boundary for:
1. War Room cards (`didio warroom add` + HTTP `POST /api/warroom/add`)
2. Alerts (`alert_create` in `lib/alert-engine.sh` + HTTP `POST /api/alerts`)
3. Board card moves (`didio warroom move` + HTTP `/api/warroom/move`)

## Solution

- Define validation schemas as Python dicts in a new `lib/didio_schema.py` module
- Validate on creation in both CLI and HTTP paths
- Return clear error messages on validation failure
- Backward compatible: all existing cards/alerts must pass validation

## Acceptance Criteria

- AC1: Card creation rejects missing `title` field
- AC2: Card creation rejects invalid `priority` values (must be low/medium/high/max or null)
- AC3: Card creation rejects invalid `status` values
- AC4: Alert creation rejects missing `type` or `title` fields
- AC5: Alert creation rejects invalid `type` values (must be needs_approval/failed_pipeline/low_confidence/escalation)
- AC6: HTTP endpoints return 400 with error details on validation failure
- AC7: CLI commands print error and exit 1 on validation failure
- AC8: All existing cards/alerts pass validation (backward compatible)
- AC9: Card move rejects invalid target status
- AC10: E2E tests covering happy path + all rejection cases
