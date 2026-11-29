#!/usr/bin/env bash
# F55 — Echo Communications Agent E2E Tests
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

# Create config
cat > "$FIXTURE_DIR/didio.config.json" <<'JSON'
{
  "meta_agents": {
    "blackhawk_echo": {
      "enabled": true,
      "monitoring_interval_minutes": 15,
      "stale_card_days": 3
    }
  }
}
JSON

# Create pipeline state files
mkdir -p "$FIXTURE_DIR/logs/agents"

# Pipeline: done feature
python3 -c "
import json
from datetime import datetime, timezone
now = datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')
d = {
    'feature': 'F50',
    'status': 'done',
    'exit_code': 0,
    'updated_at': now,
    'stages': {'architect': {'status': 'done'}, 'developer': {'status': 'done'}, 'qa': {'status': 'done'}},
    'brief': 'Test feature 50'
}
with open('$(_native_path "$FIXTURE_DIR/logs/agents/pipeline-F50.state.json")', 'w') as f:
    json.dump(d, f, indent=2)
"

# Pipeline: failed feature
python3 -c "
import json
from datetime import datetime, timezone
now = datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')
d = {
    'feature': 'F51',
    'status': 'failed',
    'exit_code': 1,
    'updated_at': now,
    'error': 'Test failure'
}
with open('$(_native_path "$FIXTURE_DIR/logs/agents/pipeline-F51.state.json")', 'w') as f:
    json.dump(d, f, indent=2)
"

# Pipeline: escalated feature
python3 -c "
import json
from datetime import datetime, timezone
now = datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')
d = {
    'feature': 'F52',
    'status': 'escalated',
    'exit_code': 2,
    'updated_at': now
}
with open('$(_native_path "$FIXTURE_DIR/logs/agents/pipeline-F52.state.json")', 'w') as f:
    json.dump(d, f, indent=2)
"

# Create learnings files
mkdir -p "$FIXTURE_DIR/memory/agent-learnings"
cat > "$FIXTURE_DIR/memory/agent-learnings/developer.md" <<'MD'
# Developer Agent Learnings

## F50 -- 2026-11-29
**What worked:** Test fixture pattern.
**What to avoid:** Hardcoded paths.

## F45 -- 2026-11-28
**What worked:** Confidence gating.
MD

cat > "$FIXTURE_DIR/memory/agent-learnings/architect.md" <<'MD'
# Architect Agent Learnings

## F50 -- 2026-11-29
**What worked:** Wave 0 front-loading.
MD

# Create stale War Room cards
mkdir -p "$FIXTURE_DIR/logs/warroom/cards"

# Stale card (10 days old)
python3 -c "
import json
from datetime import datetime, timezone, timedelta
old = (datetime.now(timezone.utc) - timedelta(days=10)).strftime('%Y-%m-%dT%H:%M:%SZ')
card = {
    'card_id': 'WR-TEST-001',
    'title': 'Fix race condition',
    'status': 'incoming',
    'created_at': old,
    'priority_suggestion': 'high'
}
with open('$(_native_path "$FIXTURE_DIR/logs/warroom/cards/WR-TEST-001.json")', 'w') as f:
    json.dump(card, f, indent=2)
"

# Fresh card (1 day old - should NOT be flagged as stale)
python3 -c "
import json
from datetime import datetime, timezone, timedelta
recent = (datetime.now(timezone.utc) - timedelta(days=1)).strftime('%Y-%m-%dT%H:%M:%SZ')
card = {
    'card_id': 'WR-TEST-002',
    'title': 'New feature idea',
    'status': 'incoming',
    'created_at': recent,
    'priority_suggestion': 'medium'
}
with open('$(_native_path "$FIXTURE_DIR/logs/warroom/cards/WR-TEST-002.json")', 'w') as f:
    json.dump(card, f, indent=2)
"

# Stale triaging card (5 days old, stale_card_days=3)
python3 -c "
import json
from datetime import datetime, timezone, timedelta
old = (datetime.now(timezone.utc) - timedelta(days=5)).strftime('%Y-%m-%dT%H:%M:%SZ')
card = {
    'card_id': 'WR-TEST-003',
    'title': 'Schema validation',
    'status': 'triaging',
    'created_at': old,
    'priority_suggestion': 'medium'
}
with open('$(_native_path "$FIXTURE_DIR/logs/warroom/cards/WR-TEST-003.json")', 'w') as f:
    json.dump(card, f, indent=2)
"

# Source libraries
CONFIG_LIB="$SCRIPT_DIR/bin/didio-config-lib.sh"
ECHO_LIB="$SCRIPT_DIR/lib/echo-communications.sh"

# shellcheck disable=SC1090
[[ -f "$CONFIG_LIB" ]] && source "$CONFIG_LIB"
source "$ECHO_LIB"

