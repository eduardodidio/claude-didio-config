# F63 — DOB Multi-Feature Benchmark K=3

## Status: done

## Feature Goal

Run DOB (Didio Orchestrator Benchmark) on 3 real features of different sizes
(small, medium, large), K=3 runs each, to produce statistically meaningful
comparison data for the leadership presentation.

## Architecture Impact

- `tests/dob-fixtures/F46-real.json` -- large feature benchmark (Race Conditions)
- `tests/dob-fixtures/F47-real.json` -- small feature benchmark (Schema Validation)
- `tests/dob-fixtures/F55-real.json` -- medium feature benchmark (Echo Agent)
- `bin/didio-dob-multi.sh` -- multi-fixture runner + comparison generator
- `bin/didio-dob-chart.sh` -- HTML chart generator from comparison data
- `bin/didio` -- dispatch entries for dob-multi and dob-chart
- `tests/F63-dob-multi-benchmark.sh` -- E2E TAP test suite

## Wave Manifest

- **Wave 0**: F63-T01 (create DOB fixtures for F46, F47, F55)
- **Wave 1**: F63-T02 (multi-feature runner script), F63-T03 (chart generator)
- **Wave 2**: F63-T04 (E2E tests), F63-T05 (docs + diagrams)

## Target Features

| Feature | Size   | Description              | Expected Score |
|---------|--------|--------------------------|----------------|
| F47     | Small  | Schema Validation        | ~95/120 (79%)  |
| F55     | Medium | Echo Agent               | ~91/120 (76%)  |
| F46     | Large  | Race Condition Fixes     | ~87/120 (73%)  |

## Global Acceptance Criteria

- [x] 3 real-world DOB fixtures created with K=3 values per dimension
- [x] `didio dob-multi` runs all fixtures and produces comparison.json
- [x] `didio dob-chart` generates HTML comparison chart
- [x] E2E tests validate fixture format, run results, and statistical properties
- [x] Size-category ordering holds: small > medium > large (overall score)
- [x] Diagrams created: F63-architecture.mmd, F63-journey.mmd
- [x] README.md updated with F63 entry

## Diagrams

- `docs/diagrams/F63-architecture.mmd` -- data flow from fixtures to chart
- `docs/diagrams/F63-journey.mmd` -- operator benchmark journey
