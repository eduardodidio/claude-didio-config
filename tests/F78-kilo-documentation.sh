#!/usr/bin/env bash
# F78 -- Kilo Documentation Automation Agent E2E Tests (12 TAP tests)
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

# Create config
cat > "$FIXTURE_DIR/didio.config.json" <<'JSON'
{
  "meta_agents": {
    "blackhawk_kilo": {
      "enabled": true,
      "monitoring_interval_minutes": 60,
      "freshness_threshold_days": 14,
      "changelog_max_entries": 100
    }
  }
}
JSON

# Create docs structure
mkdir -p "$FIXTURE_DIR/docs/prd"
mkdir -p "$FIXTURE_DIR/docs/diagrams"
mkdir -p "$FIXTURE_DIR/lib"
mkdir -p "$FIXTURE_DIR/bin"
mkdir -p "$FIXTURE_DIR/logs/agents"
mkdir -p "$FIXTURE_DIR/tests"

# Create a PRD for F50
cat > "$FIXTURE_DIR/docs/prd/F50-stale-pipeline.md" <<'MD'
# PRD: F50 Stale Pipeline
Feature 50 description.
MD

# Create a source lib that mentions F50 (newer than PRD)
sleep 1
cat > "$FIXTURE_DIR/lib/stale-pipeline.sh" <<'SH'
#!/usr/bin/env bash
# F50 stale pipeline detection library

# Public function (should be detected by API doc scanner)
detect_stale() {
  echo "detecting stale"
}

# Another public function WITHOUT doc comment
cleanup_stale() {
  echo "cleanup"
}

# Private function (should be skipped)
_internal_helper() {
  echo "internal"
}
SH

# Create a bin/didio mock with commands
cat > "$FIXTURE_DIR/bin/didio" <<'SH'
#!/usr/bin/env bash
case "$1" in
  scan) echo "scan" ;;
  board) echo "board" ;;
  kilo) echo "kilo" ;;
  *) echo "unknown" ;;
esac
SH

# Create architecture diagram for F50 but NOT journey
cat > "$FIXTURE_DIR/docs/diagrams/F50-architecture.mmd" <<'MMD'
flowchart TB
  A --> B
MMD

# Create pipeline state for F50
python3 -c "
import json
from datetime import datetime, timezone
now = datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')
d = {
    'feature': 'F50',
    'status': 'done',
    'exit_code': 0,
    'updated_at': now,
    'brief': 'Stale pipeline detection'
}
with open('$(_native_path "$FIXTURE_DIR/logs/agents/pipeline-F50.state.json")', 'w') as f:
    json.dump(d, f, indent=2)
"

# Create README with mention of F50 but NOT F51
cat > "$FIXTURE_DIR/README.md" <<'MD'
# Test Project
F50 was delivered.
MD

# Create F51 test file (creates a known feature without full docs)
cat > "$FIXTURE_DIR/tests/F51-test.sh" <<'SH'
#!/usr/bin/env bash
echo "test"
SH

# Source libraries
CONFIG_LIB="$SCRIPT_DIR/bin/didio-config-lib.sh"
KILO_LIB="$SCRIPT_DIR/lib/kilo-documentation.sh"

# shellcheck disable=SC1090
[[ -f "$CONFIG_LIB" ]] && source "$CONFIG_LIB"
source "$KILO_LIB"

echo ""
echo "====================================="
echo "  F78 Kilo Documentation E2E Tests"
echo "====================================="
echo ""

# --- Test 1: Library loads ---
echo "T01: Library loads"
if type _kilo_scan_freshness &>/dev/null && \
   type _kilo_scan_apidoc &>/dev/null && \
   type _kilo_scan_changelog &>/dev/null && \
   type _kilo_scan_doccov &>/dev/null && \
   type kilo_scan_all &>/dev/null && \
   type kilo_generate_changelog &>/dev/null && \
   type kilo_generate_api_reference &>/dev/null; then
  _pass "All kilo functions are defined"
else
  _fail "Some kilo functions missing"
fi

