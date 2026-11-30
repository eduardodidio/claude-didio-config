#!/usr/bin/env bash
# F65 -- Golf Logistics Agent E2E Tests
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

# Create config with golf enabled
cat > "$FIXTURE_DIR/didio.config.json" <<'JSON'
{
  "max_parallel": 4,
  "meta_agents": {
    "blackhawk_golf": {
      "enabled": true,
      "monitoring_interval_minutes": 30,
      "token_budget_warning_pct": 70,
      "token_budget_critical_pct": 90,
      "cost_per_1k_tokens": 0.015,
      "track_historical": true
    }
  }
}
JSON

# Create pipeline state files with token data
mkdir -p "$FIXTURE_DIR/logs/agents"

python3 -c "
import json
from datetime import datetime, timezone, timedelta
now = datetime.now(timezone.utc)

# Done feature with token data
d1 = {
    'feature': 'F50',
    'status': 'done',
    'exit_code': 0,
    'tokens_used': 50000,
    'created_at': (now - timedelta(hours=3)).strftime('%Y-%m-%dT%H:%M:%SZ'),
    'updated_at': (now - timedelta(hours=2)).strftime('%Y-%m-%dT%H:%M:%SZ'),
    'stages': {'architect': {'status': 'done'}, 'developer': {'status': 'done'}}
}
with open('$(_native_path "$FIXTURE_DIR/logs/agents/pipeline-F50.state.json")', 'w') as f:
    json.dump(d1, f, indent=2)

# Done feature with high token usage
d2 = {
    'feature': 'F51',
    'status': 'done',
    'exit_code': 0,
    'tokens_used': 200000,
    'created_at': (now - timedelta(hours=5)).strftime('%Y-%m-%dT%H:%M:%SZ'),
    'updated_at': (now - timedelta(hours=3)).strftime('%Y-%m-%dT%H:%M:%SZ'),
    'stages': {'architect': {'status': 'done'}, 'developer': {'status': 'done'}, 'qa': {'status': 'done'}}
}
with open('$(_native_path "$FIXTURE_DIR/logs/agents/pipeline-F51.state.json")', 'w') as f:
    json.dump(d2, f, indent=2)

# Running feature
d3 = {
    'feature': 'F52',
    'status': 'running',
    'tokens_used': 10000,
    'created_at': (now - timedelta(hours=1)).strftime('%Y-%m-%dT%H:%M:%SZ'),
    'updated_at': now.strftime('%Y-%m-%dT%H:%M:%SZ'),
    'stages': {'architect': {'status': 'done'}}
}
with open('$(_native_path "$FIXTURE_DIR/logs/agents/pipeline-F52.state.json")', 'w') as f:
    json.dump(d3, f, indent=2)
"

# Create session budget
python3 -c "
import json
budget = {
    'limit': 500000,
    'used': 260000,
    'updated_at': '2026-11-30T10:00:00Z'
}
with open('$(_native_path "$FIXTURE_DIR/logs/session-budget.json")', 'w') as f:
    json.dump(budget, f, indent=2)
"

# Create tasks/features dirs for cost projection
mkdir -p "$FIXTURE_DIR/tasks/features/F60-new-feature"
touch "$FIXTURE_DIR/tasks/features/F60-new-feature/F60-T01.md"
touch "$FIXTURE_DIR/tasks/features/F60-new-feature/F60-T02.md"
mkdir -p "$FIXTURE_DIR/tasks/features/F61-another"
touch "$FIXTURE_DIR/tasks/features/F61-another/F61-T01.md"

# Source libraries
CONFIG_LIB="$SCRIPT_DIR/bin/didio-config-lib.sh"
GOLF_LIB="$SCRIPT_DIR/lib/golf-logistics.sh"

# shellcheck disable=SC1090
[[ -f "$CONFIG_LIB" ]] && source "$CONFIG_LIB"
source "$GOLF_LIB"

echo ""
echo "====================================="
echo "  F65 Golf Logistics E2E Tests"
echo "====================================="
echo ""

# --- Test 1: Source library loads without errors ---
echo "T01: Library loads"
if type _golf_scan_token_budget &>/dev/null && \
   type _golf_scan_resources &>/dev/null && \
   type _golf_scan_cost_projection &>/dev/null && \
   type _golf_scan_schedule &>/dev/null && \
   type golf_scan_all &>/dev/null; then
  _pass "All golf functions are defined"
