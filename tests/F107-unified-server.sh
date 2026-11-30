#!/usr/bin/env bash
# F107 -- Unified Dashboard Server E2E Tests (12 TAP)
set -euo pipefail
cd "$(dirname "$0")/.."
PROJECT_ROOT="$(pwd)"

echo "TAP version 13"
echo "1..12"

PASS=0; FAIL=0
ok(){ PASS=$((PASS+1)); echo "ok $((PASS+FAIL)) - $1"; }
fail(){ FAIL=$((FAIL+1)); echo "not ok $((PASS+FAIL)) - $1"; }

# --- Setup: create test fixtures ---
mkdir -p "$PROJECT_ROOT/logs/warroom/cards"
mkdir -p "$PROJECT_ROOT/logs/agents"
mkdir -p "$PROJECT_ROOT/logs/telemetry/traces"
mkdir -p "$PROJECT_ROOT/logs/approvals"

cat > "$PROJECT_ROOT/logs/warroom/cards/WR-20261130-001.json" <<'CARD'
{"card_id":"WR-20261130-001","title":"Test card","status":"incoming","created_at":"2026-11-30T12:00:00Z"}
CARD

cat > "$PROJECT_ROOT/logs/agents/pipeline-F99.state.json" <<'PIPE'
{"feature":"F99","status":"done","updated_at":"2026-11-30T12:00:00Z"}
PIPE

cat > "$PROJECT_ROOT/logs/agents/mike-report-20261130-120000.json" <<'MIKE'
{"report_id":"mike-20261130-120000","total_cost":10.00,"scanners":{}}
MIKE

cat > "$PROJECT_ROOT/logs/approvals/AC-001.json" <<'APPR'
{"chain_id":"AC-001","status":"active","steps":[{"name":"Step1","status":"pending"}]}
APPR

printf '{"type":"span_start","span_id":"s1","trace_id":"t1"}\n' \
  > "$PROJECT_ROOT/logs/telemetry/traces/test-trace-001.jsonl"

# --- Start server (capture stderr for banner test) ---
PORT=$((RANDOM % 10000 + 20000))
export DIDIO_PROJECT_ROOT="$PROJECT_ROOT"
BANNER_LOG=$(mktemp)
python3 bin/didio-board-server.py --port "$PORT" --no-open 2>"$BANNER_LOG" &
SERVER_PID=$!
cleanup(){ kill "$SERVER_PID" 2>/dev/null || true; rm -f "$BANNER_LOG"; }
trap cleanup EXIT

# Wait for server
for i in $(seq 1 30); do
  if curl -s "http://localhost:$PORT/api/views" >/dev/null 2>&1; then break; fi
  sleep 0.3
done

BASE="http://localhost:$PORT"

# --- Test 1: Server starts on specified port ---
if curl -sf "$BASE/api/views" >/dev/null 2>&1; then
  ok "Server starts on specified port"
else
  fail "Server starts on specified port"
fi

# --- Test 2: GET /api/status returns JSON ---
STATUS=$(curl -sf "$BASE/api/status" 2>/dev/null || echo "")
if echo "$STATUS" | python3 -c "import sys,json; json.load(sys.stdin)" 2>/dev/null; then
  ok "GET /api/status returns JSON"
else
  fail "GET /api/status returns JSON"
fi

