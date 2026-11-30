#!/usr/bin/env bash
# F86 -- Self-Tuning Agents E2E Tests (12 TAP)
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

# Create config with tuning enabled
cat > "$FIXTURE_DIR/didio.config.json" <<'JSON'
{
  "tuning": {
    "enabled": true,
    "auto_suggest": false,
    "min_features_for_analysis": 2,
    "declining_threshold_pct": 10,
    "max_pending_suggestions": 20,
    "prompt_staleness_days": 14
  }
}
JSON

# Create pipeline state files with stages
mkdir -p "$FIXTURE_DIR/logs/agents"

# Pipeline F80: developer done, qa done
python3 -c "
import json
from datetime import datetime, timezone, timedelta
ts = (datetime.now(timezone.utc) - timedelta(days=10)).strftime('%Y-%m-%dT%H:%M:%SZ')
d = {
    'feature': 'F80',
    'status': 'done',
    'exit_code': 0,
    'updated_at': ts,
    'stages': {
        'architect': {'status': 'done', 'exit_code': 0, 'duration_seconds': 120},
        'developer': {'status': 'done', 'exit_code': 0, 'duration_seconds': 300},
        'qa': {'status': 'done', 'exit_code': 0, 'duration_seconds': 180}
    }
}
with open('$(_native_path "$FIXTURE_DIR/logs/agents/pipeline-F80.state.json")', 'w') as f:
    json.dump(d, f, indent=2)
"

# Pipeline F81: developer done, qa failed
python3 -c "
import json
from datetime import datetime, timezone, timedelta
ts = (datetime.now(timezone.utc) - timedelta(days=8)).strftime('%Y-%m-%dT%H:%M:%SZ')
d = {
    'feature': 'F81',
    'status': 'failed',
    'exit_code': 1,
    'updated_at': ts,
    'stages': {
        'architect': {'status': 'done', 'exit_code': 0, 'duration_seconds': 90},
        'developer': {'status': 'done', 'exit_code': 0, 'duration_seconds': 400},
        'qa': {'status': 'failed', 'exit_code': 1, 'duration_seconds': 60}
    }
}
with open('$(_native_path "$FIXTURE_DIR/logs/agents/pipeline-F81.state.json")', 'w') as f:
    json.dump(d, f, indent=2)
"

# Pipeline F82: developer done, qa done
python3 -c "
import json
from datetime import datetime, timezone, timedelta
ts = (datetime.now(timezone.utc) - timedelta(days=6)).strftime('%Y-%m-%dT%H:%M:%SZ')
d = {
    'feature': 'F82',
    'status': 'done',
    'exit_code': 0,
    'updated_at': ts,
    'stages': {
        'architect': {'status': 'done', 'exit_code': 0, 'duration_seconds': 100},
        'developer': {'status': 'done', 'exit_code': 0, 'duration_seconds': 350},
        'qa': {'status': 'done', 'exit_code': 0, 'duration_seconds': 200}
    }
}
with open('$(_native_path "$FIXTURE_DIR/logs/agents/pipeline-F82.state.json")', 'w') as f:
    json.dump(d, f, indent=2)
"

# Create stale prompt files
mkdir -p "$FIXTURE_DIR/agents/prompts"
echo "# Developer prompt" > "$FIXTURE_DIR/agents/prompts/developer.md"
echo "# QA prompt" > "$FIXTURE_DIR/agents/prompts/qa.md"
# Make prompts old
touch -t 202610010000 "$FIXTURE_DIR/agents/prompts/developer.md" 2>/dev/null || true
touch -t 202610010000 "$FIXTURE_DIR/agents/prompts/qa.md" 2>/dev/null || true

# Source library
source "$SCRIPT_DIR/lib/self-tuning.sh"

echo ""
echo "====================================="
echo "  F86 Self-Tuning E2E Tests"
echo "====================================="
echo ""

# --- Test 1: Library loads ---
echo "T01: Library loads"
if type tune_analyze_outcomes &>/dev/null && \
   type tune_suggest &>/dev/null && \
   type tune_apply &>/dev/null && \
   type tune_reject &>/dev/null && \
   type tune_history &>/dev/null && \
   type tune_scan_all &>/dev/null; then
  _pass "All self-tuning functions are defined"
