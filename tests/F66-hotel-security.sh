#!/usr/bin/env bash
# F66 -- Hotel Security Agent E2E Tests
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

# Create config with hotel enabled
cat > "$FIXTURE_DIR/didio.config.json" <<'JSON'
{
  "max_parallel": 4,
  "meta_agents": {
    "blackhawk_hotel": {
      "enabled": true,
      "observes": ["handler", "gatekeeper"],
      "can_raise_cards": true,
      "scan_interval_minutes": 30,
      "owasp_categories": ["A1", "A2", "A3", "A5", "A6", "A7", "A9", "A10"],
      "posture_weights": { "secrets": 30, "shell": 20, "owasp": 30, "deps": 20 },
      "remediation_enabled": true
    }
  }
}
JSON

# Create logs directory
mkdir -p "$FIXTURE_DIR/logs/agents"
mkdir -p "$FIXTURE_DIR/logs/warroom/cards"

echo "=== F66 Hotel Security Agent Tests ==="

# --- Test 1: Source library loads without errors ---
echo ""
echo "Test 1: Source library loads without errors"
if source "$SCRIPT_DIR/lib/hotel-security.sh" 2>/dev/null; then
  _pass "Library sourced successfully"
else
  _fail "Library failed to source"
fi

# --- Test 2: OWASP scanner detects injection patterns ---
echo ""
echo "Test 2: OWASP scanner detects injection patterns"
mkdir -p "$FIXTURE_DIR/lib"
cat > "$FIXTURE_DIR/lib/vuln-test.sh" <<'VULN'
#!/bin/bash
# Test file with injection vulnerabilities
result=$(eval "$user_input")
os.system("rm -rf /")
VULN

_hotel_scan_owasp
if echo "$_HOTEL_OWASP_FINDINGS" | python3 -c "
import json,sys
findings = json.load(sys.stdin)
injection = [f for f in findings if f.get('category','').startswith('A1')]
sys.exit(0 if len(injection) > 0 else 1)
" 2>/dev/null; then
  _pass "OWASP scanner detects injection patterns (eval, os.system)"
else
  _fail "OWASP scanner did not detect injection patterns"
fi

# --- Test 3: OWASP scanner detects XSS patterns ---
echo ""
echo "Test 3: OWASP scanner detects XSS patterns"
cat > "$FIXTURE_DIR/lib/xss-test.js" <<'XSS'
// Test file with XSS vulnerability
element.innerHTML = userInput;
React.createElement('div', {dangerouslySetInnerHTML: {__html: data}});
XSS

_hotel_scan_owasp
if echo "$_HOTEL_OWASP_FINDINGS" | python3 -c "
import json,sys
findings = json.load(sys.stdin)
xss = [f for f in findings if 'A1-Injection' in f.get('category','') or 'A7-XSS' in f.get('category','')]
sys.exit(0 if len(xss) > 0 else 1)
" 2>/dev/null; then
  _pass "OWASP scanner detects XSS patterns (innerHTML, dangerouslySetInnerHTML)"
else
  _fail "OWASP scanner did not detect XSS patterns"
fi

# --- Test 4: Dependency scanner handles missing package files gracefully ---
echo ""
echo "Test 4: Dependency scanner handles missing package files gracefully"
# No package.json or requirements.txt in fixture
rm -f "$FIXTURE_DIR/package.json" "$FIXTURE_DIR/requirements.txt" "$FIXTURE_DIR/Cargo.toml"
_hotel_scan_dependencies
if echo "$_HOTEL_DEPS_FINDINGS" | python3 -c "
import json,sys
findings = json.load(sys.stdin)
no_pkg = [f for f in findings if f.get('type') == 'no_package_files']
sys.exit(0 if len(no_pkg) > 0 else 1)
" 2>/dev/null; then
  _pass "Dependency scanner handles missing package files gracefully"
else
  _fail "Dependency scanner failed on missing package files"
fi

# --- Test 5: Dependency scanner detects known vulnerable package patterns ---
echo ""
echo "Test 5: Dependency scanner detects known vulnerable package patterns"
cat > "$FIXTURE_DIR/package.json" <<'PKG'
{
  "name": "test-project",
  "dependencies": {
    "event-stream": "3.3.4",
    "express": "4.18.0"
  }
}
PKG

_hotel_scan_dependencies
if echo "$_HOTEL_DEPS_FINDINGS" | python3 -c "
import json,sys
findings = json.load(sys.stdin)
vuln = [f for f in findings if f.get('type') == 'known_vulnerable_package']
sys.exit(0 if len(vuln) > 0 else 1)
" 2>/dev/null; then
  _pass "Dependency scanner detects known vulnerable package (event-stream)"
else
  _fail "Dependency scanner did not detect known vulnerable package"
fi

