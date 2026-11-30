#!/usr/bin/env bash
# F52 — DOB Dimension Validation [0,10] + Real-World Benchmark Run
# Tests: range validation (clamping), non-numeric rejection, real-world DOB run
# Output: TAP protocol
# Usage: bash tests/F52-dob-validation.sh
set -euo pipefail

# ---------------------------------------------------------------------------
# Setup
# ---------------------------------------------------------------------------
PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"

to_native() {
  if command -v cygpath >/dev/null 2>&1; then
    cygpath -m "$1"
  else
    echo "$1"
  fi
}

TMPDIR_RAW=$(mktemp -d)
TMPDIR_BASE=$(to_native "$TMPDIR_RAW")
WORK="$TMPDIR_BASE/f52-validation"
mkdir -p "$WORK"

PROJECT_ROOT=$(to_native "$PROJECT_ROOT")

cleanup() {
  rm -rf "$TMPDIR_RAW"
}
trap cleanup EXIT

RUNNER="$PROJECT_ROOT/bin/didio-dob-runner.sh"
SCORER="$PROJECT_ROOT/bin/didio-dob-scorer.sh"

# TAP state
TESTS=0
FAILURES=0

tap_ok() {
  TESTS=$((TESTS + 1))
  echo "ok $TESTS - $1"
}

tap_fail() {
  TESTS=$((TESTS + 1))
  FAILURES=$((FAILURES + 1))
  echo "not ok $TESTS - $1"
  if [[ -n "${2:-}" ]]; then
    echo "$2" | while IFS= read -r line; do echo "# $line"; done
  fi
}

# ---------------------------------------------------------------------------
# Helpers (same pattern as F43-dob-stress.sh)
# ---------------------------------------------------------------------------
init_workspace() {
  local ws="$1"
  mkdir -p "$ws/tests/dob-fixtures" "$ws/docs" "$ws/logs/dob-results"
  cat > "$ws/didio.config.json" <<'JSON'
{
  "dob": {
    "enabled": true,
    "k": 1,
    "fixtures_dir": "tests/dob-fixtures",
    "results_dir": "logs/dob-results",
    "dimensions_schema": "docs/dob-dimensions.json",
    "regression": { "threshold_pct": 10, "block_on_regression": true }
  }
}
JSON
  cp "$PROJECT_ROOT/docs/dob-dimensions.json" "$ws/docs/dob-dimensions.json"
}

create_uniform_fixture() {
  local ws="$1" name="$2" values_csv="$3"
  python3 -c "
import json, os
os.chdir('$ws')
schema = json.load(open('docs/dob-dimensions.json'))
ids = [d['id'] for d in schema['dimensions']]
metrics = {}
for d in ids:
    metrics[d] = {'values': [$values_csv]}
fixture = {'name': '$name', 'metrics': metrics}
with open('tests/dob-fixtures/${name}.json', 'w') as f:
    json.dump(fixture, f, indent=2)
"
}

run_and_score() {
  local ws="$1" name="$2" k="$3"
  (
    cd "$ws"
    bash "$RUNNER" --fixture "$name" --k "$k" >/dev/null 2>&1
  )
  local results_dir
  results_dir=$(ls -d "$ws/logs/dob-results/$name/"* 2>/dev/null | tail -1)
  if [[ -z "$results_dir" ]]; then
    echo ""
    return 1
  fi
  (
    cd "$ws"
    local rel="${results_dir#$ws/}"
    bash "$SCORER" "$rel" >/dev/null 2>&1
  )
  echo "$results_dir"
}

check_summary() {
  local spath="$1" code="$2"
  python3 -c "
import json, math, sys
s = json.load(open('$spath'))
$code
print('OK')
" 2>&1
}

# ===========================================================================
echo "# F52: DOB Dimension Validation [0,10] + Real-World Run"

# ===================================================================
# TEST GROUP 1: Clamping — values above 10
# ===================================================================
echo "# --- Clamping: values > 10 ---"