echo ""
echo "====================================="
echo "  F55 Echo E2E Tests"
echo "====================================="
echo ""

# --- Test 1: Delivery scanner detects completed features ---
echo "T01: Delivery scanner"
_echo_scan_delivery
if echo "$_ECHO_DELIVERY_FINDINGS" | python3 -c "
import json,sys
findings = json.load(sys.stdin)
delivered = [f for f in findings if f.get('type') == 'delivered_feature']
failed = [f for f in findings if f.get('type') == 'failed_feature']
escalated = [f for f in findings if f.get('type') == 'escalated_feature']
sys.exit(0 if len(delivered) == 1 and len(failed) == 1 and len(escalated) == 1 else 1)
" 2>/dev/null; then
  _pass "Delivery scanner found 1 delivered, 1 failed, 1 escalated"
else
  _fail "Delivery scanner findings mismatch"
fi

# --- Test 2: Sprint summary produces metrics ---
echo "T02: Sprint summary scanner"
_echo_scan_sprint
if echo "$_ECHO_SPRINT_FINDINGS" | python3 -c "
import json,sys
findings = json.load(sys.stdin)
summary = [f for f in findings if f.get('type') == 'sprint_summary']
sys.exit(0 if len(summary) == 1 and 'metrics' in summary[0] else 1)
" 2>/dev/null; then
  _pass "Sprint summary with metrics generated"
else
  _fail "Sprint summary missing or no metrics"
fi

# --- Test 3: Sprint summary counts features correctly ---
echo "T03: Sprint summary counts"
if echo "$_ECHO_SPRINT_FINDINGS" | python3 -c "
import json,sys
findings = json.load(sys.stdin)
summary = [f for f in findings if f.get('type') == 'sprint_summary'][0]
m = summary['metrics']
sys.exit(0 if m['delivered'] == 1 and m['failed'] == 1 and m['escalated'] == 1 and m['total'] == 3 else 1)
" 2>/dev/null; then
  _pass "Sprint counts: 1 delivered, 1 failed, 1 escalated, 3 total"
else
  _fail "Sprint counts incorrect"
fi

# --- Test 4: Learnings digest scans roles ---
echo "T04: Learnings digest scanner"
_echo_scan_learnings
if echo "$_ECHO_LEARNINGS_FINDINGS" | python3 -c "
import json,sys
findings = json.load(sys.stdin)
digest = [f for f in findings if f.get('type') == 'learnings_digest']
sys.exit(0 if len(digest) == 1 and 'developer' in digest[0].get('roles',[]) and 'architect' in digest[0].get('roles',[]) else 1)
" 2>/dev/null; then
  _pass "Learnings digest found developer + architect roles"
else
  _fail "Learnings digest missing roles"
fi

# --- Test 5: Learnings digest counts entries ---
echo "T05: Learnings entry count"
if echo "$_ECHO_LEARNINGS_FINDINGS" | python3 -c "
import json,sys
findings = json.load(sys.stdin)
digest = [f for f in findings if f.get('type') == 'learnings_digest'][0]
sys.exit(0 if digest.get('total_entries', 0) == 3 else 1)
" 2>/dev/null; then
  _pass "Learnings digest counted 3 total entries (2 dev + 1 arch)"
else
  _fail "Learnings entry count incorrect"
fi

# --- Test 6: Stale card scanner detects old cards ---
echo "T06: Stale card scanner"
_echo_scan_stale_cards
if echo "$_ECHO_STALE_CARDS_FINDINGS" | python3 -c "
import json,sys
findings = json.load(sys.stdin)
stale = [f for f in findings if f.get('type') == 'stale_card']
sys.exit(0 if len(stale) == 2 else 1)
" 2>/dev/null; then
  _pass "Stale card scanner found 2 stale cards (WR-TEST-001 and WR-TEST-003)"
else
  _fail "Stale card scanner count incorrect"
fi

# --- Test 7: Fresh card is NOT flagged ---
echo "T07: Fresh card not flagged"
if echo "$_ECHO_STALE_CARDS_FINDINGS" | python3 -c "
import json,sys
findings = json.load(sys.stdin)
stale_ids = [f.get('card_id','') for f in findings if f.get('type') == 'stale_card']
sys.exit(0 if 'WR-TEST-002' not in stale_ids else 1)
" 2>/dev/null; then
  _pass "Fresh card WR-TEST-002 correctly excluded"
else
  _fail "Fresh card incorrectly flagged as stale"
fi

# --- Test 8: echo_scan_all produces report ---
echo "T08: Full scan produces report"
echo_scan_all --dry-run 2>/dev/null
REPORT="$(ls -1t "$FIXTURE_DIR/logs/agents/echo-report-"*.json 2>/dev/null | head -1)"
if [[ -n "$REPORT" ]] && python3 -c "
import json, sys
with open(sys.argv[1], 'r') as f:
    r = json.load(f)
