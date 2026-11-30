#!/usr/bin/env bash
# F101 -- Approval Chains E2E Tests (12 TAP)
set -euo pipefail

PASS=0; FAIL=0; TOTAL=0
_pass() { PASS=$((PASS+1)); TOTAL=$((TOTAL+1)); echo "  PASS: $1"; }
_fail() { FAIL=$((FAIL+1)); TOTAL=$((TOTAL+1)); echo "  FAIL: $1"; }

# --- Setup test fixture ---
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

# Create config with approval_chains enabled
cat > "$FIXTURE_DIR/didio.config.json" <<'JSON'
{
  "approval_chains": {
    "enabled": true,
    "default_timeout_minutes": 60,
    "escalation_on_timeout": true,
    "chains": {
      "production-deploy": {
        "steps": [
          {"role": "techlead", "timeout_minutes": 30},
          {"role": "hotel", "timeout_minutes": 30},
          {"role": "operator", "timeout_minutes": 60}
        ]
      },
      "security-change": {
        "steps": [
          {"role": "hotel", "timeout_minutes": 30},
          {"role": "operator", "timeout_minutes": 60}
        ]
      },
      "infrastructure-change": {
        "steps": [
          {"role": "techlead", "timeout_minutes": 30},
          {"role": "operator", "timeout_minutes": 60}
        ]
      }
    }
  }
}
JSON

# Create required directories
mkdir -p "$FIXTURE_DIR/logs/approvals"
mkdir -p "$FIXTURE_DIR/logs/warroom/cards"

# Source library
source "$SCRIPT_DIR/lib/approval-chain.sh"

echo ""
echo "====================================="
echo "  F101 Approval Chains E2E Tests"
echo "====================================="
echo ""

# --- Test 1: lib/approval-chain.sh exists ---
echo "T01: Library file exists"
if [[ -f "$SCRIPT_DIR/lib/approval-chain.sh" ]]; then
  _pass "lib/approval-chain.sh exists"
else
  _fail "lib/approval-chain.sh not found"
fi

# --- Test 2: bin/didio-approval-chain.sh exists ---
echo "T02: CLI file exists"
if [[ -f "$SCRIPT_DIR/bin/didio-approval-chain.sh" ]]; then
  _pass "bin/didio-approval-chain.sh exists"
else
  _fail "bin/didio-approval-chain.sh not found"
fi

# --- Test 3: approval_create_chain creates chain for production-deploy ---
echo "T03: Create chain for production-deploy"
CHAIN1="$(approval_create_chain "production-deploy")"
if [[ "$CHAIN1" == AC-* ]]; then
  _pass "Created chain: $CHAIN1"
else
  _fail "Expected chain_id starting with AC-, got: $CHAIN1"
fi

# --- Test 4: Chain has 3 steps with correct roles ---
echo "T04: Chain has 3 steps with correct roles"
CHAIN1_STATUS="$(approval_status "$CHAIN1")"
STEP_COUNT="$(echo "$CHAIN1_STATUS" | python3 -c "import json,sys; d=json.load(sys.stdin); print(len(d['steps']))")"
ROLES="$(echo "$CHAIN1_STATUS" | python3 -c "import json,sys; d=json.load(sys.stdin); print(','.join(s['role'] for s in d['steps']))")"
if [[ "$STEP_COUNT" == "3" && "$ROLES" == "techlead,hotel,operator" ]]; then
  _pass "3 steps with roles: $ROLES"
else
  _fail "Expected 3 steps (techlead,hotel,operator), got $STEP_COUNT steps ($ROLES)"
fi

# --- Test 5: approval_advance approves step 1 ---
echo "T05: Advance step 1 (approve)"
ADV1="$(approval_advance "$CHAIN1" "alice" "approved")"
S1_STATUS="$(approval_status "$CHAIN1" | python3 -c "import json,sys; d=json.load(sys.stdin); print(d['steps'][0]['status'])")"
if [[ "$S1_STATUS" == "approved" ]]; then
  _pass "Step 1 approved"
else
  _fail "Expected step 1 approved, got: $S1_STATUS"
fi

# --- Test 6: approval_advance approves step 2 ---
echo "T06: Advance step 2 (approve)"
ADV2="$(approval_advance "$CHAIN1" "bob" "approved")"
S2_STATUS="$(approval_status "$CHAIN1" | python3 -c "import json,sys; d=json.load(sys.stdin); print(d['steps'][1]['status'])")"
if [[ "$S2_STATUS" == "approved" ]]; then
  _pass "Step 2 approved"
