#!/usr/bin/env bash
# F89 -- Full Regression Test Suite E2E Tests (12 TAP)
set -euo pipefail

PASS=0; FAIL=0; TOTAL=0
_pass() { PASS=$((PASS+1)); TOTAL=$((TOTAL+1)); echo "  PASS: $1"; }
_fail() { FAIL=$((FAIL+1)); TOTAL=$((TOTAL+1)); echo "  FAIL: $1"; }

FIXTURE_DIR="$(mktemp -d)"
trap 'rm -rf "$FIXTURE_DIR"' EXIT

export DIDIO_PROJECT_ROOT="$FIXTURE_DIR"
export PROJECT_ROOT="$FIXTURE_DIR"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export DIDIO_HOME="$SCRIPT_DIR"
export PYTHONPATH="${SCRIPT_DIR}/lib${PYTHONPATH:+:$PYTHONPATH}"

_native_path() {
  if command -v cygpath &>/dev/null; then cygpath -m "$1"; else echo "$1"; fi
}

# --- Setup fixture dirs ---
mkdir -p "$FIXTURE_DIR/tests"
mkdir -p "$FIXTURE_DIR/tasks/features/F01"
mkdir -p "$FIXTURE_DIR/tasks/features/F02"
mkdir -p "$FIXTURE_DIR/logs/test-results"

# Create minimal config
cat > "$FIXTURE_DIR/didio.config.json" <<'JEOF'
{
  "turbo": false,
  "max_parallel": 0,
  "providers": {"claude": {"bin": "claude", "default": true, "enabled": true}},
  "models": {"architect": {"model": "sonnet", "fallback": "haiku"}},
  "test_runner": {
    "timeout_per_test": 30,
    "parallel": false,
    "fail_fast": false,
    "history_retention": 50
  }
}
JEOF

# Create fixture test scripts
cat > "$FIXTURE_DIR/tests/F01-sample-pass.sh" <<'TEOF'
#!/usr/bin/env bash
set -euo pipefail
PASS=0; FAIL=0; TOTAL=0
_pass() { PASS=$((PASS+1)); TOTAL=$((TOTAL+1)); echo "  PASS: $1"; }
_fail() { FAIL=$((FAIL+1)); TOTAL=$((TOTAL+1)); echo "  FAIL: $1"; }
_pass "sample test 1"
_pass "sample test 2"
echo "TAP: $PASS/$TOTAL passed, $FAIL failed"
TEOF
chmod +x "$FIXTURE_DIR/tests/F01-sample-pass.sh"

cat > "$FIXTURE_DIR/tests/F02-sample-mixed.sh" <<'TEOF'
#!/usr/bin/env bash
set -euo pipefail
PASS=0; FAIL=0; TOTAL=0
_pass() { PASS=$((PASS+1)); TOTAL=$((TOTAL+1)); echo "  PASS: $1"; }
_fail() { FAIL=$((FAIL+1)); TOTAL=$((TOTAL+1)); echo "  FAIL: $1"; }
_pass "good test"
_fail "bad test"
echo "TAP: $PASS/$TOTAL passed, $FAIL failed"
exit 0
TEOF
chmod +x "$FIXTURE_DIR/tests/F02-sample-mixed.sh"

# Source the library
source "$SCRIPT_DIR/lib/test-runner.sh"

# ============================================================
# Test 1: lib/test-runner.sh exists
# ============================================================
echo "--- Test 1: lib/test-runner.sh exists ---"
if [[ -f "$SCRIPT_DIR/lib/test-runner.sh" ]]; then
  _pass "lib/test-runner.sh exists"
else
  _fail "lib/test-runner.sh missing"
fi

# ============================================================
# Test 2: bin/didio-test-all.sh exists
# ============================================================
echo "--- Test 2: bin/didio-test-all.sh exists ---"
if [[ -f "$SCRIPT_DIR/bin/didio-test-all.sh" ]]; then
  _pass "bin/didio-test-all.sh exists"
else
  _fail "bin/didio-test-all.sh missing"
fi

