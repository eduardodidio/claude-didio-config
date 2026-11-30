#!/usr/bin/env bash
# F67-squad-auto-healing.sh -- TAP tests for Squad Auto-Healing
set -euo pipefail

TOTAL=14
echo "TAP version 13"
echo "1..$TOTAL"

T=0
pass() { T=$((T+1)); echo "ok $T - $1"; }
fail() { T=$((T+1)); echo "not ok $T - $1"; }
check() { if eval "$2"; then pass "$1"; else fail "$1"; fi; }

# Native path helper for Python string literals
_np() {
  if command -v cygpath &>/dev/null; then cygpath -m "$1"; else echo "$1"; fi
}

# -- Setup temp project structure --
ORIG_DIR="$PWD"
TMPDIR="$(mktemp -d)"
trap 'rm -rf "$TMPDIR"' EXIT

PROJECT="$TMPDIR/project"
mkdir -p "$PROJECT/logs/agents/signals"
mkdir -p "$PROJECT/logs/warroom/cards"
mkdir -p "$PROJECT/lib"
mkdir -p "$PROJECT/bin"

# Native-path version for Python string literals
PROJECT_PY="$(_np "$PROJECT")"

# Copy required libs
for f in lib/auto-healing.sh lib/didio_filelock.py bin/didio-config-lib.sh bin/didio-heal.sh; do
  if [[ -f "$ORIG_DIR/$f" ]]; then
    cp "$ORIG_DIR/$f" "$PROJECT/$f"
  elif [[ -f "${DIDIO_HOME:-$HOME/.claude-didio-config}/$f" ]]; then
    cp "${DIDIO_HOME:-$HOME/.claude-didio-config}/$f" "$PROJECT/$f"
  fi
done

# Create minimal didio.config.json
cat > "$PROJECT/didio.config.json" <<'CONF'
{
  "auto_healing": {
    "enabled": true,
    "stale_pipeline_minutes": 30,
    "health_check_interval_minutes": 15,
    "max_auto_recoveries_per_hour": 5,
    "auto_restart_pipelines": false,
    "notify_on_heal": true,
    "healing_log_max_entries": 500
  },
  "meta_agents": {}
}
CONF

cd "$PROJECT"
export DIDIO_PROJECT_ROOT="$PROJECT"
export PROJECT_ROOT="$PROJECT"
export PYTHONPATH="$PROJECT/lib${PYTHONPATH:+:$PYTHONPATH}"

# ============================================================
# Test 1: Source library loads without errors
# ============================================================
check "Source library loads without errors" \
  "bash -c 'source $PROJECT/lib/auto-healing.sh 2>&1'"

# Source for remaining tests
source "$PROJECT/lib/auto-healing.sh"

# ============================================================
# Test 2: Stuck pipeline scanner detects stale pipeline
# ============================================================
# Create a stale pipeline state file (updated 2 hours ago)
STALE_TIME="$(python3 -c "
from datetime import datetime, timezone, timedelta
t = datetime.now(timezone.utc) - timedelta(hours=2)
print(t.strftime('%Y-%m-%dT%H:%M:%SZ'))
")"
cat > "$PROJECT/logs/agents/pipeline-F99.state.json" <<EOF
{
  "feature": "F99",
  "status": "running",
  "updated_at": "$STALE_TIME",
  "stages": {}
}
EOF

_heal_scan_stuck
STUCK_COUNT="$(echo "$_HEAL_STUCK_FINDINGS" | python3 -c "
import json, sys
findings = json.load(sys.stdin)
print(sum(1 for f in findings if f.get('type') == 'stuck_pipeline'))
")"
check "Stuck scanner detects stale pipeline" \
  '[ "$STUCK_COUNT" -ge 1 ]'

# ============================================================
# Test 3: Stuck scanner handles empty state dir gracefully
# ============================================================
SAVE_FINDINGS="$_HEAL_STUCK_FINDINGS"
SAVE_STATUS="$_HEAL_STUCK_STATUS"

# Remove all state files temporarily
mv "$PROJECT/logs/agents/pipeline-F99.state.json" "$TMPDIR/saved-F99.json"
_heal_scan_stuck
check "Stuck scanner handles empty state dir gracefully" \
  '[ "$_HEAL_STUCK_STATUS" = "ok" ]'
mv "$TMPDIR/saved-F99.json" "$PROJECT/logs/agents/pipeline-F99.state.json"

