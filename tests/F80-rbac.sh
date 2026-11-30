#!/usr/bin/env bash
# F80 -- RBAC: Role-Based Access Control E2E Tests
set -euo pipefail

PASS=0; FAIL=0; TOTAL=0
_pass() { PASS=$((PASS+1)); TOTAL=$((TOTAL+1)); echo "  PASS: $1"; }
_fail() { FAIL=$((FAIL+1)); TOTAL=$((TOTAL+1)); echo "  FAIL: $1"; }

# --- Setup test fixture ---
FIXTURE_DIR="$(mktemp -d)"
trap 'rm -rf "$FIXTURE_DIR"' EXIT

export DIDIO_PROJECT_ROOT="$FIXTURE_DIR"
export PROJECT_ROOT="$FIXTURE_DIR"

# Resolve libraries from project root or DIDIO_HOME
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export DIDIO_HOME="$SCRIPT_DIR"
export PYTHONPATH="${SCRIPT_DIR}/lib${PYTHONPATH:+:$PYTHONPATH}"

_native_path() {
  if command -v cygpath &>/dev/null; then cygpath -m "$1"; else echo "$1"; fi
}

# Create config with RBAC enabled
cat > "$FIXTURE_DIR/didio.config.json" <<'JSON'
{
  "max_parallel": 4,
  "rbac": {
    "enabled": true,
    "enforce": true,
    "default_role": "operator",
    "roles": {
      "operator": { "permissions": ["*"] },
      "developer": { "permissions": ["pipeline.start", "pipeline.pause", "pipeline.resume", "card.create", "card.view", "board.view", "squad.scan", "agent.spawn"] },
      "viewer": { "permissions": ["card.view", "board.view", "squad.scan", "report.view"] },
      "auditor": { "permissions": ["audit.*", "report.view", "card.view", "board.view"] }
    },
    "users": {
      "alice": "operator",
      "bob": "developer",
      "carol": "viewer",
      "dave": "auditor"
    }
  }
}
JSON

# Create logs directories
mkdir -p "$FIXTURE_DIR/logs/agents"
mkdir -p "$FIXTURE_DIR/logs/warroom/cards"

echo "=== F80 RBAC E2E Tests ==="

# --- Test 1: Library loads ---
echo ""
echo "Test 1: Library loads without errors"
if source "$SCRIPT_DIR/lib/rbac.sh" 2>/dev/null; then
  _pass "Library sourced successfully"
else
  _fail "Library failed to source"
fi

# --- Test 2: rbac_check allows operator all actions ---
echo ""
echo "Test 2: rbac_check allows operator all actions"
if rbac_check "alice" "pipeline.start" 2>/dev/null; then
  if rbac_check "alice" "some.random.action" 2>/dev/null; then
    _pass "Operator allowed all actions"
  else
    _fail "Operator denied a random action"
  fi
else
  _fail "Operator denied pipeline.start"
fi

# --- Test 3: rbac_check denies viewer pipeline.start ---
echo ""
echo "Test 3: rbac_check denies viewer pipeline.start"
if rbac_check "carol" "pipeline.start" 2>/dev/null; then
  _fail "Viewer was allowed pipeline.start (should be denied)"
else
  _pass "Viewer correctly denied pipeline.start"
fi

# --- Test 4: rbac_check handles wildcard permissions ---
echo ""
echo "Test 4: rbac_check handles wildcard permissions (auditor audit.*)"
if rbac_check "dave" "audit.scan" 2>/dev/null; then
  if rbac_check "dave" "audit.report" 2>/dev/null; then
    _pass "Auditor wildcard audit.* works correctly"
  else
    _fail "Auditor denied audit.report"
  fi
else
  _fail "Auditor denied audit.scan"
fi

# --- Test 5: rbac_assign adds user-role mapping ---
echo ""
echo "Test 5: rbac_assign adds user-role mapping"
rbac_assign "eve" "developer" 2>/dev/null
eve_role="$(python3 -c "
import json
with open('$(_native_path "$FIXTURE_DIR/didio.config.json")') as f:
    d = json.load(f)
