#!/usr/bin/env bash
# didio-test-all.sh -- Full regression test runner CLI.
set -euo pipefail

DIDIO_HOME="${DIDIO_HOME:-$HOME/.claude-didio-config}"

_resolve_lib() {
  local name="$1"
  if [[ -f "$PWD/$name" ]]; then echo "$PWD/$name"
  elif [[ -f "$DIDIO_HOME/$name" ]]; then echo "$DIDIO_HOME/$name"
  else echo ""; fi
}

CONFIG_LIB="$(_resolve_lib bin/didio-config-lib.sh)"
TEST_LIB="$(_resolve_lib lib/test-runner.sh)"

if [[ -z "$CONFIG_LIB" ]]; then echo "[test-runner] config library not found" >&2; exit 2; fi
if [[ -z "$TEST_LIB" ]]; then echo "[test-runner] test-runner library not found" >&2; exit 2; fi

# shellcheck disable=SC1090
source "$CONFIG_LIB"
# shellcheck disable=SC1090
source "$TEST_LIB"

SUBCMD="${1:-all}"
shift || true

if [[ "$SUBCMD" == "--help" || "$SUBCMD" == "-h" ]]; then
  cat <<'EOF'
USAGE:
  didio test <subcommand> [OPTIONS]

SUBCOMMANDS:
  all        Run all tests and generate report (default)
  report     Show latest test report
  history    Show test history and trends
  coverage   Show feature test coverage

OPTIONS:
  --parallel    Run tests in parallel (default: false)
  --fail-fast   Stop on first failure (default: false)

SCANNERS:
  1. Coverage    Which features have test files
  2. History     Pass rate trends over time
  3. Flaky       Tests that flip pass/fail
  4. Duration    Slowest tests
EOF
  exit 0
fi

PROJECT_ROOT="${DIDIO_PROJECT_ROOT:-$PWD}"

case "$SUBCMD" in
  all)
    echo "[test-runner] Starting full regression test suite..." >&2
    test_run_all "$@"
    test_generate_report
    ;;
  report)
    # Show latest report
    local_root="$(_tr_project_root)"
    results_dir="$local_root/logs/test-results"
    latest="$(ls -t "$results_dir"/run-*.json 2>/dev/null | head -1 || true)"
    if [[ -z "$latest" ]]; then
      echo "[test-runner] No reports found. Run 'didio test all' first." >&2
      exit 1
    fi
    python3 -c "
import json, sys
with open(sys.argv[1]) as f:
    data = json.load(f)

s = data.get('summary', {})
print('=' * 60)
print('  LATEST TEST REPORT')
print('  Run:', data.get('run_id', '?'))
print('  Time:', data.get('timestamp', '?'))
print('=' * 60)
print()

for r in data.get('results', []):
    icon = 'PASS' if r.get('status') == 'pass' else 'FAIL'
    print(f'  [{icon}] {r.get(\"file\",\"?\")} -- {r.get(\"passed\",0)}/{r.get(\"total\",0)} passed ({r.get(\"duration_s\",0)}s)')

print()
print('-' * 60)
print(f'  Files: {s.get(\"total_files\",0)}  Tests: {s.get(\"total_tests\",0)}  Passed: {s.get(\"total_passed\",0)}  Failed: {s.get(\"total_failed\",0)}  Duration: {s.get(\"total_duration_s\",0)}s')
print(f'  Status: {s.get(\"status\",\"unknown\").upper()}')
print('=' * 60)
" "$(_native_path "$latest")"
    ;;
  history)
    echo "[test-runner] Test History & Trends" >&2
    history_data="$(_test_scan_history)"
    comparison_data="$(test_compare_history)"

    python3 -c "
import json, sys

history = json.loads(sys.argv[1])
comparison = json.loads(sys.argv[2])

print('=' * 60)
print('  TEST HISTORY')
print('=' * 60)
print()
print(f'  Total runs: {history.get(\"total_runs\", 0)}')
print(f'  Average pass rate: {history.get(\"average_pass_rate_pct\", 0)}%')
print(f'  Trend: {history.get(\"trend\", \"unknown\")}')
print()

runs = history.get('runs', [])
if runs:
    print(f'{\"Run ID\":30} {\"Tests\":>6} {\"Pass\":>6} {\"Fail\":>6} {\"Rate\":>8} {\"Duration\":>10}')
    print('-' * 70)
    for r in runs[-10:]:
        print(f'{r.get(\"run_id\",\"?\"):30} {r.get(\"total_tests\",0):>6} {r.get(\"total_passed\",0):>6} {r.get(\"total_failed\",0):>6} {r.get(\"pass_rate_pct\",0):>7.1f}% {r.get(\"duration_s\",0):>9}s')

if comparison.get('comparison') == 'done':
    print()
    print('-' * 60)
    nf = comparison.get('new_failures', [])
    fx = comparison.get('fixed', [])
    if nf:
        print(f'  NEW FAILURES ({len(nf)}):')
        for f in nf:
            print(f'    - {f}')
    if fx:
        print(f'  FIXED ({len(fx)}):')
        for f in fx:
            print(f'    + {f}')
    if not nf and not fx:
        print(f'  No changes from previous run. Trend: {comparison.get(\"trend\", \"stable\")}')

print()
print('=' * 60)
" "$history_data" "$comparison_data"
    ;;
  coverage)
    echo "[test-runner] Feature Test Coverage" >&2
    coverage_data="$(_test_scan_coverage)"
    duration_data="$(_test_scan_duration)"
    flaky_data="$(_test_scan_flaky)"

    python3 -c "
import json, sys

coverage = json.loads(sys.argv[1])
duration = json.loads(sys.argv[2])
flaky = json.loads(sys.argv[3])

print('=' * 60)
print('  FEATURE TEST COVERAGE')
print('=' * 60)
print()
print(f'  Total features: {coverage.get(\"total_features\", 0)}')
print(f'  With tests: {coverage.get(\"tested_features\", 0)}')
print(f'  Without tests: {coverage.get(\"untested_features\", 0)}')
print(f'  Coverage: {coverage.get(\"coverage_pct\", 0)}%')

untested = coverage.get('untested', [])
if untested:
    print()
    print('  UNTESTED FEATURES:')
    for f in untested:
        print(f'    - {f}')

print()
print('-' * 60)
print('  DURATION ANALYSIS')
print(f'  Estimated total: {duration.get(\"estimated_total_duration_s\", 0)}s')
slowest = duration.get('slowest_tests', [])
if slowest:
    print(f'  Slowest tests:')
    for t in slowest[:5]:
        print(f'    {t.get(\"file\",\"?\"):40} avg={t.get(\"avg_duration_s\",0)}s')

flaky_tests = flaky.get('flaky_tests', [])
if flaky_tests:
    print()
    print('-' * 60)
    print(f'  FLAKY TESTS ({len(flaky_tests)}):')
    for t in flaky_tests[:5]:
        print(f'    {t.get(\"file\",\"?\"):40} flips={t.get(\"flips\",0)} rate={t.get(\"flaky_rate_pct\",0)}%')

print()
print('=' * 60)
" "$coverage_data" "$duration_data" "$flaky_data"
    ;;
  *)
    echo "[test-runner] Unknown subcommand: $SUBCMD. Try 'didio test --help'." >&2
    exit 1
    ;;
esac