else
  _fail "Some self-tuning functions missing"
fi

# --- Test 2: Analyze outcomes computes metrics ---
echo "T02: Analyze outcomes computes metrics"
OUTPUT="$(tune_analyze_outcomes developer 2>/dev/null)"
if echo "$OUTPUT" | python3 -c "
import json,sys
d = json.load(sys.stdin)
assert d.get('role') == 'developer', 'wrong role'
assert d.get('total_participations') == 3, f'expected 3, got {d.get(\"total_participations\")}'
assert d.get('success_count') == 3, f'expected 3 success, got {d.get(\"success_count\")}'
assert d.get('success_rate_pct') == 100.0, f'expected 100%, got {d.get(\"success_rate_pct\")}'
assert d.get('avg_duration_seconds') is not None, 'missing avg_duration'
" 2>/dev/null; then
  _pass "Analyze outcomes computed developer metrics correctly"
else
  _fail "Analyze outcomes metrics incorrect"
fi

# --- Test 3: Analyze handles empty data gracefully ---
echo "T03: Analyze handles empty data"
EMPTY_DIR="$(mktemp -d)"
trap 'rm -rf "$FIXTURE_DIR" "$EMPTY_DIR"' EXIT
mkdir -p "$EMPTY_DIR/logs/agents"
cat > "$EMPTY_DIR/didio.config.json" <<'JSON'
{"tuning":{"enabled":true,"min_features_for_analysis":2}}
JSON
OUTPUT="$(DIDIO_PROJECT_ROOT="$EMPTY_DIR" tune_analyze_outcomes nonexistent_role 2>/dev/null)"
if echo "$OUTPUT" | python3 -c "
import json,sys
d = json.load(sys.stdin)
assert d.get('total_participations') == 0
" 2>/dev/null; then
  _pass "Empty data returns 0 participations gracefully"
else
  _fail "Empty data handling failed"
fi

# --- Test 4: Suggest generates suggestion with correct schema ---
echo "T04: Suggest generates correct schema"
# First create a qa analysis with failures
OUTPUT="$(tune_analyze_outcomes qa 2>/dev/null)"
SUGGEST_OUT="$(tune_suggest qa 2>/dev/null)"
if echo "$SUGGEST_OUT" | python3 -c "
import json,sys
d = json.load(sys.stdin)
assert 'suggestions' in d, 'missing suggestions key'
assert 'message' in d, 'missing message key'
# qa has 1 failure out of 3 = 66.7%, below 70% threshold
suggestions = d.get('suggestions', [])
for s in suggestions:
    assert 'id' in s, 'missing id'
    assert 'role' in s, 'missing role'
    assert 'suggestion' in s, 'missing suggestion'
    assert 'reasoning' in s, 'missing reasoning'
    assert 'expected_impact' in s, 'missing expected_impact'
    assert s.get('status') == 'pending', 'status not pending'
    assert 'created_at' in s, 'missing created_at'
" 2>/dev/null; then
  _pass "Suggestion schema is correct"
else
  _fail "Suggestion schema invalid"
fi

# --- Test 5: Apply marks suggestion as applied ---
echo "T05: Apply marks suggestion"
# Find a suggestion ID
SID="$(python3 -c "
import json, sys, os
sf = os.path.join('$(_native_path "$FIXTURE_DIR")', 'logs', 'agents', 'tuning-suggestions.json')
if os.path.isfile(sf):
    with open(sf) as f:
        ss = json.load(f)
    pending = [s for s in ss if s.get('status') == 'pending']
    if pending:
        print(pending[0]['id'])
    else:
        print('')
else:
    print('')
" 2>/dev/null)"

if [[ -n "$SID" ]]; then
  APPLY_OUT="$(tune_apply "$SID" 2>/dev/null)"
  if echo "$APPLY_OUT" | python3 -c "
import json,sys
d = json.load(sys.stdin)
assert d.get('ok') == True, 'apply failed'
assert d.get('status') == 'applied', 'status not applied'
" 2>/dev/null; then
    _pass "Apply marked suggestion $SID as applied"
  else
    _fail "Apply did not return ok"
  fi
else
  # No pending suggestions, create one manually for testing
  python3 -c "
