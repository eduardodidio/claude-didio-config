#!/usr/bin/env bash
# F64 -- Foxtrot Engineering Agent E2E Tests (TAP format)
set -euo pipefail

PASS=0; FAIL=0; TOTAL=0
_pass() { PASS=$((PASS+1)); TOTAL=$((TOTAL+1)); echo "ok $TOTAL - $1"; }
_fail() { FAIL=$((FAIL+1)); TOTAL=$((TOTAL+1)); echo "not ok $TOTAL - $1"; }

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

# Create config
cat > "$FIXTURE_DIR/didio.config.json" <<'JSON'
{
  "meta_agents": {
    "blackhawk_foxtrot": {
      "enabled": true,
      "observes": ["handler", "gatekeeper"],
      "can_raise_cards": true,
      "monitoring_interval_minutes": 15,
      "auto_quickfix": false,
      "codehealth_patterns": ["TODO", "FIXME", "HACK", "XXX"]
    }
  }
}
JSON

# Create War Room cards (one quick-fix, one normal)
mkdir -p "$FIXTURE_DIR/logs/warroom/cards"
python3 -c "
import json
from datetime import datetime, timezone
now = datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')
card = {
    'card_id': 'WR-TEST-010',
    'title': 'Fix typo in readme',
    'body': 'This is a quick-fix item',
    'status': 'incoming',
    'created_at': now,
    'tags': ['quick-fix'],
    'priority_suggestion': 'low'
}
with open('$(_native_path "$FIXTURE_DIR/logs/warroom/cards/WR-TEST-010.json")', 'w') as f:
    json.dump(card, f, indent=2)
"

python3 -c "
import json
from datetime import datetime, timezone
now = datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')
card = {
    'card_id': 'WR-TEST-011',
    'title': 'Major refactoring needed',
    'body': 'Large task, not quick',
    'status': 'incoming',
    'created_at': now,
    'tags': ['architecture'],
    'priority_suggestion': 'high'
}
with open('$(_native_path "$FIXTURE_DIR/logs/warroom/cards/WR-TEST-011.json")', 'w') as f:
    json.dump(card, f, indent=2)
"

# Create code files with TODO/FIXME patterns
mkdir -p "$FIXTURE_DIR/lib"
cat > "$FIXTURE_DIR/lib/sample.sh" <<'SH'
#!/usr/bin/env bash
# TODO: refactor this function
echo "hello"
# FIXME: broken on Windows
echo "world"
# HACK: temporary workaround
echo "done"
SH

mkdir -p "$FIXTURE_DIR/bin"
cat > "$FIXTURE_DIR/bin/sample-tool" <<'SH'
#!/usr/bin/env bash
# XXX: needs review
echo "tool"
SH

# Create a plan with valid structure
mkdir -p "$FIXTURE_DIR/tasks/features/F99"
cat > "$FIXTURE_DIR/tasks/features/F99/plan.json" <<'JSON'
{
  "feature": "F99",
  "waves": [{"wave": 0, "tasks": ["T1"]}],
  "tasks": [
    {"id": "T1", "description": "Test task", "files": [], "depends_on": []}
  ]
}
JSON
cat > "$FIXTURE_DIR/tasks/features/F99/brief.md" <<'MD'
# F99 Test Feature
A small test feature.
MD

# Create pipeline state dir (empty -- F99 not started)
mkdir -p "$FIXTURE_DIR/logs/agents"

# Source libraries
CONFIG_LIB="$SCRIPT_DIR/bin/didio-config-lib.sh"
FOXTROT_LIB="$SCRIPT_DIR/lib/foxtrot-engineering.sh"

# shellcheck disable=SC1090
[[ -f "$CONFIG_LIB" ]] && source "$CONFIG_LIB"

echo "TAP version 13"
echo "1..12"

# --- Test 1: Source library loads without errors ---
if source "$FOXTROT_LIB" 2>/dev/null; then
  _pass "Library loads without errors"
else
  _fail "Library failed to load"
fi