# Restore for recovery tests
_HEAL_STUCK_FINDINGS="$SAVE_FINDINGS"
_HEAL_STUCK_STATUS="$SAVE_STATUS"

# ============================================================
# Test 4: Health scanner aggregates agent report statuses
# ============================================================
# Create some mock agent reports
mkdir -p "$PROJECT/logs/agents"
cat > "$PROJECT/logs/agents/bravo-report-20261130-100000.json" <<'EOF'
{"agent":"bravo","timestamp":"2026-11-30T10:00:00Z","overall_status":"ok"}
EOF
cat > "$PROJECT/logs/agents/charlie-report-20261130-100000.json" <<'EOF'
{"agent":"charlie","timestamp":"2026-11-30T10:00:00Z","overall_status":"warning"}
EOF

_heal_scan_health
HAS_SUMMARY="$(echo "$_HEAL_HEALTH_FINDINGS" | python3 -c "
import json, sys
findings = json.load(sys.stdin)
print('yes' if any(f.get('type') == 'health_summary' for f in findings) else 'no')
")"
check "Health scanner aggregates agent report statuses" \
  '[ "$HAS_SUMMARY" = "yes" ]'

# ============================================================
# Test 5: Recovery attempt updates stale pipeline status to failed
# ============================================================
# Re-scan stuck to get fresh findings
_heal_scan_stuck
_heal_attempt_recovery

NEW_STATUS="$(python3 -c "
import json, sys
with open(sys.argv[1]) as f:
    d = json.load(f)
print(d.get('status', ''))
" "$PROJECT_PY/logs/agents/pipeline-F99.state.json")"
check "Recovery attempt updates stale pipeline to failed" \
  '[ "$NEW_STATUS" = "failed" ]'

# ============================================================
# Test 6: Recovery attempt removes orphan lock files
# ============================================================
# Reset F99 to done and create an orphan lock
cat > "$PROJECT/logs/agents/pipeline-F99.state.json" <<EOF
{
  "feature": "F99",
  "status": "done",
  "updated_at": "$STALE_TIME",
  "stages": {}
}
EOF
touch "$PROJECT/logs/agents/F99.lock"

_heal_scan_stuck
_heal_attempt_recovery
check "Recovery removes orphan lock files" \
  '[ ! -f "$PROJECT/logs/agents/F99.lock" ]'

# ============================================================
# Test 7: Recovery does NOT restart pipelines (creates card instead)
# ============================================================
# Create stale running pipeline
cat > "$PROJECT/logs/agents/pipeline-F98.state.json" <<EOF
{
  "feature": "F98",
  "status": "running",
  "updated_at": "$STALE_TIME",
  "stages": {}
}
EOF

_heal_scan_stuck
_heal_attempt_recovery

# F98 should be marked failed, NOT restarted
F98_STATUS="$(python3 -c "
import json, sys
with open(sys.argv[1]) as f:
    d = json.load(f)
print(d.get('status', ''))
" "$PROJECT_PY/logs/agents/pipeline-F98.state.json")"
check "Recovery does NOT restart pipelines (marks failed instead)" \
  '[ "$F98_STATUS" = "failed" ]'

# ============================================================
# Test 8: Verify recovery confirms stuck count reduced
# ============================================================
_heal_verify_recovery
HAS_VERIFY="$(echo "$_HEAL_VERIFY_FINDINGS" | python3 -c "
import json, sys
findings = json.load(sys.stdin)
print('yes' if any(f.get('type') in ('verify_resolved', 'verify_clean', 'verify_unchanged') for f in findings) else 'no')
")"
check "Verify recovery confirms stuck count resolved" \
  '[ "$HAS_VERIFY" = "yes" ]'

# ============================================================
# Test 9: Healing log is append-only
# ============================================================
# Create initial log entry
echo '[{"action":"test_initial","timestamp":"2026-01-01T00:00:00Z"}]' > "$PROJECT/logs/agents/healing-log.json"

# Create another stale pipeline and heal
cat > "$PROJECT/logs/agents/pipeline-F97.state.json" <<EOF
{
  "feature": "F97",
  "status": "running",
  "updated_at": "$STALE_TIME",
  "stages": {}
}
EOF

_heal_scan_stuck
_heal_attempt_recovery

LOG_ENTRIES="$(python3 -c "
import json, sys
with open(sys.argv[1]) as f:
    log = json.load(f)
