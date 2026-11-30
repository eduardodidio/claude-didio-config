#!/usr/bin/env bash
# F102 -- Unified Dashboard Shell E2E Tests (12 TAP)
set -euo pipefail

echo "1..12"

PASS=0
FAIL=0
TOTAL=12

ok()   { PASS=$((PASS+1)); echo "ok $1 - $2"; }
fail() { FAIL=$((FAIL+1)); echo "not ok $1 - $2"; }

# --- Setup ---
TMPDIR_ROOT=$(mktemp -d)
SERVER_PID=""
PORT=$((20000 + RANDOM % 10000))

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
mkdir -p "$MOCK_ROOT/tasks/features/F01-test-feature"

# Create mock warroom cards
printf '{"card_id":"WR-TEST-001","title":"Test Card Alpha","body":"First test card","status":"incoming","source":"operator","tags":["test"],"priority_suggestion":"medium","created_at":"2026-01-01T00:00:00Z"}\n' > "$MOCK_ROOT/logs/warroom/cards/WR-TEST-001.json"

# Create mock pipeline state
printf '{"feature":"F01","status":"done","stage":"done","stages_completed":["architect","waves","techlead","qa"],"stages_remaining":[],"exit_code":0,"started_at":"2026-01-01T00:00:00Z","updated_at":"2026-01-01T01:00:00Z"}\n' > "$MOCK_ROOT/logs/agents/pipeline-F01.state.json"

# Locate scripts
SCRIPT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
SERVER_SCRIPT="$SCRIPT_DIR/bin/didio-board-server.py"
DASHBOARD_FILE="$SCRIPT_DIR/bin/dashboard.html"

if [ ! -f "$SERVER_SCRIPT" ]; then
  echo "Bail out! Server script not found: $SERVER_SCRIPT"
  exit 1
fi

# --- Test 1: dashboard.html exists as a file ---
if [ -f "$DASHBOARD_FILE" ]; then
  ok 1 "dashboard.html exists as a file"
else
  fail 1 "dashboard.html not found at $DASHBOARD_FILE"
fi

# --- Test 2: Server starts on random port ---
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

if [ "$READY" = "1" ]; then
  ok 2 "Server starts on port $PORT"
else
  fail 2 "Server did not start on port $PORT within 5s"
  echo "# Bailing out early - server not reachable"
  exit 1
fi

# --- Test 3: GET / returns HTML with data-view sections ---
ROOT_HTML=$(curl -s "http://localhost:$PORT/")
if echo "$ROOT_HTML" | grep -q 'data-view="board"' && echo "$ROOT_HTML" | grep -q 'data-view="pipeline"'; then
  ok 3 "GET / returns HTML with data-view sections"
else
  fail 3 "GET / HTML missing data-view sections"
fi

# --- Test 4: GET / HTML contains 7 navigation tabs ---
NAV_COUNT=$(echo "$ROOT_HTML" | grep -o 'data-view=' | wc -l)
# 7 nav buttons + 7 sections = 14 occurrences of data-view
if [ "$NAV_COUNT" -ge 14 ]; then
  ok 4 "GET / HTML contains 7 navigation tabs (found $NAV_COUNT data-view attrs)"
else
  fail 4 "GET / HTML expected >=14 data-view attrs, found $NAV_COUNT"
fi

# --- Test 5: GET /api/views returns JSON with 7 views ---
VIEWS_BODY=$(curl -s "http://localhost:$PORT/api/views")
VIEWS_COUNT=$(echo "$VIEWS_BODY" | python3 -c "import json,sys; d=json.load(sys.stdin); print(len(d['views']))" 2>/dev/null)
if [ "$VIEWS_COUNT" = "7" ]; then
  ok 5 "GET /api/views returns JSON with 7 views"
else
  fail 5 "GET /api/views expected 7 views, got $VIEWS_COUNT"
fi

# --- Test 6: GET /api/warroom still works (regression) ---
WR_BODY=$(curl -s "http://localhost:$PORT/api/warroom")
WR_OK=$(echo "$WR_BODY" | python3 -c "import json,sys; d=json.load(sys.stdin); print('ok' if 'cards' in d and 'counts' in d else 'fail')" 2>/dev/null)
if [ "$WR_OK" = "ok" ]; then
  ok 6 "GET /api/warroom still works (regression)"
else
  fail 6 "GET /api/warroom regression failed"
fi

# --- Test 7: GET /api/pipelines still works (regression) ---
PL_BODY=$(curl -s "http://localhost:$PORT/api/pipelines")
PL_OK=$(echo "$PL_BODY" | python3 -c "import json,sys; d=json.load(sys.stdin); print('ok' if 'pipelines' in d and 'counts' in d else 'fail')" 2>/dev/null)
if [ "$PL_OK" = "ok" ]; then
  ok 7 "GET /api/pipelines still works (regression)"
else
  fail 7 "GET /api/pipelines regression failed"
fi

# --- Test 8: GET /api/alerts still works (regression) ---
AL_BODY=$(curl -s "http://localhost:$PORT/api/alerts")
AL_OK=$(echo "$AL_BODY" | python3 -c "import json,sys; d=json.load(sys.stdin); print('ok' if 'alerts' in d else 'fail')" 2>/dev/null)
if [ "$AL_OK" = "ok" ]; then
  ok 8 "GET /api/alerts still works (regression)"
else
  fail 8 "GET /api/alerts regression failed"
fi

# --- Test 9: GET /board.html returns legacy board (backward compat) ---
LEGACY_HTML=$(curl -s "http://localhost:$PORT/board.html")
if echo "$LEGACY_HTML" | grep -q 'Black Hawk | Board' && ! echo "$LEGACY_HTML" | grep -q 'data-view="pipeline"'; then
  ok 9 "GET /board.html returns legacy board (backward compat)"
else
  fail 9 "GET /board.html did not return legacy board"
fi

# --- Test 10: HTML contains hash-based view router JS ---
if echo "$ROOT_HTML" | grep -q 'switchView' && echo "$ROOT_HTML" | grep -q 'location.hash'; then
  ok 10 "HTML contains hash-based view router JS"
else
  fail 10 "HTML missing hash-based view router (switchView/location.hash)"
fi

# --- Test 11: Dark/light theme CSS tokens present ---
if echo "$ROOT_HTML" | grep -q '\-\-bg:' && echo "$ROOT_HTML" | grep -q 'data-theme="light"'; then
  ok 11 "Dark/light theme CSS tokens present"
else
  fail 11 "Missing dark/light theme CSS tokens"
fi

# --- Test 12: All view placeholder sections present ---
ALL_VIEWS=true
for VIEW in pipeline telemetry health squad cost approvals; do
  if ! echo "$ROOT_HTML" | grep -q "data-view=\"$VIEW\""; then
    ALL_VIEWS=false
    break
  fi
done
if [ "$ALL_VIEWS" = "true" ]; then
  ok 12 "All view placeholder sections present"
else
  fail 12 "Missing one or more placeholder view sections"
fi

# --- Summary ---
echo "TAP: $PASS/$TOTAL passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
