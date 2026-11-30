#!/usr/bin/env bash
# F104 — Telemetry & Analytics View — TAP tests
# Tests: 12
set -euo pipefail
cd "$(dirname "$0")/.."
PROJECT_ROOT="$(pwd)"

echo "TAP version 13"
echo "1..12"

PASS=0; FAIL=0
ok(){ PASS=$((PASS+1)); echo "ok $((PASS+FAIL)) - $1"; }
fail(){ FAIL=$((FAIL+1)); echo "not ok $((PASS+FAIL)) - $1"; }

# --- Setup: create test fixtures ---
mkdir -p "$PROJECT_ROOT/logs/telemetry/traces"
cat > "$PROJECT_ROOT/logs/telemetry/traces/test-trace-001.jsonl" <<'TRACE'
{"type":"span_start","trace_id":"test-trace-001","span_id":"span-001","parent_span_id":null,"name":"pipeline","start_time":1732968000.0,"timestamp":1732968000.0}
{"type":"span_start","trace_id":"test-trace-001","span_id":"span-002","parent_span_id":"span-001","name":"architect","start_time":1732968001.0,"timestamp":1732968001.0}
{"type":"span_end","trace_id":"test-trace-001","span_id":"span-002","end_time":1732968005.0,"duration_ms":4000,"status":"ok"}
{"type":"span_start","trace_id":"test-trace-001","span_id":"span-003","parent_span_id":"span-001","name":"developer","start_time":1732968005.0,"timestamp":1732968005.0}
{"type":"span_end","trace_id":"test-trace-001","span_id":"span-003","end_time":1732968015.0,"duration_ms":10000,"status":"ok"}
{"type":"span_start","trace_id":"test-trace-001","span_id":"span-004","parent_span_id":"span-001","name":"qa","start_time":1732968015.0,"timestamp":1732968015.0}
{"type":"span_end","trace_id":"test-trace-001","span_id":"span-004","end_time":1732968020.0,"duration_ms":5000,"status":"error"}
{"type":"span_end","trace_id":"test-trace-001","span_id":"span-001","end_time":1732968020.0,"duration_ms":20000,"status":"ok"}
TRACE

cat > "$PROJECT_ROOT/logs/agents/india-report-20261130-120000.json" <<'INDIA'
{
  "report_id": "india-20261130-120000",
  "generated_at": "2026-11-30T12:00:00Z",
  "velocity": {
    "windows": [
      {"window": "7d", "label": "7 days", "count": 5},
      {"window": "14d", "label": "14 days", "count": 12},
      {"window": "30d", "label": "30 days", "count": 28}
    ]
  },
  "bottlenecks": {
    "stages": [
      {"name": "Architect", "avg_duration_ms": 15000, "is_bottleneck": false},
      {"name": "Developer", "avg_duration_ms": 85000, "is_bottleneck": true},
      {"name": "TechLead", "avg_duration_ms": 12000, "is_bottleneck": false},
      {"name": "QA", "avg_duration_ms": 45000, "is_bottleneck": false}
    ]
  },
  "trends": {
    "points": [
      {"label": "W1", "cycle_time_hours": 4.2},
      {"label": "W2", "cycle_time_hours": 3.8},
      {"label": "W3", "cycle_time_hours": 3.1},
      {"label": "W4", "cycle_time_hours": 2.5},
      {"label": "W5", "cycle_time_hours": 2.1}
    ]
  }
}
INDIA

# --- Start server ---
PORT=18104
export DIDIO_PROJECT_ROOT="$PROJECT_ROOT"
python3 bin/didio-board-server.py --port "$PORT" --no-open &
SERVER_PID=$!
cleanup(){ kill "$SERVER_PID" 2>/dev/null || true; }
trap cleanup EXIT

# Wait for server
for i in $(seq 1 30); do
  if curl -s "http://localhost:$PORT/api/views" >/dev/null 2>&1; then break; fi
  sleep 0.3
done

BASE="http://localhost:$PORT"

# --- Test 1: Server starts ---
if curl -sf "$BASE/api/views" >/dev/null 2>&1; then
  ok "Server starts and responds"
else
  fail "Server starts and responds"
fi

# --- Test 2: GET /api/telemetry/traces returns JSON with traces array ---
TRACES_RESP=$(curl -sf "$BASE/api/telemetry/traces" 2>&1)
if echo "$TRACES_RESP" | python3 -c "import sys,json; d=json.load(sys.stdin); assert isinstance(d['traces'], list)" 2>/dev/null; then
  ok "GET /api/telemetry/traces returns traces array"
else
  fail "GET /api/telemetry/traces returns traces array"
fi

# --- Test 3: GET /api/telemetry/trace/test-trace-001 returns spans ---
TRACE_RESP=$(curl -sf "$BASE/api/telemetry/trace/test-trace-001" 2>&1)
if echo "$TRACE_RESP" | python3 -c "import sys,json; d=json.load(sys.stdin); assert len(d['spans']) > 0" 2>/dev/null; then
  ok "GET /api/telemetry/trace/test-trace-001 returns spans"