print(d.get('rbac',{}).get('users',{}).get('eve',''))
")"
if [[ "$eve_role" == "developer" ]]; then
  _pass "rbac_assign added eve -> developer"
else
  _fail "rbac_assign failed: eve_role=$eve_role"
fi

# --- Test 6: rbac_current_user falls back to defaults ---
echo ""
echo "Test 6: rbac_current_user falls back to defaults"
# Test with DIDIO_USER set
export DIDIO_USER="test-operator"
user1="$(rbac_current_user)"
unset DIDIO_USER
user2="$(rbac_current_user)"
if [[ "$user1" == "test-operator" && -n "$user2" ]]; then
  _pass "rbac_current_user: DIDIO_USER=$user1, fallback=$user2"
else
  _fail "rbac_current_user: unexpected user1=$user1 user2=$user2"
fi

# --- Test 7: Assignments scanner reports current state ---
echo ""
echo "Test 7: Assignments scanner reports current state"
_rbac_scan_assignments
has_state="$(echo "$_RBAC_ASSIGN_FINDINGS" | python3 -c "
import json, sys
findings = json.load(sys.stdin)
has = any(f.get('type') == 'rbac_state' for f in findings)
print('yes' if has else 'no')
")"
if [[ "$has_state" == "yes" ]]; then
  _pass "Assignments scanner reports RBAC state"
else
  _fail "Assignments scanner missing rbac_state finding"
fi

# --- Test 8: Permissions scanner flags all-operator setup ---
echo ""
echo "Test 8: Permissions scanner flags all-operator setup"
# Create a config where everyone is operator
cat > "$FIXTURE_DIR/didio.config.json" <<'JSON'
{
  "max_parallel": 4,
  "rbac": {
    "enabled": true,
    "enforce": true,
    "default_role": "operator",
    "roles": {
      "operator": { "permissions": ["*"] },
      "developer": { "permissions": ["pipeline.start"] },
      "viewer": { "permissions": ["card.view"] }
    },
    "users": {
      "alice": "operator",
      "bob": "operator"
    }
  }
}
JSON
_rbac_scan_permissions
has_warning="$(echo "$_RBAC_PERMS_FINDINGS" | python3 -c "
import json, sys
findings = json.load(sys.stdin)
has = any(f.get('type') == 'overly_permissive' for f in findings)
print('yes' if has else 'no')
")"
if [[ "$has_warning" == "yes" ]]; then
  _pass "Permissions scanner flags all-operator setup"
else
  _fail "Permissions scanner did not flag all-operator setup"
fi

# Restore config for remaining tests
cat > "$FIXTURE_DIR/didio.config.json" <<'JSON'
{
  "max_parallel": 4,
  "rbac": {
    "enabled": true,
    "enforce": true,
    "default_role": "operator",
    "roles": {
      "operator": { "permissions": ["*"] },
      "developer": { "permissions": ["pipeline.start", "pipeline.pause", "pipeline.resume", "card.create", "card.view", "board.view", "squad.scan", "agent.spawn"] },
      "viewer": { "permissions": ["card.view", "board.view", "squad.scan", "report.view"] },
      "auditor": { "permissions": ["audit.*", "report.view", "card.view", "board.view"] }
    },
    "users": {
      "alice": "operator",
      "bob": "developer",
      "carol": "viewer",
      "dave": "auditor"
    }
  }
}
JSON

# --- Test 9: Report writer correct schema ---
echo ""
echo "Test 9: Report writer creates JSON with correct schema"
_rbac_scan_assignments
_rbac_scan_permissions
_rbac_scan_violations
_rbac_scan_hygiene
overall="$(_rbac_worst_status "$_RBAC_ASSIGN_STATUS" "$_RBAC_PERMS_STATUS" "$_RBAC_VIOLATIONS_STATUS" "$_RBAC_HYGIENE_STATUS")"
report_file="$(_rbac_write_report "$overall")"
if [[ -f "$report_file" ]]; then
  schema_ok="$(python3 -c "
import json, sys
with open(sys.argv[1]) as f:
    r = json.load(f)