# --- Test 2: Freshness scanner detects stale docs ---
echo "T02: Freshness scanner detects stale docs"
_kilo_scan_freshness
if echo "$_KILO_FRESHNESS_FINDINGS" | python3 -c "
import json,sys
findings = json.load(sys.stdin)
stale = [f for f in findings if f.get('type') == 'stale_doc']
sys.exit(0 if len(stale) >= 1 else 1)
" 2>/dev/null; then
  _pass "Freshness scanner found stale doc(s)"
else
  _fail "Freshness scanner did not detect stale docs"
fi

# --- Test 3: Freshness scanner handles missing docs dir ---
echo "T03: Freshness handles missing docs dir"
EMPTY_DIR="$(mktemp -d)"
trap 'rm -rf "$FIXTURE_DIR" "$EMPTY_DIR"' EXIT
mkdir -p "$EMPTY_DIR/logs/agents"
cat > "$EMPTY_DIR/didio.config.json" <<'JSON'
{ "meta_agents": { "blackhawk_kilo": { "enabled": true } } }
JSON
DIDIO_PROJECT_ROOT="$EMPTY_DIR" _kilo_scan_freshness
if [[ "$_KILO_FRESHNESS_STATUS" == "ok" ]]; then
  _pass "Missing docs dir produces ok status (graceful degradation)"
else
  _fail "Missing docs dir produced '$_KILO_FRESHNESS_STATUS' instead of ok"
fi
# Reset project root
export DIDIO_PROJECT_ROOT="$FIXTURE_DIR"

# --- Test 4: API doc scanner finds exported functions ---
echo "T04: API doc scanner finds exported functions"
_kilo_scan_apidoc
if echo "$_KILO_APIDOC_FINDINGS" | python3 -c "
import json,sys
findings = json.load(sys.stdin)
inventory = [f for f in findings if f.get('type') == 'api_inventory']
sys.exit(0 if len(inventory) == 1 and inventory[0].get('exported_functions', 0) >= 2 else 1)
" 2>/dev/null; then
  _pass "API doc scanner found exported functions"
else
  _fail "API doc scanner function count mismatch"
fi

# --- Test 5: Changelog scanner generates entries from pipeline states ---
echo "T05: Changelog scanner generates entries"
_kilo_scan_changelog
if echo "$_KILO_CHANGELOG_FINDINGS" | python3 -c "
import json,sys
findings = json.load(sys.stdin)
entries_f = [f for f in findings if f.get('type') == 'changelog_entries']
sys.exit(0 if len(entries_f) == 1 and len(entries_f[0].get('entries', [])) >= 1 else 1)
" 2>/dev/null; then
  _pass "Changelog scanner generated entries from pipeline state"
else
  _fail "Changelog scanner found no entries"
fi

# --- Test 6: Doc coverage scanner computes coverage % ---
echo "T06: Doc coverage computes coverage %"
_kilo_scan_doccov
if echo "$_KILO_DOCCOV_FINDINGS" | python3 -c "
import json,sys
findings = json.load(sys.stdin)
summary = [f for f in findings if f.get('type') == 'doc_coverage_summary']
sys.exit(0 if len(summary) == 1 and 'metrics' in summary[0] and 'coverage_pct' in summary[0]['metrics'] else 1)
" 2>/dev/null; then
  _pass "Doc coverage scanner computed coverage %"
else
  _fail "Doc coverage scanner missing metrics"
fi

# --- Test 7: Doc coverage flags features missing diagrams ---
echo "T07: Doc coverage flags missing diagrams"
if echo "$_KILO_DOCCOV_FINDINGS" | python3 -c "
import json,sys
findings = json.load(sys.stdin)
missing = [f for f in findings if f.get('type') in ('missing_diagrams', 'missing_prds')]
sys.exit(0 if len(missing) >= 1 else 1)
" 2>/dev/null; then
  _pass "Doc coverage flagged features missing diagrams/PRDs"
else
  _fail "Doc coverage did not flag missing docs"
fi

