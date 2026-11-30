#!/usr/bin/env bash
# F79 -- Audit Trail: Immutable Action Log + Compliance Reports E2E Tests
set -euo pipefail

PASS=0; FAIL=0; TOTAL=0
_pass() { PASS=$((PASS+1)); TOTAL=$((TOTAL+1)); echo "  PASS: $1"; }
_fail() { FAIL=$((FAIL+1)); TOTAL=$((TOTAL+1)); echo "  FAIL: $1"; }

# --- Setup test fixture ---
FIXTURE_DIR="$(mktemp -d)"
trap 'rm -rf "$FIXTURE_DIR"' EXIT

export DIDIO_PROJECT_ROOT="$FIXTURE_DIR"
export PROJECT_ROOT="$FIXTURE_DIR"
export DIDIO_SESSION_ID="test-session-001"

# Resolve libraries from project root or DIDIO_HOME
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export DIDIO_HOME="$SCRIPT_DIR"
export PYTHONPATH="${SCRIPT_DIR}/lib${PYTHONPATH:+:$PYTHONPATH}"

_native_path() {
  if command -v cygpath &>/dev/null; then cygpath -m "$1"; else echo "$1"; fi
}

# Create config with audit enabled
cat > "$FIXTURE_DIR/didio.config.json" <<'JSON'
{
  "max_parallel": 4,
  "audit": {
    "enabled": true,
    "trail_file": "logs/audit/audit-trail.jsonl",
    "max_entries": 10000,
    "rotation_strategy": "truncate-oldest",
    "hash_algorithm": "sha256",
    "log_actions": ["pipeline.start", "pipeline.end", "pipeline.fail", "card.create", "card.promote", "card.defer", "card.archive", "agent.spawn", "agent.complete", "config.change", "heal.recovery", "approval.grant", "approval.deny"],
    "compliance_check_interval_minutes": 60
  }
}
JSON

# Create logs directories
mkdir -p "$FIXTURE_DIR/logs/agents"
mkdir -p "$FIXTURE_DIR/logs/warroom/cards"

echo "=== F79 Audit Trail E2E Tests ==="

# --- Test 1: Library loads ---
echo ""
echo "Test 1: Library loads without errors"
if source "$SCRIPT_DIR/lib/audit-trail.sh" 2>/dev/null; then
  _pass "Library sourced successfully"
else
  _fail "Library failed to source"
fi

# --- Test 2: audit_log creates JSONL entry with correct fields ---
echo ""
echo "Test 2: audit_log creates JSONL entry with correct fields"
result="$(audit_log "operator" "pipeline.start" "F79" "Starting audit trail feature" 2>/dev/null)"
trail_file="$FIXTURE_DIR/logs/audit/audit-trail.jsonl"
if [[ -f "$trail_file" ]]; then
  entry="$(head -1 "$trail_file")"
  has_seq="$(echo "$entry" | python3 -c "import json,sys; e=json.load(sys.stdin); print('yes' if 'seq' in e and 'timestamp' in e and 'actor' in e and 'action' in e and 'target' in e and 'hash' in e and 'prev_hash' in e and 'session_id' in e else 'no')")"
  if [[ "$has_seq" == "yes" ]]; then
    _pass "JSONL entry has all required fields"
  else
    _fail "JSONL entry missing required fields"
  fi
else
  _fail "Trail file not created"
fi

# --- Test 3: audit_log builds hash chain (prev_hash links) ---
echo ""
echo "Test 3: audit_log builds hash chain (prev_hash links)"
audit_log "operator" "agent.spawn" "F79" "Spawning architect" >/dev/null 2>&1
line_count="$(wc -l < "$trail_file" | tr -d ' ')"
if [[ "$line_count" -ge 2 ]]; then
  first_hash="$(head -1 "$trail_file" | python3 -c "import json,sys; print(json.load(sys.stdin)['hash'])")"
  second_prev="$(sed -n '2p' "$trail_file" | python3 -c "import json,sys; print(json.load(sys.stdin)['prev_hash'])")"
  if [[ "$first_hash" == "$second_prev" ]]; then
    _pass "Hash chain links correctly"
  else
    _fail "Hash chain broken: first_hash=$first_hash second_prev=$second_prev"
  fi
else
  _fail "Expected at least 2 entries, got $line_count"
fi

# --- Test 4: Second entry's prev_hash matches first entry's hash ---
echo ""
echo "Test 4: Second entry prev_hash matches first entry hash"
first_hash="$(head -1 "$trail_file" | python3 -c "import json,sys; print(json.load(sys.stdin)['hash'])")"
first_prev="$(head -1 "$trail_file" | python3 -c "import json,sys; print(json.load(sys.stdin)['prev_hash'])")"
if [[ "$first_prev" == "genesis" && -n "$first_hash" && "$first_hash" != "genesis" ]]; then
  _pass "First entry has genesis prev_hash and valid hash"
else
  _fail "First entry has unexpected prev_hash=$first_prev"
fi

# --- Test 5: audit_log_change includes before/after state ---
echo ""
echo "Test 5: audit_log_change includes before/after state"
change_result="$(audit_log_change "operator" "config.change" "didio.config.json" "audit.enabled=false" "audit.enabled=true" 2>/dev/null)"
has_before="$(echo "$change_result" | python3 -c "import json,sys; e=json.load(sys.stdin); print('yes' if 'before' in e and 'after' in e else 'no')")"
if [[ "$has_before" == "yes" ]]; then
  _pass "audit_log_change includes before/after fields"
else
  _fail "audit_log_change missing before/after fields"
fi