else
  _fail "Expected step 2 approved, got: $S2_STATUS"
fi

# --- Test 7: approval_advance approves step 3, chain completed ---
echo "T07: Advance step 3 (approve) -> chain completed"
ADV3="$(approval_advance "$CHAIN1" "operator1" "approved")"
CHAIN1_FINAL="$(approval_status "$CHAIN1" | python3 -c "import json,sys; d=json.load(sys.stdin); print(d['status'])")"
if [[ "$CHAIN1_FINAL" == "completed" ]]; then
  _pass "Chain completed after all steps approved"
else
  _fail "Expected chain completed, got: $CHAIN1_FINAL"
fi

# --- Test 8: approval_advance rejects step, chain rejected ---
echo "T08: Reject step -> chain rejected"
CHAIN2="$(approval_create_chain "security-change")"
approval_advance "$CHAIN2" "hotel-agent" "rejected" > /dev/null
CHAIN2_STATUS="$(approval_status "$CHAIN2" | python3 -c "import json,sys; d=json.load(sys.stdin); print(d['status'])")"
if [[ "$CHAIN2_STATUS" == "rejected" ]]; then
  _pass "Chain rejected after step rejection"
else
  _fail "Expected chain rejected, got: $CHAIN2_STATUS"
fi

# --- Test 9: approval_status shows correct progress ---
echo "T09: Status shows correct progress"
CHAIN3="$(approval_create_chain "infrastructure-change")"
approval_advance "$CHAIN3" "techlead-agent" "approved" > /dev/null
CHAIN3_JSON="$(approval_status "$CHAIN3")"
CHAIN3_CUR="$(echo "$CHAIN3_JSON" | python3 -c "import json,sys; d=json.load(sys.stdin); print(d['current_step'])")"
CHAIN3_S1="$(echo "$CHAIN3_JSON" | python3 -c "import json,sys; d=json.load(sys.stdin); print(d['steps'][0]['status'])")"
CHAIN3_S2="$(echo "$CHAIN3_JSON" | python3 -c "import json,sys; d=json.load(sys.stdin); print(d['steps'][1]['status'])")"
if [[ "$CHAIN3_CUR" == "2" && "$CHAIN3_S1" == "approved" && "$CHAIN3_S2" == "pending" ]]; then
  _pass "Status shows step 1 approved, step 2 pending, current=2"
else
  _fail "Unexpected progress: current=$CHAIN3_CUR s1=$CHAIN3_S1 s2=$CHAIN3_S2"
fi

# --- Test 10: approval_list shows chains ---
echo "T10: List shows chains"
LIST_OUTPUT="$(approval_list --all)"
if echo "$LIST_OUTPUT" | grep -q "production-deploy" && echo "$LIST_OUTPUT" | grep -q "security-change"; then
  _pass "List shows production-deploy and security-change chains"
else
  _fail "List output missing expected chains"
fi

# --- Test 11: _approval_scan_pending counts pending ---
echo "T11: Scan pending counts active chains"
PENDING_JSON="$(_approval_scan_pending)"
PENDING_COUNT="$(echo "$PENDING_JSON" | python3 -c "import json,sys; print(json.load(sys.stdin)['pending_count'])")"
if [[ "$PENDING_COUNT" -ge 1 ]]; then
  _pass "Pending count: $PENDING_COUNT (at least 1 active chain)"
else
  _fail "Expected at least 1 pending, got: $PENDING_COUNT"
fi

# --- Test 12: Config validation accepts approval_chains key ---
echo "T12: Config validation accepts approval_chains"
source "$SCRIPT_DIR/lib/validate-config.sh"
VAL_OUTPUT="$(validate_config "$FIXTURE_DIR/didio.config.json" 2>&1 || true)"
if echo "$VAL_OUTPUT" | grep -q 'unknown top-level key "approval_chains"'; then
  _fail "Config validation rejects approval_chains as unknown key"
else
  _pass "Config validation accepts approval_chains"
fi

echo ""
echo "====================================="
echo "  Results: $PASS passed, $FAIL failed (of $TOTAL)"
echo "====================================="
echo ""

[[ $FAIL -eq 0 ]]
