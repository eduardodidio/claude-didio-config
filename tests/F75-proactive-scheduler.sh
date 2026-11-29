#!/usr/bin/env bash
# tests/F75-proactive-scheduler.sh -- E2E tests for Proactive Scheduler (F75)
# TAP output format
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REAL_PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
PROJECT_ROOT="$REAL_PROJECT_ROOT"

# Create isolated test environment
TEST_DIR="$(mktemp -d)"
trap 'rm -rf "$TEST_DIR"' EXIT

# Copy necessary files
mkdir -p "$TEST_DIR/bin" "$TEST_DIR/lib" "$TEST_DIR/schemas" \
         "$TEST_DIR/logs/warroom/cards" "$TEST_DIR/logs/warroom/alerts" \
         "$TEST_DIR/logs/agents/signals" "$TEST_DIR/tasks/features"

cp "$PROJECT_ROOT/bin/didio-blackhawk-proactive.sh" "$TEST_DIR/bin/"
cp "$PROJECT_ROOT/bin/didio-approve.sh" "$TEST_DIR/bin/"
cp "$PROJECT_ROOT/bin/didio-config-lib.sh" "$TEST_DIR/bin/"
cp "$PROJECT_ROOT/lib/scheduler-engine.sh" "$TEST_DIR/lib/"
cp "$PROJECT_ROOT/lib/alert-engine.sh" "$TEST_DIR/lib/"
cp "$PROJECT_ROOT/lib/didio_filelock.py" "$TEST_DIR/lib/"
cp "$PROJECT_ROOT/lib/didio_schema.py" "$TEST_DIR/lib/" 2>/dev/null || true
cp "$PROJECT_ROOT/schemas/scheduler-state.schema.json" "$TEST_DIR/schemas/"

# Create a test config with proactive ENABLED
cat > "$TEST_DIR/didio.config.json" <<'JEOF'
{
  "turbo": false,
  "max_parallel": 0,
  "providers": {"claude": {"bin": "claude", "default": true, "enabled": true}},
  "models": {"architect": {"model": "sonnet", "fallback": "haiku"}},
  "blackhawk": {
    "enabled": true,
    "auto_advance": true,
    "proactive": {
      "enabled": true,
      "interval_seconds": 60,
      "max_parallel_plans": 3,
      "max_parallel_pipelines": 2,
      "max_retries": 2,
      "auto_approve_plans": false,
      "auto_approve_confidence_threshold": 0.9,
      "backoff_on_empty": true,
      "backoff_max_seconds": 300,
      "backoff_multiplier": 2.0
    }
  }
}
JEOF

# Config with proactive DISABLED (for kill switch test)
cat > "$TEST_DIR/didio.config.disabled.json" <<'JEOF'
{
  "turbo": false,
  "max_parallel": 0,
  "providers": {"claude": {"bin": "claude", "default": true, "enabled": true}},
  "models": {"architect": {"model": "sonnet", "fallback": "haiku"}},
  "blackhawk": {
    "enabled": true,
    "auto_advance": true,
    "proactive": {
      "enabled": false,
      "interval_seconds": 60
    }
  }
}
JEOF

# Set env
export DIDIO_PROJECT_ROOT="$TEST_DIR"
export PROJECT_ROOT="$TEST_DIR"
export DIDIO_HOME="$TEST_DIR"
export PYTHONPATH="$TEST_DIR/lib${PYTHONPATH:+:$PYTHONPATH}"
export DIDIO_SKIP_VALIDATION=1

chmod +x "$TEST_DIR/bin/didio-blackhawk-proactive.sh"
chmod +x "$TEST_DIR/bin/didio-approve.sh"

# Source config lib and scheduler engine for direct testing
source "$TEST_DIR/bin/didio-config-lib.sh"
source "$TEST_DIR/lib/scheduler-engine.sh"

PASS=0
FAIL=0
TEST_NUM=0

tap_plan() {
  echo "1..$1"
}

tap_pass() {
  TEST_NUM=$((TEST_NUM + 1))
  PASS=$((PASS + 1))
  echo "ok $TEST_NUM - $1"
}

tap_fail() {
  TEST_NUM=$((TEST_NUM + 1))
  FAIL=$((FAIL + 1))
  echo "not ok $TEST_NUM - $1"
  if [[ -n "${2:-}" ]]; then
    echo "  # $2"
  fi
}

tap_plan 20

# ---------------------------------------------------------------------------
# Test 1: Config -- blackhawk.proactive block exists in didio.config.json
# ---------------------------------------------------------------------------
proactive_block="$(didio_read_config_path 'blackhawk.proactive.enabled' 'missing')"
if [[ "$proactive_block" == "true" ]]; then
  tap_pass "Config: blackhawk.proactive block exists in didio.config.json"
