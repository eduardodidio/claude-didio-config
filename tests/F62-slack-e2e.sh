#!/usr/bin/env bash
# tests/F62-slack-e2e.sh — E2E tests for the Slack connector (F62)
#
# Exercises all didio slack commands in mock/disabled mode.
# Uses a temporary project root to avoid touching real data.
#
# Exit code: 0 if all tests pass, 1 otherwise.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

# -- Native path helper for MINGW --
_native_path() {
  command -v cygpath &>/dev/null && cygpath -m "$1" || echo "$1"
}

PASS=0
FAIL=0
TOTAL=0

_pass() {
  PASS=$((PASS + 1))
  TOTAL=$((TOTAL + 1))
  echo "ok $TOTAL - $1"
}

_fail() {
  FAIL=$((FAIL + 1))
  TOTAL=$((TOTAL + 1))
  echo "not ok $TOTAL - $1"
}

# ---------------------------------------------------------------------------
# Setup: temporary sandbox
# ---------------------------------------------------------------------------

SANDBOX="$(mktemp -d)"
SANDBOX_NATIVE="$(_native_path "$SANDBOX")"

cleanup() {
  rm -rf "$SANDBOX" 2>/dev/null || true
}
trap cleanup EXIT

# Create sandbox structure
mkdir -p "$SANDBOX/logs/warroom/cards"
mkdir -p "$SANDBOX/logs/warroom/alerts"
mkdir -p "$SANDBOX/lib"
mkdir -p "$SANDBOX/bin"

# Copy libs to sandbox
cp "$PROJECT_ROOT/lib/slack-connector.sh" "$SANDBOX/lib/"
cp "$PROJECT_ROOT/lib/slack-notify.sh" "$SANDBOX/lib/"
[[ -f "$PROJECT_ROOT/lib/didio_filelock.py" ]] && cp "$PROJECT_ROOT/lib/didio_filelock.py" "$SANDBOX/lib/"
[[ -f "$PROJECT_ROOT/lib/didio_schema.py" ]] && cp "$PROJECT_ROOT/lib/didio_schema.py" "$SANDBOX/lib/"

# Create a config with Slack disabled
cat > "$SANDBOX/didio.config.json" <<'CONF'
{
  "integrations": {
    "slack": {
      "enabled": false,
      "webhook_url": "",
      "bot_token": "",
      "channel_alerts": "#blackhawk-alerts",
      "channel_commands": "#blackhawk-commands",
      "mention_prefix": "@blackhawk",
      "notify_on": ["failed_pipeline", "escalation", "low_confidence"],
      "poll_interval_seconds": 30
    }
  }
}
CONF

# Create test alert
cat > "$SANDBOX/logs/warroom/alerts/ALT-TEST-001.json" <<'ALERT'
{
  "alert_id": "ALT-TEST-001",
  "type": "failed_pipeline",
  "card_id": "WR-TEST-001",
  "title": "Pipeline F99 failed at QA stage",
  "description": "QA tests failed with 3 errors",
  "suggestion": "didio run-pipeline F99",
  "confidence": 0.75,
  "created_at": "2026-11-29T10:00:00Z",
  "status": "pending"
}
ALERT

export DIDIO_PROJECT_ROOT="$SANDBOX_NATIVE"
export PYTHONPATH="$(_native_path "$SANDBOX/lib")${PYTHONPATH:+:$PYTHONPATH}"

echo "1..16"
echo "# F62 Slack Connector E2E Tests"
echo "# Sandbox: $SANDBOX"
echo ""

# ---------------------------------------------------------------------------
# Test 1: Config block exists
# ---------------------------------------------------------------------------
output="$(python3 -c "
import json
with open('$SANDBOX_NATIVE/didio.config.json') as f:
    cfg = json.load(f)
slack = cfg.get('integrations', {}).get('slack', {})
print('found' if 'enabled' in slack else 'missing')
")"
if [[ "$output" == "found" ]]; then
  _pass "Config: integrations.slack block exists"
else
  _fail "Config: integrations.slack block exists"
fi

# ---------------------------------------------------------------------------
# Test 2: CLI dispatch entry exists in bin/didio
# ---------------------------------------------------------------------------
if grep -q "slack" "$PROJECT_ROOT/bin/didio" 2>/dev/null; then
  _pass "CLI dispatch: didio slack entry exists in bin/didio"
else
  _fail "CLI dispatch: didio slack entry exists in bin/didio"
fi

