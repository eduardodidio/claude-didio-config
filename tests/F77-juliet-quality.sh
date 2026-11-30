#!/usr/bin/env bash
# F77 -- Juliet Quality Intelligence Agent E2E Tests
set -euo pipefail

PASS=0; FAIL=0; TOTAL=0
_pass() { PASS=$((PASS+1)); TOTAL=$((TOTAL+1)); echo "  PASS: $1"; }
_fail() { FAIL=$((FAIL+1)); TOTAL=$((TOTAL+1)); echo "  FAIL: $1"; }

# --- Setup test fixture ---
FIXTURE_DIR="$(mktemp -d)"
trap 'rm -rf "$FIXTURE_DIR"' EXIT

export DIDIO_PROJECT_ROOT="$FIXTURE_DIR"
export PROJECT_ROOT="$FIXTURE_DIR"

# Resolve libraries from project root or DIDIO_HOME
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export DIDIO_HOME="$SCRIPT_DIR"
export PYTHONPATH="${SCRIPT_DIR}/lib${PYTHONPATH:+:$PYTHONPATH}"

_native_path() {
  if command -v cygpath &>/dev/null; then cygpath -m "$1"; else echo "$1"; fi
}

# Create config with juliet enabled
cat > "$FIXTURE_DIR/didio.config.json" <<'JSON'
{
  "max_parallel": 4,
  "meta_agents": {
    "blackhawk_juliet": {
      "enabled": true,
      "observes": ["handler", "gatekeeper"],
      "can_raise_cards": true,
      "monitoring_interval_minutes": 30,
      "gates": {
        "min_coverage_pct": 70,
        "max_flaky_pct": 5,
        "max_cycle_time_minutes": 60,
        "min_test_count": 2
      },
      "regression_lookback_features": 5
    }
  }
}
JSON

# Create logs directory
mkdir -p "$FIXTURE_DIR/logs/agents"
mkdir -p "$FIXTURE_DIR/logs/warroom/cards"

echo "=== F77 Juliet Quality Intelligence Tests ==="

# --- Test 1: Source library loads without errors ---
echo ""
echo "Test 1: Source library loads without errors"
if source "$SCRIPT_DIR/lib/juliet-quality.sh" 2>/dev/null; then
  _pass "Library sourced successfully"
else
  _fail "Library failed to source"
fi

# --- Test 2: Coverage scanner maps tests to source modules ---
echo ""
echo "Test 2: Coverage scanner maps tests to source modules"
mkdir -p "$FIXTURE_DIR/lib"
mkdir -p "$FIXTURE_DIR/bin"
mkdir -p "$FIXTURE_DIR/tests"

# Create source modules
cat > "$FIXTURE_DIR/lib/alpha-module.sh" <<'SRC'
#!/bin/bash
echo "alpha module"
SRC
cat > "$FIXTURE_DIR/lib/beta-module.sh" <<'SRC'
#!/bin/bash
echo "beta module"
SRC
cat > "$FIXTURE_DIR/bin/didio-gamma" <<'SRC'
#!/bin/bash
echo "gamma binary"
SRC

# Create test file that references alpha
cat > "$FIXTURE_DIR/tests/F01-alpha-test.sh" <<'TST'
#!/bin/bash
# Tests for alpha-module.sh
source lib/alpha-module.sh
echo "ok 1 alpha works"
TST

_juliet_scan_coverage
if echo "$_JULIET_COVERAGE_FINDINGS" | python3 -c "
import json,sys
findings = json.load(sys.stdin)
summary = [f for f in findings if f.get('type') == 'coverage_summary']
if summary:
    m = summary[0].get('metrics', {})
    # At least 1 tested, at least 1 untested
    sys.exit(0 if m.get('tested_files', 0) >= 1 and m.get('untested_files', 0) >= 1 else 1)
else:
    sys.exit(1)
" 2>/dev/null; then
  _pass "Coverage scanner maps tests to source modules"
else
  _fail "Coverage scanner did not properly map tests to source modules"
fi

# --- Test 3: Coverage scanner handles empty test dir gracefully ---
echo ""
echo "Test 3: Coverage scanner handles empty test dir gracefully"
# Remove all test files
rm -f "$FIXTURE_DIR/tests/"*.sh
_juliet_scan_coverage
if echo "$_JULIET_COVERAGE_FINDINGS" | python3 -c "
import json,sys
findings = json.load(sys.stdin)
# Should not crash, should have findings
sys.exit(0 if len(findings) > 0 else 1)
" 2>/dev/null; then
  _pass "Coverage scanner handles empty test dir gracefully"