import json, os
sf = os.path.join('$(_native_path "$FIXTURE_DIR")', 'logs', 'agents', 'tuning-suggestions.json')
os.makedirs(os.path.dirname(sf), exist_ok=True)
with open(sf, 'w') as f:
    json.dump([{'id': 'TUNE-9999', 'role': 'test', 'suggestion': 'test', 'reasoning': 'test', 'expected_impact': 'test', 'status': 'pending', 'created_at': '2026-01-01T00:00:00Z'}], f)
" 2>/dev/null
  APPLY_OUT="$(tune_apply TUNE-9999 2>/dev/null)"
  if echo "$APPLY_OUT" | python3 -c "import json,sys; d=json.load(sys.stdin); assert d.get('ok')==True" 2>/dev/null; then
    _pass "Apply marked manually created suggestion as applied"
  else
    _fail "Apply failed on manual suggestion"
  fi
fi

# --- Test 6: Reject marks suggestion as rejected ---
echo "T06: Reject marks suggestion"
# Add a test suggestion to reject
python3 -c "
import json, os
sf = os.path.join('$(_native_path "$FIXTURE_DIR")', 'logs', 'agents', 'tuning-suggestions.json')
with open(sf, 'r') as f:
    ss = json.load(f)
ss.append({'id': 'TUNE-8888', 'role': 'test', 'suggestion': 'reject me', 'reasoning': 'test', 'expected_impact': 'test', 'status': 'pending', 'created_at': '2026-01-01T00:00:00Z'})
with open(sf, 'w') as f:
    json.dump(ss, f, indent=2)
" 2>/dev/null

REJECT_OUT="$(tune_reject TUNE-8888 "not applicable" 2>/dev/null)"
if echo "$REJECT_OUT" | python3 -c "
import json,sys
d = json.load(sys.stdin)
assert d.get('ok') == True, 'reject failed'
assert d.get('status') == 'rejected', 'status not rejected'
" 2>/dev/null; then
  _pass "Reject marked suggestion TUNE-8888 as rejected"
else
  _fail "Reject did not return ok"
fi

# --- Test 7: Outcomes scanner detects declining performance ---
echo "T07: Outcomes scanner detects declining"
# Create pipeline states that show declining qa performance
for i in 83 84 85 86 87; do
  python3 -c "
import json
from datetime import datetime, timezone, timedelta
ts = (datetime.now(timezone.utc) - timedelta(days=$((87-i)))).strftime('%Y-%m-%dT%H:%M:%SZ')
d = {
    'feature': 'F$i',
    'status': 'failed',
    'exit_code': 1,
    'updated_at': ts,
    'stages': {
        'qa': {'status': 'failed', 'exit_code': 1, 'duration_seconds': 60}
    }
}
with open('$(_native_path "$FIXTURE_DIR/logs/agents/pipeline-F$i.state.json")', 'w') as f:
    json.dump(d, f, indent=2)
" 2>/dev/null
done

_tune_scan_outcomes
if echo "$_TUNE_OUTCOMES_FINDINGS" | python3 -c "
import json,sys
findings = json.load(sys.stdin)
qa_findings = [f for f in findings if f.get('role') == 'qa']
# qa should be declining: overall has some success from F80/F82 but last 5 all failed
declining = [f for f in qa_findings if f.get('declining') == True]
sys.exit(0 if len(declining) > 0 else 1)
" 2>/dev/null; then
  _pass "Outcomes scanner detected declining qa performance"
else
  _fail "Outcomes scanner did not detect declining performance"
fi

# --- Test 8: Suggestions scanner reports pending count ---
echo "T08: Suggestions scanner reports pending"
_tune_scan_suggestions
if echo "$_TUNE_SUGGESTIONS_FINDINGS" | python3 -c "
import json,sys
findings = json.load(sys.stdin)
status_findings = [f for f in findings if f.get('type') == 'suggestions_status']
sys.exit(0 if len(status_findings) == 1 and 'pending' in status_findings[0] else 1)
" 2>/dev/null; then
  _pass "Suggestions scanner reports pending count"
else
  _fail "Suggestions scanner output incorrect"
fi

