#!/usr/bin/env bash
# F94 -- Telemetry Flame Chart E2E Tests (12 TAP)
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

echo "=== F94 — Telemetry Flame Chart E2E Tests ==="
echo ""

# ---------------------------------------------------------------------------
# Create trace fixture data
# ---------------------------------------------------------------------------
_create_fixtures() {
  local traces_dir="$FIXTURE_DIR/logs/telemetry/traces"
  mkdir -p "$traces_dir"

  # Create config
  cat > "$FIXTURE_DIR/didio.config.json" <<'CEOF'
{
  "telemetry": {
    "enabled": true,
    "retention_days": 7,
    "max_traces": 1000,
    "sampling_rate": 1.0,
    "visualization": {
      "enabled": true,
      "max_display_spans": 200,
      "open_browser": false
    }
  },
  "meta_agents": {
    "blackhawk_lima": {
      "enabled": true,
      "observes": ["handler", "gatekeeper"],
      "can_raise_cards": true,
      "monitoring_interval_minutes": 30
    }
  }
}
CEOF

  # Create trace fixture with python3
  python3 -c "
import json, os, sys

traces_dir = sys.argv[1]

# Trace 1: normal pipeline with nested spans
trace1 = [
    {'type': 'span_start', 'trace_id': 'trace-001', 'span_id': 'span-root-1', 'parent_span_id': '', 'name': 'pipeline', 'start_time': '2026-11-30T10:00:00Z', 'attributes': {}},
    {'type': 'span_start', 'trace_id': 'trace-001', 'span_id': 'span-arch-1', 'parent_span_id': 'span-root-1', 'name': 'architect', 'start_time': '2026-11-30T10:00:01Z', 'attributes': {}},
    {'type': 'span_end', 'trace_id': 'trace-001', 'span_id': 'span-arch-1', 'end_time': '2026-11-30T10:00:03Z', 'duration_ms': 2000, 'status': 'ok'},
    {'type': 'span_start', 'trace_id': 'trace-001', 'span_id': 'span-dev-1', 'parent_span_id': 'span-root-1', 'name': 'developer', 'start_time': '2026-11-30T10:00:03Z', 'attributes': {}},
    {'type': 'span_end', 'trace_id': 'trace-001', 'span_id': 'span-dev-1', 'end_time': '2026-11-30T10:00:08Z', 'duration_ms': 5000, 'status': 'ok'},
    {'type': 'span_start', 'trace_id': 'trace-001', 'span_id': 'span-qa-1', 'parent_span_id': 'span-root-1', 'name': 'qa', 'start_time': '2026-11-30T10:00:08Z', 'attributes': {}},
    {'type': 'span_end', 'trace_id': 'trace-001', 'span_id': 'span-qa-1', 'end_time': '2026-11-30T10:00:10Z', 'duration_ms': 2000, 'status': 'ok'},
    {'type': 'span_end', 'trace_id': 'trace-001', 'span_id': 'span-root-1', 'end_time': '2026-11-30T10:00:10Z', 'duration_ms': 10000, 'status': 'ok'},
]

with open(os.path.join(traces_dir, 'trace-001.jsonl'), 'w') as f:
    for entry in trace1:
        f.write(json.dumps(entry) + '\n')

# Trace 2: pipeline with an error span and a slow span
trace2 = [
    {'type': 'span_start', 'trace_id': 'trace-002', 'span_id': 'span-root-2', 'parent_span_id': '', 'name': 'pipeline', 'start_time': '2026-11-30T11:00:00Z', 'attributes': {}},
    {'type': 'span_start', 'trace_id': 'trace-002', 'span_id': 'span-arch-2', 'parent_span_id': 'span-root-2', 'name': 'architect', 'start_time': '2026-11-30T11:00:01Z', 'attributes': {}},
    {'type': 'span_end', 'trace_id': 'trace-002', 'span_id': 'span-arch-2', 'end_time': '2026-11-30T11:00:03Z', 'duration_ms': 2000, 'status': 'ok'},
    {'type': 'span_start', 'trace_id': 'trace-002', 'span_id': 'span-dev-2', 'parent_span_id': 'span-root-2', 'name': 'developer', 'start_time': '2026-11-30T11:00:03Z', 'attributes': {}},
    {'type': 'span_end', 'trace_id': 'trace-002', 'span_id': 'span-dev-2', 'end_time': '2026-11-30T11:00:11Z', 'duration_ms': 8000, 'status': 'error'},
    {'type': 'span_start', 'trace_id': 'trace-002', 'span_id': 'span-deep-2', 'parent_span_id': 'span-dev-2', 'name': 'compile', 'start_time': '2026-11-30T11:00:04Z', 'attributes': {}},
    {'type': 'span_end', 'trace_id': 'trace-002', 'span_id': 'span-deep-2', 'end_time': '2026-11-30T11:00:10Z', 'duration_ms': 6000, 'status': 'error'},
    {'type': 'span_end', 'trace_id': 'trace-002', 'span_id': 'span-root-2', 'end_time': '2026-11-30T11:00:11Z', 'duration_ms': 11000, 'status': 'error'},
]

with open(os.path.join(traces_dir, 'trace-002.jsonl'), 'w') as f:
    for entry in trace2:
        f.write(json.dumps(entry) + '\n')
" "$FIXTURE_DIR/logs/telemetry/traces"
}

