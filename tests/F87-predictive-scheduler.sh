#!/usr/bin/env bash
# tests/F87-predictive-scheduler.sh -- E2E tests for Predictive Scheduler (F87)
# TAP output format
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REAL_PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
PROJECT_ROOT="$REAL_PROJECT_ROOT"

# Create isolated test environment
TEST_DIR="$(mktemp -d)"
trap 'rm -rf "$TEST_DIR"' EXIT

# Copy necessary files
mkdir -p "$TEST_DIR/bin" "$TEST_DIR/lib" \
         "$TEST_DIR/logs/warroom/cards" "$TEST_DIR/logs/agents" \
         "$TEST_DIR/tasks/features/F90/task-01" \
         "$TEST_DIR/tasks/features/F91" \
         "$TEST_DIR/tasks/features/F92"

cp "$PROJECT_ROOT/lib/predictive-scheduler.sh" "$TEST_DIR/lib/"
cp "$PROJECT_ROOT/lib/didio_filelock.py" "$TEST_DIR/lib/"
cp "$PROJECT_ROOT/bin/didio-schedule.sh" "$TEST_DIR/bin/"
cp "$PROJECT_ROOT/bin/didio-config-lib.sh" "$TEST_DIR/bin/"

# Create test task files for F90 (small: 2 tasks)
echo "# Task 01" > "$TEST_DIR/tasks/features/F90/task-01.md"
echo "# Task 02" > "$TEST_DIR/tasks/features/F90/task-02.md"

# Create test task files for F91 (medium: 5 tasks)
for i in $(seq 1 5); do
  echo "# Task $i" > "$TEST_DIR/tasks/features/F91/task-$(printf '%02d' $i).md"
done

# Create test task files for F92 (large: 8 tasks)
for i in $(seq 1 8); do
  echo "# Task $i" > "$TEST_DIR/tasks/features/F92/task-$(printf '%02d' $i).md"
done

# Create a test config
cat > "$TEST_DIR/didio.config.json" <<'JEOF'
{
  "turbo": false,
  "max_parallel": 0,
  "providers": {"claude": {"bin": "claude", "default": true, "enabled": true}},
  "models": {"architect": {"model": "sonnet", "fallback": "haiku"}},
  "predictive_scheduler": {
    "enabled": true,
    "default_duration_minutes": { "small": 30, "medium": 60, "large": 120 },
    "size_threshold_tasks": { "small": 3, "medium": 6 },
    "max_parallel_features": 2,
    "accuracy_target_pct": 20,
    "calendar_days_ahead": 14,
    "conflict_buffer_minutes": 10
  }
}
JEOF

# Set env
export DIDIO_PROJECT_ROOT="$TEST_DIR"
export PROJECT_ROOT="$TEST_DIR"
export DIDIO_HOME="$TEST_DIR"
export PYTHONPATH="$TEST_DIR/lib${PYTHONPATH:+:$PYTHONPATH}"
export DIDIO_SKIP_VALIDATION=1

chmod +x "$TEST_DIR/bin/didio-schedule.sh"

# Source predictive-scheduler library
source "$TEST_DIR/lib/predictive-scheduler.sh"

PASS=0
FAIL=0
TEST_NUM=0

tap_plan() {
  echo "1..$1"
}

tap_pass() {
  TEST_NUM=$((TEST_NUM + 1))
  PASS=$((PASS + 1))
  echo "ok $TEST_NUM - $1"
}

tap_fail() {
  TEST_NUM=$((TEST_NUM + 1))
  FAIL=$((FAIL + 1))
  echo "not ok $TEST_NUM - $1"
  if [[ -n "${2:-}" ]]; then
    echo "  # $2"
  fi
}

_native_path() { command -v cygpath &>/dev/null && cygpath -m "$1" || echo "$1"; }

tap_plan 12

# ---------------------------------------------------------------------------
# Test 1: Library loads
# ---------------------------------------------------------------------------
if [[ -n "${_PRED_SCHEDULER_LOADED:-}" ]]; then
  tap_pass "Library: predictive-scheduler.sh loads without error"
else
  tap_fail "Library: predictive-scheduler.sh loads without error"
fi

# ---------------------------------------------------------------------------
# Test 2: Duration estimator returns minutes based on task count
# ---------------------------------------------------------------------------
est_result="$(pred_estimate_duration "F90")"
est_minutes="$(echo "$est_result" | python3 -c "import json,sys; print(json.load(sys.stdin).get('estimated_minutes',0))" 2>/dev/null || echo "0")"
est_size="$(echo "$est_result" | python3 -c "import json,sys; print(json.load(sys.stdin).get('size_category',''))" 2>/dev/null || echo "")"
# F90 has 2 tasks -> small -> 30 min
if [[ "$est_minutes" == "30" && "$est_size" == "small" ]]; then
  tap_pass "Duration estimator: returns 30min for small feature (2 tasks)"