else
  fail "GET /api/telemetry/trace/test-trace-001 returns spans"
fi

# --- Test 4: Spans have trace_id, span_id, name, duration_ms ---
if echo "$TRACE_RESP" | python3 -c "
import sys, json
d = json.load(sys.stdin)
for s in d['spans']:
    assert 'trace_id' in s, 'missing trace_id'
    assert 'span_id' in s, 'missing span_id'
    assert 'name' in s, 'missing name'
# duration_ms is on completed spans (those with span_end)
completed = [s for s in d['spans'] if 'duration_ms' in s]
assert len(completed) >= 3, f'expected >=3 completed spans, got {len(completed)}'
" 2>/dev/null; then
  ok "Spans have trace_id, span_id, name, duration_ms"
else
  fail "Spans have trace_id, span_id, name, duration_ms"
fi

# --- Test 5: GET /api/telemetry/trace/nonexistent returns 404 ---
HTTP_CODE=$(curl -s -o /dev/null -w "%{http_code}" "$BASE/api/telemetry/trace/nonexistent-trace-xyz" 2>&1)
if [ "$HTTP_CODE" = "404" ]; then
  ok "GET /api/telemetry/trace/nonexistent returns 404"
else
  fail "GET /api/telemetry/trace/nonexistent returns 404 (got $HTTP_CODE)"
fi

# --- Test 6: GET /api/analytics/velocity returns velocity data ---
VEL_RESP=$(curl -sf "$BASE/api/analytics/velocity" 2>&1)
if echo "$VEL_RESP" | python3 -c "import sys,json; d=json.load(sys.stdin); assert d['velocity'] is not None; assert len(d['velocity']['windows']) == 3" 2>/dev/null; then
  ok "GET /api/analytics/velocity returns velocity data"
else
  fail "GET /api/analytics/velocity returns velocity data"
fi

# --- Test 7: GET /api/analytics/bottlenecks returns bottleneck data ---
BOT_RESP=$(curl -sf "$BASE/api/analytics/bottlenecks" 2>&1)
if echo "$BOT_RESP" | python3 -c "import sys,json; d=json.load(sys.stdin); assert d['bottlenecks'] is not None; assert len(d['bottlenecks']['stages']) >= 1" 2>/dev/null; then
  ok "GET /api/analytics/bottlenecks returns bottleneck data"
else
  fail "GET /api/analytics/bottlenecks returns bottleneck data"
fi

# --- Test 8: GET /api/analytics/trends returns trend data ---
TRE_RESP=$(curl -sf "$BASE/api/analytics/trends" 2>&1)
if echo "$TRE_RESP" | python3 -c "import sys,json; d=json.load(sys.stdin); assert d['trends'] is not None; assert len(d['trends']['points']) >= 1" 2>/dev/null; then
  ok "GET /api/analytics/trends returns trend data"
else
  fail "GET /api/analytics/trends returns trend data"
fi

# --- Test 9: Dashboard HTML contains telemetry view with flame chart ---
DASH_TMP="$PROJECT_ROOT/logs/.f104-dash-test.html"
curl -s "$BASE/" -o "$DASH_TMP"
if grep -q 'data-view="telemetry"' "$DASH_TMP" && grep -q 'flame-chart' "$DASH_TMP"; then
  ok "Dashboard contains telemetry view with flame chart"
else
  fail "Dashboard contains telemetry view with flame chart"
fi

# --- Test 10: Dashboard HTML contains analytics sub-tab ---
if grep -q 'telemetry-analytics' "$DASH_TMP" && grep -q 'switchTelemetryTab' "$DASH_TMP"; then
  ok "Dashboard contains analytics sub-tab"
else
  fail "Dashboard contains analytics sub-tab"
fi

# --- Test 11: Canvas element present for flame chart ---
if grep -q 'flame-canvas' "$DASH_TMP"; then
  ok "Canvas element present for flame chart"
else
  fail "Canvas element present for flame chart"
fi
rm -f "$DASH_TMP"

# --- Test 12: Existing APIs still work (regression) ---
REG_OK=true
for endpoint in /api/views /api/warroom /api/pipelines /api/features /api/config; do
  CODE=$(curl -s -o /dev/null -w "%{http_code}" "$BASE$endpoint" 2>&1)
  if [ "$CODE" != "200" ]; then REG_OK=false; break; fi
done
if $REG_OK; then
  ok "All existing APIs still work (regression)"
else
  fail "All existing APIs still work (regression)"
fi

echo ""
echo "# Tests: $((PASS+FAIL)), Pass: $PASS, Fail: $FAIL"
[ "$FAIL" -eq 0 ] && exit 0 || exit 1