# --- Test 2: Quick fix scanner runs and produces valid JSON ---
_foxtrot_scan_quickfix
if echo "$_FOXTROT_QUICKFIX_FINDINGS" | python3 -c "
import json,sys
findings = json.load(sys.stdin)
assert isinstance(findings, list), 'not a list'
qf = [f for f in findings if f.get('type') == 'quickfix_card']
sys.exit(0 if len(qf) >= 1 else 1)
" 2>/dev/null; then
  _pass "Quick fix scanner detects quick-fix card"
else
  _fail "Quick fix scanner findings mismatch"
fi

# --- Test 3: Code health scanner detects TODO patterns ---
_foxtrot_scan_codehealth
if echo "$_FOXTROT_CODEHEALTH_FINDINGS" | python3 -c "
import json,sys
findings = json.load(sys.stdin)
summary = [f for f in findings if f.get('type') == 'codehealth_summary']
sys.exit(0 if len(summary) == 1 and summary[0].get('total', 0) >= 3 else 1)
" 2>/dev/null; then
  _pass "Code health scanner detects TODO/FIXME/HACK patterns"
else
  _fail "Code health scanner findings incorrect"
fi

# --- Test 4: Plan validation scanner runs on valid plan ---
_foxtrot_scan_plans
if echo "$_FOXTROT_PLANVAL_FINDINGS" | python3 -c "
import json,sys
findings = json.load(sys.stdin)
assert isinstance(findings, list), 'not a list'
# No errors expected for valid plan
sys.exit(0)
" 2>/dev/null; then
  _pass "Plan validation scanner runs on valid plan gracefully"
else
  _fail "Plan validation scanner failed"
fi

# --- Test 5: Implementation readiness scanner runs ---
_foxtrot_scan_readiness
if echo "$_FOXTROT_IMPLREADY_FINDINGS" | python3 -c "
import json,sys
findings = json.load(sys.stdin)
assert isinstance(findings, list), 'not a list'
ready = [f for f in findings if f.get('type') == 'ready_feature']
sys.exit(0 if len(ready) >= 1 else 1)
" 2>/dev/null; then
  _pass "Implementation readiness scanner detects ready feature"
else
  _fail "Implementation readiness scanner findings incorrect"
fi

# --- Test 6: Report writer creates JSON file with correct schema ---
foxtrot_scan_all --dry-run 2>/dev/null
REPORT="$(ls -1t "$FIXTURE_DIR/logs/agents/foxtrot-report-"*.json 2>/dev/null | head -1)"
if [[ -n "$REPORT" ]] && python3 -c "
import json, sys
with open(sys.argv[1], 'r') as f:
    r = json.load(f)
assert r.get('agent') == 'foxtrot', 'agent field mismatch'
assert 'quickfix_detection' in r.get('scanners', {}), 'missing quickfix scanner'
assert 'code_health' in r.get('scanners', {}), 'missing code_health scanner'
assert 'plan_validation' in r.get('scanners', {}), 'missing plan_validation scanner'
assert 'implementation_readiness' in r.get('scanners', {}), 'missing readiness scanner'
assert 'summary' in r, 'missing summary'
assert 'total_findings' in r.get('summary', {}), 'missing total_findings'
" "$(_native_path "$REPORT")" 2>/dev/null; then
  _pass "Report writer creates JSON with correct schema"
else
  _fail "Report structure invalid"
fi

# --- Test 7: Card creator deduplicates by title ---
# Create a card with same title as what foxtrot would create
python3 -c "
import json
from datetime import datetime, timezone
now = datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')
card = {
    'card_id': 'WR-DEDUP-001',
    'title': '[Foxtrot] Codehealth Summary',
    'body': 'Existing card',
    'status': 'incoming',
    'created_at': now,
    'tags': ['foxtrot']
}
with open('$(_native_path "$FIXTURE_DIR/logs/warroom/cards/WR-DEDUP-001.json")', 'w') as f:
    json.dump(card, f, indent=2)
"

# Count cards before
BEFORE_COUNT=$(ls -1 "$FIXTURE_DIR/logs/warroom/cards/"*.json 2>/dev/null | wc -l)