# --- Test 8: Report writer correct schema ---
echo "T08: Report writer schema"
kilo_scan_all --dry-run 2>/dev/null
REPORT="$(ls -1t "$FIXTURE_DIR/logs/agents/kilo-report-"*.json 2>/dev/null | head -1)"
if [[ -n "$REPORT" ]] && python3 -c "
import json, sys
with open(sys.argv[1], 'r') as f:
    r = json.load(f)
assert r.get('agent') == 'kilo', 'agent field mismatch'
assert 'doc_freshness' in r.get('scanners', {}), 'missing doc_freshness scanner'
assert 'api_doc' in r.get('scanners', {}), 'missing api_doc scanner'
assert 'changelog' in r.get('scanners', {}), 'missing changelog scanner'
assert 'doc_coverage' in r.get('scanners', {}), 'missing doc_coverage scanner'
assert 'summary' in r, 'missing summary'
assert 'total_findings' in r.get('summary', {}), 'missing total_findings'
assert r.get('report_id', '').startswith('KL-'), 'report_id should start with KL-'
" "$(_native_path "$REPORT")" 2>/dev/null; then
  _pass "Report has correct schema (agent=kilo, 4 scanners, KL- prefix)"
else
  _fail "Report schema invalid"
fi

# --- Test 9: Card dedup ---
echo "T09: Card dedup"
# Create a card that should trigger dedup
mkdir -p "$FIXTURE_DIR/logs/warroom/cards"
python3 -c "
import json
card = {
    'card_id': 'WR-TEST-KILO-001',
    'title': '[Kilo] Stale Doc',
    'status': 'incoming',
    'created_at': '2026-11-30T00:00:00Z'
}
with open('$(_native_path "$FIXTURE_DIR/logs/warroom/cards/WR-TEST-KILO-001.json")', 'w') as f:
    json.dump(card, f, indent=2)
"
# Run with card creation
_kilo_scan_freshness
_kilo_scan_apidoc
_kilo_scan_changelog
_kilo_scan_doccov
OUTPUT="$(_kilo_create_cards 2>&1 || true)"
if ! echo "$OUTPUT" | grep -q "Stale Doc"; then
  _pass "Card dedup: [Kilo] Stale Doc not duplicated"
else
  _fail "Card dedup failed: duplicate card created"
fi

# --- Test 10: CLI help ---
echo "T10: CLI help text"
if [[ -f "$SCRIPT_DIR/bin/didio-kilo-docs.sh" ]] && \
   DIDIO_PROJECT_ROOT="$FIXTURE_DIR" "$SCRIPT_DIR/bin/didio-kilo-docs.sh" --help 2>/dev/null | grep -q "SUBCOMMANDS"; then
  _pass "CLI --help shows SUBCOMMANDS"
else
  _fail "CLI help text missing or malformed"
fi

# --- Test 11: kilo_scan_all summary ---
echo "T11: kilo_scan_all summary output"
OUTPUT="$(kilo_scan_all --dry-run 2>&1)"
if echo "$OUTPUT" | grep -q "\[kilo\]" && \
   echo "$OUTPUT" | grep -q "freshness=" && \
   echo "$OUTPUT" | grep -q "doccov="; then
  _pass "kilo_scan_all outputs summary with all scanner statuses"
else
  _fail "kilo_scan_all summary output incomplete"
fi

# --- Test 12: Config entries exist ---
echo "T12: Config entries in didio.config.json"
if python3 -c "
import json, sys
with open(sys.argv[1], 'r') as f:
    d = json.load(f)
# Check main config
kilo = d.get('meta_agents', {}).get('blackhawk_kilo', {})
assert kilo.get('enabled') == True, 'kilo not enabled'
assert 'freshness_threshold_days' in kilo, 'missing freshness_threshold_days'
assert 'changelog_max_entries' in kilo, 'missing changelog_max_entries'
" "$(_native_path "$FIXTURE_DIR/didio.config.json")" 2>/dev/null; then
  _pass "Config has blackhawk_kilo with required fields"
else
  _fail "Config missing kilo entries"
fi

echo ""
echo "====================================="
echo "  Results: $PASS passed, $FAIL failed (of $TOTAL)"
echo "====================================="

[[ $FAIL -eq 0 ]] && exit 0 || exit 1