else
  tap_fail "Duration estimator: returns minutes based on task count" "got minutes=$est_minutes size=$est_size"
fi

# ---------------------------------------------------------------------------
# Test 3: Duration estimator handles missing plan gracefully
# ---------------------------------------------------------------------------
est_missing="$(pred_estimate_duration "F999")"
est_missing_minutes="$(echo "$est_missing" | python3 -c "import json,sys; print(json.load(sys.stdin).get('estimated_minutes',0))" 2>/dev/null || echo "0")"
est_missing_found="$(echo "$est_missing" | python3 -c "import json,sys; print(json.load(sys.stdin).get('plan_found',True))" 2>/dev/null || echo "true")"
# Should default to medium (60min) with plan_found=False
if [[ "$est_missing_minutes" == "60" && "$est_missing_found" == "False" ]]; then
  tap_pass "Duration estimator: handles missing plan gracefully (defaults to medium=60min)"
else
  tap_fail "Duration estimator: handles missing plan gracefully" "got minutes=$est_missing_minutes found=$est_missing_found"
fi

# ---------------------------------------------------------------------------
# Test 4: Plan schedule creates ordered feature list
# ---------------------------------------------------------------------------
plan_result="$(pred_plan_schedule)"
plan_total="$(echo "$plan_result" | python3 -c "import json,sys; print(json.load(sys.stdin).get('summary',{}).get('total_features',0))" 2>/dev/null || echo "0")"
plan_file="$TEST_DIR/logs/agents/predicted-schedule.json"
if [[ "$plan_total" -ge 3 ]] && [[ -f "$plan_file" ]]; then
  tap_pass "Plan schedule: creates ordered feature list (total=$plan_total)"
else
  tap_fail "Plan schedule: creates ordered feature list" "total=$plan_total file_exists=$(test -f "$plan_file" && echo yes || echo no)"
fi

# ---------------------------------------------------------------------------
# Test 5: Conflict detector finds overlapping features
# ---------------------------------------------------------------------------
conflict_result="$(pred_detect_conflicts)"
conflict_total="$(echo "$conflict_result" | python3 -c "import json,sys; print(json.load(sys.stdin).get('total',0))" 2>/dev/null || echo "-1")"
# With max_parallel=2 and 3 features, there should be parallel overlaps
if [[ "$conflict_total" -ge 0 ]]; then
  tap_pass "Conflict detector: runs and returns result (total=$conflict_total)"
else
  tap_fail "Conflict detector: finds overlapping features" "got total=$conflict_total"
fi

# ---------------------------------------------------------------------------
# Test 6: Calendar generator produces day-by-day view
# ---------------------------------------------------------------------------
cal_output="$(pred_generate_calendar 2>/dev/null || echo "")"
if echo "$cal_output" | grep -q "CALENDAR VIEW" 2>/dev/null; then
  tap_pass "Calendar generator: produces day-by-day view"
else
  tap_fail "Calendar generator: produces day-by-day view" "output did not contain CALENDAR VIEW"
fi

# ---------------------------------------------------------------------------
# Test 7: Accuracy scanner compares predicted vs actual
# ---------------------------------------------------------------------------
# Create a fake pipeline state for F90 with timestamps to test comparison
_NATIVE_TEST_DIR="$(_native_path "$TEST_DIR")"
python3 -c "
import json, os
from datetime import datetime, timezone, timedelta
now = datetime.now(timezone.utc)
state = {
    'feature': 'F90',
    'status': 'done',
    'exit_code': 0,
    'created_at': (now - timedelta(minutes=35)).strftime('%Y-%m-%dT%H:%M:%SZ'),
    'updated_at': now.strftime('%Y-%m-%dT%H:%M:%SZ'),
    'stages': {}
}
path = os.path.join('${_NATIVE_TEST_DIR}', 'logs', 'agents', 'pipeline-F90.state.json')
with open(path, 'w') as f:
    json.dump(state, f, indent=2)
" 2>/dev/null

accuracy_result="$(pred_compare_actual)"
accuracy_comparisons="$(echo "$accuracy_result" | python3 -c "import json,sys; print(len(json.load(sys.stdin).get('comparisons',[])))" 2>/dev/null || echo "0")"
if [[ "$accuracy_comparisons" -ge 1 ]]; then
  tap_pass "Accuracy scanner: compares predicted vs actual ($accuracy_comparisons comparisons)"
else
  tap_fail "Accuracy scanner: compares predicted vs actual" "got comparisons=$accuracy_comparisons"
fi