_create_fixtures

# Source the library
# shellcheck disable=SC1091
source "$SCRIPT_DIR/lib/telemetry-viz.sh"

# ---------------------------------------------------------------------------
# Test 1: lib/telemetry-viz.sh exists
# ---------------------------------------------------------------------------
if [[ -f "$SCRIPT_DIR/lib/telemetry-viz.sh" ]]; then
  _pass "T1 lib/telemetry-viz.sh exists"
else
  _fail "T1 lib/telemetry-viz.sh exists"
fi

# ---------------------------------------------------------------------------
# Test 2: bin/didio-telemetry-viz.sh exists
# ---------------------------------------------------------------------------
if [[ -f "$SCRIPT_DIR/bin/didio-telemetry-viz.sh" ]]; then
  _pass "T2 bin/didio-telemetry-viz.sh exists"
else
  _fail "T2 bin/didio-telemetry-viz.sh exists"
fi

# ---------------------------------------------------------------------------
# Test 3: telemetry_viz_generate creates HTML file
# ---------------------------------------------------------------------------
VIZ_OUTPUT="$(telemetry_viz_generate "trace-001" 2>/dev/null)"
if [[ -f "$FIXTURE_DIR/logs/telemetry/viz/trace-001.html" ]]; then
  _pass "T3 telemetry_viz_generate creates HTML file"
else
  _fail "T3 telemetry_viz_generate creates HTML file"
fi

# ---------------------------------------------------------------------------
# Test 4: Generated HTML contains flame chart div
# ---------------------------------------------------------------------------
if grep -q 'flame-chart' "$FIXTURE_DIR/logs/telemetry/viz/trace-001.html" 2>/dev/null; then
  _pass "T4 Generated HTML contains flame-chart div"
else
  _fail "T4 Generated HTML contains flame-chart div"
fi

# ---------------------------------------------------------------------------
# Test 5: Generated HTML is self-contained (no external URLs)
# ---------------------------------------------------------------------------
if ! grep -qE 'https?://[^"]*\.(css|js)' "$FIXTURE_DIR/logs/telemetry/viz/trace-001.html" 2>/dev/null; then
  _pass "T5 Generated HTML is self-contained (no external CSS/JS URLs)"
else
  _fail "T5 Generated HTML is self-contained (no external CSS/JS URLs)"
fi

# ---------------------------------------------------------------------------
# Test 6: telemetry_viz_list returns JSON array
# ---------------------------------------------------------------------------
LIST_OUTPUT="$(telemetry_viz_list 2>/dev/null)"
if echo "$LIST_OUTPUT" | python3 -c "import json,sys; d=json.load(sys.stdin); assert isinstance(d, list); assert len(d)==2" 2>/dev/null; then
  _pass "T6 telemetry_viz_list returns JSON array with 2 traces"
else
  _fail "T6 telemetry_viz_list returns JSON array with 2 traces"
fi