# --- Test 6: Posture scanner computes score 0-100 ---
echo ""
echo "Test 6: Posture scanner computes score 0-100"
_hotel_scan_owasp
_hotel_scan_dependencies
_hotel_scan_posture
if echo "$_HOTEL_POSTURE_FINDINGS" | python3 -c "
import json,sys
findings = json.load(sys.stdin)
scores = [f for f in findings if f.get('type') == 'posture_score']
if scores:
    s = scores[0].get('score', -1)
    sys.exit(0 if 0 <= s <= 100 else 1)
else:
    sys.exit(1)
" 2>/dev/null; then
  _pass "Posture scanner computes score in 0-100 range"
else
  _fail "Posture scanner did not compute valid score"
fi

# --- Test 7: Remediation scanner generates suggestions for findings ---
echo ""
echo "Test 7: Remediation scanner generates suggestions for findings"
_hotel_scan_remediation
if echo "$_HOTEL_REMEDIATION_FINDINGS" | python3 -c "
import json,sys
findings = json.load(sys.stdin)
remediations = [f for f in findings if f.get('type') == 'remediation']
sys.exit(0 if len(remediations) > 0 else 1)
" 2>/dev/null; then
  _pass "Remediation scanner generates suggestions for findings"
else
  _fail "Remediation scanner did not generate suggestions"
fi

# --- Test 8: Report writer creates JSON file with correct schema ---
echo ""
echo "Test 8: Report writer creates JSON file with correct schema"
overall="$(_hotel_worst_status "$_HOTEL_OWASP_STATUS" "$_HOTEL_DEPS_STATUS" "$_HOTEL_POSTURE_STATUS" "$_HOTEL_REMEDIATION_STATUS")"
report_file="$(_hotel_write_report "$overall")"
if [[ -f "$report_file" ]] && python3 -c "
import json,sys
with open(sys.argv[1], 'r') as f:
    r = json.load(f)
assert r['agent'] == 'hotel'
assert 'owasp' in r['scanners']
assert 'dependencies' in r['scanners']
assert 'posture' in r['scanners']
assert 'remediation' in r['scanners']
assert 'overall_status' in r
assert 'summary' in r
" "$(_native_path "$report_file")" 2>/dev/null; then
  _pass "Report writer creates valid JSON with correct schema"
else
  _fail "Report writer did not create valid JSON report"
fi

# --- Test 9: Card creator deduplicates by title ---
echo ""
echo "Test 9: Card creator deduplicates by title"
# Create a card first
_hotel_create_cards 2>/dev/null || true
count1=$(ls "$FIXTURE_DIR/logs/warroom/cards/"*.json 2>/dev/null | wc -l)
# Run again -- should not create duplicates
_hotel_create_cards 2>/dev/null || true
count2=$(ls "$FIXTURE_DIR/logs/warroom/cards/"*.json 2>/dev/null | wc -l)
if [[ "$count1" == "$count2" ]]; then
  _pass "Card creator deduplicates by title (count stable: $count1)"
else
  _fail "Card creator created duplicate cards ($count1 -> $count2)"
fi

# --- Test 10: CLI entry point responds to help ---
echo ""
echo "Test 10: CLI entry point responds to help"
help_output="$(bash "$SCRIPT_DIR/bin/didio-hotel-security.sh" --help 2>&1 || true)"
if echo "$help_output" | grep -q "OWASP"; then
  _pass "CLI help output contains OWASP reference"
else
  _fail "CLI help output missing OWASP reference"
fi

# --- Test 11: hotel_scan_all produces summary line ---
echo ""
echo "Test 11: hotel_scan_all produces summary line"
scan_output="$(hotel_scan_all --dry-run 2>&1)"
if echo "$scan_output" | grep -q "\[hotel\].*complete.*owasp="; then
  _pass "hotel_scan_all produces summary line with scanner statuses"
else
  _fail "hotel_scan_all did not produce expected summary line"
fi

# --- Test 12: Config has hotel entries in meta_agents, models, models_economy ---
echo ""
echo "Test 12: Config has hotel entries in meta_agents, models, models_economy"
if python3 -c "
import json,sys
with open(sys.argv[1], 'r') as f:
    d = json.load(f)
assert 'blackhawk_hotel' in d.get('meta_agents', {}), 'missing meta_agents.blackhawk_hotel'
assert 'hotel' in d.get('models', {}), 'missing models.hotel'
assert 'hotel' in d.get('models_economy', {}), 'missing models_economy.hotel'
" "$(_native_path "$SCRIPT_DIR/didio.config.json")" 2>/dev/null; then
  _pass "Config has hotel in meta_agents, models, and models_economy"
else
  _fail "Config missing hotel entries"
fi

# --- Summary ---
echo ""
echo "=== F66 Hotel Security Results ==="
echo "  Total: $TOTAL  Pass: $PASS  Fail: $FAIL"
echo ""

if [[ $FAIL -gt 0 ]]; then
  echo "SOME TESTS FAILED"
  exit 1
else
  echo "ALL TESTS PASSED"
  exit 0
fi