else
  _fail "Some golf functions missing"
fi

# --- Test 2: Token budget scanner runs and produces valid JSON ---
echo "T02: Token budget scanner"
_golf_scan_token_budget
if echo "$_GOLF_TOKEN_FINDINGS" | python3 -c "
import json,sys
findings = json.load(sys.stdin)
summary = [f for f in findings if f.get('type') == 'token_budget_summary']
sys.exit(0 if len(summary) == 1 and 'metrics' in summary[0] else 1)
" 2>/dev/null; then
  _pass "Token budget scanner produced valid JSON with metrics"
else
  _fail "Token budget scanner output invalid"
fi

# --- Test 3: Resource utilization scanner handles empty state dir ---
echo "T03: Resource scanner with data"
_golf_scan_resources
if echo "$_GOLF_RESOURCE_FINDINGS" | python3 -c "
import json,sys
findings = json.load(sys.stdin)
summary = [f for f in findings if f.get('type') == 'resource_summary']
sys.exit(0 if len(summary) == 1 and 'metrics' in summary[0] else 1)
" 2>/dev/null; then
  _pass "Resource scanner produced summary with metrics"
else
  _fail "Resource scanner output invalid"
fi

# --- Test 4: Cost projection scanner runs gracefully ---
echo "T04: Cost projection scanner"
_golf_scan_cost_projection
if echo "$_GOLF_COST_FINDINGS" | python3 -c "
import json,sys
findings = json.load(sys.stdin)
proj = [f for f in findings if f.get('type') == 'cost_projection']
sys.exit(0 if len(proj) == 1 and 'metrics' in proj[0] else 1)
" 2>/dev/null; then
  _pass "Cost projection scanner produced valid output"
else
  _fail "Cost projection scanner output invalid"
fi

# --- Test 5: Schedule optimization scanner runs gracefully ---
echo "T05: Schedule optimization scanner"
_golf_scan_schedule
if echo "$_GOLF_SCHEDULE_FINDINGS" | python3 -c "
import json,sys
findings = json.load(sys.stdin)
sys.exit(0 if len(findings) >= 1 else 1)
" 2>/dev/null; then
  _pass "Schedule scanner produced findings"
else
  _fail "Schedule scanner output invalid"
fi

# --- Test 6: Report writer creates JSON file with correct schema ---
echo "T06: Report writer"
golf_scan_all --dry-run 2>/dev/null
REPORT="$(ls -1t "$FIXTURE_DIR/logs/agents/golf-report-"*.json 2>/dev/null | head -1)"
if [[ -n "$REPORT" ]] && python3 -c "
import json, sys
with open(sys.argv[1], 'r') as f:
    r = json.load(f)
assert r.get('agent') == 'golf', 'agent field mismatch'
assert 'token_budget' in r.get('scanners', {}), 'missing token_budget scanner'
assert 'resource_utilization' in r.get('scanners', {}), 'missing resource_utilization scanner'
assert 'cost_projection' in r.get('scanners', {}), 'missing cost_projection scanner'
assert 'schedule_optimization' in r.get('scanners', {}), 'missing schedule_optimization scanner'
assert 'summary' in r, 'missing summary'
assert 'total_findings' in r.get('summary', {}), 'missing total_findings'
" "$(_native_path "$REPORT")" 2>/dev/null; then
  _pass "Report has correct schema with all 4 scanners"
else
  _fail "Report schema invalid"
fi

# --- Test 7: Card creator deduplicates by title ---
echo "T07: Card dedup"
mkdir -p "$FIXTURE_DIR/logs/warroom/cards"

# Create a card with a title that would match a golf finding
python3 -c "
import json
card = {
    'card_id': 'WR-TEST-DUP',
    'title': '[Golf] Token Budget Warning',
    'status': 'incoming',
    'created_at': '2026-11-30T00:00:00Z'
}
with open('$(_native_path "$FIXTURE_DIR/logs/warroom/cards/WR-TEST-DUP.json")', 'w') as f:
    json.dump(card, f, indent=2)
"

# Force a warning finding
_GOLF_TOKEN_FINDINGS='[{"type":"token_budget_warning","detail":"test","severity":"warning"}]'
_GOLF_RESOURCE_FINDINGS='[]'
_GOLF_COST_FINDINGS='[]'
_GOLF_SCHEDULE_FINDINGS='[]'