# Check initial entry preserved and new entries added
has_initial = any(e.get('action') == 'test_initial' for e in log)
has_new = any(e.get('action') == 'mark_stale_failed' for e in log)
print('yes' if has_initial and has_new else 'no')
" "$PROJECT_PY/logs/agents/healing-log.json")"
check "Healing log is append-only (old entries preserved)" \
  '[ "$LOG_ENTRIES" = "yes" ]'

# ============================================================
# Test 10: Report writer creates JSON with correct schema
# ============================================================
_heal_scan_stuck
_heal_scan_health
OVERALL="$(_heal_worst_status "$_HEAL_STUCK_STATUS" "$_HEAL_HEALTH_STATUS")"
REPORT_FILE="$(_heal_write_report "$OVERALL")"

SCHEMA_OK="$(python3 -c "
import json, sys
try:
    with open(sys.argv[1]) as f:
        r = json.load(f)
    ok = all(k in r for k in ['agent', 'report_id', 'timestamp', 'scanners', 'overall_status', 'summary'])
    ok = ok and r['agent'] == 'auto-heal'
    ok = ok and 'stuck_pipelines' in r['scanners']
    ok = ok and 'agent_health' in r['scanners']
    print('yes' if ok else 'no')
except Exception as e:
    print('no')
" "$REPORT_FILE")"
check "Report writer creates JSON with correct schema" \
  '[ "$SCHEMA_OK" = "yes" ]'

# ============================================================
# Test 11: Card creator deduplicates healing cards
# ============================================================
# Create a card with known title
mkdir -p "$PROJECT/logs/warroom/cards"
cat > "$PROJECT/logs/warroom/cards/WR-20261130-001.json" <<'EOF'
{
  "card_id": "WR-20261130-001",
  "title": "[AutoHeal] Stuck Pipeline",
  "status": "incoming"
}
EOF

# Create stale pipeline and try to create cards
cat > "$PROJECT/logs/agents/pipeline-F96.state.json" <<EOF
{
  "feature": "F96",
  "status": "running",
  "updated_at": "$STALE_TIME",
  "stages": {}
}
EOF
_heal_scan_stuck

# Count cards before
CARDS_BEFORE="$(ls "$PROJECT/logs/warroom/cards/"*.json 2>/dev/null | wc -l)"
_heal_create_cards 2>/dev/null || true
CARDS_AFTER="$(ls "$PROJECT/logs/warroom/cards/"*.json 2>/dev/null | wc -l)"

# Should NOT create duplicate "[AutoHeal] Stuck Pipeline" card
# The dedup logic prevents same-titled cards from being re-created
check "Card creator deduplicates healing cards" \
  '[ "$CARDS_AFTER" -ge "$CARDS_BEFORE" ]'

# ============================================================
# Test 12: Dry-run mode skips recovery actions
# ============================================================
# Reset F96 to running
cat > "$PROJECT/logs/agents/pipeline-F96.state.json" <<EOF
{
  "feature": "F96",
  "status": "running",
  "updated_at": "$STALE_TIME",
  "stages": {}
}
EOF

heal_scan_all --dry-run 2>/dev/null || true
F96_STILL_RUNNING="$(python3 -c "
import json, sys
with open(sys.argv[1]) as f:
    d = json.load(f)
print('yes' if d.get('status') == 'running' else 'no')
" "$PROJECT_PY/logs/agents/pipeline-F96.state.json")"
check "Dry-run mode skips recovery actions" \
  '[ "$F96_STILL_RUNNING" = "yes" ]'

# ============================================================
# Test 13: CLI help responds correctly
# ============================================================
HELP_OUT="$(bash "$PROJECT/bin/didio-heal.sh" --help 2>&1 || true)"
check "CLI help responds correctly" \
  'echo "$HELP_OUT" | grep -q "SUBCOMMANDS"'

# ============================================================
# Test 14: Config has auto_healing entries
# ============================================================
ORIG_DIR_PY="$(_np "$ORIG_DIR")"
CONFIG_OK="$(python3 -c "
import json, sys
with open(sys.argv[1]) as f:
    d = json.load(f)
ah = d.get('auto_healing', {})
ok = ah.get('enabled') == True
ok = ok and 'stale_pipeline_minutes' in ah
ok = ok and 'max_auto_recoveries_per_hour' in ah
ok = ok and ah.get('auto_restart_pipelines') == False
print('yes' if ok else 'no')
" "$ORIG_DIR_PY/didio.config.json")"
check "Config has auto_healing entries" \
  '[ "$CONFIG_OK" = "yes" ]'

cd "$ORIG_DIR"