# --- Test 6: Integrity scanner verifies intact chain ---
echo ""
echo "Test 6: Integrity scanner verifies intact chain"
_audit_scan_integrity
if [[ "$_AUDIT_INTEGRITY_STATUS" == "ok" ]]; then
  _pass "Integrity scanner reports chain intact"
else
  _fail "Integrity scanner status=$_AUDIT_INTEGRITY_STATUS (expected ok)"
fi

# --- Test 7: Integrity scanner detects tampered entry ---
echo ""
echo "Test 7: Integrity scanner detects tampered entry"
# Save original trail and create a tampered copy
cp "$trail_file" "$trail_file.bak"
# Tamper with the second line by changing actor
python3 -c "
import json
with open('$(_native_path "$trail_file")', 'r') as f:
    lines = f.readlines()
if len(lines) >= 2:
    e = json.loads(lines[1])
    e['actor'] = 'TAMPERED'
    lines[1] = json.dumps(e) + '\n'
with open('$(_native_path "$trail_file")', 'w') as f:
    f.writelines(lines)
"
_audit_scan_integrity
if [[ "$_AUDIT_INTEGRITY_STATUS" == "critical" ]]; then
  _pass "Integrity scanner detects tampered entry"
else
  _fail "Integrity scanner did not detect tamper (status=$_AUDIT_INTEGRITY_STATUS)"
fi
# Restore original
mv "$trail_file.bak" "$trail_file"

# --- Test 8: Activity scanner reports action counts ---
echo ""
echo "Test 8: Activity scanner reports action counts"
_audit_scan_activity
has_summary="$(echo "$_AUDIT_ACTIVITY_FINDINGS" | python3 -c "
import json, sys
findings = json.load(sys.stdin)
has = any(f.get('type') == 'activity_summary' and f.get('total_actions', 0) > 0 for f in findings)
print('yes' if has else 'no')
")"
if [[ "$has_summary" == "yes" ]]; then
  _pass "Activity scanner reports action counts"
else
  _fail "Activity scanner missing action counts"
fi

# --- Test 9: Compliance scanner detects missing pipeline.end ---
echo ""
echo "Test 9: Compliance scanner detects missing pipeline.end"
# We logged pipeline.start for F79 but no pipeline.end
_audit_scan_compliance
has_gap="$(echo "$_AUDIT_COMPLIANCE_FINDINGS" | python3 -c "
import json, sys
findings = json.load(sys.stdin)
has = any(f.get('type') == 'unfinished_pipeline' for f in findings)
print('yes' if has else 'no')
")"
if [[ "$has_gap" == "yes" ]]; then
  _pass "Compliance scanner detects missing pipeline.end"
else
  _fail "Compliance scanner did not detect missing pipeline.end"
fi

# --- Test 10: Anomaly scanner detects unusual patterns ---
echo ""
echo "Test 10: Anomaly scanner reports (ok if no anomalies)"
_audit_scan_anomalies
if [[ "$_AUDIT_ANOMALY_STATUS" == "ok" || "$_AUDIT_ANOMALY_STATUS" == "warning" ]]; then
  _pass "Anomaly scanner completed successfully (status=$_AUDIT_ANOMALY_STATUS)"
else
  _fail "Anomaly scanner returned unexpected status=$_AUDIT_ANOMALY_STATUS"
fi

# --- Test 11: Report writer creates JSON with correct schema ---
echo ""
echo "Test 11: Report writer creates JSON with correct schema"
overall="$(_audit_worst_status "$_AUDIT_INTEGRITY_STATUS" "$_AUDIT_ACTIVITY_STATUS" "$_AUDIT_COMPLIANCE_STATUS" "$_AUDIT_ANOMALY_STATUS")"
# Reset integrity after tamper test restored
_audit_scan_integrity
report_file="$(_audit_write_report "$overall")"
if [[ -f "$report_file" ]]; then
  schema_ok="$(python3 -c "
import json, sys
with open(sys.argv[1]) as f:
    r = json.load(f)
ok = all(k in r for k in ['agent', 'report_id', 'timestamp', 'scanners', 'overall_status', 'summary'])
ok = ok and all(k in r['scanners'] for k in ['integrity', 'activity', 'compliance', 'anomalies'])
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

# --- Test 12: audit_verify_chain returns 0 on intact chain ---
echo ""
echo "Test 12: audit_verify_chain returns 0 on intact chain"
if audit_verify_chain >/dev/null 2>&1; then
  _pass "audit_verify_chain returns 0 on intact chain"
else
  _fail "audit_verify_chain returned non-zero on intact chain"
fi

# --- Test 13: CLI help responds correctly ---
echo ""
echo "Test 13: CLI help responds correctly"
help_output="$(bash "$SCRIPT_DIR/bin/didio-audit.sh" help 2>&1 || true)"
if echo "$help_output" | grep -q "SUBCOMMANDS\|USAGE\|subcommand"; then
  _pass "CLI help responds correctly"
else
  _fail "CLI help output unexpected: $help_output"
fi

# --- Test 14: Config has audit entries ---
echo ""
echo "Test 14: Config has audit entries"
has_audit="$(python3 -c "
import json
with open('$(_native_path "$SCRIPT_DIR/didio.config.json")') as f:
    d = json.load(f)
audit = d.get('audit', {})
ok = audit.get('enabled') is True and 'trail_file' in audit and 'log_actions' in audit and 'hash_algorithm' in audit
print('yes' if ok else 'no')
")"
if [[ "$has_audit" == "yes" ]]; then
  _pass "Config has audit block with required fields"
else
  _fail "Config missing audit block or required fields"
fi

# --- Summary ---
echo ""
echo "=== F79 Results: $PASS passed, $FAIL failed, $TOTAL total ==="
if [[ $FAIL -gt 0 ]]; then exit 1; fi
exit 0