else
  _fail "Coverage scanner failed on empty test dir"
fi
# Restore test file for other tests
cat > "$FIXTURE_DIR/tests/F01-alpha-test.sh" <<'TST'
#!/bin/bash
source lib/alpha-module.sh
echo "ok 1 alpha works"
TST

# --- Test 4: Flaky scanner detects inconsistent test results ---
echo ""
echo "Test 4: Flaky scanner detects inconsistent test results"
# Create two pipeline states for the same feature with different results
cat > "$FIXTURE_DIR/logs/agents/pipeline-F99.state.json" <<'STATE'
{
  "feature": "F99",
  "status": "done",
  "exit_code": 0,
  "created_at": "2026-11-01T10:00:00Z",
  "updated_at": "2026-11-01T10:30:00Z",
  "stages": { "qa": { "status": "done", "exit_code": 0 } }
}
STATE
cat > "$FIXTURE_DIR/logs/agents/pipeline-F99-run2.state.json" <<'STATE'
{
  "feature": "F99",
  "status": "failed",
  "exit_code": 1,
  "created_at": "2026-11-02T10:00:00Z",
  "updated_at": "2026-11-02T10:30:00Z",
  "stages": { "qa": { "status": "failed", "exit_code": 1 } }
}
STATE

_juliet_scan_flaky
if echo "$_JULIET_FLAKY_FINDINGS" | python3 -c "
import json,sys
findings = json.load(sys.stdin)
flaky = [f for f in findings if f.get('type') == 'flaky_tests']
sys.exit(0 if len(flaky) > 0 else 1)
" 2>/dev/null; then
  _pass "Flaky scanner detects inconsistent test results"
else
  _fail "Flaky scanner did not detect inconsistent test results"
fi

# --- Test 5: Flaky scanner handles insufficient data gracefully ---
echo ""
echo "Test 5: Flaky scanner handles insufficient data gracefully"
# Remove pipeline state files
rm -f "$FIXTURE_DIR/logs/agents/pipeline-"*.state.json
_juliet_scan_flaky
if echo "$_JULIET_FLAKY_FINDINGS" | python3 -c "
import json,sys
findings = json.load(sys.stdin)
insuff = [f for f in findings if f.get('type') == 'insufficient_data']
sys.exit(0 if len(insuff) > 0 else 1)
" 2>/dev/null; then
  _pass "Flaky scanner handles insufficient data gracefully"
else
  _fail "Flaky scanner failed on insufficient data"
fi

# --- Test 6: Gates scanner checks thresholds and reports pass/fail ---
echo ""
echo "Test 6: Gates scanner checks thresholds and reports pass/fail"
# Restore a pipeline state
cat > "$FIXTURE_DIR/logs/agents/pipeline-F01.state.json" <<'STATE'
{
  "feature": "F01",
  "status": "done",
  "exit_code": 0,
  "created_at": "2026-11-01T10:00:00Z",
  "updated_at": "2026-11-01T10:20:00Z"
}
STATE

_juliet_scan_gates
if echo "$_JULIET_GATES_FINDINGS" | python3 -c "
import json,sys
findings = json.load(sys.stdin)
summary = [f for f in findings if f.get('type') == 'gates_summary']
if summary:
    gates = summary[0].get('gates', [])
    # Should have 4 gates
    sys.exit(0 if len(gates) == 4 else 1)
else:
    sys.exit(1)
" 2>/dev/null; then
  _pass "Gates scanner checks all 4 thresholds"
else
  _fail "Gates scanner did not check all thresholds"
fi

# --- Test 7: Gates scanner fails when coverage below threshold ---
echo ""
echo "Test 7: Gates scanner fails when coverage below threshold"
# Config has min_coverage_pct=70, but we only have 1/3 source files tested (~33%)
if echo "$_JULIET_GATES_FINDINGS" | python3 -c "
import json,sys
findings = json.load(sys.stdin)
failures = [f for f in findings if f.get('type') == 'gate_failure' and f.get('gate') == 'min_coverage_pct']
sys.exit(0 if len(failures) > 0 else 1)
" 2>/dev/null; then
  _pass "Gates scanner fails when coverage below threshold"
