#!/usr/bin/env bash
# tests/F72-demo-e2e.sh -- E2E tests for Demo Environment (F72)
# TAP output format
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

# Create isolated test environment
TEST_DIR="$(mktemp -d)"
trap 'rm -rf "$TEST_DIR"' EXIT

# Copy necessary files for the demo scripts
mkdir -p "$TEST_DIR/bin" "$TEST_DIR/lib" "$TEST_DIR/logs/warroom/cards" \
         "$TEST_DIR/logs/warroom/alerts" "$TEST_DIR/logs/agents"

cp "$PROJECT_ROOT/bin/didio-demo.sh" "$TEST_DIR/bin/"
cp "$PROJECT_ROOT/lib/demo-seed.sh" "$TEST_DIR/lib/"
# Copy board server for start command (not tested in E2E but needed for source)
cp "$PROJECT_ROOT/bin/didio-board-server.py" "$TEST_DIR/bin/" 2>/dev/null || true
# Copy filelock + schema if needed
cp "$PROJECT_ROOT/lib/didio_filelock.py" "$TEST_DIR/lib/" 2>/dev/null || true
cp "$PROJECT_ROOT/lib/didio_schema.py" "$TEST_DIR/lib/" 2>/dev/null || true

# Create a fake config
cat > "$TEST_DIR/didio.config.json" <<'JEOF'
{"turbo": false, "demo_test": true}
JEOF

# Set env
export DIDIO_PROJECT_ROOT="$TEST_DIR"
export PYTHONPATH="$TEST_DIR/lib${PYTHONPATH:+:$PYTHONPATH}"

chmod +x "$TEST_DIR/bin/didio-demo.sh"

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

tap_plan 14

# ---------------------------------------------------------------------------
# Test 1: Create real (non-demo) data first -- must survive teardown
# ---------------------------------------------------------------------------
echo '{"card_id":"WR-20261129-001","title":"Real card","status":"incoming"}' \
  > "$TEST_DIR/logs/warroom/cards/WR-20261129-001.json"
echo '{"alert_id":"ALT-20261129-001","status":"pending","title":"Real alert"}' \
  > "$TEST_DIR/logs/warroom/alerts/ALT-20261129-001.json"
echo '{"feature_id":"F99","status":"running"}' \
  > "$TEST_DIR/logs/agents/pipeline-F99.state.json"

if [[ -f "$TEST_DIR/logs/warroom/cards/WR-20261129-001.json" ]]; then
  tap_pass "Real data created for isolation test"
else
  tap_fail "Real data created for isolation test"
fi

# ---------------------------------------------------------------------------
# Test 2: Setup creates demo data
# ---------------------------------------------------------------------------
output="$(bash "$TEST_DIR/bin/didio-demo.sh" setup 2>&1)" || true
if echo "$output" | grep -q "Demo environment ready"; then
  tap_pass "didio demo setup completes successfully"
else
  tap_fail "didio demo setup completes successfully" "$output"
fi

# ---------------------------------------------------------------------------
# Test 3: Verify demo cards created (8 cards)
# ---------------------------------------------------------------------------
demo_card_count="$(find "$TEST_DIR/logs/warroom/cards" -name "DEMO-*.json" -type f | wc -l | tr -d ' ')"
if [[ "$demo_card_count" -eq 8 ]]; then
  tap_pass "Setup created 8 demo War Room cards"
else
  tap_fail "Setup created 8 demo War Room cards" "got $demo_card_count"
fi

# ---------------------------------------------------------------------------
# Test 4: Verify demo pipelines created (3 pipelines)
# ---------------------------------------------------------------------------
demo_pipeline_count="$(find "$TEST_DIR/logs/agents" -name "pipeline-DEMO-*.state.json" -type f | wc -l | tr -d ' ')"
if [[ "$demo_pipeline_count" -eq 3 ]]; then
  tap_pass "Setup created 3 demo pipeline states"
else
  tap_fail "Setup created 3 demo pipeline states" "got $demo_pipeline_count"
fi

# ---------------------------------------------------------------------------
# Test 5: Verify demo alerts created (3 alerts)
# ---------------------------------------------------------------------------
demo_alert_count="$(find "$TEST_DIR/logs/warroom/alerts" -name "DEMO-*.json" -type f | wc -l | tr -d ' ')"
if [[ "$demo_alert_count" -eq 3 ]]; then
  tap_pass "Setup created 3 demo alerts"
else
  tap_fail "Setup created 3 demo alerts" "got $demo_alert_count"
fi

# ---------------------------------------------------------------------------
# Test 6: Verify demo reports created (4 reports)
# ---------------------------------------------------------------------------
demo_report_count="$(find "$TEST_DIR/logs/agents" -name "DEMO-*-report-*.json" -type f | wc -l | tr -d ' ')"
if [[ "$demo_report_count" -eq 4 ]]; then
  tap_pass "Setup created 4 demo agent reports"
else
  tap_fail "Setup created 4 demo agent reports" "got $demo_report_count"
fi

# ---------------------------------------------------------------------------
# Test 7: Verify config backup created
# ---------------------------------------------------------------------------
if [[ -f "$TEST_DIR/.didio.config.json.demo-backup" ]]; then
  tap_pass "Config backup created on setup"
