#!/usr/bin/env bash
# F90 -- Agent Telemetry E2E Tests (12 TAP)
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
mkdir -p "$FIXTURE_DIR/logs/telemetry/traces"

# Create minimal config with telemetry enabled
cat > "$FIXTURE_DIR/didio.config.json" <<'JEOF'
{
  "turbo": false,
  "max_parallel": 0,
  "providers": {"claude": {"bin": "claude", "default": true, "enabled": true}},
  "models": {"architect": {"model": "sonnet", "fallback": "haiku"}},
  "telemetry": {
    "enabled": true,
    "retention_days": 7,
    "max_traces": 1000,
    "sampling_rate": 1.0
  }
}
JEOF

# Source the telemetry library
source "$SCRIPT_DIR/lib/telemetry.sh"

echo "=== F90 Agent Telemetry Tests ==="

# --- Test 1: lib/telemetry.sh exists ---
if [[ -f "$SCRIPT_DIR/lib/telemetry.sh" ]]; then
  _pass "T01 lib/telemetry.sh exists"
else
  _fail "T01 lib/telemetry.sh exists"
fi

# --- Test 2: bin/didio-telemetry.sh exists ---
if [[ -f "$SCRIPT_DIR/bin/didio-telemetry.sh" ]]; then
  _pass "T02 bin/didio-telemetry.sh exists"
else
  _fail "T02 bin/didio-telemetry.sh exists"
fi