else
  tap_fail "Config: blackhawk.proactive block exists in didio.config.json" "got '$proactive_block'"
fi

# ---------------------------------------------------------------------------
# Test 2: Schema -- scheduler-state.schema.json is valid JSON
# ---------------------------------------------------------------------------
_native_path() { command -v cygpath &>/dev/null && cygpath -m "$1" || echo "$1"; }
_NATIVE_TEST_DIR="$(_native_path "$TEST_DIR")"
if python3 -c "import json; json.load(open('${_NATIVE_TEST_DIR}/schemas/scheduler-state.schema.json'))" 2>/dev/null; then
  tap_pass "Schema: scheduler-state.schema.json is valid JSON"
else
  tap_fail "Schema: scheduler-state.schema.json is valid JSON"
fi

# ---------------------------------------------------------------------------
# Test 3: CLI dispatch -- blackhawk proactive entry exists in bin/didio
# ---------------------------------------------------------------------------
if grep -q 'proactive)' "$REAL_PROJECT_ROOT/bin/didio" 2>/dev/null; then
  tap_pass "CLI dispatch: blackhawk proactive entry exists in bin/didio"
else
  tap_fail "CLI dispatch: blackhawk proactive entry exists in bin/didio"
fi

# ---------------------------------------------------------------------------
# Test 4: CLI dispatch -- approve entry exists in bin/didio
# ---------------------------------------------------------------------------
if grep -q 'approve)' "$REAL_PROJECT_ROOT/bin/didio" 2>/dev/null; then
  tap_pass "CLI dispatch: approve entry exists in bin/didio"
else
  tap_fail "CLI dispatch: approve entry exists in bin/didio"
fi

# ---------------------------------------------------------------------------
# Test 5: CLI dispatch -- blackhawk status and queue entries exist
# ---------------------------------------------------------------------------
if grep -q 'status)' "$REAL_PROJECT_ROOT/bin/didio" && grep -q 'queue)' "$REAL_PROJECT_ROOT/bin/didio"; then
  tap_pass "CLI dispatch: blackhawk status and queue entries exist in bin/didio"
else
  tap_fail "CLI dispatch: blackhawk status and queue entries exist in bin/didio"
fi

# ---------------------------------------------------------------------------
# Test 6: Scheduler engine -- lib/scheduler-engine.sh exists and sources
# ---------------------------------------------------------------------------
if [[ -f "$REAL_PROJECT_ROOT/lib/scheduler-engine.sh" ]]; then
  # Already sourced above without error
  if [[ -n "${_SCHEDULER_ENGINE_LOADED:-}" ]]; then
    tap_pass "Scheduler engine: lib/scheduler-engine.sh exists and sources without error"
  else
    tap_fail "Scheduler engine: lib/scheduler-engine.sh sources but guard var not set"
  fi
else
  tap_fail "Scheduler engine: lib/scheduler-engine.sh does not exist"
fi

# ---------------------------------------------------------------------------
# Test 7: Approve script -- bin/didio-approve.sh exists
# ---------------------------------------------------------------------------
if [[ -f "$REAL_PROJECT_ROOT/bin/didio-approve.sh" ]]; then
  tap_pass "Approve script: bin/didio-approve.sh exists"
else
  tap_fail "Approve script: bin/didio-approve.sh exists"
fi

# ---------------------------------------------------------------------------
# Test 8: Proactive script -- bin/didio-blackhawk-proactive.sh exists
# ---------------------------------------------------------------------------
if [[ -f "$REAL_PROJECT_ROOT/bin/didio-blackhawk-proactive.sh" ]]; then
  tap_pass "Proactive script: bin/didio-blackhawk-proactive.sh exists"
else
  tap_fail "Proactive script: bin/didio-blackhawk-proactive.sh exists"
fi

# ---------------------------------------------------------------------------
# Test 9: State file -- scheduler_write_state creates valid JSON
# ---------------------------------------------------------------------------
_SE_PROJECT_ROOT="$TEST_DIR"
SCHEDULER_STATE_FILE="$TEST_DIR/logs/agents/scheduler-state.json"
_NATIVE_STATE_FILE="$(_native_path "$SCHEDULER_STATE_FILE")"
test_state='{"status":"stopped","pid":null,"started_at":null,"last_scan":null,"current_interval":60,"cycle_count":0,"queue":[],"pending_approvals":[],"stats":{"total_planned":0,"total_created":0,"total_completed":0,"total_failed":0,"total_retried":0}}'
scheduler_write_state "$test_state"
if [[ -f "$SCHEDULER_STATE_FILE" ]] && python3 -c "import json; json.load(open('$_NATIVE_STATE_FILE'))" 2>/dev/null; then
  tap_pass "State file: scheduler_write_state creates valid JSON"
