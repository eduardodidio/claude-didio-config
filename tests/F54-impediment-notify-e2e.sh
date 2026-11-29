#!/usr/bin/env bash
# F54-impediment-notify-e2e.sh -- E2E tests for Board Impediment Notifications
# TAP protocol output
set -uo pipefail

echo "1..8"

PASS=0
FAIL=0
TOTAL=8

ok()   { PASS=$((PASS+1)); echo "ok $1 - $2"; }
fail() { FAIL=$((FAIL+1)); echo "not ok $1 - $2"; }

# --- Setup ---
TMPDIR_ROOT=$(mktemp -d)
SERVER_PID=""

cleanup() {
  if [ -n "$SERVER_PID" ] && kill -0 "$SERVER_PID" 2>/dev/null; then
    kill "$SERVER_PID" 2>/dev/null
    wait "$SERVER_PID" 2>/dev/null || true
  fi
  rm -rf "$TMPDIR_ROOT"
}
trap cleanup EXIT

SCRIPT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
SERVER_SCRIPT="$SCRIPT_DIR/bin/didio-board-server.py"

if [ ! -f "$SERVER_SCRIPT" ]; then
  echo "Bail out! Server script not found: $SERVER_SCRIPT"
  exit 1
fi

# Create isolated mock project root
MOCK_ROOT="$TMPDIR_ROOT/project"
mkdir -p "$MOCK_ROOT/logs/warroom/alerts"
mkdir -p "$MOCK_ROOT/logs/warroom/cards"
mkdir -p "$MOCK_ROOT/logs/agents"
mkdir -p "$MOCK_ROOT/tasks/features"

PORT=$((10000 + RANDOM % 50000))
DIDIO_PROJECT_ROOT="$MOCK_ROOT" python3 "$SERVER_SCRIPT" --port "$PORT" --no-open 2>/dev/null &
SERVER_PID=$!

# Wait for server ready
READY=0
for i in $(seq 1 25); do
  if curl -s -o /dev/null -w "%{http_code}" "http://localhost:$PORT/" 2>/dev/null | grep -q "200"; then
    READY=1
    break
  fi
  sleep 0.2
done

if [ "$READY" != "1" ]; then
  echo "Bail out! Server did not start on port $PORT within 5s"
  exit 1
fi

# --- Test 1: GET /api/alerts returns empty initially ---
ALERTS_RESP=$(curl -s "http://localhost:$PORT/api/alerts")
PENDING_CT=$(echo "$ALERTS_RESP" | python3 -c "import json,sys; d=json.load(sys.stdin); print(d.get('pending_count', -1))" 2>/dev/null)
if [ "$PENDING_CT" = "0" ]; then
  ok 1 "GET /api/alerts returns 0 pending initially"
else
  fail 1 "GET /api/alerts expected pending_count=0, got $PENDING_CT"
fi

# --- Test 2: Create alert file, GET /api/alerts returns 1 pending ---
printf '{"alert_id":"ALT-TEST-001","type":"failed_pipeline","card_id":"WR-X1","title":"Pipeline failed","description":"F99 pipeline crashed","suggestion":"didio pipeline-resume F99","confidence":0.3,"status":"pending","created_at":"2026-11-29T10:00:00Z"}\n' \
  > "$MOCK_ROOT/logs/warroom/alerts/ALT-TEST-001.json"

ALERTS_RESP2=$(curl -s "http://localhost:$PORT/api/alerts")
PENDING_CT2=$(echo "$ALERTS_RESP2" | python3 -c "import json,sys; d=json.load(sys.stdin); print(d.get('pending_count', -1))" 2>/dev/null)
if [ "$PENDING_CT2" = "1" ]; then
  ok 2 "After creating 1 alert, /api/alerts returns pending_count=1"
else
  fail 2 "Expected pending_count=1, got $PENDING_CT2"
fi

# --- Test 3: Create second alert, GET /api/alerts returns 2 pending ---
printf '{"alert_id":"ALT-TEST-002","type":"escalation","card_id":"WR-X2","title":"Escalation needed","description":"Operator input required","suggestion":null,"confidence":0.5,"status":"pending","created_at":"2026-11-29T10:01:00Z"}\n' \
  > "$MOCK_ROOT/logs/warroom/alerts/ALT-TEST-002.json"

ALERTS_RESP3=$(curl -s "http://localhost:$PORT/api/alerts")
PENDING_CT3=$(echo "$ALERTS_RESP3" | python3 -c "import json,sys; d=json.load(sys.stdin); print(d.get('pending_count', -1))" 2>/dev/null)
if [ "$PENDING_CT3" = "2" ]; then
  ok 3 "After creating 2 alerts, /api/alerts returns pending_count=2"
else
  fail 3 "Expected pending_count=2, got $PENDING_CT3"
fi

# --- Test 4: Board HTML contains lastKnownAlertIds (notification subsystem present) ---
BOARD_HTML=$(curl -s "http://localhost:$PORT/")
if echo "$BOARD_HTML" | grep -q "lastKnownAlertIds"; then
  ok 4 "Board HTML contains lastKnownAlertIds (notification subsystem present)"
else
  fail 4 "Board HTML missing lastKnownAlertIds"
fi

# --- Test 5: Board HTML contains showImpedimentToast function ---
if echo "$BOARD_HTML" | grep -q "showImpedimentToast"; then
  ok 5 "Board HTML contains showImpedimentToast function"
else
  fail 5 "Board HTML missing showImpedimentToast"
fi

# --- Test 6: Board HTML contains didio-board-mute localStorage key ---
if echo "$BOARD_HTML" | grep -q "didio-board-mute"; then
  ok 6 "Board HTML contains didio-board-mute localStorage key"
else
  fail 6 "Board HTML missing didio-board-mute"
fi

# --- Test 7: Board HTML contains Notification.requestPermission ---
if echo "$BOARD_HTML" | grep -q "Notification.requestPermission"; then
  ok 7 "Board HTML contains Notification.requestPermission call"
else
  fail 7 "Board HTML missing Notification.requestPermission"
fi

# --- Test 8: Board HTML contains mute-btn element ---
if echo "$BOARD_HTML" | grep -q "mute-btn"; then
  ok 8 "Board HTML contains mute-btn element"
else
  fail 8 "Board HTML missing mute-btn element"
fi

# --- Summary ---
echo "# Tests: $TOTAL  Passed: $PASS  Failed: $FAIL"
[ "$FAIL" -eq 0 ]