# ============================================================
# Test 3: test_discover finds test files
# ============================================================
echo "--- Test 3: test_discover finds test files ---"
discovered="$(test_discover)"
count="$(echo "$discovered" | python3 -c "import json,sys; print(len(json.load(sys.stdin)))" 2>/dev/null)"
if [[ "$count" -ge 2 ]]; then
  _pass "test_discover found $count test files"
else
  _fail "test_discover found $count files, expected >=2"
fi

# ============================================================
# Test 4: test_run_one executes a test and captures TAP
# ============================================================
echo "--- Test 4: test_run_one captures TAP ---"
one_result="$(test_run_one "$FIXTURE_DIR/tests/F01-sample-pass.sh")"
one_passed="$(echo "$one_result" | python3 -c "import json,sys; print(json.load(sys.stdin).get('passed',0))" 2>/dev/null)"
one_status="$(echo "$one_result" | python3 -c "import json,sys; print(json.load(sys.stdin).get('status',''))" 2>/dev/null)"
if [[ "$one_passed" -eq 2 && "$one_status" == "pass" ]]; then
  _pass "test_run_one captured 2 passed, status=pass"
else
  _fail "test_run_one: passed=$one_passed status=$one_status (expected 2/pass)"
fi

# ============================================================
# Test 5: test_run_all runs batch
# ============================================================
echo "--- Test 5: test_run_all runs batch ---"
test_run_all 2>/dev/null
batch_files="$(echo "$_TR_SUMMARY" | python3 -c "import json,sys; print(json.load(sys.stdin).get('total_files',0))" 2>/dev/null)"
batch_tests="$(echo "$_TR_SUMMARY" | python3 -c "import json,sys; print(json.load(sys.stdin).get('total_tests',0))" 2>/dev/null)"
if [[ "$batch_files" -ge 2 && "$batch_tests" -ge 3 ]]; then
  _pass "test_run_all ran $batch_files files, $batch_tests tests"
else
  _fail "test_run_all: files=$batch_files tests=$batch_tests (expected >=2 files, >=3 tests)"
fi

# ============================================================
# Test 6: test_generate_report produces JSON
# ============================================================
echo "--- Test 6: test_generate_report produces JSON ---"
report_output="$(test_generate_report 2>/dev/null)"
# The last line is the report file path
report_file="$(echo "$report_output" | tail -1)"
if [[ -f "$report_file" ]]; then
  report_valid="$(python3 -c "import json; json.load(open('$(_native_path "$report_file")')); print('ok')" 2>/dev/null || echo "bad")"
  if [[ "$report_valid" == "ok" ]]; then
    _pass "test_generate_report produced valid JSON at $report_file"
  else
    _fail "test_generate_report produced invalid JSON"
  fi
else
  _fail "test_generate_report did not produce a file (got: $report_file)"
fi

# ============================================================
# Test 7: test_compare_history detects new failures
# ============================================================
echo "--- Test 7: test_compare_history detects new failures ---"
# Create a fake previous run where F02 passed
cat > "$FIXTURE_DIR/logs/test-results/run-20260101-000000.json" <<'JEOF'
{
  "run_id": "run-20260101-000000",
  "timestamp": "2026-01-01T00:00:00Z",
  "summary": {"total_files":2,"total_tests":3,"total_passed":3,"total_failed":0,"status":"pass"},
  "results": [
    {"file":"F01-sample-pass.sh","feature":"F01","passed":2,"failed":0,"total":2,"status":"pass"},
    {"file":"F02-sample-mixed.sh","feature":"F02","passed":2,"failed":0,"total":2,"status":"pass"}
  ]
}
JEOF
# The latest run (from test 6) has F02 as fail
comparison="$(test_compare_history)"
comp_status="$(echo "$comparison" | python3 -c "import json,sys; print(json.load(sys.stdin).get('comparison',''))" 2>/dev/null)"
new_failures="$(echo "$comparison" | python3 -c "import json,sys; print(len(json.load(sys.stdin).get('new_failures',[])))" 2>/dev/null)"
if [[ "$comp_status" == "done" && "$new_failures" -ge 1 ]]; then
  _pass "test_compare_history detected $new_failures new failure(s)"
