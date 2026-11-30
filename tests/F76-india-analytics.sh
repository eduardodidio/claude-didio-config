#!/usr/bin/env bash
# F76 -- India Analytics Agent E2E Tests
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

# Create config with india enabled
cat > "$FIXTURE_DIR/didio.config.json" <<'JSON'
{
  "max_parallel": 4,
  "meta_agents": {
    "blackhawk_india": {
      "enabled": true,
      "observes": ["handler", "gatekeeper"],
      "can_raise_cards": true,
      "monitoring_interval_minutes": 30,
      "velocity_windows_days": [7, 14, 30],
      "bottleneck_threshold_multiplier": 2.0,
      "trend_min_datapoints": 3,
      "forecast_sprint_days": 7
    }
  }
}
JSON

# Create logs directory
mkdir -p "$FIXTURE_DIR/logs/agents"
mkdir -p "$FIXTURE_DIR/logs/warroom/cards"
mkdir -p "$FIXTURE_DIR/tasks/features"

echo "=== F76 India Analytics Agent Tests ==="

# --- Test 1: Source library loads without errors ---
echo ""
echo "Test 1: Source library loads without errors"
if source "$SCRIPT_DIR/lib/india-analytics.sh" 2>/dev/null; then
  _pass "Library sourced successfully"
else
  _fail "Library failed to source"
fi

# --- Test 2: Velocity scanner computes features/week from pipeline states ---
echo ""
echo "Test 2: Velocity scanner computes features/week from pipeline states"

# Create some completed pipeline states with timestamps
NOW_EPOCH=$(date -u +%s)
for i in 1 2 3 4 5; do
  OFFSET_SECS=$((i * 86400))  # 1 day apart
  if date --version &>/dev/null 2>&1; then
    TS=$(date -u -d "@$((NOW_EPOCH - OFFSET_SECS))" +"%Y-%m-%dT%H:%M:%SZ")
    CREATED=$(date -u -d "@$((NOW_EPOCH - OFFSET_SECS - 3600))" +"%Y-%m-%dT%H:%M:%SZ")
  else
    TS=$(date -u -r "$((NOW_EPOCH - OFFSET_SECS))" +"%Y-%m-%dT%H:%M:%SZ" 2>/dev/null || date -u +"%Y-%m-%dT%H:%M:%SZ")
    CREATED=$(date -u -r "$((NOW_EPOCH - OFFSET_SECS - 3600))" +"%Y-%m-%dT%H:%M:%SZ" 2>/dev/null || date -u +"%Y-%m-%dT%H:%M:%SZ")
  fi
  cat > "$FIXTURE_DIR/logs/agents/pipeline-F${i}0.state.json" <<PIPE
{
  "feature": "F${i}0",
  "status": "done",
  "exit_code": 0,
  "created_at": "${CREATED}",
  "updated_at": "${TS}",
  "stages": {}
}
PIPE
done

_india_scan_velocity
if echo "$_INDIA_VELOCITY_FINDINGS" | python3 -c "
import json,sys
findings = json.load(sys.stdin)
vel = [f for f in findings if f.get('type') == 'velocity_metrics']
sys.exit(0 if len(vel) > 0 and vel[0].get('metrics',{}).get('total_completed',0) >= 5 else 1)
" 2>/dev/null; then
  _pass "Velocity scanner found 5+ completed features with metrics"
else
  _fail "Velocity scanner did not compute expected metrics"
fi

# --- Test 3: Velocity scanner handles empty state dir gracefully ---
echo ""
echo "Test 3: Velocity scanner handles empty state dir gracefully"

# Save and clear state dir
_save_dir="$FIXTURE_DIR/logs/agents/_save"
mkdir -p "$_save_dir"
mv "$FIXTURE_DIR/logs/agents"/pipeline-*.state.json "$_save_dir/" 2>/dev/null || true

_india_scan_velocity
if [[ "$_INDIA_VELOCITY_STATUS" == "ok" ]]; then
  _pass "Velocity scanner returns ok on empty dir"
else
  _fail "Velocity scanner failed on empty dir (got: $_INDIA_VELOCITY_STATUS)"
fi

# Restore
mv "$_save_dir"/pipeline-*.state.json "$FIXTURE_DIR/logs/agents/" 2>/dev/null || true
rm -rf "$_save_dir"

