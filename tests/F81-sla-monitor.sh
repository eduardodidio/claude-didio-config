#!/usr/bin/env bash
# F81 -- SLA Monitor E2E Tests (12 TAP)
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

# Create config with SLA settings
cat > "$FIXTURE_DIR/didio.config.json" <<'JSON'
{
  "sla": {
    "enabled": true,
    "targets_minutes": {
      "architect": 10,
      "developer": 30,
      "qa": 15,
      "techlead": 15,
      "readiness": 5
    },
    "warning_pct": 80,
    "compliance_window_days": 14,
    "min_compliance_pct": 80
  }
}
JSON

# Create pipeline state files with stage durations
mkdir -p "$FIXTURE_DIR/logs/agents"

# Pipeline 1: developer breaches SLA (35m > 30m target), architect within (8m)
python3 -c "
import json
from datetime import datetime, timezone
now = datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')
d = {
    'feature': 'F70',
    'status': 'done',
    'exit_code': 0,
    'updated_at': now,
    'stages': {
        'architect': {'status': 'done', 'duration_minutes': 8},
        'developer': {'status': 'done', 'duration_minutes': 35},
        'qa': {'status': 'done', 'duration_minutes': 12}
    }
}
with open('$(_native_path "$FIXTURE_DIR/logs/agents/pipeline-F70.state.json")', 'w') as f:
    json.dump(d, f, indent=2)
"

# Pipeline 2: qa breaches SLA (18m > 15m), architect warning (9m = 90% of 10m target)
python3 -c "
import json
from datetime import datetime, timezone
now = datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')
d = {
    'feature': 'F71',
    'status': 'done',
    'exit_code': 0,
    'updated_at': now,
    'stages': {
        'architect': {'status': 'done', 'duration_minutes': 9},
        'developer': {'status': 'done', 'duration_minutes': 25},
        'qa': {'status': 'done', 'duration_minutes': 18}
    }
}
with open('$(_native_path "$FIXTURE_DIR/logs/agents/pipeline-F71.state.json")', 'w') as f:
    json.dump(d, f, indent=2)
"

# Pipeline 3: all within SLA
python3 -c "
import json
from datetime import datetime, timezone
now = datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')
d = {
    'feature': 'F72',
    'status': 'done',
    'exit_code': 0,
    'updated_at': now,
    'stages': {
        'architect': {'status': 'done', 'duration_minutes': 5},
        'developer': {'status': 'done', 'duration_minutes': 20},
        'qa': {'status': 'done', 'duration_minutes': 10}
    }
}
with open('$(_native_path "$FIXTURE_DIR/logs/agents/pipeline-F72.state.json")', 'w') as f:
    json.dump(d, f, indent=2)
"

# Pipeline 4: has a stage with no target defined (handler)
python3 -c "
import json
from datetime import datetime, timezone
now = datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')
d = {
    'feature': 'F73',
    'status': 'done',
    'exit_code': 0,
    'updated_at': now,
    'stages': {
        'architect': {'status': 'done', 'duration_minutes': 7},
        'handler': {'status': 'done', 'duration_minutes': 12},
        'developer': {'status': 'done', 'duration_minutes': 28}
    }
}
with open('$(_native_path "$FIXTURE_DIR/logs/agents/pipeline-F73.state.json")', 'w') as f:
    json.dump(d, f, indent=2)
"

# Source libraries
CONFIG_LIB="$SCRIPT_DIR/bin/didio-config-lib.sh"
SLA_LIB="$SCRIPT_DIR/lib/sla-monitor.sh"

# shellcheck disable=SC1090
[[ -f "$CONFIG_LIB" ]] && source "$CONFIG_LIB"
source "$SLA_LIB"

echo ""
echo "====================================="
echo "  F81 SLA Monitor E2E Tests"
echo "====================================="
echo ""

# --- Test 1: Library loads ---
echo "T01: Library loads"
if type _sla_scan_breaches &>/dev/null && \
   type _sla_scan_compliance &>/dev/null && \
   type _sla_scan_latency &>/dev/null && \
   type _sla_scan_targets &>/dev/null && \
   type sla_scan_all &>/dev/null && \
   type sla_generate_compliance_report &>/dev/null && \
   type sla_generate_latency_report &>/dev/null; then
  _pass "All SLA library functions are defined"
else
  _fail "Some SLA library functions missing"
fi