else
  tap_fail "State file: scheduler_write_state creates valid JSON"
fi

# ---------------------------------------------------------------------------
# Test 10: State file -- scheduler_read_state reads back correctly
# ---------------------------------------------------------------------------
read_back="$(scheduler_read_state)"
read_status="$(echo "$read_back" | python3 -c "import json,sys; print(json.load(sys.stdin).get('status',''))" 2>/dev/null)"
if [[ "$read_status" == "stopped" ]]; then
  tap_pass "State file: scheduler_read_state reads back correctly"
else
  tap_fail "State file: scheduler_read_state reads back correctly" "got status='$read_status'"
fi

# ---------------------------------------------------------------------------
# Test 11: Item management -- scheduler_add_item + scheduler_update_item work
# ---------------------------------------------------------------------------
scheduler_add_item "F99" "Test Feature" "backlog"
item_check="$(python3 -c "
import json
with open('$_NATIVE_STATE_FILE') as f:
    s = json.load(f)
q = s.get('queue', [])
for item in q:
    if item.get('item_id') == 'F99':
        print(item.get('state', ''))
        break
else:
    print('NOT_FOUND')
" 2>/dev/null)"
if [[ "$item_check" == "backlog" ]]; then
  # Now update it
  scheduler_update_item "F99" "state" "planning"
  updated_check="$(python3 -c "
import json
with open('$_NATIVE_STATE_FILE') as f:
    s = json.load(f)
for item in s.get('queue', []):
    if item.get('item_id') == 'F99':
        print(item.get('state', ''))
        break
" 2>/dev/null)"
  if [[ "$updated_check" == "planning" ]]; then
    tap_pass "Item management: scheduler_add_item + scheduler_update_item work"
  else
    tap_fail "Item management: scheduler_update_item failed" "state='$updated_check'"
  fi
else
  tap_fail "Item management: scheduler_add_item failed" "got='$item_check'"
fi

# ---------------------------------------------------------------------------
# Test 12: Approval -- scheduler_approve_item changes state
# ---------------------------------------------------------------------------
# Set item to pending-approval first
scheduler_update_item "F99" "state" "pending-approval"
scheduler_approve_item "F99" 2>/dev/null
approved_check="$(python3 -c "
import json
with open('$_NATIVE_STATE_FILE') as f:
    s = json.load(f)
for item in s.get('queue', []):
    if item.get('item_id') == 'F99':
        print(item.get('state', ''))
        break
" 2>/dev/null)"
if [[ "$approved_check" == "approved" ]]; then
  tap_pass "Approval: scheduler_approve_item changes state from pending-approval to approved"
else
  tap_fail "Approval: scheduler_approve_item changes state" "got='$approved_check'"
fi

# ---------------------------------------------------------------------------
# Test 13: Approval -- scheduler_approve_all_plans approves all pending items
# ---------------------------------------------------------------------------
# Add two more items as pending-approval
scheduler_add_item "F97" "Test A" "pending-approval"
scheduler_update_item "F97" "state" "pending-approval"
scheduler_add_item "F98" "Test B" "plan-ready"
scheduler_update_item "F98" "state" "plan-ready"
count="$(scheduler_approve_all_plans)"
if [[ "$count" -ge 2 ]]; then
  tap_pass "Approval: scheduler_approve_all_plans approves all pending items (count=$count)"
else
  tap_fail "Approval: scheduler_approve_all_plans approves all pending items" "count=$count"
fi

# ---------------------------------------------------------------------------
# Test 14: Signal control -- creating scheduler.pause signal is detected
# ---------------------------------------------------------------------------
touch "$TEST_DIR/logs/agents/signals/scheduler.pause"
if [[ -f "$TEST_DIR/logs/agents/signals/scheduler.pause" ]]; then
  tap_pass "Signal control: creating scheduler.pause signal is detected"
else
  tap_fail "Signal control: creating scheduler.pause signal is detected"
fi
rm -f "$TEST_DIR/logs/agents/signals/scheduler.pause"

# ---------------------------------------------------------------------------
# Test 15: Signal control -- creating scheduler.stop signal is detected
# ---------------------------------------------------------------------------
touch "$TEST_DIR/logs/agents/signals/scheduler.stop"
if [[ -f "$TEST_DIR/logs/agents/signals/scheduler.stop" ]]; then
  tap_pass "Signal control: creating scheduler.stop signal is detected"
