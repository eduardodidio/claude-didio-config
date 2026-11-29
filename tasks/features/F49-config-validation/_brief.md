# F49 Brief — Config Validation at Startup

## Problem

`didio.config.json` is read by multiple commands (warroom, blackhawk, pipeline,
board-server, spawn-agent) but never validated. If a key is missing, misspelled,
or has the wrong type, the error surfaces deep in execution with cryptic messages
instead of at startup with a clear diagnostic.

## Scope

- Create `lib/validate-config.sh` with a single-pass `jq` validator
- Wire it into `bin/didio` before subcommand dispatch
- Add `--skip-validation` flag and `DIDIO_SKIP_VALIDATION` env var
- Exempt `help`, `version` from validation
- Fail on missing critical keys, warn on type mismatches and unknown keys
- E2E tests with 14 intentionally broken config scenarios

## Constraints

- Must use `jq` (already a project dependency) — no new dependencies
- Must complete in under 200ms on valid config (single jq invocation)
- Must not break any existing command behavior when config is valid
- Unknown keys are WARN, not ERROR (forward compatibility)

## Acceptance Criteria (summary)

1. Missing `project_name` -> ERROR, exit 1
2. Missing `models.architect` -> ERROR, exit 1
3. String where boolean expected -> WARN
4. Unknown key -> WARN
5. Valid config -> silent, exit 0
6. `--skip-validation` bypasses
7. `DIDIO_SKIP_VALIDATION=1` bypasses
8. `didio help` / `didio version` exempt
9. Missing config file -> WARN, continue
10. 14 E2E tests passing