ok = all(k in r for k in ['agent', 'report_id', 'timestamp', 'scanners', 'overall_status', 'summary'])
ok = ok and all(k in r['scanners'] for k in ['assignments', 'permissions', 'violations', 'hygiene'])
print('yes' if ok else 'no')
" "$(_native_path "$report_file")")"
  if [[ "$schema_ok" == "yes" ]]; then
    _pass "Report has correct schema"
  else
    _fail "Report missing required fields"
  fi
else
  _fail "Report file not created"
fi

# --- Test 10: Card dedup ---
echo ""
echo "Test 10: Card dedup (no duplicate cards created)"
# Create a card with known title first
mkdir -p "$FIXTURE_DIR/logs/warroom/cards"
cat > "$FIXTURE_DIR/logs/warroom/cards/WR-20261130-001.json" <<'JSON'
{
  "card_id": "WR-20261130-001",
  "title": "[RBAC] Overly Permissive",
  "status": "incoming"
}
JSON
# Make everyone operator to trigger overly_permissive finding
cat > "$FIXTURE_DIR/didio.config.json" <<'JSON'
{
  "max_parallel": 4,
  "rbac": {
    "enabled": true,
    "enforce": true,
    "default_role": "operator",
    "roles": {
      "operator": { "permissions": ["*"] }
    },
    "users": {
      "alice": "operator"
    }
  }
}
JSON
_rbac_scan_permissions
_RBAC_ASSIGN_FINDINGS="[]"
_RBAC_VIOLATIONS_FINDINGS="[]"
_RBAC_HYGIENE_FINDINGS="[]"
_rbac_create_cards 2>/dev/null || true
# Count cards - should still be just 1 (the pre-existing one)
card_count="$(ls "$FIXTURE_DIR/logs/warroom/cards/"*.json 2>/dev/null | wc -l | tr -d ' ')"
if [[ "$card_count" -le 1 ]]; then
  _pass "Card dedup works (count=$card_count)"
else
  _fail "Card dedup failed (expected <=1, got $card_count)"
fi

# Restore config
cat > "$FIXTURE_DIR/didio.config.json" <<'JSON'
{
  "max_parallel": 4,
  "rbac": {
    "enabled": true,
    "enforce": true,
    "default_role": "operator",
    "roles": {
      "operator": { "permissions": ["*"] },
      "developer": { "permissions": ["pipeline.start", "pipeline.pause", "pipeline.resume", "card.create", "card.view", "board.view", "squad.scan", "agent.spawn"] },
      "viewer": { "permissions": ["card.view", "board.view", "squad.scan", "report.view"] },
      "auditor": { "permissions": ["audit.*", "report.view", "card.view", "board.view"] }
    },
    "users": {
      "alice": "operator",
      "bob": "developer",
      "carol": "viewer",
      "dave": "auditor"
    }
  }
}
JSON

# --- Test 11: CLI help ---
echo ""
echo "Test 11: CLI help responds correctly"
help_output="$(bash "$SCRIPT_DIR/bin/didio-rbac.sh" help 2>&1 || true)"
if echo "$help_output" | grep -q "SUBCOMMANDS\|USAGE\|subcommand"; then
  _pass "CLI help responds correctly"
else
  _fail "CLI help output unexpected: $help_output"
fi

# --- Test 12: Config has rbac entries ---
echo ""
echo "Test 12: Config has rbac entries"
has_rbac="$(python3 -c "
import json
with open('$(_native_path "$SCRIPT_DIR/didio.config.json")') as f:
    d = json.load(f)
rbac = d.get('rbac', {})
ok = 'enabled' in rbac and 'enforce' in rbac and 'roles' in rbac and 'users' in rbac and 'default_role' in rbac
roles = rbac.get('roles', {})
ok = ok and 'operator' in roles and 'developer' in roles and 'viewer' in roles and 'auditor' in roles
print('yes' if ok else 'no')
")"
if [[ "$has_rbac" == "yes" ]]; then
  _pass "Config has rbac block with required fields"
else
  _fail "Config missing rbac block or required fields"
fi

# --- Summary ---
echo ""
echo "=== F80 Results: $PASS passed, $FAIL failed, $TOTAL total ==="
if [[ $FAIL -gt 0 ]]; then exit 1; fi
exit 0