else
  _fail "Gates scanner did not fail on low coverage"
fi

# --- Test 8: Regression scanner flags changed modules without tests ---
echo ""
echo "Test 8: Regression scanner flags changed modules without tests"
# Create pipeline state with changed_files referencing untested module
cat > "$FIXTURE_DIR/logs/agents/pipeline-F98.state.json" <<'STATE'
{
  "feature": "F98",
  "status": "done",
  "exit_code": 0,
  "created_at": "2026-11-28T10:00:00Z",
  "updated_at": "2026-11-28T10:30:00Z",
  "changed_files": ["lib/beta-module.sh", "lib/untested-new.sh"]
}
STATE

_juliet_scan_regression
if echo "$_JULIET_REGRESSION_FINDINGS" | python3 -c "
import json,sys
findings = json.load(sys.stdin)
risks = [f for f in findings if f.get('type') == 'regression_risks']
sys.exit(0 if len(risks) > 0 else 1)
" 2>/dev/null; then
  _pass "Regression scanner flags changed modules without tests"
else
  _fail "Regression scanner did not flag changed modules"
fi

# --- Test 9: Report writer creates JSON with correct schema ---
echo ""
echo "Test 9: Report writer creates JSON with correct schema"
overall="$(_juliet_worst_status "$_JULIET_COVERAGE_STATUS" "$_JULIET_FLAKY_STATUS" "$_JULIET_GATES_STATUS" "$_JULIET_REGRESSION_STATUS")"
report_file="$(_juliet_write_report "$overall")"
if [[ -f "$report_file" ]] && python3 -c "
import json,sys
with open(sys.argv[1], 'r') as f:
    r = json.load(f)
assert r['agent'] == 'juliet'
assert 'coverage' in r['scanners']
assert 'flaky' in r['scanners']
assert 'gates' in r['scanners']
assert 'regression' in r['scanners']
assert 'overall_status' in r
assert 'summary' in r
" "$(_native_path "$report_file")" 2>/dev/null; then
  _pass "Report writer creates valid JSON with correct schema"
else
  _fail "Report writer did not create valid JSON report"
fi

# --- Test 10: Card creator deduplicates by title ---
echo ""
echo "Test 10: Card creator deduplicates by title"
_juliet_create_cards 2>/dev/null || true
count1=$(ls "$FIXTURE_DIR/logs/warroom/cards/"*.json 2>/dev/null | wc -l)
# Run again -- should not create duplicates
_juliet_create_cards 2>/dev/null || true
count2=$(ls "$FIXTURE_DIR/logs/warroom/cards/"*.json 2>/dev/null | wc -l)
if [[ "$count1" == "$count2" ]]; then
  _pass "Card creator deduplicates by title (count stable: $count1)"
else
  _fail "Card creator created duplicate cards ($count1 -> $count2)"
fi

# --- Test 11: CLI entry point responds to help ---
echo ""
echo "Test 11: CLI entry point responds to help"
help_output="$(bash "$SCRIPT_DIR/bin/didio-juliet-quality.sh" --help 2>&1 || true)"
if echo "$help_output" | grep -q "Coverage"; then
  _pass "CLI help output contains Coverage reference"
else
  _fail "CLI help output missing Coverage reference"
fi

# --- Test 12: Config has juliet entries in meta_agents, models, models_economy ---
echo ""
echo "Test 12: Config has juliet entries in meta_agents, models, models_economy"
if python3 -c "
import json,sys
with open(sys.argv[1], 'r') as f:
    d = json.load(f)
assert 'blackhawk_juliet' in d.get('meta_agents', {}), 'missing meta_agents.blackhawk_juliet'
assert 'juliet' in d.get('models', {}), 'missing models.juliet'
assert 'juliet' in d.get('models_economy', {}), 'missing models_economy.juliet'
" "$(_native_path "$SCRIPT_DIR/didio.config.json")" 2>/dev/null; then
  _pass "Config has juliet in meta_agents, models, and models_economy"
else
  _fail "Config missing juliet entries"
fi

# --- Summary ---
echo ""
echo "=== F77 Juliet Quality Results ==="
echo "  Total: $TOTAL  Pass: $PASS  Fail: $FAIL"
echo ""

if [[ $FAIL -gt 0 ]]; then
  echo "SOME TESTS FAILED"
  exit 1
else
  echo "ALL TESTS PASSED"
  exit 0
fi