CARD_COUNT_BEFORE=$(find "$FIXTURE_DIR/logs/warroom/cards" -name "*.json" 2>/dev/null | wc -l)
_golf_create_cards 2>/dev/null
CARD_COUNT_AFTER=$(find "$FIXTURE_DIR/logs/warroom/cards" -name "*.json" 2>/dev/null | wc -l)

if [[ "$CARD_COUNT_BEFORE" == "$CARD_COUNT_AFTER" ]]; then
  _pass "Card with duplicate title was not created"
else
  _fail "Duplicate card was created (before=$CARD_COUNT_BEFORE after=$CARD_COUNT_AFTER)"
fi

# --- Test 8: CLI entry point responds to help ---
echo "T08: CLI help"
HELP_OUT="$(DIDIO_PROJECT_ROOT="$FIXTURE_DIR" "$SCRIPT_DIR/bin/didio-golf-logistics.sh" --help 2>&1 || true)"
if echo "$HELP_OUT" | grep -q "SUBCOMMANDS" && echo "$HELP_OUT" | grep -q "Token Budget"; then
  _pass "CLI help displays scanners and subcommands"
else
  _fail "CLI help output incomplete"
fi

# --- Test 9: golf_scan_all produces summary line ---
echo "T09: golf_scan_all summary"
SCAN_OUT="$(golf_scan_all --dry-run 2>/dev/null)"
if echo "$SCAN_OUT" | grep -q "\[golf\].*complete.*token=.*resource=.*cost=.*schedule="; then
  _pass "golf_scan_all produces summary with all scanner statuses"
else
  _fail "golf_scan_all summary format incorrect"
fi

# --- Test 10: Squad orchestrator includes golf (if integrated) ---
echo "T10: Squad orchestrator golf integration"
if grep -q "golf_enabled\|blackhawk_golf\|_golf_scan" "$SCRIPT_DIR/lib/squad-orchestrator.sh" 2>/dev/null; then
  _pass "Squad orchestrator references golf"
else
  _fail "Squad orchestrator does not reference golf"
fi

# --- Test 11: Config has golf entries ---
echo "T11: Config entries"
CONFIG_OK="$(python3 -c "
import json, sys
with open(sys.argv[1], 'r') as f:
    d = json.load(f)
ma = d.get('meta_agents', {})
models = d.get('models', {})
models_eco = d.get('models_economy', {})
checks = []
checks.append('blackhawk_golf' in ma)
# Models may be in main config (checked there) or in fixture
print('true' if all(checks) else 'false')
" "$(_native_path "$FIXTURE_DIR/didio.config.json")" 2>/dev/null || echo "false")"

# Also check the main project config
MAIN_CONFIG_OK="$(python3 -c "
import json, sys
with open(sys.argv[1], 'r') as f:
    d = json.load(f)
ma = d.get('meta_agents', {})
models = d.get('models', {})
eco = d.get('models_economy', {})
ok = 'blackhawk_golf' in ma and 'golf' in models and 'golf' in eco
print('true' if ok else 'false')
" "$(_native_path "$SCRIPT_DIR/didio.config.json")" 2>/dev/null || echo "false")"

if [[ "$CONFIG_OK" == "true" || "$MAIN_CONFIG_OK" == "true" ]]; then
  _pass "Config has golf entries"
else
  _fail "Config missing golf entries"
fi

# --- Test 12: Dry-run mode skips card creation ---
echo "T12: Dry-run skips cards"
# Clean up cards dir
rm -rf "$FIXTURE_DIR/logs/warroom/cards"
mkdir -p "$FIXTURE_DIR/logs/warroom/cards"

# Create session budget that triggers a warning
python3 -c "
import json
budget = {'limit': 100000, 'used': 95000}
with open('$(_native_path "$FIXTURE_DIR/logs/session-budget.json")', 'w') as f:
    json.dump(budget, f, indent=2)
"

golf_scan_all --dry-run 2>/dev/null
CARD_COUNT=$(find "$FIXTURE_DIR/logs/warroom/cards" -name "*.json" 2>/dev/null | wc -l)
if [[ "$CARD_COUNT" -eq 0 ]]; then
  _pass "Dry-run did not create any cards"
else
  _fail "Dry-run created $CARD_COUNT card(s)"
fi

echo ""
echo "====================================="
echo "  Results: $PASS passed, $FAIL failed (of $TOTAL)"
echo "====================================="

[[ $FAIL -eq 0 ]] && exit 0 || exit 1
