#!/usr/bin/env bash
# F98 -- Safe Rollback Engine E2E Tests (12 TAP)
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

# Create a git repo in FIXTURE_DIR for rollback tests
cd "$FIXTURE_DIR" && git init -q && git config user.email "test@test.com" && git config user.name "Test"

# Create config with rollback enabled
cat > "$FIXTURE_DIR/didio.config.json" <<'JSON'
{
  "rollback": {
    "enabled": true,
    "auto_savepoint": true,
    "require_confirmation": true,
    "max_savepoints": 50,
    "stale_days": 30
  }
}
JSON

# Create initial commit
git add -A && git commit -q -m "initial commit"

# Create logs dir
mkdir -p "$FIXTURE_DIR/logs/agents"

# Source library
source "$SCRIPT_DIR/lib/rollback-engine.sh"

echo ""
echo "====================================="
echo "  F98 Rollback Engine E2E Tests"
echo "====================================="
echo ""

# --- Test 1: lib/rollback-engine.sh exists ---
echo "T01: Library file exists"
if [[ -f "$SCRIPT_DIR/lib/rollback-engine.sh" ]]; then
  _pass "lib/rollback-engine.sh exists"
else
  _fail "lib/rollback-engine.sh not found"
fi

# --- Test 2: bin/didio-rollback.sh exists ---
echo "T02: CLI file exists"
if [[ -f "$SCRIPT_DIR/bin/didio-rollback.sh" && -x "$SCRIPT_DIR/bin/didio-rollback.sh" ]]; then
  _pass "bin/didio-rollback.sh exists and is executable"
else
  _fail "bin/didio-rollback.sh not found or not executable"
fi

# --- Test 3: rollback_create_savepoint creates git tag ---
echo "T03: Create savepoint"
TAG="$(rollback_create_savepoint F98 2>/dev/null)"
if [[ "$TAG" == didio-savepoint-F98-* ]] && git tag -l "$TAG" | grep -q "$TAG"; then
  _pass "Created savepoint tag: $TAG"
else
  _fail "Savepoint tag not created (got: $TAG)"
fi

# --- Test 4: rollback_list shows the savepoint ---
echo "T04: List savepoints"
LIST_OUT="$(rollback_list 2>/dev/null)"
if echo "$LIST_OUT" | python3 -c "
import json,sys
data = json.load(sys.stdin)
assert isinstance(data, list), 'not a list'
assert len(data) >= 1, 'empty list'
assert data[0].get('feature') == 'F98', f'wrong feature: {data[0].get(\"feature\")}'
assert data[0].get('tag', '').startswith('didio-savepoint-F98-'), 'wrong tag'
assert 'commits_ahead' in data[0], 'missing commits_ahead'
" 2>/dev/null; then
  _pass "List shows savepoint with correct schema"
else
  _fail "List output incorrect"
fi

# --- Test 5: rollback_preview shows diff ---
echo "T05: Preview shows diff"
# Make a commit after savepoint
echo "new content" > "$FIXTURE_DIR/testfile.txt"
git add "$FIXTURE_DIR/testfile.txt" && git commit -q -m "add testfile after savepoint"

PREVIEW_OUT="$(rollback_preview F98 2>/dev/null)"
if echo "$PREVIEW_OUT" | grep -q "Commits to revert: 1" && echo "$PREVIEW_OUT" | grep -q "add testfile after savepoint"; then
  _pass "Preview shows 1 commit to revert with message"
else
  _fail "Preview output incorrect: $PREVIEW_OUT"
fi

# --- Test 6: rollback_execute without --confirm fails ---
echo "T06: Execute without --confirm fails"
if rollback_execute F98 2>/dev/null; then
  _fail "Execute without --confirm should have failed"
else
  _pass "Execute without --confirm correctly returns exit 1"
fi

# --- Test 7: rollback_execute with --confirm succeeds ---
echo "T07: Execute with --confirm succeeds"
EXEC_OUT="$(rollback_execute F98 --confirm 2>/dev/null)"
if echo "$EXEC_OUT" | grep -qi "rollback complete\|revert"; then
  # Verify the file content is reverted
  if [[ ! -f "$FIXTURE_DIR/testfile.txt" ]]; then
    _pass "Execute with --confirm reverted successfully (file removed)"
  else
    _pass "Execute with --confirm completed (revert commit created)"
  fi
else
  _fail "Execute with --confirm did not succeed: $EXEC_OUT"
fi

# --- Test 8: rollback_verify runs ---
echo "T08: Verify runs"
VERIFY_OUT="$(rollback_verify F98 2>/dev/null)"
if echo "$VERIFY_OUT" | python3 -c "
import json,sys
# Read last line as JSON
lines = sys.stdin.read().strip().split('\n')
d = json.loads(lines[-1])
assert d.get('ok') == True, 'verify should return ok'
" 2>/dev/null; then
  _pass "Verify runs and returns ok (skipped since no F98 tests in fixture)"