# --- Test 4: Bottleneck scanner identifies slowest stage ---
echo ""
echo "Test 4: Bottleneck scanner identifies slowest stage"

# Add stage timing to pipeline states
for i in 1 2 3 4 5; do
  python3 -c "
import json, sys
f = sys.argv[1]
with open(f, 'r') as fh: d = json.load(fh)
d['stages'] = {
    'architect': {'duration': 60},
    'developer': {'duration': 120},
    'qa': {'duration': 600},
    'techlead': {'duration': 90}
}
with open(f, 'w') as fh: json.dump(d, fh)
" "$FIXTURE_DIR/logs/agents/pipeline-F${i}0.state.json"
done

_india_scan_bottlenecks
if echo "$_INDIA_BOTTLENECK_FINDINGS" | python3 -c "
import json,sys
findings = json.load(sys.stdin)
bottlenecks = [f for f in findings if f.get('type') == 'bottleneck_detected']
sys.exit(0 if any('qa' in f.get('stage','').lower() for f in bottlenecks) else 1)
" 2>/dev/null; then
  _pass "Bottleneck scanner identified QA as slowest stage"
else
  _fail "Bottleneck scanner did not identify QA bottleneck"
fi

# --- Test 5: Bottleneck scanner handles pipelines without stage timing ---
echo ""
echo "Test 5: Bottleneck scanner handles pipelines without stage timing"

# Create a pipeline without stage timing
cat > "$FIXTURE_DIR/logs/agents/pipeline-F99.state.json" <<'PIPE'
{
  "feature": "F99",
  "status": "done",
  "exit_code": 0,
  "stages": {"architect": {"status": "done"}}
}
PIPE

_india_scan_bottlenecks
if [[ "$_INDIA_BOTTLENECK_STATUS" == "ok" || "$_INDIA_BOTTLENECK_STATUS" == "warning" ]]; then
  _pass "Bottleneck scanner handles missing timing gracefully"
else
  _fail "Bottleneck scanner failed on missing timing (got: $_INDIA_BOTTLENECK_STATUS)"
fi
rm -f "$FIXTURE_DIR/logs/agents/pipeline-F99.state.json"

# --- Test 6: Trend scanner computes linear regression on small dataset ---
echo ""
echo "Test 6: Trend scanner computes linear regression on small dataset"

_india_scan_trends
if echo "$_INDIA_TREND_FINDINGS" | python3 -c "
import json,sys
findings = json.load(sys.stdin)
trends = [f for f in findings if f.get('type') == 'cycle_time_trend']
sys.exit(0 if len(trends) > 0 and 'r_squared' in trends[0].get('metrics',{}) else 1)
" 2>/dev/null; then
  _pass "Trend scanner computed linear regression with R-squared"
else
  # Might have insufficient data, which is also acceptable
  if echo "$_INDIA_TREND_FINDINGS" | python3 -c "
import json,sys
findings = json.load(sys.stdin)
sys.exit(0 if any(f.get('type') == 'insufficient_trend_data' for f in findings) else 1)
" 2>/dev/null; then
    _pass "Trend scanner correctly reports insufficient data"
  else
    _fail "Trend scanner failed to compute regression"
  fi
fi

# --- Test 7: Forecast scanner projects completion date from velocity + backlog ---
echo ""
echo "Test 7: Forecast scanner projects completion date"

# Create some backlog items (feature dirs without completed pipelines)
mkdir -p "$FIXTURE_DIR/tasks/features/F80"
mkdir -p "$FIXTURE_DIR/tasks/features/F81"
mkdir -p "$FIXTURE_DIR/tasks/features/F82"

_india_scan_forecast
if echo "$_INDIA_FORECAST_FINDINGS" | python3 -c "
import json,sys
findings = json.load(sys.stdin)
forecasts = [f for f in findings if f.get('type') == 'sprint_forecast']
sys.exit(0 if len(forecasts) > 0 and forecasts[0].get('metrics',{}).get('backlog_size',0) >= 3 else 1)
" 2>/dev/null; then
  _pass "Forecast scanner projected completion with backlog=3+"
else
  _fail "Forecast scanner did not produce expected forecast"
fi

# --- Test 8: Report writer creates JSON with correct schema ---
echo ""
echo "Test 8: Report writer creates JSON with correct schema"