else
  _fail "test_compare_history: status=$comp_status new_failures=$new_failures"
fi

# ============================================================
# Test 8: _test_scan_coverage reports coverage
# ============================================================
echo "--- Test 8: _test_scan_coverage reports coverage ---"
coverage="$(_test_scan_coverage)"
tested="$(echo "$coverage" | python3 -c "import json,sys; print(json.load(sys.stdin).get('tested_features',0))" 2>/dev/null)"
coverage_pct="$(echo "$coverage" | python3 -c "import json,sys; print(json.load(sys.stdin).get('coverage_pct',0))" 2>/dev/null)"
if [[ "$tested" -ge 2 ]]; then
  _pass "_test_scan_coverage found $tested tested features, coverage=${coverage_pct}%"
else
  _fail "_test_scan_coverage: tested=$tested (expected >=2)"
fi

# ============================================================
# Test 9: _test_scan_history reports history
# ============================================================
echo "--- Test 9: _test_scan_history reports history ---"
history="$(_test_scan_history)"
total_runs="$(echo "$history" | python3 -c "import json,sys; print(json.load(sys.stdin).get('total_runs',0))" 2>/dev/null)"
if [[ "$total_runs" -ge 2 ]]; then
  _pass "_test_scan_history found $total_runs runs"
else
  _fail "_test_scan_history: total_runs=$total_runs (expected >=2)"
fi

# ============================================================
# Test 10: _test_scan_flaky detects flaky tests
# ============================================================
echo "--- Test 10: _test_scan_flaky detects flaky tests ---"
# Create a third run where F02 passes again (flipping)
cat > "$FIXTURE_DIR/logs/test-results/run-20260103-000000.json" <<'JEOF'
{
  "run_id": "run-20260103-000000",
  "timestamp": "2026-01-03T00:00:00Z",
  "summary": {"total_files":2,"total_tests":3,"total_passed":3,"total_failed":0,"status":"pass"},
  "results": [
    {"file":"F01-sample-pass.sh","feature":"F01","passed":2,"failed":0,"total":2,"status":"pass"},
    {"file":"F02-sample-mixed.sh","feature":"F02","passed":2,"failed":0,"total":2,"status":"pass"}
  ]
}
JEOF
flaky="$(_test_scan_flaky)"
total_flaky="$(echo "$flaky" | python3 -c "import json,sys; print(json.load(sys.stdin).get('total_flaky',0))" 2>/dev/null)"
if [[ "$total_flaky" -ge 1 ]]; then
  _pass "_test_scan_flaky detected $total_flaky flaky test(s)"
else
  _fail "_test_scan_flaky: total_flaky=$total_flaky (expected >=1)"
fi

# ============================================================
# Test 11: _test_scan_duration reports durations
# ============================================================
echo "--- Test 11: _test_scan_duration reports durations ---"
duration="$(_test_scan_duration)"
total_files="$(echo "$duration" | python3 -c "import json,sys; print(json.load(sys.stdin).get('total_test_files',0))" 2>/dev/null)"
if [[ "$total_files" -ge 1 ]]; then
  _pass "_test_scan_duration reported $total_files test files"
else
  _fail "_test_scan_duration: total_files=$total_files (expected >=1)"
fi

# ============================================================
# Test 12: Config validation accepts test_runner key
# ============================================================
echo "--- Test 12: Config validation accepts test_runner key ---"
source "$SCRIPT_DIR/lib/validate-config.sh"
val_output="$(validate_config "$FIXTURE_DIR/didio.config.json" 2>&1)"
val_rc=$?
if [[ $val_rc -eq 0 ]] && ! echo "$val_output" | grep -q 'unknown.*test_runner'; then
  _pass "Config validation accepts test_runner key"
else
  _fail "Config validation rejected test_runner (rc=$val_rc output=$val_output)"
fi

echo ""
echo "TAP: $PASS/$TOTAL passed, $FAIL failed"
