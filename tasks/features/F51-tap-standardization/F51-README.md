# F51 — TAP Standardization + F35-F42 Test Upgrades

**Status:** in-progress

## Goal

Eliminate duplicated TAP assertion code across test files by extracting a shared
`lib/tap-helpers.sh` library. Update F35-F42 test scripts to source the shared
helpers instead of defining inline `tap()` functions. This reduces maintenance
burden and ensures consistent TAP output format across the entire test suite.

## Architecture Impact

- **New file:** `lib/tap-helpers.sh` (shared test helper library)
- **Modified files:** 7 test scripts (F35, F36, F37, F39, F40, F41, F42)
- **No test logic changes** -- only output formatting wrappers are replaced

## Wave Manifest

- **Wave 0**: F51-T01 (create `lib/tap-helpers.sh`)
- **Wave 1**: F51-T02, F51-T03, F51-T04, F51-T05, F51-T06, F51-T07, F51-T08 (update each test file)
- **Wave 2**: F51-T09 (run all tests, verify no regressions, create diagrams)

## Acceptance Criteria

1. `lib/tap-helpers.sh` exists and provides: `tap_plan`, `tap_ok`, `tap_not_ok`, `tap_skip`, `tap_summary`, `tap_assert_eq`, `tap_assert_contains`
2. F35-F42 test scripts source `lib/tap-helpers.sh` instead of defining inline `tap()` functions
3. All updated test scripts still pass
4. No test logic or assertions are changed -- only TAP output wrappers
5. F46-F49 tests still pass (no regression)

## Diagrams

- `docs/diagrams/F51-architecture.mmd`
- `docs/diagrams/F51-journey.mmd`