# --- Test 9: Report writer correct schema ---
echo "T09: Report writer schema"
tune_scan_all --dry-run 2>/dev/null
REPORT="$(ls -1t "$FIXTURE_DIR/logs/agents/tuning-report-"*.json 2>/dev/null | head -1)"
if [[ -n "$REPORT" ]] && python3 -c "
import json, sys
with open(sys.argv[1], 'r') as f:
    r = json.load(f)
assert r.get('agent') == 'self-tuning', 'agent field mismatch'
assert 'outcomes' in r.get('scanners', {}), 'missing outcomes scanner'
assert 'suggestions' in r.get('scanners', {}), 'missing suggestions scanner'
assert 'effectiveness' in r.get('scanners', {}), 'missing effectiveness scanner'
assert 'prompts' in r.get('scanners', {}), 'missing prompts scanner'
assert 'summary' in r, 'missing summary'
assert 'total_findings' in r.get('summary', {}), 'missing total_findings'
" "$(_native_path "$REPORT")" 2>/dev/null; then
  _pass "Report has correct schema with all 4 scanners"
else
  _fail "Report schema invalid"
fi

# --- Test 10: Card dedup ---
echo "T10: Card dedup"
# Create a card that would match a tuning card title
mkdir -p "$FIXTURE_DIR/logs/warroom/cards"
python3 -c "
import json, os
card = {
    'card_id': 'WR-TEST-DUP',
    'title': '[Tuning] Role Outcomes',
    'status': 'incoming',
    'created_at': '2026-11-30T00:00:00Z'
}
with open(os.path.join('$(_native_path "$FIXTURE_DIR")', 'logs', 'warroom', 'cards', 'WR-TEST-DUP.json'), 'w') as f:
    json.dump(card, f, indent=2)
" 2>/dev/null

# Run scan (non-dry-run) -- should NOT create duplicate
CARD_COUNT_BEFORE="$(ls -1 "$FIXTURE_DIR/logs/warroom/cards/" 2>/dev/null | wc -l)"
tune_scan_all 2>/dev/null
CARD_COUNT_AFTER="$(ls -1 "$FIXTURE_DIR/logs/warroom/cards/" 2>/dev/null | wc -l)"

# Check that no card with duplicate title was created
DUP_COUNT="$(python3 -c "
import json, glob, os
cards_dir = os.path.join('$(_native_path "$FIXTURE_DIR")', 'logs', 'warroom', 'cards')
count = 0
for cf in glob.glob(os.path.join(cards_dir, '*.json')):
    with open(cf) as f:
        c = json.load(f)
    if c.get('title') == '[Tuning] Role Outcomes':
        count += 1
print(count)
" 2>/dev/null)"

if [[ "$DUP_COUNT" == "1" ]]; then
  _pass "Card dedup: only 1 card with matching title"
else
  _fail "Card dedup failed: found $DUP_COUNT cards with same title"
fi

# --- Test 11: CLI help ---
echo "T11: CLI help"
HELP_OUT="$("$SCRIPT_DIR/bin/didio-tune.sh" --help 2>/dev/null || true)"
if echo "$HELP_OUT" | grep -q "SUBCOMMANDS" && echo "$HELP_OUT" | grep -q "suggest" && echo "$HELP_OUT" | grep -q "analyze"; then
  _pass "CLI help text contains subcommands"
else
  _fail "CLI help text incomplete"
fi

# --- Test 12: Config has tuning entries ---
echo "T12: Config has tuning entries"
if python3 -c "
import json, sys
with open(sys.argv[1], 'r') as f:
    d = json.load(f)
t = d.get('tuning', {})
assert 'enabled' in t, 'missing enabled'
assert 'auto_suggest' in t, 'missing auto_suggest'
assert 'min_features_for_analysis' in t, 'missing min_features_for_analysis'
assert 'declining_threshold_pct' in t, 'missing declining_threshold_pct'
assert 'max_pending_suggestions' in t, 'missing max_pending_suggestions'
assert 'prompt_staleness_days' in t, 'missing prompt_staleness_days'
" "$(_native_path "$SCRIPT_DIR/didio.config.json")" 2>/dev/null; then
  _pass "Config has all tuning entries"
else
  _fail "Config missing tuning entries"
fi

echo ""
echo "====================================="
echo "  Results: $PASS passed, $FAIL failed (of $TOTAL)"
echo "====================================="

[[ $FAIL -eq 0 ]] && exit 0 || exit 1