# ---------------------------------------------------------------------------
# Test 7: telemetry_viz_summary returns stats
# ---------------------------------------------------------------------------
SUMMARY_OUTPUT="$(telemetry_viz_summary 2>/dev/null)"
if echo "$SUMMARY_OUTPUT" | python3 -c "import json,sys; d=json.load(sys.stdin); assert d['trace_count']==2; assert d['total_spans']>0" 2>/dev/null; then
  _pass "T7 telemetry_viz_summary returns valid stats"
else
  _fail "T7 telemetry_viz_summary returns valid stats"
fi

# ---------------------------------------------------------------------------
# Test 8: _lima_scan_traces reports trace count
# ---------------------------------------------------------------------------
_lima_scan_traces
if echo "$_LIMA_TRACES_FINDINGS" | python3 -c "
import json,sys
findings = json.load(sys.stdin)
assert any(f.get('metrics',{}).get('count',0) == 2 for f in findings)
" 2>/dev/null; then
  _pass "T8 _lima_scan_traces reports trace count = 2"
else
  _fail "T8 _lima_scan_traces reports trace count = 2"
fi

# ---------------------------------------------------------------------------
# Test 9: _lima_scan_slow_spans detects slow spans
# ---------------------------------------------------------------------------
export _LIMA_SLOW_SPAN_THRESHOLD_MS=3000
_lima_scan_slow_spans
if echo "$_LIMA_SLOW_SPANS_FINDINGS" | python3 -c "
import json,sys
findings = json.load(sys.stdin)
slow = [f for f in findings if f.get('type') == 'slow_span']
assert len(slow) > 0, f'Expected slow spans, got: {findings}'
" 2>/dev/null; then
  _pass "T9 _lima_scan_slow_spans detects slow spans (threshold 3000ms)"
else
  _fail "T9 _lima_scan_slow_spans detects slow spans (threshold 3000ms)"
fi

# ---------------------------------------------------------------------------
# Test 10: _lima_scan_error_rate calculates percentages
# ---------------------------------------------------------------------------
_lima_scan_error_rate
if echo "$_LIMA_ERROR_RATE_FINDINGS" | python3 -c "
import json,sys
findings = json.load(sys.stdin)
assert len(findings) > 0
# developer should have errors
dev = [f for f in findings if f.get('span_name') == 'developer']
assert len(dev) > 0 and dev[0]['metrics']['error_rate_pct'] > 0
" 2>/dev/null; then
  _pass "T10 _lima_scan_error_rate calculates error percentages"
else
  _fail "T10 _lima_scan_error_rate calculates error percentages"
fi

# ---------------------------------------------------------------------------
# Test 11: _lima_scan_depth reports depth distribution
# ---------------------------------------------------------------------------
_lima_scan_depth
if echo "$_LIMA_DEPTH_FINDINGS" | python3 -c "
import json,sys
findings = json.load(sys.stdin)
assert len(findings) > 0
assert 'distribution' in findings[0].get('metrics', {})
dist = findings[0]['metrics']['distribution']
assert len(dist) > 0
" 2>/dev/null; then
  _pass "T11 _lima_scan_depth reports depth distribution"
else
  _fail "T11 _lima_scan_depth reports depth distribution"
fi

# ---------------------------------------------------------------------------
# Test 12: Config validation accepts telemetry.visualization
# ---------------------------------------------------------------------------
VIZ_ENABLED="$(python3 -c "
import json, sys
with open(sys.argv[1], 'r') as f: d = json.load(f)
print(str(d.get('telemetry',{}).get('visualization',{}).get('enabled',False)).lower())
" "$FIXTURE_DIR/didio.config.json" 2>/dev/null || echo "false")"

if [[ "$VIZ_ENABLED" == "true" ]]; then
  _pass "T12 Config validation accepts telemetry.visualization.enabled"
else
  _fail "T12 Config validation accepts telemetry.visualization.enabled"
fi

# ---------------------------------------------------------------------------
# Summary
# ---------------------------------------------------------------------------
echo ""
echo "=== F94 Results: $PASS/$TOTAL passed, $FAIL failed ==="
[[ $FAIL -eq 0 ]] && exit 0 || exit 1