# T1: Single value 15 => clamped to 10
WS1="$WORK/clamp-high"
init_workspace "$WS1"
create_uniform_fixture "$WS1" "high15" "15"
RDIR=$(run_and_score "$WS1" "high15" 1)
if [[ -n "$RDIR" && -f "$RDIR/summary.json" ]]; then
  RESULT=$(check_summary "$RDIR/summary.json" "
for dim_id, dim in s['dimensions'].items():
    assert dim['mean'] == 10.0, f'{dim_id} mean={dim[\"mean\"]} expected 10.0 (clamped from 15)'
")
  [[ "$RESULT" == "OK" ]] && tap_ok "Clamp high: value 15 clamped to 10" \
    || tap_fail "Clamp high: value 15" "$RESULT"
else
  tap_fail "Clamp high: runner/scorer failed"
fi

# T2: Verify raw_value preserved in metrics.json
if [[ -n "$RDIR" && -f "$RDIR/run-1/metrics.json" ]]; then
  RESULT=$(python3 -c "
import json
m = json.load(open('$RDIR/run-1/metrics.json'))
dim = m['metrics']['task_decomposition']
assert dim['value'] == 10, f'value={dim[\"value\"]} expected 10'
assert dim['raw_value'] == 15, f'raw_value={dim[\"raw_value\"]} expected 15'
assert dim['clamped'] == True, f'clamped={dim[\"clamped\"]} expected True'
print('OK')
" 2>&1)
  [[ "$RESULT" == "OK" ]] && tap_ok "Clamp high: raw_value=15 preserved, clamped=true" \
    || tap_fail "Clamp high: raw_value check" "$RESULT"
else
  tap_fail "Clamp high: metrics.json not found"
fi

# T3: WARN message emitted on stderr for clamped values
WS3="$WORK/clamp-warn-high"
init_workspace "$WS3"
create_uniform_fixture "$WS3" "warn-high" "20"
STDERR_OUT=$( (cd "$WS3" && bash "$RUNNER" --fixture warn-high --k 1) 2>&1 >/dev/null ) || true
if echo "$STDERR_OUT" | grep -q "WARN.*clamped to 10"; then
  tap_ok "Clamp high: WARN message on stderr for value > 10"
else
  tap_fail "Clamp high: no WARN on stderr" "stderr: $STDERR_OUT"
fi

# ===================================================================
# TEST GROUP 2: Clamping — values below 0
# ===================================================================
echo "# --- Clamping: values < 0 ---"

# T4: Single value -5 => clamped to 0
WS4="$WORK/clamp-low"
init_workspace "$WS4"
create_uniform_fixture "$WS4" "low-neg5" "-5"
RDIR=$(run_and_score "$WS4" "low-neg5" 1)
if [[ -n "$RDIR" && -f "$RDIR/summary.json" ]]; then
  RESULT=$(check_summary "$RDIR/summary.json" "
for dim_id, dim in s['dimensions'].items():
    assert dim['mean'] == 0.0, f'{dim_id} mean={dim[\"mean\"]} expected 0.0 (clamped from -5)'
")
  [[ "$RESULT" == "OK" ]] && tap_ok "Clamp low: value -5 clamped to 0" \
    || tap_fail "Clamp low: value -5" "$RESULT"
else
  tap_fail "Clamp low: runner/scorer failed"
fi

# T5: raw_value preserved for negative
if [[ -n "$RDIR" && -f "$RDIR/run-1/metrics.json" ]]; then
  RESULT=$(python3 -c "
import json
m = json.load(open('$RDIR/run-1/metrics.json'))
dim = m['metrics']['task_decomposition']
assert dim['value'] == 0, f'value={dim[\"value\"]} expected 0'
assert dim['raw_value'] == -5, f'raw_value={dim[\"raw_value\"]} expected -5'
assert dim['clamped'] == True
print('OK')
" 2>&1)
  [[ "$RESULT" == "OK" ]] && tap_ok "Clamp low: raw_value=-5 preserved, clamped=true" \
    || tap_fail "Clamp low: raw_value check" "$RESULT"
else
  tap_fail "Clamp low: metrics.json not found"
fi

# T6: WARN message on stderr for negative values
WS6="$WORK/clamp-warn-low"
init_workspace "$WS6"
create_uniform_fixture "$WS6" "warn-low" "-1"
STDERR_OUT=$( (cd "$WS6" && bash "$RUNNER" --fixture warn-low --k 1) 2>&1 >/dev/null ) || true
if echo "$STDERR_OUT" | grep -q "WARN.*clamped to 0"; then
  tap_ok "Clamp low: WARN message on stderr for value < 0"
else
  tap_fail "Clamp low: no WARN on stderr" "stderr: $STDERR_OUT"
fi

# ===================================================================
# TEST GROUP 3: Valid range boundaries — no clamping
# ===================================================================
echo "# --- Valid range boundaries ---"

# T7: Value exactly 0 => no clamping
WS7="$WORK/valid-zero"
init_workspace "$WS7"
create_uniform_fixture "$WS7" "valid-zero" "0"
RDIR=$(run_and_score "$WS7" "valid-zero" 1)
if [[ -n "$RDIR" && -f "$RDIR/run-1/metrics.json" ]]; then
  RESULT=$(python3 -c "
import json
m = json.load(open('$RDIR/run-1/metrics.json'))
dim = m['metrics']['task_decomposition']
assert dim['value'] == 0
assert dim['clamped'] == False, f'clamped should be False for value=0'
print('OK')
" 2>&1)
  [[ "$RESULT" == "OK" ]] && tap_ok "Valid boundary: value 0 not clamped" \
    || tap_fail "Valid boundary: value 0" "$RESULT"
else
  tap_fail "Valid boundary: value 0 runner failed"
fi

# T8: Value exactly 10 => no clamping
WS8="$WORK/valid-ten"
init_workspace "$WS8"
create_uniform_fixture "$WS8" "valid-ten" "10"
RDIR=$(run_and_score "$WS8" "valid-ten" 1)
if [[ -n "$RDIR" && -f "$RDIR/run-1/metrics.json" ]]; then
  RESULT=$(python3 -c "
import json
m = json.load(open('$RDIR/run-1/metrics.json'))
dim = m['metrics']['task_decomposition']
assert dim['value'] == 10
assert dim['clamped'] == False, f'clamped should be False for value=10'
print('OK')
" 2>&1)
  [[ "$RESULT" == "OK" ]] && tap_ok "Valid boundary: value 10 not clamped" \
    || tap_fail "Valid boundary: value 10" "$RESULT"
else
  tap_fail "Valid boundary: value 10 runner failed"
fi

# T9: Value 5 (mid-range) => no clamping
WS9="$WORK/valid-mid"
init_workspace "$WS9"
create_uniform_fixture "$WS9" "valid-mid" "5"
RDIR=$(run_and_score "$WS9" "valid-mid" 1)
if [[ -n "$RDIR" && -f "$RDIR/run-1/metrics.json" ]]; then
  RESULT=$(python3 -c "
import json
m = json.load(open('$RDIR/run-1/metrics.json'))
dim = m['metrics']['task_decomposition']
assert dim['value'] == 5
assert dim['clamped'] == False
print('OK')
" 2>&1)
  [[ "$RESULT" == "OK" ]] && tap_ok "Valid boundary: value 5 not clamped" \
    || tap_fail "Valid boundary: value 5" "$RESULT"
else
  tap_fail "Valid boundary: value 5 runner failed"
fi

# ===================================================================
# TEST GROUP 4: Non-numeric value rejection
# ===================================================================
echo "# --- Non-numeric rejection ---"

# T10: String value in fixture => ERROR exit
WS10="$WORK/non-numeric"
init_workspace "$WS10"
python3 -c "
import json
metrics = {}
dim_ids = ['task_decomposition','parallel_efficiency','context_isolation',
           'token_efficiency','test_coverage_delta','diagram_accuracy',
           'guardrail_compliance','recovery_resilience','learning_retention',
           'pipeline_autonomy','time_to_feature','rework_rate']
for d in dim_ids:
    metrics[d] = {'values': ['bad_string']}
fixture = {'name': 'non-numeric', 'metrics': metrics}
with open('$WS10/tests/dob-fixtures/non-numeric.json', 'w') as f:
    json.dump(fixture, f, indent=2)
"
RC=0
(cd "$WS10" && bash "$RUNNER" --fixture non-numeric --k 1 >/dev/null 2>&1) || RC=$?
if [[ $RC -ne 0 ]]; then
  tap_ok "Non-numeric: string value causes ERROR (exit=$RC)"
else
  tap_fail "Non-numeric: string value should fail, got exit=0"
fi

# T11: ERROR message on stderr for non-numeric
STDERR_OUT=$( (cd "$WS10" && bash "$RUNNER" --fixture non-numeric --k 1) 2>&1 >/dev/null ) || true
if echo "$STDERR_OUT" | grep -q "ERROR.*non-numeric"; then
  tap_ok "Non-numeric: ERROR message on stderr"
else
  tap_fail "Non-numeric: no ERROR on stderr" "stderr: $STDERR_OUT"
fi

# ===================================================================
# TEST GROUP 5: Scorer validates stored results
# ===================================================================
echo "# --- Scorer read validation ---"

# T12: Create a metrics.json with out-of-range value, scorer clamps it
WS12="$WORK/scorer-clamp"
init_workspace "$WS12"
mkdir -p "$WS12/logs/dob-results/test-scorer/run-1"
python3 -c "
import json
result = {
    'fixture': 'test-scorer',
    'run': 1,
    'k': 1,
    'timestamp': '20261129-000000',
    'metrics': {}
}
dim_ids = ['task_decomposition','parallel_efficiency','context_isolation',
           'token_efficiency','test_coverage_delta','diagram_accuracy',
           'guardrail_compliance','recovery_resilience','learning_retention',
           'pipeline_autonomy','time_to_feature','rework_rate']
for i, d in enumerate(dim_ids):
    # First 4 dims have out-of-range values
    if i < 2:
        result['metrics'][d] = {'value': 15, 'source': 'synthetic'}
    elif i < 4:
        result['metrics'][d] = {'value': -3, 'source': 'synthetic'}
    else:
        result['metrics'][d] = {'value': 7, 'source': 'synthetic'}
with open('$WS12/logs/dob-results/test-scorer/run-1/metrics.json', 'w') as f:
    json.dump(result, f, indent=2)
"
(cd "$WS12" && bash "$SCORER" logs/dob-results/test-scorer >/dev/null 2>&1)
if [[ -f "$WS12/logs/dob-results/test-scorer/summary.json" ]]; then
  RESULT=$(python3 -c "
import json
s = json.load(open('$WS12/logs/dob-results/test-scorer/summary.json'))
# All means should be in [0, 10]
for dim_id, dim in s['dimensions'].items():
    assert 0 <= dim['mean'] <= 10, f'{dim_id} mean={dim[\"mean\"]} out of [0,10]'
# Overall should be <= 120 (12 dims * 10 max * 1.0 weight)
assert s['overall_score'] <= 120.0, f'overall={s[\"overall_score\"]} > 120'
print('OK')
" 2>&1)
  [[ "$RESULT" == "OK" ]] && tap_ok "Scorer: stored out-of-range values clamped on read" \
    || tap_fail "Scorer: stored values not clamped" "$RESULT"
else
  tap_fail "Scorer: failed to produce summary from out-of-range stored data"
fi

# T13: Scorer WARN on stderr for stored out-of-range
STDERR_OUT=$( (cd "$WS12" && bash "$SCORER" logs/dob-results/test-scorer) 2>&1 >/dev/null ) || true
if echo "$STDERR_OUT" | grep -q "WARN.*clamped"; then
  tap_ok "Scorer: WARN on stderr for stored out-of-range values"
else
  tap_fail "Scorer: no WARN on stderr for stored values" "stderr: $STDERR_OUT"
fi

# ===================================================================
# TEST GROUP 6: Real-world DOB run against F45
# ===================================================================
echo "# --- Real-world DOB run (F45) ---"

# T14: F45-real fixture exists
if [[ -f "$PROJECT_ROOT/tests/dob-fixtures/F45-real.json" ]]; then
  tap_ok "Real-world: F45-real.json fixture exists"
else
  tap_fail "Real-world: F45-real.json fixture not found"
fi

# T15: F45-real fixture has all 12 dimensions
RESULT=$(python3 -c "
import json
f = json.load(open('$PROJECT_ROOT/tests/dob-fixtures/F45-real.json'))
assert f.get('source') == 'real-world', f'source={f.get(\"source\")}'
assert len(f['metrics']) == 12, f'dims={len(f[\"metrics\"])} expected 12'
# All values must be in [0,10]
for dim_id, dim_data in f['metrics'].items():
    for v in dim_data['values']:
        assert 0 <= v <= 10, f'{dim_id} value {v} out of [0,10]'
print('OK')
" 2>&1)
[[ "$RESULT" == "OK" ]] && tap_ok "Real-world: F45-real fixture has 12 dims, all in [0,10]" \
  || tap_fail "Real-world: F45-real fixture validation" "$RESULT"

# T16: Run DOB against F45-real (K=1)
WS16="$WORK/f45-real"
init_workspace "$WS16"
cp "$PROJECT_ROOT/tests/dob-fixtures/F45-real.json" "$WS16/tests/dob-fixtures/F45-real.json"
RDIR=$(run_and_score "$WS16" "F45-real" 1)
if [[ -n "$RDIR" && -f "$RDIR/summary.json" ]]; then
  tap_ok "Real-world: F45 DOB run+score completed"
else
  tap_fail "Real-world: F45 DOB run+score failed"
fi

# T17: F45 results are valid (all means in [0,10])
if [[ -n "${RDIR:-}" && -f "$RDIR/summary.json" ]]; then
  RESULT=$(check_summary "$RDIR/summary.json" "
assert s['k'] == 1
assert len(s['dimensions']) == 12
for dim_id, dim in s['dimensions'].items():
    assert 0 <= dim['mean'] <= 10, f'{dim_id} mean={dim[\"mean\"]}'
assert 0 < s['overall_score'] <= 120.0
")
  [[ "$RESULT" == "OK" ]] && tap_ok "Real-world: F45 results valid (12 dims, all [0,10])" \
    || tap_fail "Real-world: F45 results validation" "$RESULT"
else
  tap_fail "Real-world: F45 no summary to validate"
fi

# T18: F45 overall score is reasonable (>50% of max=120)
if [[ -n "${RDIR:-}" && -f "$RDIR/summary.json" ]]; then
  RESULT=$(check_summary "$RDIR/summary.json" "
assert s['overall_score'] >= 60.0, f'overall={s[\"overall_score\"]} too low (<60/120)'
assert s['overall_score'] <= 120.0, f'overall={s[\"overall_score\"]} too high'
")
  [[ "$RESULT" == "OK" ]] && tap_ok "Real-world: F45 score reasonable (>=60/120)" \
    || tap_fail "Real-world: F45 score unreasonable" "$RESULT"
else
  tap_fail "Real-world: F45 no summary for score check"
fi

# ===================================================================
# TAP plan
# ===================================================================
echo "1..$TESTS"

echo "TAP: $((TESTS - FAILURES))/$TESTS passed, $FAILURES failed"
if [[ $FAILURES -eq 0 ]]; then
  echo "# PASS: all F52 DOB validation tests passed"
  exit 0
else
  echo "# FAIL: $FAILURES test(s) failed"
  exit 1
fi
