#!/usr/bin/env bash
# F105 — Health & Squad View E2E Tests (TAP format)
# Tests: 12
set -euo pipefail
cd "$(dirname "$0")/.."
PROJECT_ROOT="$(pwd)"

echo "TAP version 13"
echo "1..12"

T=0
pass(){ T=$((T+1)); echo "ok $T - $1"; }
fail(){ T=$((T+1)); echo "not ok $T - $1"; }

# --- Setup: start server ---
export DIDIO_PROJECT_ROOT="$PROJECT_ROOT"
PORT=$((9100 + RANDOM % 900))
python3 bin/didio-board-server.py --port "$PORT" --no-open &
SERVER_PID=$!
cleanup(){ kill "$SERVER_PID" 2>/dev/null || true; }
trap cleanup EXIT

# Wait for server
for i in $(seq 1 30); do
  if curl -sf "http://localhost:$PORT/" >/dev/null 2>&1; then break; fi
  sleep 0.3
done

# Test 1: Server starts
if curl -sf "http://localhost:$PORT/" >/dev/null 2>&1; then
  pass "Server starts and responds"
else
  fail "Server starts and responds"
fi

# Test 2: GET /api/health returns JSON with score
HEALTH=$(curl -sf "http://localhost:$PORT/api/health" 2>/dev/null || echo '{}')
if echo "$HEALTH" | python3 -c "import sys,json; d=json.load(sys.stdin); assert 'score' in d" 2>/dev/null; then
  pass "GET /api/health returns JSON with score"
else
  fail "GET /api/health returns JSON with score"
fi

# Test 3: Score is 0-100
if echo "$HEALTH" | python3 -c "import sys,json; d=json.load(sys.stdin); s=d['score']; assert 0<=s<=100, f'score={s}'" 2>/dev/null; then
  pass "Health score is 0-100"
else
  fail "Health score is 0-100"
fi

# Test 4: Health has grade field (A/B/C/D/F)
if echo "$HEALTH" | python3 -c "import sys,json; d=json.load(sys.stdin); assert d['grade'] in ('A','B','C','D','F')" 2>/dev/null; then
  pass "Health has grade field (A/B/C/D/F)"
else
  fail "Health has grade field (A/B/C/D/F)"
fi

# Test 5: Health has subsystems array with 5 entries
if echo "$HEALTH" | python3 -c "import sys,json; d=json.load(sys.stdin); assert len(d['subsystems'])==5" 2>/dev/null; then
  pass "Health has subsystems array with 5 entries"
else
  fail "Health has subsystems array with 5 entries"
fi

# Test 6: GET /api/squad/full returns agents array
SQUAD=$(curl -sf "http://localhost:$PORT/api/squad/full" 2>/dev/null || echo '{}')
if echo "$SQUAD" | python3 -c "import sys,json; d=json.load(sys.stdin); assert 'agents' in d" 2>/dev/null; then
  pass "GET /api/squad/full returns agents array"
else
  fail "GET /api/squad/full returns agents array"
fi

# Test 7: Squad has 15 agents
if echo "$SQUAD" | python3 -c "import sys,json; d=json.load(sys.stdin); assert len(d['agents'])==15, f'got {len(d[\"agents\"])}'" 2>/dev/null; then
  pass "Squad has 15 agents"
else
  fail "Squad has 15 agents"
fi

# Test 8: Each agent has name, enabled, last_scan, findings
if echo "$SQUAD" | python3 -c "
import sys,json
d=json.load(sys.stdin)
for a in d['agents']:
    for k in ('name','enabled','last_scan','findings'):
        assert k in a, f'missing {k} in {a[\"name\"]}'
" 2>/dev/null; then
  pass "Each agent has name, enabled, last_scan, findings"
else
  fail "Each agent has name, enabled, last_scan, findings"
fi

# Test 9-12: Dashboard HTML content checks (use temp file to avoid shell variable limits)
HTML_FILE=$(mktemp)
curl -sf "http://localhost:$PORT/" > "$HTML_FILE" 2>/dev/null || true

# Test 9: Dashboard HTML contains data-view="health"
if grep -q 'data-view="health"' "$HTML_FILE"; then
  pass "Dashboard HTML contains data-view=health"
else
  fail "Dashboard HTML contains data-view=health"
fi

# Test 10: Dashboard HTML contains data-view="squad"
if grep -q 'data-view="squad"' "$HTML_FILE"; then
  pass "Dashboard HTML contains data-view=squad"
else
  fail "Dashboard HTML contains data-view=squad"
fi

# Test 11: Health view has score gauge element
if grep -q 'health-gauge' "$HTML_FILE"; then
  pass "Health view has score gauge element"
else
  fail "Health view has score gauge element"
fi

# Test 12: Squad view has agent grid
if grep -q 'squad-grid' "$HTML_FILE"; then
  pass "Squad view has agent grid"
else
  fail "Squad view has agent grid"
fi

rm -f "$HTML_FILE"

echo "# F105 health-squad: $T/12 tests completed"