else
  tap_fail "Config backup created on setup"
fi

# ---------------------------------------------------------------------------
# Test 8: Demo cards have correct statuses
# ---------------------------------------------------------------------------
_native_path() { command -v cygpath &>/dev/null && cygpath -m "$1" || echo "$1"; }
_NATIVE_TEST_DIR="$(_native_path "$TEST_DIR")"
status_check="$(DEMO_TEST_DIR="$_NATIVE_TEST_DIR" python3 -c "
import json, os, glob
cards_dir = os.path.join(os.environ['DEMO_TEST_DIR'], 'logs', 'warroom', 'cards')
statuses = {}
for f in sorted(glob.glob(os.path.join(cards_dir, 'DEMO-*.json'))):
    with open(f) as fh:
        card = json.load(fh)
    s = card.get('status', 'unknown')
    statuses[s] = statuses.get(s, 0) + 1
# Expected: 2 incoming, 2 triaging, 2 promoted, 1 deferred, 1 archived
expected = {'incoming': 2, 'triaging': 2, 'promoted': 2, 'deferred': 1, 'archived': 1}
print('OK' if statuses == expected else f'MISMATCH got={statuses} expected={expected}')
" 2>&1)"
if [[ "$status_check" == "OK" ]]; then
  tap_pass "Demo cards have correct status distribution"
else
  tap_fail "Demo cards have correct status distribution" "$status_check"
fi

# ---------------------------------------------------------------------------
# Test 9: Status command works
# ---------------------------------------------------------------------------
status_output="$(bash "$TEST_DIR/bin/didio-demo.sh" status 2>&1)" || true
if echo "$status_output" | grep -q "War Room cards:" && echo "$status_output" | grep -q "Demo is ACTIVE"; then
  tap_pass "didio demo status shows correct output"
else
  tap_fail "didio demo status shows correct output" "$status_output"
fi

# ---------------------------------------------------------------------------
# Test 10: Real data still present before teardown
# ---------------------------------------------------------------------------
if [[ -f "$TEST_DIR/logs/warroom/cards/WR-20261129-001.json" ]] && \
   [[ -f "$TEST_DIR/logs/warroom/alerts/ALT-20261129-001.json" ]] && \
   [[ -f "$TEST_DIR/logs/agents/pipeline-F99.state.json" ]]; then
  tap_pass "Real data still present before teardown"
else
  tap_fail "Real data still present before teardown"
fi

# ---------------------------------------------------------------------------
# Test 11: Teardown removes demo data
# ---------------------------------------------------------------------------
teardown_output="$(bash "$TEST_DIR/bin/didio-demo.sh" teardown 2>&1)" || true
if echo "$teardown_output" | grep -q "Teardown complete"; then
  tap_pass "didio demo teardown completes"
else
  tap_fail "didio demo teardown completes" "$teardown_output"
fi

# ---------------------------------------------------------------------------
# Test 12: Verify demo data removed after teardown
# ---------------------------------------------------------------------------
demo_remaining="$(find "$TEST_DIR/logs" -name "DEMO-*" -type f 2>/dev/null | wc -l | tr -d ' ')"
if [[ "$demo_remaining" -eq 0 ]]; then
  tap_pass "All demo data removed after teardown"
else
  tap_fail "All demo data removed after teardown" "$demo_remaining files remain"
fi

# ---------------------------------------------------------------------------
# Test 13: Real data survived teardown
# ---------------------------------------------------------------------------
if [[ -f "$TEST_DIR/logs/warroom/cards/WR-20261129-001.json" ]] && \
   [[ -f "$TEST_DIR/logs/warroom/alerts/ALT-20261129-001.json" ]] && \
   [[ -f "$TEST_DIR/logs/agents/pipeline-F99.state.json" ]]; then
  tap_pass "Real data survived teardown (non-DEMO files untouched)"
else
  tap_fail "Real data survived teardown (non-DEMO files untouched)"
fi

# ---------------------------------------------------------------------------
# Test 14: Config restored after teardown
# ---------------------------------------------------------------------------
config_check="$(DEMO_TEST_DIR="$_NATIVE_TEST_DIR" python3 -c "
import json, os
cfg_path = os.path.join(os.environ['DEMO_TEST_DIR'], 'didio.config.json')
with open(cfg_path) as f:
    c = json.load(f)
print('OK' if c.get('demo_test') == True else 'MISMATCH')
" 2>&1)"
if [[ "$config_check" == "OK" ]] && [[ ! -f "$TEST_DIR/.didio.config.json.demo-backup" ]]; then
  tap_pass "Config restored and backup removed after teardown"
else
  tap_fail "Config restored and backup removed after teardown" "config=$config_check backup_exists=$(test -f "$TEST_DIR/.didio.config.json.demo-backup" && echo yes || echo no)"
fi

# ---------------------------------------------------------------------------
# Summary
# ---------------------------------------------------------------------------
echo ""
echo "# $PASS passed, $FAIL failed out of $TEST_NUM tests"
if [[ $FAIL -gt 0 ]]; then
  exit 1
fi
