# F52 — DOB Dimension Validation [0,10] + Real-World Benchmark Run

**Status:** in-progress

## Goal

Add [0,10] range validation to DOB benchmark dimension scoring so that
out-of-range values are clamped with warnings instead of corrupting results.
Then run the first real-world DOB benchmark against a delivered feature (F45)
to validate the benchmark methodology beyond synthetic fixtures.

## Architecture Impact

- `bin/didio-dob-runner.sh` — add validation in the Python scoring block
- `bin/didio-dob-scorer.sh` — add validation when reading stored metrics
- `tests/F52-dob-validation.sh` — new test suite for validation + real-world run
- `tests/dob-fixtures/F45-real.json` — real-world fixture for F45
- `logs/dob-results/F45-real/` — real-world benchmark results
- `tests/F43-dob-stress.sh` — update T15/T16 to expect clamped values
- `docs/diagrams/F52-architecture.mmd` — architecture diagram
- `docs/diagrams/F52-journey.mmd` — user journey diagram

## Wave Manifest

- **Wave 0**: F52-T01 (validation logic in runner + scorer)
- **Wave 1**: F52-T02 (real-world fixture + benchmark run), F52-T03 (validation test suite)
- **Wave 2**: F52-T04 (update F43 stress tests + diagrams + INDEX.md)

## Global Acceptance Criteria

1. Values < 0 are clamped to 0 with WARN on stderr
2. Values > 10 are clamped to 10 with WARN on stderr
3. Non-numeric values cause ERROR and exit non-zero
4. Stored results are validated on read (scorer)
5. Real-world DOB run against F45 produces valid results in `logs/dob-results/`
6. All existing DOB tests still pass (F33-dob-smoke.sh, F43-dob-stress.sh)
7. New F52 validation tests pass
8. Diagrams created: F52-architecture.mmd, F52-journey.mmd

## Diagrams

- `docs/diagrams/F52-architecture.mmd` — data flow with validation gates
- `docs/diagrams/F52-journey.mmd` — user journey for DOB scoring with validation