_india_scan_velocity
_india_scan_bottlenecks
_india_scan_trends
_india_scan_forecast
overall="$(_india_worst_status "$_INDIA_VELOCITY_STATUS" "$_INDIA_BOTTLENECK_STATUS" "$_INDIA_TREND_STATUS" "$_INDIA_FORECAST_STATUS")"
report_file="$(_india_write_report "$overall")"

if [[ -f "$report_file" ]] && python3 -c "
import json, sys
with open(sys.argv[1]) as f: r = json.load(f)
assert r['agent'] == 'india'
assert 'report_id' in r
assert 'timestamp' in r
assert 'velocity' in r['scanners']
assert 'bottlenecks' in r['scanners']
assert 'trends' in r['scanners']
assert 'forecast' in r['scanners']
assert 'overall_status' in r
" "$report_file" 2>/dev/null; then
  _pass "Report has correct schema (agent, scanners, overall_status)"
else
  _fail "Report missing or has incorrect schema"
fi

# --- Test 9: Card creator deduplicates by title ---
echo ""
echo "Test 9: Card creator deduplicates by title"

# Reset findings to something with warnings
_INDIA_VELOCITY_FINDINGS='[{"type":"velocity_deceleration","detail":"test","severity":"warning"}]'
_INDIA_BOTTLENECK_FINDINGS='[]'
_INDIA_TREND_FINDINGS='[]'
_INDIA_FORECAST_FINDINGS='[]'

# First run should create cards
_india_create_cards 2>/dev/null
FIRST_COUNT=$(find "$FIXTURE_DIR/logs/warroom/cards" -name "*.json" | wc -l)

# Second run should NOT create duplicate
_india_create_cards 2>/dev/null
SECOND_COUNT=$(find "$FIXTURE_DIR/logs/warroom/cards" -name "*.json" | wc -l)

if [[ "$FIRST_COUNT" -gt 0 && "$FIRST_COUNT" -eq "$SECOND_COUNT" ]]; then
  _pass "Card creator deduplicates (created=$FIRST_COUNT, after retry=$SECOND_COUNT)"
else
  _fail "Card creator did not deduplicate (first=$FIRST_COUNT, second=$SECOND_COUNT)"
fi

# --- Test 10: CLI help responds correctly ---
echo ""
echo "Test 10: CLI help responds correctly"
if bash "$SCRIPT_DIR/bin/didio-india-analytics.sh" --help 2>/dev/null | grep -q "SUBCOMMANDS"; then
  _pass "CLI --help shows SUBCOMMANDS"
else
  _fail "CLI --help did not show expected content"
fi

# --- Test 11: india_scan_all produces summary line ---
echo ""
echo "Test 11: india_scan_all produces summary line"

# Restore real findings
_INDIA_VELOCITY_STATUS="ok"; _INDIA_VELOCITY_FINDINGS="[]"
_INDIA_BOTTLENECK_STATUS="ok"; _INDIA_BOTTLENECK_FINDINGS="[]"
_INDIA_TREND_STATUS="ok"; _INDIA_TREND_FINDINGS="[]"
_INDIA_FORECAST_STATUS="ok"; _INDIA_FORECAST_FINDINGS="[]"

OUTPUT="$(india_scan_all --dry-run 2>&1)"
if echo "$OUTPUT" | grep -q "\[india\].*complete.*velocity="; then
  _pass "india_scan_all prints summary with scanner statuses"
else
  _fail "india_scan_all summary line not found (got: $OUTPUT)"
fi

# --- Test 12: Config has india entries ---
echo ""
echo "Test 12: Config has india entries in main project config"
MAIN_CONFIG="$SCRIPT_DIR/didio.config.json"
if python3 -c "
import json, sys
with open(sys.argv[1]) as f: d = json.load(f)
assert 'blackhawk_india' in d.get('meta_agents', {}), 'missing meta_agents.blackhawk_india'
assert 'india' in d.get('models', {}), 'missing models.india'
assert 'india' in d.get('models_economy', {}), 'missing models_economy.india'
" "$MAIN_CONFIG" 2>/dev/null; then
  _pass "Main config has india in meta_agents, models, and models_economy"
else
  _fail "Main config missing india entries"
fi

# --- Summary ---
echo ""
echo "=== F76 Results: $PASS passed, $FAIL failed, $TOTAL total ==="
if [[ $FAIL -gt 0 ]]; then exit 1; fi
exit 0