# --- Test 3: Status has server, version, views fields ---
HAS_FIELDS=$(echo "$STATUS" | python3 -c "
import sys,json
d=json.load(sys.stdin)
print('yes' if all(k in d for k in ('server','version','views')) else 'no')
" 2>/dev/null || echo "no")
if [[ "$HAS_FIELDS" == "yes" ]]; then
  ok "Status has server, version, views fields"
else
  fail "Status has server, version, views fields"
fi

# --- Test 4: Status views shows data availability booleans ---
VIEWS_OK=$(echo "$STATUS" | python3 -c "
import sys,json
d=json.load(sys.stdin)
v=d.get('views',{})
# board, pipeline, cost, approvals should have data (we created fixtures)
print('yes' if v.get('board') and v.get('pipeline') and v.get('health') and v.get('squad') else 'no')
" 2>/dev/null || echo "no")
if [[ "$VIEWS_OK" == "yes" ]]; then
  ok "Status views shows data availability booleans"
else
  fail "Status views shows data availability booleans"
fi

# --- Test 5: Status has uptime_seconds >= 0 ---
UPTIME_OK=$(echo "$STATUS" | python3 -c "
import sys,json
d=json.load(sys.stdin)
print('yes' if d.get('uptime_seconds',- 1) >= 0 else 'no')
" 2>/dev/null || echo "no")
if [[ "$UPTIME_OK" == "yes" ]]; then
  ok "Status has uptime_seconds >= 0"
else
  fail "Status has uptime_seconds >= 0"
fi

# --- Test 6: Last-Modified header present on /api/warroom ---
LM_WARROOM=$(curl -s -D- "$BASE/api/warroom" 2>/dev/null | grep -i "Last-Modified" || echo "")
if [[ -n "$LM_WARROOM" ]]; then
  ok "Last-Modified header present on /api/warroom"
else
  fail "Last-Modified header present on /api/warroom"
fi

# --- Test 7: Last-Modified header present on /api/pipelines ---
LM_PIPE=$(curl -s -D- "$BASE/api/pipelines" 2>/dev/null | grep -i "Last-Modified" || echo "")
if [[ -n "$LM_PIPE" ]]; then
  ok "Last-Modified header present on /api/pipelines"
else
  fail "Last-Modified header present on /api/pipelines"
fi

# --- Test 8: GET /api/views returns all 7 views ---
VIEWS_COUNT=$(curl -sf "$BASE/api/views" 2>/dev/null | python3 -c "
import sys,json
d=json.load(sys.stdin)
print(len(d.get('views',[])))
" 2>/dev/null || echo "0")
if [[ "$VIEWS_COUNT" == "7" ]]; then
  ok "GET /api/views returns all 7 views"
else
  fail "GET /api/views returns all 7 views (got $VIEWS_COUNT)"
fi

# --- Test 9: --views flag filters views in /api/views response ---
# Start a second server with --views filter
PORT2=$((PORT + 1))
python3 bin/didio-board-server.py --port "$PORT2" --no-open --views "board,health" 2>/dev/null &
PID2=$!
trap "kill $SERVER_PID 2>/dev/null || true; kill $PID2 2>/dev/null || true; rm -f $BANNER_LOG" EXIT
for i in $(seq 1 30); do
  if curl -s "http://localhost:$PORT2/api/views" >/dev/null 2>&1; then break; fi
  sleep 0.3
done
FILTERED_COUNT=$(curl -sf "http://localhost:$PORT2/api/views" 2>/dev/null | python3 -c "
import sys,json
d=json.load(sys.stdin)
print(len(d.get('views',[])))
" 2>/dev/null || echo "0")
kill "$PID2" 2>/dev/null || true
if [[ "$FILTERED_COUNT" == "2" ]]; then
  ok "--views flag filters views in /api/views response"
else
  fail "--views flag filters views in /api/views response (got $FILTERED_COUNT)"
fi

# --- Test 10: Startup banner printed to stderr ---
sleep 0.5
if grep -q "\[dashboard\] Views:" "$BANNER_LOG"; then
  ok "Startup banner printed to stderr"
else
  fail "Startup banner printed to stderr"
fi

# --- Test 11: bin/didio dispatches board to server ---
# Check that the didio script has board|dashboard pattern
if grep -q 'board|dashboard)' bin/didio; then
  ok "bin/didio dispatches board to server"
else
  fail "bin/didio dispatches board to server"
fi

# --- Test 12: bin/didio dispatches dashboard to server ---
# Check that dashboard is part of the dispatch case
if grep -q 'dashboard)' bin/didio; then
  ok "bin/didio dispatches dashboard to server"
else
  fail "bin/didio dispatches dashboard to server"
fi

echo ""
echo "# F107 Unified Server: $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]] && exit 0 || exit 1