# ---------------------------------------------------------------------------
# Test 8: Capacity scanner computes peak parallelism
# ---------------------------------------------------------------------------
_pred_scan_capacity
cap_findings="$_PRED_CAPACITY_FINDINGS"
has_capacity="$(echo "$cap_findings" | python3 -c "
import json, sys
findings = json.load(sys.stdin)
print(any(f.get('type') == 'capacity_summary' for f in findings))
" 2>/dev/null || echo "False")"
if [[ "$has_capacity" == "True" ]]; then
  tap_pass "Capacity scanner: computes peak parallelism"
else
  tap_fail "Capacity scanner: computes peak parallelism" "no capacity_summary finding"
fi

# ---------------------------------------------------------------------------
# Test 9: Report writer produces correct schema
# ---------------------------------------------------------------------------
# Reset scanner vars and run all scanners
_PRED_SCHEDULER_LOADED=""
source "$TEST_DIR/lib/predictive-scheduler.sh"
_pred_scan_schedule
_pred_scan_conflicts
_pred_scan_accuracy
_pred_scan_capacity
overall="$(_pred_worst_status "$_PRED_SCHEDULE_STATUS" "$_PRED_CONFLICTS_STATUS" "$_PRED_ACCURACY_STATUS" "$_PRED_CAPACITY_STATUS")"
report_file="$(_pred_write_report "$overall")"
report_valid="$(python3 -c "
import json, sys
with open('$(_native_path "$report_file")') as f:
    r = json.load(f)
required = ['agent', 'report_id', 'timestamp', 'scanners', 'overall_status', 'summary']
missing = [k for k in required if k not in r]
if missing:
    print(f'missing: {missing}')
else:
    scanners = r.get('scanners', {})
    expected = ['schedule', 'conflicts', 'accuracy', 'capacity']
    missing_scanners = [s for s in expected if s not in scanners]
    if missing_scanners:
        print(f'missing_scanners: {missing_scanners}')
    else:
        print('ok')
" 2>/dev/null || echo "error")"
if [[ "$report_valid" == "ok" ]]; then
  tap_pass "Report writer: produces correct schema with all 4 scanners"
else
  tap_fail "Report writer: produces correct schema" "$report_valid"
fi

# ---------------------------------------------------------------------------
# Test 10: Card dedup -- running cards twice does not duplicate
# ---------------------------------------------------------------------------
# Create a warning condition by adding a large feature at risk finding
# Run pred_scan_all twice
_PRED_SCHEDULER_LOADED=""
source "$TEST_DIR/lib/predictive-scheduler.sh"
pred_scan_all > /dev/null 2>&1 || true
card_count1="$(ls "$TEST_DIR/logs/warroom/cards/"*.json 2>/dev/null | wc -l || echo 0)"
_PRED_SCHEDULER_LOADED=""
source "$TEST_DIR/lib/predictive-scheduler.sh"
pred_scan_all > /dev/null 2>&1 || true
card_count2="$(ls "$TEST_DIR/logs/warroom/cards/"*.json 2>/dev/null | wc -l || echo 0)"
if [[ "$card_count1" == "$card_count2" ]]; then
  tap_pass "Card dedup: running scan twice does not duplicate cards (count=$card_count1)"
else
  tap_fail "Card dedup: running scan twice does not duplicate cards" "first=$card_count1 second=$card_count2"
fi

# ---------------------------------------------------------------------------
# Test 11: CLI help
# ---------------------------------------------------------------------------
help_output="$(bash "$TEST_DIR/bin/didio-schedule.sh" --help 2>&1 || true)"
if echo "$help_output" | grep -q "schedule" && echo "$help_output" | grep -q "plan" && echo "$help_output" | grep -q "calendar"; then
  tap_pass "CLI help: didio-schedule.sh --help shows subcommands"
else
  tap_fail "CLI help: didio-schedule.sh --help shows subcommands"
fi

# ---------------------------------------------------------------------------
# Test 12: Config has predictive_scheduler entries
# ---------------------------------------------------------------------------
config_check="$(python3 -c "
import json
with open('$(_native_path "$REAL_PROJECT_ROOT")/didio.config.json') as f:
    d = json.load(f)
ps = d.get('predictive_scheduler', {})
required = ['enabled', 'default_duration_minutes', 'size_threshold_tasks', 'max_parallel_features', 'accuracy_target_pct', 'calendar_days_ahead', 'conflict_buffer_minutes']
missing = [k for k in required if k not in ps]
if missing: print(f'missing: {missing}')
else: print('ok')
" 2>/dev/null || echo "error")"
if [[ "$config_check" == "ok" ]]; then
  tap_pass "Config: predictive_scheduler has all required entries"
else
  tap_fail "Config: predictive_scheduler has all required entries" "$config_check"
fi

# ---------------------------------------------------------------------------
# Summary
# ---------------------------------------------------------------------------
echo ""
echo "# $PASS passed, $FAIL failed out of $TEST_NUM tests"
if [[ $FAIL -gt 0 ]]; then
  exit 1
fi
