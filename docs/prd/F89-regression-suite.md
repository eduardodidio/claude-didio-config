# PRD: F89 — Full Regression Test Suite

## Overview
A master test runner that executes ALL test files in batch, produces a unified TAP report, tracks pass/fail history, and is CI-ready.

## Deliverables
1. **`bin/didio-test-all.sh`** — Master test runner: discovers `tests/F*-*.sh`, runs each, collects results, produces unified TAP summary + JSON report
2. **`lib/test-runner.sh`** — Library: `test_discover` (find all test files), `test_run_one` (run single file, capture results), `test_run_all` (batch), `test_generate_report` (JSON + TAP + markdown), `test_compare_history` (compare with previous runs, detect new failures)
3. **`logs/test-results/`** — Directory for test run results (JSON per run, max 50 retention)
4. **Scanner functions**: `_test_scan_coverage` (which features have tests), `_test_scan_history` (pass rate over time), `_test_scan_flaky` (tests that flip), `_test_scan_duration` (slow tests)
5. CLI: `didio test all`, `didio test report`, `didio test history`, `didio test coverage`
6. Config: `test_runner` block (timeout_per_test, parallel, fail_fast, history_retention)
7. Tests: 12 TAP tests for the runner itself
8. Diagrams + README update