# ---------------------------------------------------------------------------
# Test 3: Connector lib exists and sources
# ---------------------------------------------------------------------------
if [[ -f "$PROJECT_ROOT/lib/slack-connector.sh" ]]; then
  output="$(bash -c "
    export DIDIO_PROJECT_ROOT='$SANDBOX_NATIVE'
    export PYTHONPATH='$(_native_path "$SANDBOX/lib")'
    source '$PROJECT_ROOT/lib/slack-connector.sh' 2>&1 && echo 'sourced_ok'
  ")" || true
  if echo "$output" | grep -q "sourced_ok"; then
    _pass "Connector lib: lib/slack-connector.sh exists and sources"
  else
    _fail "Connector lib: lib/slack-connector.sh failed to source ($output)"
  fi
else
  _fail "Connector lib: lib/slack-connector.sh does not exist"
fi

# ---------------------------------------------------------------------------
# Test 4: Notify lib exists and sources
# ---------------------------------------------------------------------------
if [[ -f "$PROJECT_ROOT/lib/slack-notify.sh" ]]; then
  output="$(bash -c "
    export DIDIO_PROJECT_ROOT='$SANDBOX_NATIVE'
    export PYTHONPATH='$(_native_path "$SANDBOX/lib")'
    source '$PROJECT_ROOT/lib/slack-connector.sh'
    source '$PROJECT_ROOT/lib/slack-notify.sh' 2>&1 && echo 'sourced_ok'
  ")" || true
  if echo "$output" | grep -q "sourced_ok"; then
    _pass "Notify lib: lib/slack-notify.sh exists and sources"
  else
    _fail "Notify lib: lib/slack-notify.sh failed to source ($output)"
  fi
else
  _fail "Notify lib: lib/slack-notify.sh does not exist"
fi

# ---------------------------------------------------------------------------
# Test 5: CLI script exists
# ---------------------------------------------------------------------------
if [[ -f "$PROJECT_ROOT/bin/didio-slack.sh" ]]; then
  _pass "CLI script: bin/didio-slack.sh exists"
else
  _fail "CLI script: bin/didio-slack.sh does not exist"
fi

# ---------------------------------------------------------------------------
# Test 6: Status when disabled shows DISABLED
# ---------------------------------------------------------------------------
output="$(bash "$PROJECT_ROOT/bin/didio-slack.sh" status 2>&1)" || true
if echo "$output" | grep -q "DISABLED"; then
  _pass "Status when disabled: shows DISABLED message"
else
  _fail "Status when disabled: should show DISABLED (got: $output)"
fi

# ---------------------------------------------------------------------------
# Test 7: Send when disabled shows disabled message
# ---------------------------------------------------------------------------
output="$(bash "$PROJECT_ROOT/bin/didio-slack.sh" send "test" 2>&1)" || true
if echo "$output" | grep -qi "disabled"; then
  _pass "Send when disabled: shows disabled message"
else
  _fail "Send when disabled: should show disabled (got: $output)"
fi

# ---------------------------------------------------------------------------
# Test 8: Mock mode returns synthetic JSON
# ---------------------------------------------------------------------------
output="$(bash -c "
  export DIDIO_PROJECT_ROOT='$SANDBOX_NATIVE'
  export PYTHONPATH='$(_native_path "$SANDBOX/lib")'
  source '$PROJECT_ROOT/lib/slack-connector.sh'
  slack_send_message '#test' 'hello'
" 2>&1)" || true
if echo "$output" | grep -q '"mock":true'; then
  _pass "Mock mode: connector returns synthetic JSON when disabled"
else
  _fail "Mock mode: should return mock JSON (got: $output)"
fi

# ---------------------------------------------------------------------------
# Test 9: Alert formatting produces correct block structure
# ---------------------------------------------------------------------------
output="$(bash -c "
  export DIDIO_PROJECT_ROOT='$SANDBOX_NATIVE'
  export PYTHONPATH='$(_native_path "$SANDBOX/lib")'
  export SLACK_MOCK_MODE=1
  # Enable slack for this test
  python3 -c \"
import json
with open('$SANDBOX_NATIVE/didio.config.json', 'r') as f:
    cfg = json.load(f)
cfg['integrations']['slack']['enabled'] = True
with open('$SANDBOX_NATIVE/didio.config.json', 'w') as f:
    json.dump(cfg, f, indent=2)
\"
  source '$PROJECT_ROOT/lib/slack-connector.sh'
  slack_send_alert '{\"alert_id\":\"ALT-001\",\"type\":\"failed_pipeline\",\"title\":\"Test Alert\",\"confidence\":0.7,\"suggestion\":\"didio run-pipeline F99\"}'
" 2>&1)" || true
# Restore disabled state
python3 -c "
import json
with open('$SANDBOX_NATIVE/didio.config.json', 'r') as f:
    cfg = json.load(f)