# --- Test 2: Breach scanner detects stage exceeding target ---
echo "T02: Breach scanner detects breaches"
_sla_scan_breaches
if echo "$_SLA_BREACHES_FINDINGS" | python3 -c "
import json,sys
findings = json.load(sys.stdin)
breaches = [f for f in findings if f.get('type') == 'sla_breach']
# developer@F70 (35m>30m) and qa@F71 (18m>15m) should be breaches
sys.exit(0 if len(breaches) >= 2 else 1)
" 2>/dev/null; then
  _pass "Breach scanner found 2+ SLA breaches (developer@F70, qa@F71)"
else
  _fail "Breach scanner did not detect expected breaches"
fi

# --- Test 3: Breach scanner handles empty state dir ---
echo "T03: Breach scanner handles empty dir"
EMPTY_DIR="$(mktemp -d)"
mkdir -p "$EMPTY_DIR/logs/agents"
cat > "$EMPTY_DIR/didio.config.json" <<'JSON'
{
  "sla": {
    "enabled": true,
    "targets_minutes": {"architect": 10}
  }
}
JSON
DIDIO_PROJECT_ROOT="$EMPTY_DIR" _sla_scan_breaches
if [[ "$_SLA_BREACHES_STATUS" == "ok" ]]; then
  _pass "Empty state dir produces ok status"
else
  _fail "Empty state dir produced '$_SLA_BREACHES_STATUS'"
fi
rm -rf "$EMPTY_DIR"

# Restore project root
export DIDIO_PROJECT_ROOT="$FIXTURE_DIR"

# --- Test 4: Compliance scanner computes % within target ---
echo "T04: Compliance scanner computes percentage"
_sla_scan_compliance
if echo "$_SLA_COMPLIANCE_FINDINGS" | python3 -c "
import json,sys
findings = json.load(sys.stdin)
summary = [f for f in findings if f.get('type') == 'compliance_summary']
sys.exit(0 if len(summary) == 1 and 'overall_compliance_pct' in summary[0] else 1)
" 2>/dev/null; then
  _pass "Compliance scanner produces summary with overall_compliance_pct"
else
  _fail "Compliance scanner output missing or incorrect"
fi

# --- Test 5: Compliance scanner flags low compliance stages ---
echo "T05: Compliance scanner flags low compliance"
if echo "$_SLA_COMPLIANCE_FINDINGS" | python3 -c "
import json,sys
findings = json.load(sys.stdin)
low = [f for f in findings if f.get('type') == 'low_compliance']
# qa has 1 within (12m), 1 exceeded (18m) = 50% compliance (< 80% threshold)
qa_low = [f for f in low if f.get('stage') == 'qa']
sys.exit(0 if len(qa_low) >= 1 else 1)
" 2>/dev/null; then
  _pass "Compliance scanner flagged qa as low compliance"
else
  _fail "Compliance scanner did not flag low compliance stages"
fi

# --- Test 6: Latency scanner computes P50/P90/P99 ---
echo "T06: Latency scanner computes percentiles"
_sla_scan_latency
if echo "$_SLA_LATENCY_FINDINGS" | python3 -c "
import json,sys
findings = json.load(sys.stdin)
metrics = [f for f in findings if f.get('type') == 'latency_metrics']
# Should have metrics for architect, developer, qa, handler
has_p50 = all('p50' in m for m in metrics)
has_p90 = all('p90' in m for m in metrics)
has_p99 = all('p99' in m for m in metrics)
sys.exit(0 if len(metrics) >= 3 and has_p50 and has_p90 and has_p99 else 1)
" 2>/dev/null; then
  _pass "Latency scanner computed P50/P90/P99 for 3+ stages"
else
  _fail "Latency scanner metrics incomplete"
fi

# --- Test 7: Targets scanner flags stages without targets ---
echo "T07: Targets scanner flags missing targets"
_sla_scan_targets
if echo "$_SLA_TARGETS_FINDINGS" | python3 -c "
import json,sys
findings = json.load(sys.stdin)
missing = [f for f in findings if f.get('type') == 'missing_target']
# handler has no target defined
handler_missing = [f for f in missing if f.get('stage') == 'handler']
sys.exit(0 if len(handler_missing) == 1 else 1)
" 2>/dev/null; then
  _pass "Targets scanner flagged handler as missing target"
else
  _fail "Targets scanner did not flag missing handler target"
fi

# --- Test 8: Targets scanner suggests targets from historical data ---
echo "T08: Targets scanner suggests targets"
if echo "$_SLA_TARGETS_FINDINGS" | python3 -c "
import json,sys
findings = json.load(sys.stdin)
missing = [f for f in findings if f.get('type') == 'missing_target']
handler_missing = [f for f in missing if f.get('stage') == 'handler']
sys.exit(0 if handler_missing and 'suggested_target_minutes' in handler_missing[0] and 'based_on_p90' in handler_missing[0] else 1)
" 2>/dev/null; then
  _pass "Targets scanner suggests target based on P90 for handler"
