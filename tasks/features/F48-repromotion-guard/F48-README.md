# F48 -- Re-promotion Guard + Assessment Parse Robustness

**Status:** planned

## Goal

Harden the Black Hawk promotion and triage pipelines against two classes of bugs:
(1) a card that has already been promoted can be promoted again, creating duplicate
feature directories and corrupting card state; (2) the triage assessment parser
silently produces empty values when agent output is malformed, instead of failing
with a clear error. This feature adds a status guard to `didio blackhawk promote`
and field validation to the assessment parser in `lib/blackhawk-triage.sh`, plus
introduces the `triage_failed` card status for unrecoverable parse failures.

## Architecture Impact

- **bin/didio-blackhawk-promote.sh** -- add status guard before promotion logic
- **lib/blackhawk-triage.sh** -- add assessment field validation after JSON extraction
- **bin/didio-warroom.sh** -- add `triage_failed` to VALID_STATUSES constant
- **tests/** -- new E2E test script for guard and parse scenarios

## Wave Manifest

- **Wave 0**: F48-T01, F48-T02       (guard logic + parse validation -- separate files, parallel)
- **Wave 1**: F48-T03, F48-T04       (triage_failed status registration + E2E tests)
- **Wave 2**: F48-T05                 (diagrams + documentation)

## Global Acceptance Criteria

1. `didio blackhawk promote` on an already-promoted card prints warning and exits 0 (idempotent)
2. `didio blackhawk promote` on a deferred card prints error and exits 1
3. `didio blackhawk promote` on a triaged/incoming card succeeds as before
4. Assessment with missing recommendation sets card status to `triage_failed`
5. Assessment with empty rationale sets card status to `triage_failed`
6. Assessment with invalid priority falls back to "medium" with warning on stderr
7. `triage_failed` is a valid status in `didio warroom move`
8. E2E tests cover all guard and parse scenarios (8+ test cases)
9. `grep -q "F48" docs/diagrams/INDEX.md` passes (diagrams registered)

## Diagrams

- `docs/diagrams/F48-architecture.mmd` -- data flow: promote guard + assessment validation
- `docs/diagrams/F48-journey.mmd` -- user journey: promote attempts with various card states
