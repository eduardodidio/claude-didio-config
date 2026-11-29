#!/usr/bin/env bash
# F53-drag-drop-e2e.sh -- E2E tests for Board Drag-and-Drop Card Movement
# TAP protocol output
set -uo pipefail

echo "1..7"

PASS=0
FAIL=0
TOTAL=7

ok()   { PASS=$((PASS+1)); echo "ok $1 - $2"; }
fail() { FAIL=$((FAIL+1)); echo "not ok $1 - $2"; }

# --- Setup ---
TMPDIR_ROOT=$(mktemp -d)
SERVER_PID=""
PORT=$((10000 + RANDOM % 50000))

cleanup() {
  if [ -n "$SERVER_PID" ] && kill -0 "$SERVER_PID" 2>/dev/null; then
    kill "$SERVER_PID" 2>/dev/null
    wait "$SERVER_PID" 2>/dev/null || true
  fi
  rm -rf "$TMPDIR_ROOT"
}
trap cleanup EXIT

# Create mock project structure
MOCK_ROOT="$TMPDIR_ROOT/project"
mkdir -p "$MOCK_ROOT/logs/warroom/cards"
mkdir -p "$MOCK_ROOT/logs/warroom/alerts"
mkdir -p "$MOCK_ROOT/logs/agents"
mkdir -p "$MOCK_ROOT/tasks/features"

# Create fixture warroom cards
printf '{"card_id":"WR-DND-001","title":"Drag Test Alpha","body":"First card","status":"incoming","source":"operator","tags":["test"],"priority_suggestion":"medium","created_at":"2026-01-01T00:00:00Z","updated_at":null,"overlord_assessment":null,"promoted_to":null}\n' > "$MOCK_ROOT/logs/warroom/cards/WR-DND-001.json"
printf '{"card_id":"WR-DND-002","title":"Drag Test Bravo","body":"Second card","status":"incoming","source":"operator","tags":[],"priority_suggestion":"high","created_at":"2026-01-01T01:00:00Z","updated_at":null,"overlord_assessment":null,"promoted_to":null}\n' > "$MOCK_ROOT/logs/warroom/cards/WR-DND-002.json"
printf '{"card_id":"WR-DND-003","title":"Drag Test Charlie","body":"Third card","status":"promoted","source":"agent","tags":[],"priority_suggestion":"low","created_at":"2026-01-01T02:00:00Z","updated_at":null,"overlord_assessment":null,"promoted_to":null}\n' > "$MOCK_ROOT/logs/warroom/cards/WR-DND-003.json"

# Locate the server script
SCRIPT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
SERVER_SCRIPT="$SCRIPT_DIR/bin/didio-board-server.py"

if [ ! -f "$SERVER_SCRIPT" ]; then
  echo "Bail out! Server script not found: $SERVER_SCRIPT"
  exit 1
fi

# --- Start server ---
DIDIO_PROJECT_ROOT="$MOCK_ROOT" python3 "$SERVER_SCRIPT" --port "$PORT" --no-open 2>/dev/null &
SERVER_PID=$!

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

# --- Test 1: HTML contains draggable attribute ---
HTML=$(curl -s "http://localhost:$PORT/")
if echo "$HTML" | grep -q 'draggable="true"'; then
  ok 1 "board.html contains draggable=\"true\" attribute on cards"
else
  fail 1 "board.html missing draggable attribute"
fi

# --- Test 2: HTML contains drag event handler code ---
if echo "$HTML" | grep -q 'initDragDrop'; then
  ok 2 "board.html contains initDragDrop handler"
else
  fail 2 "board.html missing initDragDrop handler"
fi

# --- Test 3: HTML contains data-status on columns ---
if echo "$HTML" | grep -q 'data-status'; then
  ok 3 "board.html contains data-status attribute on columns"
else
  fail 3 "board.html missing data-status on columns"
fi

# --- Test 4: POST /api/warroom/move changes card status ---
MOVE_RESP=$(curl -s -X POST "http://localhost:$PORT/api/warroom/move" \
  -H "Content-Type: application/json" \
  -d '{"card_id":"WR-DND-001","status":"promoted"}')
MOVE_OK=$(echo "$MOVE_RESP" | python3 -c "import json,sys; d=json.load(sys.stdin); print('ok' if d.get('ok') and d.get('status')=='promoted' else 'fail')" 2>/dev/null)
if [ "$MOVE_OK" = "ok" ]; then
  ok 4 "POST /api/warroom/move moves card WR-DND-001 to promoted"
else
  fail 4 "POST /api/warroom/move failed: $MOVE_RESP"
fi

# --- Test 5: GET /api/warroom reflects moved card in new status ---
WR_DATA=$(curl -s "http://localhost:$PORT/api/warroom")
CARD_STATUS=$(echo "$WR_DATA" | python3 -c "
import json,sys
d=json.load(sys.stdin)
for c in d['cards']:
    if c['card_id']=='WR-DND-001':
        print(c['status'])
        break
" 2>/dev/null)
if [ "$CARD_STATUS" = "promoted" ]; then
  ok 5 "GET /api/warroom shows WR-DND-001 as promoted after move"
else
  fail 5 "Expected promoted, got: $CARD_STATUS"
fi

# --- Test 6: Round-trip: move card back to original status ---
MOVE_BACK=$(curl -s -X POST "http://localhost:$PORT/api/warroom/move" \
  -H "Content-Type: application/json" \
  -d '{"card_id":"WR-DND-001","status":"incoming"}')
BACK_OK=$(echo "$MOVE_BACK" | python3 -c "import json,sys; d=json.load(sys.stdin); print('ok' if d.get('ok') and d.get('status')=='incoming' else 'fail')" 2>/dev/null)
if [ "$BACK_OK" = "ok" ]; then
  ok 6 "Round-trip: moved WR-DND-001 back to incoming"
else
  fail 6 "Round-trip move failed: $MOVE_BACK"
fi

# --- Test 7: Move non-existent card returns 404 ---
BAD_MOVE=$(curl -s -o /dev/null -w "%{http_code}" -X POST "http://localhost:$PORT/api/warroom/move" \
  -H "Content-Type: application/json" \
  -d '{"card_id":"WR-GHOST-999","status":"promoted"}')
if [ "$BAD_MOVE" = "404" ]; then
  ok 7 "Move non-existent card returns HTTP 404"
else
  fail 7 "Expected 404, got: $BAD_MOVE"
fi

# --- Summary ---
echo "# Tests: $TOTAL  Passed: $PASS  Failed: $FAIL"
[ "$FAIL" -eq 0 ]