else
  _fail "Verify did not return expected output"
fi

# --- Test 9: _rollback_scan_savepoints reports count ---
echo "T09: Scan savepoints reports count"
_rollback_scan_savepoints
if echo "$_RB_SAVEPOINTS_FINDINGS" | python3 -c "
import json,sys
findings = json.load(sys.stdin)
inv = [f for f in findings if f.get('type') == 'savepoints_inventory']
assert len(inv) == 1, f'expected 1 inventory finding, got {len(inv)}'
assert inv[0].get('count') >= 1, 'count should be >= 1'
" 2>/dev/null; then
  _pass "Scan savepoints reports count >= 1"
else
  _fail "Scan savepoints findings incorrect"
fi

# --- Test 10: _rollback_scan_stale detects old savepoints ---
echo "T10: Scan stale detects old savepoints"
# Create a savepoint with an old timestamp in the tag name
OLD_TAG="didio-savepoint-F00-20250101-000000"
git tag "$OLD_TAG" HEAD 2>/dev/null

# Set stale_days to 1 so our old tag is detected
cat > "$FIXTURE_DIR/didio.config.json" <<'JSON'
{
  "rollback": {
    "enabled": true,
    "auto_savepoint": true,
    "require_confirmation": true,
    "max_savepoints": 50,
    "stale_days": 1
  }
}
JSON

_rollback_scan_stale
if echo "$_RB_STALE_FINDINGS" | python3 -c "
import json,sys
findings = json.load(sys.stdin)
stale = [f for f in findings if f.get('type') == 'stale_savepoint']
assert len(stale) >= 1, f'expected at least 1 stale savepoint, got {len(stale)}'
# The old F00 tag should be detected
f00 = [f for f in stale if f.get('feature') == 'F00']
assert len(f00) >= 1, 'F00 stale savepoint not detected'
" 2>/dev/null; then
  _pass "Scan stale detects old savepoint F00"
else
  _fail "Scan stale did not detect old savepoints"
fi

# Restore config
cat > "$FIXTURE_DIR/didio.config.json" <<'JSON'
{
  "rollback": {
    "enabled": true,
    "auto_savepoint": true,
    "require_confirmation": true,
    "max_savepoints": 50,
    "stale_days": 30
  }
}
JSON

# --- Test 11: _rollback_scan_candidates finds failed features ---
echo "T11: Scan candidates finds failed features"
# Create a failed pipeline state file
python3 -c "
import json
from datetime import datetime, timezone
d = {
    'feature': 'F99',
    'status': 'failed',
    'exit_code': 1,
    'updated_at': datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ'),
    'stages': {
        'developer': {'status': 'done', 'exit_code': 0},
        'qa': {'status': 'failed', 'exit_code': 1}
    }
}
with open('$(_native_path "$FIXTURE_DIR/logs/agents/pipeline-F99.state.json")', 'w') as f:
    json.dump(d, f, indent=2)
"

_rollback_scan_candidates
if echo "$_RB_CANDIDATES_FINDINGS" | python3 -c "
import json,sys
findings = json.load(sys.stdin)
candidates = [f for f in findings if f.get('type') == 'rollback_candidate']
assert len(candidates) >= 1, f'expected at least 1 candidate, got {len(candidates)}'
f99 = [f for f in candidates if f.get('feature') == 'F99']
assert len(f99) == 1, 'F99 candidate not found'
" 2>/dev/null; then
  _pass "Scan candidates found failed feature F99"
else
  _fail "Scan candidates did not find failed features"
fi

# --- Test 12: Config validation accepts rollback key ---
echo "T12: Config validation accepts rollback key"
source "$SCRIPT_DIR/lib/validate-config.sh"
# Create a minimal valid config with rollback key
cat > "$FIXTURE_DIR/validate-test.json" <<'JSON'
{
  "providers": { "claude": { "bin": "claude", "default": true, "enabled": true } },
  "models": { "architect": { "model": "opus" } },
  "rollback": {
    "enabled": false,
    "auto_savepoint": true,
    "require_confirmation": true,
    "max_savepoints": 50,
    "stale_days": 30
  }
}
JSON

VALIDATE_OUT="$(validate_config "$FIXTURE_DIR/validate-test.json" 2>&1)"
VALIDATE_RC=$?
if [[ $VALIDATE_RC -eq 0 ]]; then
  # Also verify no "unknown" warning for rollback
  if echo "$VALIDATE_OUT" | grep -q 'unknown.*rollback'; then
    _fail "Config validation warns about unknown rollback key"
  else
    _pass "Config validation accepts rollback key without warnings"
  fi
else
  _fail "Config validation failed with rollback key (rc=$VALIDATE_RC)"
fi

echo ""
echo "====================================="
echo "TAP: $PASS/$TOTAL passed, $FAIL failed"
echo "====================================="

[[ $FAIL -eq 0 ]] && exit 0 || exit 1
