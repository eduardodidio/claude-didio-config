#!/usr/bin/env bash
# F63 — DOB Multi-Feature Benchmark K=3
# Tests: fixture validation, dob-run K=3, dob-score, dob-multi comparison, dob-chart, statistics
# Output: TAP protocol
# Usage: bash tests/F63-dob-multi-benchmark.sh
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
WORK="$TMPDIR_BASE/f63-multi"
mkdir -p "$WORK"

PROJECT_ROOT=$(to_native "$PROJECT_ROOT")

cleanup() {
  rm -rf "$TMPDIR_RAW"
}
trap cleanup EXIT

RUNNER="$PROJECT_ROOT/bin/didio-dob-runner.sh"
SCORER="$PROJECT_ROOT/bin/didio-dob-scorer.sh"
MULTI="$PROJECT_ROOT/bin/didio-dob-multi.sh"
CHART="$PROJECT_ROOT/bin/didio-dob-chart.sh"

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
# Helpers
# ---------------------------------------------------------------------------
init_workspace() {
  local ws="$1"
  mkdir -p "$ws/tests/dob-fixtures" "$ws/docs" "$ws/logs/dob-results"
  cat > "$ws/didio.config.json" <<'JSON'
{
  "dob": {
    "enabled": true,
    "k": 3,
    "fixtures_dir": "tests/dob-fixtures",
    "results_dir": "logs/dob-results",
    "dimensions_schema": "docs/dob-dimensions.json",
    "regression": { "threshold_pct": 10, "block_on_regression": true }
  }
}
JSON
  cp "$PROJECT_ROOT/docs/dob-dimensions.json" "$ws/docs/dob-dimensions.json"
}

# ===========================================================================
echo "# F63: DOB Multi-Feature Benchmark K=3"

# ===================================================================
# TEST GROUP 1: Fixture validation
# ===================================================================
echo "# --- Fixture validation ---"

# T1: F46-real.json exists
if [[ -f "$PROJECT_ROOT/tests/dob-fixtures/F46-real.json" ]]; then
  tap_ok "Fixture: F46-real.json exists"
else
  tap_fail "Fixture: F46-real.json not found"
fi

# T2: F47-real.json exists
if [[ -f "$PROJECT_ROOT/tests/dob-fixtures/F47-real.json" ]]; then
  tap_ok "Fixture: F47-real.json exists"
else
  tap_fail "Fixture: F47-real.json not found"
fi

# T3: F55-real.json exists
if [[ -f "$PROJECT_ROOT/tests/dob-fixtures/F55-real.json" ]]; then
  tap_ok "Fixture: F55-real.json exists"
else
  tap_fail "Fixture: F55-real.json not found"
fi