else
  _fail "Targets scanner did not provide suggestions"
fi

# --- Test 9: Report writer correct schema ---
echo "T09: Report writer schema"
sla_scan_all --dry-run 2>/dev/null
REPORT="$(ls -1t "$FIXTURE_DIR/logs/agents/sla-report-"*.json 2>/dev/null | head -1)"
if [[ -n "$REPORT" ]] && python3 -c "
import json, sys
with open(sys.argv[1], 'r') as f:
    r = json.load(f)
assert r.get('agent') == 'sla-monitor', 'agent field mismatch'
assert 'breaches' in r.get('scanners', {}), 'missing breaches scanner'
assert 'compliance' in r.get('scanners', {}), 'missing compliance scanner'
assert 'latency' in r.get('scanners', {}), 'missing latency scanner'
assert 'targets' in r.get('scanners', {}), 'missing targets scanner'
assert 'summary' in r, 'missing summary'
assert 'total_findings' in r.get('summary', {}), 'missing total_findings'
assert 'critical' in r.get('summary', {}), 'missing critical count'
assert 'warning' in r.get('summary', {}), 'missing warning count'
assert r.get('overall_status') in ('ok', 'warning', 'critical'), 'invalid overall_status'
" "$(_native_path "$REPORT")" 2>/dev/null; then
  _pass "Report has correct schema with all scanners"
else
  _fail "Report schema invalid"
fi

# --- Test 10: Card dedup ---
echo "T10: Card deduplication"
mkdir -p "$FIXTURE_DIR/logs/warroom/cards"
# Create an existing card with matching title
python3 -c "
import json
card = {
    'card_id': 'WR-EXISTING-001',
    'title': '[SLA] Sla Breach',
    'status': 'incoming',
    'created_at': '2026-11-30T00:00:00Z'
}
with open('$(_native_path "$FIXTURE_DIR/logs/warroom/cards/WR-EXISTING-001.json")', 'w') as f:
    json.dump(card, f, indent=2)
"
# Run scan with card creation
sla_scan_all 2>/dev/null
# Count cards with [SLA] Sla Breach title
BREACH_CARDS="$(python3 -c "
import json, glob, os
cards_dir = '$(_native_path "$FIXTURE_DIR/logs/warroom/cards")'
count = 0
for f in glob.glob(os.path.join(cards_dir, '*.json')):
    try:
        with open(f) as fh:
            c = json.load(fh)
        if c.get('title') == '[SLA] Sla Breach':
            count += 1
    except: pass
print(count)
" 2>/dev/null)"
if [[ "$BREACH_CARDS" == "1" ]]; then
  _pass "Card dedup: only 1 [SLA] Sla Breach card exists"
else
  _fail "Card dedup failed: found $BREACH_CARDS [SLA] Sla Breach cards"
fi

# --- Test 11: CLI help ---
echo "T11: CLI help text"
CLI_HELP="$("$SCRIPT_DIR/bin/didio-sla.sh" --help 2>/dev/null || true)"
if echo "$CLI_HELP" | grep -q "SUBCOMMANDS" && echo "$CLI_HELP" | grep -q "scan" && echo "$CLI_HELP" | grep -q "latency"; then
  _pass "CLI help text contains expected sections"
else
  _fail "CLI help text incomplete"
fi

# --- Test 12: Config has sla entries ---
echo "T12: Config schema has sla key"
MAIN_CONFIG="$SCRIPT_DIR/didio.config.json"
if python3 -c "
import json, sys
with open(sys.argv[1], 'r') as f:
    cfg = json.load(f)
sla = cfg.get('sla', {})
assert 'enabled' in sla, 'missing enabled'
assert 'targets_minutes' in sla, 'missing targets_minutes'
assert 'warning_pct' in sla, 'missing warning_pct'
assert 'compliance_window_days' in sla, 'missing compliance_window_days'
assert 'min_compliance_pct' in sla, 'missing min_compliance_pct'
tm = sla['targets_minutes']
assert 'architect' in tm, 'missing architect target'
assert 'developer' in tm, 'missing developer target'
assert 'qa' in tm, 'missing qa target'
" "$(_native_path "$MAIN_CONFIG")" 2>/dev/null; then
  _pass "Config has sla section with all required fields"
else
  _fail "Config sla section incomplete"
fi

echo ""
echo "====================================="
echo "  Results: $PASS passed, $FAIL failed (of $TOTAL)"
echo "====================================="

[[ $FAIL -eq 0 ]] && exit 0 || exit 1