# Run with card creation (not dry-run) -- codehealth should be deduped
_FOXTROT_CODEHEALTH_STATUS="warning"  # force actionable
foxtrot_scan_all 2>/dev/null

AFTER_COUNT=$(ls -1 "$FIXTURE_DIR/logs/warroom/cards/"*.json 2>/dev/null | wc -l)

# Check that [Foxtrot] Codehealth Summary was NOT duplicated
DEDUP_COUNT=$(python3 -c "
import json, glob, os
cards_dir = '$(_native_path "$FIXTURE_DIR/logs/warroom/cards")'
count = 0
for cf in glob.glob(os.path.join(cards_dir, '*.json')):
    with open(cf) as f:
        c = json.load(f)
    if c.get('title') == '[Foxtrot] Codehealth Summary':
        count += 1
print(count)
" 2>/dev/null)

if [[ "$DEDUP_COUNT" == "1" ]]; then
  _pass "Card creator deduplicates by title"
else
  _fail "Card dedup failed (found $DEDUP_COUNT copies of same title)"
fi

# --- Test 8: CLI entry point responds to help ---
if "$SCRIPT_DIR/bin/didio-foxtrot-scan.sh" --help 2>/dev/null | grep -q "SUBCOMMANDS"; then
  _pass "CLI help output contains SUBCOMMANDS"
else
  _fail "CLI help output missing expected content"
fi

# --- Test 9: foxtrot_scan_all produces summary line ---
OUTPUT="$(foxtrot_scan_all --dry-run 2>&1)"
if echo "$OUTPUT" | grep -q "\[foxtrot\].*complete.*quickfix="; then
  _pass "foxtrot_scan_all produces summary line"
else
  _fail "foxtrot_scan_all summary line missing"
fi

# --- Test 10: Squad orchestrator includes foxtrot ---
if grep -q "foxtrot_enabled" "$SCRIPT_DIR/lib/squad-orchestrator.sh" && \
   grep -q "_foxtrot_scan_quickfix" "$SCRIPT_DIR/lib/squad-orchestrator.sh"; then
  _pass "Squad orchestrator includes foxtrot integration"
else
  _fail "Squad orchestrator missing foxtrot"
fi

# --- Test 11: Config has foxtrot entries ---
if python3 -c "
import json, sys
with open(sys.argv[1]) as f:
    d = json.load(f)
assert 'blackhawk_foxtrot' in d.get('meta_agents', {}), 'missing meta_agents entry'
root_cfg = '$(_native_path "$SCRIPT_DIR/didio.config.json")'
with open(root_cfg) as f:
    root = json.load(f)
assert 'foxtrot' in root.get('models', {}), 'missing models entry'
assert 'foxtrot' in root.get('models_economy', {}), 'missing models_economy entry'
" "$(_native_path "$FIXTURE_DIR/didio.config.json")" 2>/dev/null; then
  _pass "Config has foxtrot entries in meta_agents, models, models_economy"
else
  _fail "Config missing foxtrot entries"
fi

# --- Test 12: Dry-run mode skips card creation ---
# Clean cards
rm -f "$FIXTURE_DIR/logs/warroom/cards/WR-DEDUP-001.json"
BEFORE=$(ls -1 "$FIXTURE_DIR/logs/warroom/cards/"*.json 2>/dev/null | wc -l)

# Force a warning finding so card creation would be attempted
_FOXTROT_CODEHEALTH_STATUS="warning"
_FOXTROT_CODEHEALTH_FINDINGS='[{"type":"test_warning","detail":"test","severity":"warning"}]'
foxtrot_scan_all --dry-run 2>/dev/null

AFTER=$(ls -1 "$FIXTURE_DIR/logs/warroom/cards/"*.json 2>/dev/null | wc -l)
if [[ "$BEFORE" == "$AFTER" ]]; then
  _pass "Dry-run mode skips card creation"
else
  _fail "Dry-run mode created cards (before=$BEFORE after=$AFTER)"
fi

echo ""
echo "# Results: $PASS passed, $FAIL failed (of $TOTAL)"
[[ $FAIL -eq 0 ]] && exit 0 || exit 1