# T4: All fixtures have all 12 dimensions with K=3 values in [0,10]
RESULT=$(python3 -c "
import json, sys
fixtures = ['F46-real', 'F47-real', 'F55-real']
expected_dims = ['task_decomposition','parallel_efficiency','context_isolation',
                 'token_efficiency','test_coverage_delta','diagram_accuracy',
                 'guardrail_compliance','recovery_resilience','learning_retention',
                 'pipeline_autonomy','time_to_feature','rework_rate']
for fname in fixtures:
    path = '$PROJECT_ROOT/tests/dob-fixtures/' + fname + '.json'
    f = json.load(open(path))
    assert f.get('source') == 'real-world', f'{fname}: source={f.get(\"source\")}'
    assert f.get('feature'), f'{fname}: missing feature field'
    metrics = f.get('metrics', {})
    assert len(metrics) == 12, f'{fname}: dims={len(metrics)} expected 12'
    for dim_id in expected_dims:
        assert dim_id in metrics, f'{fname}: missing dimension {dim_id}'
        vals = metrics[dim_id].get('values', [])
        assert len(vals) == 3, f'{fname}/{dim_id}: values count={len(vals)} expected 3'
        for v in vals:
            assert isinstance(v, (int, float)), f'{fname}/{dim_id}: non-numeric value {v}'
            assert 0 <= v <= 10, f'{fname}/{dim_id}: value {v} out of [0,10]'
        assert 'rationale' in metrics[dim_id], f'{fname}/{dim_id}: missing rationale'
print('OK')
" 2>&1)
[[ "$RESULT" == "OK" ]] && tap_ok "Fixtures: all 3 have 12 dims, K=3 values in [0,10], rationales" \
  || tap_fail "Fixtures: validation failed" "$RESULT"

# ===================================================================
# TEST GROUP 2: DOB run K=3 for each fixture
# ===================================================================
echo "# --- DOB runs K=3 ---"

WS="$WORK/dob-runs"
init_workspace "$WS"
cp "$PROJECT_ROOT/tests/dob-fixtures/F46-real.json" "$WS/tests/dob-fixtures/"
cp "$PROJECT_ROOT/tests/dob-fixtures/F47-real.json" "$WS/tests/dob-fixtures/"
cp "$PROJECT_ROOT/tests/dob-fixtures/F55-real.json" "$WS/tests/dob-fixtures/"

# T5: dob-run F47-real K=3
(cd "$WS" && bash "$RUNNER" --fixture F47-real --k 3 >/dev/null 2>&1)
F47_DIR=$(ls -dt "$WS/logs/dob-results/F47-real/"* 2>/dev/null | head -1)
if [[ -n "$F47_DIR" ]]; then
  RUN_COUNT=$(ls -d "$F47_DIR/run-"* 2>/dev/null | wc -l)
  if [[ "$RUN_COUNT" -eq 3 ]]; then
    tap_ok "Run: F47-real K=3 produces 3 run directories"
  else
    tap_fail "Run: F47-real K=3 got $RUN_COUNT runs (expected 3)"
  fi
else
  tap_fail "Run: F47-real K=3 no results directory"
fi

# T6: dob-run F55-real K=3
(cd "$WS" && bash "$RUNNER" --fixture F55-real --k 3 >/dev/null 2>&1)
F55_DIR=$(ls -dt "$WS/logs/dob-results/F55-real/"* 2>/dev/null | head -1)
if [[ -n "$F55_DIR" ]]; then
  RUN_COUNT=$(ls -d "$F55_DIR/run-"* 2>/dev/null | wc -l)
  if [[ "$RUN_COUNT" -eq 3 ]]; then
    tap_ok "Run: F55-real K=3 produces 3 run directories"
  else
    tap_fail "Run: F55-real K=3 got $RUN_COUNT runs (expected 3)"
  fi
else
  tap_fail "Run: F55-real K=3 no results directory"
fi

# T7: dob-run F46-real K=3
(cd "$WS" && bash "$RUNNER" --fixture F46-real --k 3 >/dev/null 2>&1)
F46_DIR=$(ls -dt "$WS/logs/dob-results/F46-real/"* 2>/dev/null | head -1)
if [[ -n "$F46_DIR" ]]; then
  RUN_COUNT=$(ls -d "$F46_DIR/run-"* 2>/dev/null | wc -l)
  if [[ "$RUN_COUNT" -eq 3 ]]; then
    tap_ok "Run: F46-real K=3 produces 3 run directories"
  else
    tap_fail "Run: F46-real K=3 got $RUN_COUNT runs (expected 3)"
  fi
else
  tap_fail "Run: F46-real K=3 no results directory"
fi

# ===================================================================
# TEST GROUP 3: DOB scoring
# ===================================================================
echo "# --- DOB scoring ---"

# T8: dob-score F47-real produces valid summary
(cd "$WS" && bash "$SCORER" "$F47_DIR" >/dev/null 2>&1)
if [[ -f "$F47_DIR/summary.json" ]]; then
  RESULT=$(python3 -c "
import json
s = json.load(open('$F47_DIR/summary.json'))
assert s['k'] == 3, f'k={s[\"k\"]}'
assert len(s['dimensions']) == 12, f'dims={len(s[\"dimensions\"])}'
assert 0 < s['overall_score'] <= 120.0
print('OK')
" 2>&1)
  [[ "$RESULT" == "OK" ]] && tap_ok "Score: F47-real summary valid (k=3, 12 dims)" \
    || tap_fail "Score: F47-real summary" "$RESULT"
else
  tap_fail "Score: F47-real no summary.json"
fi

# T9: dob-score F55-real produces valid summary
(cd "$WS" && bash "$SCORER" "$F55_DIR" >/dev/null 2>&1)
if [[ -f "$F55_DIR/summary.json" ]]; then
  RESULT=$(python3 -c "
import json
s = json.load(open('$F55_DIR/summary.json'))
assert s['k'] == 3
assert len(s['dimensions']) == 12
print('OK')
" 2>&1)
  [[ "$RESULT" == "OK" ]] && tap_ok "Score: F55-real summary valid" \
    || tap_fail "Score: F55-real summary" "$RESULT"
else
  tap_fail "Score: F55-real no summary.json"
fi

# T10: dob-score F46-real produces valid summary
(cd "$WS" && bash "$SCORER" "$F46_DIR" >/dev/null 2>&1)
if [[ -f "$F46_DIR/summary.json" ]]; then
  RESULT=$(python3 -c "
import json
s = json.load(open('$F46_DIR/summary.json'))
assert s['k'] == 3
assert len(s['dimensions']) == 12
print('OK')
" 2>&1)
  [[ "$RESULT" == "OK" ]] && tap_ok "Score: F46-real summary valid" \
    || tap_fail "Score: F46-real summary" "$RESULT"
else
  tap_fail "Score: F46-real no summary.json"
fi

# ===================================================================
# TEST GROUP 4: Statistical properties
# ===================================================================
echo "# --- Statistical properties ---"

# T11: stddev > 0 for dimensions with varying values (F47 has [8,9,8] for task_decomposition)
RESULT=$(python3 -c "
import json
s = json.load(open('$F47_DIR/summary.json'))
# task_decomposition has values [8,9,8] -> stddev > 0
td = s['dimensions']['task_decomposition']
assert td['stddev'] > 0, f'stddev={td[\"stddev\"]} should be > 0 for varying values [8,9,8]'
# guardrail_compliance has [10,10,10] -> stddev = 0
gc = s['dimensions']['guardrail_compliance']
assert gc['stddev'] == 0, f'stddev={gc[\"stddev\"]} should be 0 for uniform values [10,10,10]'
print('OK')
" 2>&1)
[[ "$RESULT" == "OK" ]] && tap_ok "Statistics: stddev > 0 for varying values, 0 for uniform" \
  || tap_fail "Statistics: stddev check" "$RESULT"

# T12: Size-category ordering (small score > medium > large for time_to_feature)
RESULT=$(python3 -c "
import json
f47 = json.load(open('$F47_DIR/summary.json'))
f55 = json.load(open('$F55_DIR/summary.json'))
f46 = json.load(open('$F46_DIR/summary.json'))
small_ttf = f47['dimensions']['time_to_feature']['mean']
medium_ttf = f55['dimensions']['time_to_feature']['mean']
large_ttf = f46['dimensions']['time_to_feature']['mean']
assert small_ttf > medium_ttf, f'small({small_ttf}) should > medium({medium_ttf})'
assert medium_ttf > large_ttf, f'medium({medium_ttf}) should > large({large_ttf})'
# Also check overall scores follow the pattern
small_score = f47['overall_score']
medium_score = f55['overall_score']
large_score = f46['overall_score']
assert small_score > medium_score, f'small overall({small_score}) should > medium({medium_score})'
assert medium_score > large_score, f'medium overall({medium_score}) should > large({large_score})'
print('OK')
" 2>&1)
[[ "$RESULT" == "OK" ]] && tap_ok "Statistics: size ordering small > medium > large (time_to_feature + overall)" \
  || tap_fail "Statistics: size ordering" "$RESULT"

# ===================================================================
# TEST GROUP 5: Multi-feature runner
# ===================================================================
echo "# --- Multi-feature runner ---"

# T13: dob-multi produces comparison.json
WS_MULTI="$WORK/dob-multi"
init_workspace "$WS_MULTI"
cp "$PROJECT_ROOT/tests/dob-fixtures/F46-real.json" "$WS_MULTI/tests/dob-fixtures/"
cp "$PROJECT_ROOT/tests/dob-fixtures/F47-real.json" "$WS_MULTI/tests/dob-fixtures/"
cp "$PROJECT_ROOT/tests/dob-fixtures/F55-real.json" "$WS_MULTI/tests/dob-fixtures/"

export DIDIO_HOME="$PROJECT_ROOT"
(cd "$WS_MULTI" && bash "$MULTI" --fixtures F47-real,F55-real,F46-real --k 3 >/dev/null 2>&1)
MULTI_DIR=$(ls -dt "$WS_MULTI/logs/dob-results/multi-feature-"* 2>/dev/null | head -1)

if [[ -n "$MULTI_DIR" && -f "$MULTI_DIR/comparison.json" ]]; then
  tap_ok "Multi: comparison.json produced"
else
  tap_fail "Multi: no comparison.json found"
fi

# T14: comparison.json has correct structure
if [[ -n "${MULTI_DIR:-}" && -f "$MULTI_DIR/comparison.json" ]]; then
  RESULT=$(python3 -c "
import json
c = json.load(open('$MULTI_DIR/comparison.json'))
assert c['k'] == 3, f'k={c[\"k\"]}'
assert c['fixture_count'] == 3, f'count={c[\"fixture_count\"]}'
assert 'F47-real' in c['fixtures']
assert 'F55-real' in c['fixtures']
assert 'F46-real' in c['fixtures']
assert len(c['cross_comparison']) == 12, f'cross dims={len(c[\"cross_comparison\"])}'
assert 'size_category_analysis' in c
# Check size categories
assert c['fixtures']['F47-real']['size_category'] == 'small'
assert c['fixtures']['F55-real']['size_category'] == 'medium'
assert c['fixtures']['F46-real']['size_category'] == 'large'
print('OK')
" 2>&1)
  [[ "$RESULT" == "OK" ]] && tap_ok "Multi: comparison.json structure valid (3 fixtures, 12 dims, size categories)" \
    || tap_fail "Multi: comparison.json structure" "$RESULT"
else
  tap_fail "Multi: cannot validate comparison.json (not found)"
fi

# ===================================================================
# TEST GROUP 6: Chart generator
# ===================================================================
echo "# --- Chart generator ---"

# T15: dob-chart produces chart.html
if [[ -n "${MULTI_DIR:-}" && -f "$MULTI_DIR/comparison.json" ]]; then
  bash "$CHART" "$MULTI_DIR" >/dev/null 2>&1
  if [[ -f "$MULTI_DIR/chart.html" ]]; then
    tap_ok "Chart: chart.html produced"
  else
    tap_fail "Chart: chart.html not found"
  fi
else
  tap_fail "Chart: cannot run (no comparison.json)"
fi

# T16: chart.html contains expected content
if [[ -n "${MULTI_DIR:-}" && -f "$MULTI_DIR/chart.html" ]]; then
  RESULT=$(python3 -c "
import sys
html = open('$MULTI_DIR/chart.html').read()
assert 'F47-real' in html, 'missing F47-real'
assert 'F55-real' in html, 'missing F55-real'
assert 'F46-real' in html, 'missing F46-real'
assert 'SMALL' in html or 'small' in html, 'missing small size label'
assert 'MEDIUM' in html or 'medium' in html, 'missing medium size label'
assert 'LARGE' in html or 'large' in html, 'missing large size label'
assert 'DOB Multi-Feature Benchmark' in html, 'missing title'
assert len(html) > 1000, f'html too small: {len(html)} bytes'
print('OK')
" 2>&1)
  [[ "$RESULT" == "OK" ]] && tap_ok "Chart: HTML contains all fixtures, sizes, and title" \
    || tap_fail "Chart: HTML content check" "$RESULT"
else
  tap_fail "Chart: cannot validate (not found)"
fi

# ===================================================================
# TEST GROUP 7: CLI dispatch entries
# ===================================================================
echo "# --- CLI dispatch ---"

# T17: didio dispatch has dob-multi entry
if grep -q "dob-multi" "$PROJECT_ROOT/bin/didio"; then
  tap_ok "CLI: didio dispatch has dob-multi entry"
else
  tap_fail "CLI: didio dispatch missing dob-multi entry"
fi

# T18: didio dispatch has dob-chart entry
if grep -q "dob-chart" "$PROJECT_ROOT/bin/didio"; then
  tap_ok "CLI: didio dispatch has dob-chart entry"
else
  tap_fail "CLI: didio dispatch missing dob-chart entry"
fi

# ===================================================================
# TAP plan
# ===================================================================
echo "1..$TESTS"

echo "TAP: $((TESTS - FAILURES))/$TESTS passed, $FAILURES failed"
if [[ $FAILURES -eq 0 ]]; then
  echo "# PASS: all F63 DOB multi-feature benchmark tests passed"
  exit 0
else
  echo "# FAIL: $FAILURES test(s) failed"
  exit 1
fi