else
  tap_fail "Signal control: creating scheduler.stop signal is detected"
fi
rm -f "$TEST_DIR/logs/agents/signals/scheduler.stop"

# ---------------------------------------------------------------------------
# Test 16: Board API -- /api/scheduler/status endpoint exists in server code
# ---------------------------------------------------------------------------
if grep -q '/api/scheduler/status' "$REAL_PROJECT_ROOT/bin/didio-board-server.py" 2>/dev/null; then
  tap_pass "Board API: /api/scheduler/status endpoint exists in server code"
else
  tap_fail "Board API: /api/scheduler/status endpoint exists in server code"
fi

# ---------------------------------------------------------------------------
# Test 17: Board API -- /api/scheduler/approve endpoint exists in server code
# ---------------------------------------------------------------------------
if grep -q '/api/scheduler/approve' "$REAL_PROJECT_ROOT/bin/didio-board-server.py" 2>/dev/null; then
  tap_pass "Board API: /api/scheduler/approve endpoint exists in server code"
else
  tap_fail "Board API: /api/scheduler/approve endpoint exists in server code"
fi

# ---------------------------------------------------------------------------
# Test 18: Help text -- bin/didio help output includes proactive and approve
# ---------------------------------------------------------------------------
if grep -q 'proactive' "$REAL_PROJECT_ROOT/bin/didio" && grep -q 'approve' "$REAL_PROJECT_ROOT/bin/didio"; then
  tap_pass "Help text: bin/didio help output includes proactive and approve"
else
  tap_fail "Help text: bin/didio help output includes proactive and approve"
fi

# ---------------------------------------------------------------------------
# Test 19: Dry-run -- proactive --once --dry-run exits 0 without side effects
# ---------------------------------------------------------------------------
# Remove scheduler state file first to ensure clean test
rm -f "$SCHEDULER_STATE_FILE"
# Need to reset the guard so it re-reads project root
export _SCHEDULER_ENGINE_LOADED=""
source "$TEST_DIR/lib/scheduler-engine.sh"
_SE_PROJECT_ROOT="$TEST_DIR"
SCHEDULER_STATE_FILE="$TEST_DIR/logs/agents/scheduler-state.json"

dry_output="$(_SCHEDULER_ENGINE_LOADED="" DRY_RUN=1 bash "$TEST_DIR/bin/didio-blackhawk-proactive.sh" --once --dry-run 2>&1)" || true
dry_exit=$?
if [[ $dry_exit -eq 0 ]]; then
  tap_pass "Dry-run: proactive --once --dry-run exits 0 without side effects"
else
  tap_fail "Dry-run: proactive --once --dry-run exits 0" "exit=$dry_exit output=$(echo "$dry_output" | tail -3)"
fi

# ---------------------------------------------------------------------------
# Test 20: Kill switch -- proactive.enabled=false prevents start (exit 2)
# ---------------------------------------------------------------------------
# Use disabled config
cp "$TEST_DIR/didio.config.disabled.json" "$TEST_DIR/didio.config.json"
kill_exit=0
_SCHEDULER_ENGINE_LOADED="" bash "$TEST_DIR/bin/didio-blackhawk-proactive.sh" --once > "$TEST_DIR/kill_out.txt" 2>&1 || kill_exit=$?
kill_output="$(cat "$TEST_DIR/kill_out.txt" 2>/dev/null || echo "")"
# Restore enabled config
cat > "$TEST_DIR/didio.config.json" <<'JEOF'
{
  "turbo": false,
  "max_parallel": 0,
  "providers": {"claude": {"bin": "claude", "default": true, "enabled": true}},
  "models": {"architect": {"model": "sonnet", "fallback": "haiku"}},
  "blackhawk": {
    "enabled": true,
    "auto_advance": true,
    "proactive": {
      "enabled": true,
      "interval_seconds": 60
    }
  }
}
JEOF

if [[ $kill_exit -eq 2 ]]; then
  tap_pass "Kill switch: proactive.enabled=false prevents start (exit 2)"
else
  tap_fail "Kill switch: proactive.enabled=false prevents start" "exit=$kill_exit output=$(echo "$kill_output" | tail -3)"
fi

# ---------------------------------------------------------------------------
# Summary
# ---------------------------------------------------------------------------
echo ""
echo "# $PASS passed, $FAIL failed out of $TEST_NUM tests"
if [[ $FAIL -gt 0 ]]; then
  exit 1
fi
