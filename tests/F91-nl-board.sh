#!/usr/bin/env bash
# F91 -- Natural Language Board E2E Tests (12 TAP)
set -euo pipefail

PASS=0; FAIL=0; TOTAL=0
_pass() { PASS=$((PASS+1)); TOTAL=$((TOTAL+1)); echo "  PASS: $1"; }
_fail() { FAIL=$((FAIL+1)); TOTAL=$((TOTAL+1)); echo "  FAIL: $1"; }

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

# Create config with nl_board enabled
cat > "$FIXTURE_DIR/didio.config.json" <<'JSON'
{
  "nl_board": {
    "enabled": true,
    "fuzzy_matching": true,
    "confidence_threshold": 0.6,
    "log_interactions": true
  },
  "providers": { "claude": { "bin": "claude", "default": true, "enabled": true, "api_key_env": "ANTHROPIC_API_KEY" } },
  "models": { "architect": { "model": "opus", "fallback": "sonnet" } }
}
JSON

# Create card fixtures for testing
mkdir -p "$FIXTURE_DIR/logs/warroom/cards"
mkdir -p "$FIXTURE_DIR/logs/agents"

python3 -c "
import json
from datetime import datetime, timezone
now = datetime.now(timezone.utc)
date_str = now.strftime('%Y%m%d')
card = {
    'card_id': f'WR-{date_str}-001',
    'title': 'Fix login bug',
    'body': 'Test card',
    'source': 'test',
    'created_at': now.strftime('%Y-%m-%dT%H:%M:%SZ'),
    'updated_at': None,
    'status': 'incoming',
    'priority_suggestion': 'medium',
    'overlord_assessment': None,
    'promoted_to': None,
    'tags': ['test'],
    'source_agent': 'test',
    'source_feature': None
}
path = '$(_native_path "$FIXTURE_DIR/logs/warroom/cards")' + f'/WR-{date_str}-001.json'
with open(path, 'w') as f:
    json.dump(card, f, indent=2)

# Second card for defer test
card2 = dict(card)
card2['card_id'] = f'WR-{date_str}-002'
card2['title'] = 'Refactor DB layer'
path2 = '$(_native_path "$FIXTURE_DIR/logs/warroom/cards")' + f'/WR-{date_str}-002.json'
with open(path2, 'w') as f:
    json.dump(card2, f, indent=2)
"

# Get today's date for card IDs
TODAY="$(date -u +%Y%m%d)"

# Source the NL board library
source "$SCRIPT_DIR/lib/nl-board.sh"

echo "=== F91 — Natural Language Board E2E Tests ==="
echo ""

# --- Test 1: lib/nl-board.sh exists ---
if [[ -f "$SCRIPT_DIR/lib/nl-board.sh" ]]; then
  _pass "1 - lib/nl-board.sh exists"
else
  _fail "1 - lib/nl-board.sh exists"
fi

# --- Test 2: bin/didio-nl-board.sh exists ---
if [[ -f "$SCRIPT_DIR/bin/didio-nl-board.sh" && -x "$SCRIPT_DIR/bin/didio-nl-board.sh" ]]; then
  _pass "2 - bin/didio-nl-board.sh exists and is executable"
else
  _fail "2 - bin/didio-nl-board.sh exists and is executable"
fi

# --- Test 3: parse_intent "create a card about fixing the login bug" -> action=create ---
intent3="$(nlb_parse_intent "create a card about fixing the login bug")"
action3="$(echo "$intent3" | python3 -c "import json,sys; print(json.load(sys.stdin)['action'])")"
if [[ "$action3" == "create" ]]; then
  _pass "3 - parse_intent create -> action=create"
else
  _fail "3 - parse_intent create -> action=create (got: $action3)"
fi

# --- Test 4: parse_intent "promote WR-${TODAY}-001" -> action=promote, target card ID ---
intent4="$(nlb_parse_intent "promote WR-${TODAY}-001")"
action4="$(echo "$intent4" | python3 -c "import json,sys; print(json.load(sys.stdin)['action'])")"
target4="$(echo "$intent4" | python3 -c "import json,sys; print(json.load(sys.stdin)['parameters']['card_id'])")"
if [[ "$action4" == "promote" && "$target4" == "WR-${TODAY}-001" ]]; then
  _pass "4 - parse_intent promote -> action=promote, card_id=WR-${TODAY}-001"
else
  _fail "4 - parse_intent promote -> action=promote, card_id (got: action=$action4, target=$target4)"
fi

