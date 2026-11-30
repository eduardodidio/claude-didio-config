#!/usr/bin/env bash
# F106 — Cost & Approvals View — TAP tests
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
mkdir -p "$PROJECT_ROOT/logs/agents"
mkdir -p "$PROJECT_ROOT/logs/approvals"

cat > "$PROJECT_ROOT/logs/agents/mike-report-20261130-120000.json" <<'MIKE'
{
  "report_id": "mike-20261130-120000",
  "generated_at": "2026-11-30T12:00:00Z",
  "total_cost": 42.50,
  "scanners": {
    "usage": {
      "total_tokens": 1250000,
      "total_cost": 42.50,
      "roles": {
        "Architect": 150000,
        "Developer": 680000,
        "TechLead": 120000,
        "QA": 300000
      }
    },
    "savings": {
      "potential_savings": 12.30,
      "current_cost": 42.50,
      "optimized_cost": 30.20
    },
    "recommendations": [
      {"title": "Downgrade QA to Haiku", "description": "QA tasks can use a smaller model for 60% savings"},
      {"title": "Cache architect plans", "description": "Reuse plans for similar features to save 15% tokens"}
    ]
  }
}
MIKE

cat > "$PROJECT_ROOT/logs/approvals/AC-001.json" <<'APPROVAL'
{
  "chain_id": "AC-001",
  "operation": "production-deploy",
  "status": "active",
  "created_at": "2026-11-30T10:00:00Z",
  "steps": [
    {"name": "TechLead Review", "status": "pending"},
    {"name": "Security Scan", "status": "waiting"},
    {"name": "Ops Approval", "status": "waiting"}
  ]
}
APPROVAL

# --- Start server ---
PORT=$((RANDOM % 10000 + 20000))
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

# --- Test 2: GET /api/cost/report returns JSON ---
COST_REPORT=$(curl -sf "$BASE/api/cost/report" 2>/dev/null || echo "")
if echo "$COST_REPORT" | python3 -c "import sys,json; d=json.load(sys.stdin); assert d.get('report_id')=='mike-20261130-120000'" 2>/dev/null; then
  ok "GET /api/cost/report returns valid cost report"
else
  fail "GET /api/cost/report returns valid cost report"
fi

# --- Test 3: GET /api/cost/history returns array ---
COST_HISTORY=$(curl -sf "$BASE/api/cost/history" 2>/dev/null || echo "")
if echo "$COST_HISTORY" | python3 -c "import sys,json; d=json.load(sys.stdin); assert isinstance(d.get('history'), list) and d['total'] >= 1" 2>/dev/null; then
  ok "GET /api/cost/history returns history array"
else
  fail "GET /api/cost/history returns history array"
fi

# --- Test 4: GET /api/approvals returns chains array ---
APPROVALS=$(curl -sf "$BASE/api/approvals" 2>/dev/null || echo "")
if echo "$APPROVALS" | python3 -c "import sys,json; d=json.load(sys.stdin); assert len(d.get('chains',[])) >= 1 and d['active_count'] >= 1" 2>/dev/null; then
  ok "GET /api/approvals returns chains with active count"
else
  fail "GET /api/approvals returns chains with active count"
fi

# --- Test 5: POST /api/approvals/advance approves step 1 ---
ADVANCE=$(curl -sf -X POST "$BASE/api/approvals/advance" \
  -H "Content-Type: application/json" \
  -d '{"chain_id":"AC-001","decision":"approve","approver":"techlead"}' 2>/dev/null || echo "")
if echo "$ADVANCE" | python3 -c "import sys,json; d=json.load(sys.stdin); assert d.get('ok')==True" 2>/dev/null; then
  ok "POST /api/approvals/advance approves step 1"
else
  fail "POST /api/approvals/advance approves step 1"
fi

# --- Test 6: After approve, step 2 becomes pending ---
CHAIN_AFTER=$(curl -sf "$BASE/api/approvals" 2>/dev/null || echo "")
if echo "$CHAIN_AFTER" | python3 -c "
import sys,json
d=json.load(sys.stdin)
chain = [c for c in d['chains'] if c['chain_id']=='AC-001'][0]
steps = chain['steps']
assert steps[0]['status']=='approved', 'step 1 not approved'
assert steps[1]['status']=='pending', 'step 2 not pending'
" 2>/dev/null; then
  ok "After approve step 2 becomes pending"
else
  fail "After approve step 2 becomes pending"
fi

# --- Test 7: POST /api/approvals/advance with reject makes chain rejected ---
REJECT=$(curl -sf -X POST "$BASE/api/approvals/advance" \
  -H "Content-Type: application/json" \
  -d '{"chain_id":"AC-001","decision":"reject","approver":"security"}' 2>/dev/null || echo "")
if echo "$REJECT" | python3 -c "import sys,json; d=json.load(sys.stdin); assert d['chain']['status']=='rejected'" 2>/dev/null; then
  ok "Reject makes chain status rejected"
else
  fail "Reject makes chain status rejected"
fi

# --- Test 8: POST to nonexistent chain returns 404 ---
NOT_FOUND=$(curl -s -o /dev/null -w "%{http_code}" -X POST "$BASE/api/approvals/advance" \
  -H "Content-Type: application/json" \
  -d '{"chain_id":"AC-999","decision":"approve"}' 2>/dev/null || echo "")
if [ "$NOT_FOUND" = "404" ]; then
  ok "Nonexistent chain returns 404"
else
  fail "Nonexistent chain returns 404 (got $NOT_FOUND)"
fi

# --- Test 9-12: Dashboard HTML content checks (read file directly) ---
DASHBOARD_FILE="$PROJECT_ROOT/bin/dashboard.html"
if grep -q 'data-view="cost"' "$DASHBOARD_FILE" 2>/dev/null; then
  ok "Dashboard HTML contains cost view section"
else
  fail "Dashboard HTML contains cost view section"
fi

if grep -q 'data-view="approvals"' "$DASHBOARD_FILE" 2>/dev/null; then
  ok "Dashboard HTML contains approvals view section"
else
  fail "Dashboard HTML contains approvals view section"
fi

if grep -q 'id="cost-usage-chart"' "$DASHBOARD_FILE" 2>/dev/null; then
  ok "Cost view has usage chart element"
else
  fail "Cost view has usage chart element"
fi

if grep -q 'approval-step-flow' "$DASHBOARD_FILE" 2>/dev/null; then
  ok "Approvals view has step-flow elements"
else
  fail "Approvals view has step-flow elements"
fi

# --- Summary ---
echo ""
echo "# Tests: $((PASS+FAIL)), Pass: $PASS, Fail: $FAIL"
[ "$FAIL" -eq 0 ] || exit 1