assert r.get('agent') == 'echo', 'agent field mismatch'
assert 'delivery_report' in r.get('scanners', {}), 'missing delivery_report scanner'
assert 'sprint_summary' in r.get('scanners', {}), 'missing sprint_summary scanner'
assert 'learnings_digest' in r.get('scanners', {}), 'missing learnings_digest scanner'
assert 'stale_cards' in r.get('scanners', {}), 'missing stale_cards scanner'
assert 'summary' in r, 'missing summary'
assert 'total_findings' in r.get('summary', {}), 'missing total_findings'
" "$(_native_path "$REPORT")" 2>/dev/null; then
  _pass "Full scan report has correct structure"
else
  _fail "Full scan report structure invalid"
fi

# --- Test 9: Report generation (human-readable) ---
echo "T09: Human-readable delivery report"
OUTPUT="$(echo_generate_report 2>/dev/null)"
if echo "$OUTPUT" | grep -q "FEATURE DELIVERY REPORT" && echo "$OUTPUT" | grep -q "F50"; then
  _pass "Delivery report contains header and F50"
else
  _fail "Delivery report output incomplete"
fi

# --- Test 10: Learnings digest generation ---
echo "T10: Human-readable learnings digest"
OUTPUT="$(echo_generate_digest 2>/dev/null)"
if echo "$OUTPUT" | grep -q "LEARNINGS DIGEST" && echo "$OUTPUT" | grep -q "developer"; then
  _pass "Learnings digest contains header and developer role"
else
  _fail "Learnings digest output incomplete"
fi

# --- Test 11: Stale card status is warning ---
echo "T11: Stale cards produce warning status"
if [[ "$_ECHO_STALE_CARDS_STATUS" == "warning" ]]; then
  _pass "Stale cards status is 'warning'"
else
  _fail "Stale cards status is '$_ECHO_STALE_CARDS_STATUS' (expected 'warning')"
fi

# --- Test 12: Config toggle respected ---
echo "T12: Disabled echo exits"
cat > "$FIXTURE_DIR/didio.config.json" <<'JSON'
{
  "meta_agents": {
    "blackhawk_echo": {
      "enabled": false
    }
  }
}
JSON
if ! DIDIO_PROJECT_ROOT="$FIXTURE_DIR" "$SCRIPT_DIR/bin/didio-echo-comms.sh" scan --dry-run 2>/dev/null; then
  _pass "Echo correctly refuses to run when disabled"
else
  _fail "Echo ran despite being disabled"
fi

# Restore config for remaining tests
cat > "$FIXTURE_DIR/didio.config.json" <<'JSON'
{
  "meta_agents": {
    "blackhawk_echo": {
      "enabled": true,
      "monitoring_interval_minutes": 15,
      "stale_card_days": 3
    }
  }
}
JSON

# --- Test 13: Squad integration (echo functions are callable) ---
echo "T13: Echo scanner functions available for squad"
if type _echo_scan_delivery &>/dev/null && \
   type _echo_scan_sprint &>/dev/null && \
   type _echo_scan_learnings &>/dev/null && \
   type _echo_scan_stale_cards &>/dev/null && \
   type echo_scan_all &>/dev/null; then
  _pass "All echo scanner functions are defined"
else
  _fail "Some echo scanner functions missing"
fi

# --- Test 14: Empty data graceful degradation ---
echo "T14: Empty data graceful degradation"
EMPTY_DIR="$(mktemp -d)"
trap 'rm -rf "$FIXTURE_DIR" "$EMPTY_DIR"' EXIT
mkdir -p "$EMPTY_DIR/logs/agents"
cat > "$EMPTY_DIR/didio.config.json" <<'JSON'
{
  "meta_agents": {
    "blackhawk_echo": {
      "enabled": true,
      "stale_card_days": 7
    }
  }
}
JSON

DIDIO_PROJECT_ROOT="$EMPTY_DIR" _echo_scan_delivery
DIDIO_PROJECT_ROOT="$EMPTY_DIR" _echo_scan_sprint
DIDIO_PROJECT_ROOT="$EMPTY_DIR" _echo_scan_learnings
DIDIO_PROJECT_ROOT="$EMPTY_DIR" _echo_scan_stale_cards
if [[ "$_ECHO_DELIVERY_STATUS" == "ok" && "$_ECHO_SPRINT_STATUS" == "ok" && "$_ECHO_STALE_CARDS_STATUS" == "ok" ]]; then
  _pass "Empty directories produce ok status (graceful degradation)"
else
  _fail "Empty directory scan produced non-ok status"
fi

echo ""
echo "====================================="
echo "  Results: $PASS passed, $FAIL failed (of $TOTAL)"
echo "====================================="

[[ $FAIL -eq 0 ]] && exit 0 || exit 1