# --- Test 5: parse_intent "defer WR-${TODAY}-002" -> action=defer ---
intent5="$(nlb_parse_intent "defer WR-${TODAY}-002")"
action5="$(echo "$intent5" | python3 -c "import json,sys; print(json.load(sys.stdin)['action'])")"
if [[ "$action5" == "defer" ]]; then
  _pass "5 - parse_intent defer -> action=defer"
else
  _fail "5 - parse_intent defer -> action=defer (got: $action5)"
fi

# --- Test 6: parse_intent "what's in the war room?" -> action=query ---
intent6="$(nlb_parse_intent "what's in the war room?")"
action6="$(echo "$intent6" | python3 -c "import json,sys; print(json.load(sys.stdin)['action'])")"
if [[ "$action6" == "query" ]]; then
  _pass "6 - parse_intent query -> action=query"
else
  _fail "6 - parse_intent query -> action=query (got: $action6)"
fi

# --- Test 7: parse_intent "show board status" -> action=status ---
intent7="$(nlb_parse_intent "show board status")"
action7="$(echo "$intent7" | python3 -c "import json,sys; print(json.load(sys.stdin)['action'])")"
if [[ "$action7" == "status" ]]; then
  _pass "7 - parse_intent status -> action=status"
else
  _fail "7 - parse_intent status -> action=status (got: $action7)"
fi

# --- Test 8: parse_intent "prioritize WR-001 as high" -> action=prioritize ---
intent8="$(nlb_parse_intent "prioritize WR-001 as high")"
action8="$(echo "$intent8" | python3 -c "import json,sys; print(json.load(sys.stdin)['action'])")"
if [[ "$action8" == "prioritize" ]]; then
  _pass "8 - parse_intent prioritize -> action=prioritize"
else
  _fail "8 - parse_intent prioritize -> action=prioritize (got: $action8)"
fi

# --- Test 9: execute_intent creates card from create intent ---
create_intent='{"action":"create","target":"Test NL card","parameters":{"title":"Test NL card"},"confidence":0.95,"original_text":"create a card about Test NL card"}'
exec_result9="$(nlb_execute_intent "$create_intent")"
success9="$(echo "$exec_result9" | python3 -c "import json,sys; print(json.load(sys.stdin)['success'])")"
card_id9="$(echo "$exec_result9" | python3 -c "import json,sys; print(json.load(sys.stdin).get('card_id',''))")"
if [[ "$success9" == "True" && -n "$card_id9" ]]; then
  # Verify the card file was created
  card_file9="$FIXTURE_DIR/logs/warroom/cards/${card_id9}.json"
  if [[ -f "$card_file9" ]]; then
    _pass "9 - execute_intent creates card ($card_id9)"
  else
    _fail "9 - execute_intent creates card (file not found: $card_file9)"
  fi
else
  _fail "9 - execute_intent creates card (success=$success9, card_id=$card_id9)"
fi

# --- Test 10: suggest_completion returns suggestions ---
suggestions="$(nlb_suggest_completion "cre")"
count10="$(echo "$suggestions" | python3 -c "import json,sys; print(json.load(sys.stdin)['count'])")"
if [[ "$count10" -gt 0 ]]; then
  _pass "10 - suggest_completion returns $count10 suggestion(s)"
else
  _fail "10 - suggest_completion returns suggestions (count=$count10)"
fi

# --- Test 11: _nlb_scan_patterns reports pattern coverage ---
pat_result="$(_nlb_scan_patterns)"
pat_total="$(echo "$pat_result" | python3 -c "import json,sys; print(json.load(sys.stdin)['findings'][0]['total_patterns'])")"
if [[ "$pat_total" -gt 0 ]]; then
  _pass "11 - _nlb_scan_patterns reports $pat_total patterns"
else
  _fail "11 - _nlb_scan_patterns reports pattern coverage (total=$pat_total)"
fi

# --- Test 12: Config validation accepts nl_board key ---
# Source validate-config and check that nl_board doesn't produce a warning
source "$SCRIPT_DIR/lib/validate-config.sh"
val_output="$(validate_config "$FIXTURE_DIR/didio.config.json" 2>&1)" || true
if echo "$val_output" | grep -q 'unknown top-level key "nl_board"'; then
  _fail "12 - Config validation accepts nl_board key (got unknown key warning)"
else
  _pass "12 - Config validation accepts nl_board key"
fi

echo ""
echo "=== Results: $PASS passed, $FAIL failed, $TOTAL total ==="
[[ $FAIL -eq 0 ]] && exit 0 || exit 1