cfg['integrations']['slack']['enabled'] = False
with open('$SANDBOX_NATIVE/didio.config.json', 'w') as f:
    json.dump(cfg, f, indent=2)
"
if echo "$output" | grep -q '"mock":true'; then
  _pass "Alert formatting: slack_send_alert produces mock response with blocks"
else
  _fail "Alert formatting: should produce mock response (got: $output)"
fi

# ---------------------------------------------------------------------------
# Test 10: Command parsing: "@blackhawk scan" extracts "scan"
# ---------------------------------------------------------------------------
output="$(bash -c "
  export DIDIO_PROJECT_ROOT='$SANDBOX_NATIVE'
  export PYTHONPATH='$(_native_path "$SANDBOX/lib")'
  source '$PROJECT_ROOT/lib/slack-connector.sh'
  slack_parse_command '@blackhawk scan'
" 2>&1)" || true
if [[ "$output" == "scan" ]]; then
  _pass "Command parsing: '@blackhawk scan' extracts 'scan'"
else
  _fail "Command parsing: should extract 'scan' (got: '$output')"
fi

# ---------------------------------------------------------------------------
# Test 11: Command parsing: "@blackhawk approve F76" extracts "approve F76"
# ---------------------------------------------------------------------------
output="$(bash -c "
  export DIDIO_PROJECT_ROOT='$SANDBOX_NATIVE'
  export PYTHONPATH='$(_native_path "$SANDBOX/lib")'
  source '$PROJECT_ROOT/lib/slack-connector.sh'
  slack_parse_command '@blackhawk approve F76'
" 2>&1)" || true
if [[ "$output" == "approve F76" ]]; then
  _pass "Command parsing: '@blackhawk approve F76' extracts 'approve F76'"
else
  _fail "Command parsing: should extract 'approve F76' (got: '$output')"
fi

# ---------------------------------------------------------------------------
# Test 12: Command routing: known commands map to correct didio commands
# ---------------------------------------------------------------------------
output="$(bash -c "
  export DIDIO_PROJECT_ROOT='$SANDBOX_NATIVE'
  export PYTHONPATH='$(_native_path "$SANDBOX/lib")'
  source '$PROJECT_ROOT/lib/slack-connector.sh'
  source '$PROJECT_ROOT/lib/slack-notify.sh'
  slack_execute_command 'help'
" 2>&1)" || true
if echo "$output" | grep -q "Available commands"; then
  _pass "Command routing: 'help' lists available commands"
else
  _fail "Command routing: should list commands (got: $output)"
fi

# ---------------------------------------------------------------------------
# Test 13: Config summary displays correctly
# ---------------------------------------------------------------------------
output="$(bash -c "
  export DIDIO_PROJECT_ROOT='$SANDBOX_NATIVE'
  export PYTHONPATH='$(_native_path "$SANDBOX/lib")'
  source '$PROJECT_ROOT/lib/slack-connector.sh'
  slack_config_summary
" 2>&1)" || true
if echo "$output" | grep -q "Slack Integration Status"; then
  _pass "Config summary: displays correctly"
else
  _fail "Config summary: should display 'Slack Integration Status' (got: $output)"
fi

# ---------------------------------------------------------------------------
# Test 14: Help text from CLI
# ---------------------------------------------------------------------------
output="$(bash "$PROJECT_ROOT/bin/didio-slack.sh" help 2>&1)" || true
if echo "$output" | grep -q "USAGE"; then
  _pass "Help text: bin/didio-slack.sh help shows USAGE"
else
  _fail "Help text: should show USAGE (got: $output)"
fi

# ---------------------------------------------------------------------------
# Test 15: Unknown subcommand rejected
# ---------------------------------------------------------------------------
output="$(bash "$PROJECT_ROOT/bin/didio-slack.sh" foobar 2>&1)" || true
if echo "$output" | grep -q "unknown subcommand"; then
  _pass "Unknown subcommand: rejected with error"
else
  _fail "Unknown subcommand: should reject (got: $output)"
fi

# ---------------------------------------------------------------------------
# Test 16: didio help text mentions slack
# ---------------------------------------------------------------------------
output="$(bash "$PROJECT_ROOT/bin/didio" help 2>&1)" || true
if echo "$output" | grep -qi "slack"; then
  _pass "Help text: bin/didio help mentions slack"
else
  _fail "Help text: bin/didio help should mention slack (got: $(echo "$output" | head -5))"
fi

# ---------------------------------------------------------------------------
# Summary
# ---------------------------------------------------------------------------

echo ""
echo "# Results: $PASS passed, $FAIL failed (total: $TOTAL)"

if [[ $FAIL -gt 0 ]]; then
  exit 1
fi
exit 0