# --- Test 3: telemetry_start_span creates span, returns span_id ---
TRACE_ID="test-trace-001"
SPAN_ID="$(telemetry_start_span "$TRACE_ID" "architect" 2>/dev/null)"
if [[ -n "$SPAN_ID" && ${#SPAN_ID} -eq 16 ]]; then
  _pass "T03 telemetry_start_span returns 16-char span_id"
else
  _fail "T03 telemetry_start_span returns 16-char span_id (got: '$SPAN_ID')"
fi

# --- Test 4: telemetry_end_span marks span as ended with duration ---
sleep 0.1
END_RESULT="$(telemetry_end_span "$TRACE_ID" "$SPAN_ID" "ok" 2>/dev/null)"
if echo "$END_RESULT" | python3 -c "import json,sys; d=json.load(sys.stdin); assert d['status']=='ok'; assert d['duration_ms']>=0" 2>/dev/null; then
  _pass "T04 telemetry_end_span marks span ended with duration"
else
  _fail "T04 telemetry_end_span marks span ended with duration"
fi

# --- Test 5: telemetry_add_event adds event to span ---
SPAN_ID2="$(telemetry_start_span "$TRACE_ID" "developer" "$SPAN_ID" 2>/dev/null)"
EVENT_RESULT="$(telemetry_add_event "$TRACE_ID" "$SPAN_ID2" "task_started" '{"task":"T01"}' 2>/dev/null)"
if [[ "$EVENT_RESULT" == "ok" ]]; then
  _pass "T05 telemetry_add_event adds event to span"
else
  _fail "T05 telemetry_add_event adds event to span"
fi
telemetry_end_span "$TRACE_ID" "$SPAN_ID2" "ok" >/dev/null 2>&1

# --- Test 6: telemetry_get_trace returns full trace JSON ---
TRACE_JSON="$(telemetry_get_trace "$TRACE_ID" 2>/dev/null)"
if echo "$TRACE_JSON" | python3 -c "
import json, sys
d = json.load(sys.stdin)
assert d['trace_id'] == 'test-trace-001'
assert d['span_count'] >= 2
assert d['event_count'] >= 1
assert len(d['entries']) >= 5
" 2>/dev/null; then
  _pass "T06 telemetry_get_trace returns full trace JSON"
else
  _fail "T06 telemetry_get_trace returns full trace JSON"
fi

# --- Test 7: telemetry_generate_waterfall produces text output ---
WATERFALL="$(telemetry_generate_waterfall "$TRACE_ID" 2>/dev/null)"
if echo "$WATERFALL" | grep -q "Waterfall" && echo "$WATERFALL" | grep -q "architect"; then
  _pass "T07 telemetry_generate_waterfall produces text output"
else
  _fail "T07 telemetry_generate_waterfall produces text output"
fi

# --- Create additional trace data for scanner tests ---
# Create a second trace with known structure for scanner tests
python3 -c "
import json, os, sys
from datetime import datetime, timezone, timedelta

traces_dir = sys.argv[1]
now = datetime.now(timezone.utc)

# Trace 2: multi-span with one error
trace_id = 'test-trace-002'
trace_file = os.path.join(traces_dir, trace_id + '.jsonl')
entries = [
    {'type':'span_start','trace_id':trace_id,'span_id':'span_root_002','parent_span_id':'','name':'pipeline','start_time':(now - timedelta(seconds=5)).strftime('%Y-%m-%dT%H:%M:%SZ'),'attributes':{}},
    {'type':'span_start','trace_id':trace_id,'span_id':'span_arch_002','parent_span_id':'span_root_002','name':'architect','start_time':(now - timedelta(seconds=4)).strftime('%Y-%m-%dT%H:%M:%SZ'),'attributes':{}},
    {'type':'span_end','trace_id':trace_id,'span_id':'span_arch_002','end_time':(now - timedelta(seconds=3)).strftime('%Y-%m-%dT%H:%M:%SZ'),'duration_ms':1000,'status':'ok'},
    {'type':'span_start','trace_id':trace_id,'span_id':'span_dev_002','parent_span_id':'span_root_002','name':'developer','start_time':(now - timedelta(seconds=3)).strftime('%Y-%m-%dT%H:%M:%SZ'),'attributes':{}},
    {'type':'span_end','trace_id':trace_id,'span_id':'span_dev_002','end_time':(now - timedelta(seconds=1)).strftime('%Y-%m-%dT%H:%M:%SZ'),'duration_ms':2000,'status':'error'},
    {'type':'span_end','trace_id':trace_id,'span_id':'span_root_002','end_time':now.strftime('%Y-%m-%dT%H:%M:%SZ'),'duration_ms':5000,'status':'ok'}
]
with open(trace_file, 'w') as f:
    for e in entries:
        f.write(json.dumps(e) + '\n')

# Trace 3: simple trace
trace_id = 'test-trace-003'
trace_file = os.path.join(traces_dir, trace_id + '.jsonl')
entries = [
    {'type':'span_start','trace_id':trace_id,'span_id':'span_root_003','parent_span_id':'','name':'pipeline','start_time':(now - timedelta(seconds=2)).strftime('%Y-%m-%dT%H:%M:%SZ'),'attributes':{}},
    {'type':'span_start','trace_id':trace_id,'span_id':'span_qa_003','parent_span_id':'span_root_003','name':'qa','start_time':(now - timedelta(seconds=1)).strftime('%Y-%m-%dT%H:%M:%SZ'),'attributes':{}},
    {'type':'span_end','trace_id':trace_id,'span_id':'span_qa_003','end_time':now.strftime('%Y-%m-%dT%H:%M:%SZ'),'duration_ms':1000,'status':'ok'},
    {'type':'span_end','trace_id':trace_id,'span_id':'span_root_003','end_time':now.strftime('%Y-%m-%dT%H:%M:%SZ'),'duration_ms':2000,'status':'ok'}
]
with open(trace_file, 'w') as f:
    for e in entries:
        f.write(json.dumps(e) + '\n')
" "$(_native_path "$FIXTURE_DIR/logs/telemetry/traces")"

# --- Test 8: _telemetry_scan_traces reports stats ---
_telemetry_scan_traces
if echo "$_TEL_TRACES_FINDINGS" | python3 -c "
import json, sys
findings = json.load(sys.stdin)
assert len(findings) > 0
m = findings[0].get('metrics', {})
assert m['total_traces'] >= 3
assert m['total_spans'] >= 4
" 2>/dev/null; then
  _pass "T08 _telemetry_scan_traces reports stats"
else
  _fail "T08 _telemetry_scan_traces reports stats"
fi

# --- Test 9: _telemetry_scan_latency computes percentiles ---
_telemetry_scan_latency
if echo "$_TEL_LATENCY_FINDINGS" | python3 -c "
import json, sys
findings = json.load(sys.stdin)
assert len(findings) > 0
# Should have entries for different span names
names = [f.get('span_name','') for f in findings]
assert any('pipeline' in n or 'architect' in n or 'developer' in n for n in names)
# Check metrics exist
for f in findings:
    m = f.get('metrics', {})
    assert 'p50_ms' in m
    assert 'p90_ms' in m
    assert 'p99_ms' in m
" 2>/dev/null; then
  _pass "T09 _telemetry_scan_latency computes percentiles"
else
  _fail "T09 _telemetry_scan_latency computes percentiles"
fi

# --- Test 10: _telemetry_scan_errors finds failed spans ---
_telemetry_scan_errors
if echo "$_TEL_ERRORS_FINDINGS" | python3 -c "
import json, sys
findings = json.load(sys.stdin)
assert len(findings) > 0
# Should have error_summary and at least one failed_span
types = [f.get('type','') for f in findings]
assert 'error_summary' in types
assert 'failed_span' in types
" 2>/dev/null; then
  _pass "T10 _telemetry_scan_errors finds failed spans"
else
  _fail "T10 _telemetry_scan_errors finds failed spans"
fi

# --- Test 11: _telemetry_scan_critical_path finds longest path ---
_telemetry_scan_critical_path
if echo "$_TEL_CRITICAL_PATH_FINDINGS" | python3 -c "
import json, sys
findings = json.load(sys.stdin)
assert len(findings) > 0
# Check a critical path was found
for f in findings:
    if f.get('type') == 'critical_path':
        assert f.get('total_ms', 0) > 0
        assert len(f.get('path', [])) >= 2
        break
else:
    raise AssertionError('No critical_path finding')
" 2>/dev/null; then
  _pass "T11 _telemetry_scan_critical_path finds longest path"
else
  _fail "T11 _telemetry_scan_critical_path finds longest path"
fi

# --- Test 12: Config validation accepts telemetry key ---
source "$SCRIPT_DIR/lib/validate-config.sh"
if validate_config "$FIXTURE_DIR/didio.config.json" 2>/dev/null; then
  _pass "T12 Config validation accepts telemetry key"
else
  _fail "T12 Config validation accepts telemetry key"
fi

echo ""
echo "TAP: $PASS/$TOTAL passed, $FAIL failed"
[[ $FAIL -eq 0 ]] && exit 0 || exit 1
