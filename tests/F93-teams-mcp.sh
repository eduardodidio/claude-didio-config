#!/usr/bin/env bash
# F93 -- Microsoft Teams MCP Connector E2E Tests (12 TAP)
#
# Exercises all didio teams commands in mock/disabled mode.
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
  # Stop mock server if running
  if [[ -n "${MOCK_PID:-}" ]]; then
    kill "$MOCK_PID" 2>/dev/null || true
    wait "$MOCK_PID" 2>/dev/null || true
  fi
  rm -rf "$SANDBOX" 2>/dev/null || true
  rm -f "${TMPDIR:-/tmp}"/teams-mock-*.py 2>/dev/null || true
  rm -f "${TMPDIR:-/tmp}/teams-mock-out.txt" 2>/dev/null || true
}
trap cleanup EXIT

# Create sandbox structure
mkdir -p "$SANDBOX/logs/warroom/cards"
mkdir -p "$SANDBOX/logs/warroom/alerts"
mkdir -p "$SANDBOX/lib"
mkdir -p "$SANDBOX/bin"
mkdir -p "$SANDBOX/templates/teams"

# Copy libs to sandbox
cp "$PROJECT_ROOT/lib/teams-connector.sh" "$SANDBOX/lib/"
[[ -f "$PROJECT_ROOT/lib/didio_filelock.py" ]] && cp "$PROJECT_ROOT/lib/didio_filelock.py" "$SANDBOX/lib/"
[[ -f "$PROJECT_ROOT/lib/didio_schema.py" ]] && cp "$PROJECT_ROOT/lib/didio_schema.py" "$SANDBOX/lib/"

# Copy templates
cp "$PROJECT_ROOT/templates/teams/"*.json "$SANDBOX/templates/teams/" 2>/dev/null || true

# Create a config with Teams disabled
cat > "$SANDBOX/didio.config.json" <<'CONF'
{
  "integrations": {
    "teams": {
      "enabled": false,
      "webhook_url": "",
      "bot_token": "",
      "channel_alerts": "General",
      "channel_commands": "BlackHawk",
      "mention_prefix": "@blackhawk",
      "notify_on": ["failed_pipeline", "escalation", "low_confidence"],
      "poll_interval_seconds": 30
    }
  }
}
CONF

export DIDIO_PROJECT_ROOT="$SANDBOX_NATIVE"
export DIDIO_HOME="$PROJECT_ROOT"
export PYTHONPATH="$(_native_path "$SANDBOX/lib")${PYTHONPATH:+:$PYTHONPATH}"

echo "1..12"
echo "# F93 Microsoft Teams MCP Connector E2E Tests"
echo "# Sandbox: $SANDBOX"
echo ""

# ---------------------------------------------------------------------------
# Test 1: lib/teams-connector.sh exists
# ---------------------------------------------------------------------------
if [[ -f "$PROJECT_ROOT/lib/teams-connector.sh" ]]; then
  _pass "lib/teams-connector.sh exists"
else
  _fail "lib/teams-connector.sh exists"
fi

# ---------------------------------------------------------------------------
# Test 2: bin/didio-teams.sh exists
# ---------------------------------------------------------------------------
if [[ -f "$PROJECT_ROOT/bin/didio-teams.sh" ]]; then
  _pass "bin/didio-teams.sh exists"
else
  _fail "bin/didio-teams.sh exists"
fi

# ---------------------------------------------------------------------------
# Test 3: teams_is_enabled returns false when disabled
# ---------------------------------------------------------------------------
output="$(bash -c "
  export DIDIO_PROJECT_ROOT='$SANDBOX_NATIVE'
  export PYTHONPATH='$(_native_path "$SANDBOX/lib")'
  source '$PROJECT_ROOT/lib/teams-connector.sh'
  if teams_is_enabled; then echo 'enabled'; else echo 'disabled'; fi
" 2>&1)" || true
if [[ "$output" == "disabled" ]]; then
  _pass "teams_is_enabled returns false when disabled"
else
  _fail "teams_is_enabled returns false when disabled (got: $output)"
fi

# ---------------------------------------------------------------------------
# Test 4: teams_is_enabled returns true when enabled
# ---------------------------------------------------------------------------
# Temporarily enable teams
python3 -c "
import json
with open('$SANDBOX_NATIVE/didio.config.json', 'r') as f:
    cfg = json.load(f)
cfg['integrations']['teams']['enabled'] = True
with open('$SANDBOX_NATIVE/didio.config.json', 'w') as f:
    json.dump(cfg, f, indent=2)
"
output="$(bash -c "
  export DIDIO_PROJECT_ROOT='$SANDBOX_NATIVE'
  export PYTHONPATH='$(_native_path "$SANDBOX/lib")'
  source '$PROJECT_ROOT/lib/teams-connector.sh'
  if teams_is_enabled; then echo 'enabled'; else echo 'disabled'; fi
" 2>&1)" || true
# Restore disabled state
python3 -c "
import json
with open('$SANDBOX_NATIVE/didio.config.json', 'r') as f:
    cfg = json.load(f)
cfg['integrations']['teams']['enabled'] = False
with open('$SANDBOX_NATIVE/didio.config.json', 'w') as f:
    json.dump(cfg, f, indent=2)
"
if [[ "$output" == "enabled" ]]; then
  _pass "teams_is_enabled returns true when enabled"
else
  _fail "teams_is_enabled returns true when enabled (got: $output)"
fi

# ---------------------------------------------------------------------------
# Test 5: teams_send_message via mock server
# ---------------------------------------------------------------------------
# Start a simple mock server
MOCK_SCRIPT="$(mktemp "${TMPDIR:-/tmp}/teams-mock-XXXXXX.py")"
cat > "$MOCK_SCRIPT" <<'PYEOF'
import http.server, json, sys

class H(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def do_POST(self):
        length = int(self.headers.get("Content-Length", 0))
        self.rfile.read(length)
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.end_headers()
        self.wfile.write(json.dumps({"ok": True, "mock": True, "id": "msg-001"}).encode())
    def do_GET(self):
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.end_headers()
        self.wfile.write(json.dumps({"status": "ok"}).encode())

s = http.server.HTTPServer(("127.0.0.1", 0), H)
p = s.server_address[1]
print(f"PORT={p}", flush=True)
s.serve_forever()
PYEOF

python3 "$MOCK_SCRIPT" > "${TMPDIR:-/tmp}/teams-mock-out.txt" 2>&1 &
MOCK_PID=$!
sleep 1

MOCK_PORT="$(grep -oP 'PORT=\K\d+' "${TMPDIR:-/tmp}/teams-mock-out.txt" 2>/dev/null || echo "")"

if [[ -n "$MOCK_PORT" ]]; then
  output="$(bash -c "
    export DIDIO_PROJECT_ROOT='$SANDBOX_NATIVE'
    export PYTHONPATH='$(_native_path "$SANDBOX/lib")'
    export TEAMS_MOCK_SERVER='http://127.0.0.1:$MOCK_PORT'
    source '$PROJECT_ROOT/lib/teams-connector.sh'
    teams_send_message 'General' 'Hello Teams'
  " 2>&1)" || true
  if echo "$output" | grep -q '"ok"'; then
    _pass "teams_send_message via mock server"
  else
    _fail "teams_send_message via mock server (got: $output)"
  fi
else
  _fail "teams_send_message via mock server (mock server did not start)"
fi

# ---------------------------------------------------------------------------
# Test 6: teams_send_card via mock server
# ---------------------------------------------------------------------------
if [[ -n "$MOCK_PORT" ]]; then
  CARD_JSON='{"type":"AdaptiveCard","version":"1.4","body":[{"type":"TextBlock","text":"Test Card"}]}'
  output="$(bash -c "
    export DIDIO_PROJECT_ROOT='$SANDBOX_NATIVE'
    export PYTHONPATH='$(_native_path \"$SANDBOX/lib\")'
    export TEAMS_MOCK_SERVER='http://127.0.0.1:$MOCK_PORT'
    source '$PROJECT_ROOT/lib/teams-connector.sh'
    teams_send_card 'General' '$CARD_JSON'
  " 2>&1)" || true
  if echo "$output" | grep -q '"ok"'; then
    _pass "teams_send_card via mock server"
  else
    _fail "teams_send_card via mock server (got: $output)"
  fi
else
  _fail "teams_send_card via mock server (mock server did not start)"
fi

# Stop mock server
if [[ -n "${MOCK_PID:-}" ]]; then
  kill "$MOCK_PID" 2>/dev/null || true
  wait "$MOCK_PID" 2>/dev/null || true
  MOCK_PID=""
fi

# ---------------------------------------------------------------------------
# Test 7: teams_parse_command extracts command from mention
# ---------------------------------------------------------------------------
output="$(bash -c "
  export DIDIO_PROJECT_ROOT='$SANDBOX_NATIVE'
  export PYTHONPATH='$(_native_path "$SANDBOX/lib")'
  source '$PROJECT_ROOT/lib/teams-connector.sh'
  teams_parse_command '@blackhawk approve F93'
" 2>&1)" || true
if [[ "$output" == "approve F93" ]]; then
  _pass "teams_parse_command extracts command from mention"
else
  _fail "teams_parse_command extracts command from mention (got: '$output')"
fi

# ---------------------------------------------------------------------------
# Test 8: _teams_scan_config validates config
# ---------------------------------------------------------------------------
output="$(bash -c "
  export DIDIO_PROJECT_ROOT='$SANDBOX_NATIVE'
  export PYTHONPATH='$(_native_path "$SANDBOX/lib")'
  source '$PROJECT_ROOT/lib/teams-connector.sh'
  _teams_scan_config
" 2>&1)" || true
if echo "$output" | grep -q '"scanner":"config"'; then
  _pass "_teams_scan_config validates config"
else
  _fail "_teams_scan_config validates config (got: $output)"
fi

# ---------------------------------------------------------------------------
# Test 9: _teams_scan_connectivity checks mock reachable
# ---------------------------------------------------------------------------
# Start mock server again briefly
python3 "$MOCK_SCRIPT" > "${TMPDIR:-/tmp}/teams-mock-out.txt" 2>&1 &
MOCK_PID=$!
sleep 1
MOCK_PORT="$(grep -oP 'PORT=\K\d+' "${TMPDIR:-/tmp}/teams-mock-out.txt" 2>/dev/null || echo "")"

if [[ -n "$MOCK_PORT" ]]; then
  output="$(bash -c "
    export DIDIO_PROJECT_ROOT='$SANDBOX_NATIVE'
    export PYTHONPATH='$(_native_path "$SANDBOX/lib")'
    export TEAMS_MOCK_SERVER='http://127.0.0.1:$MOCK_PORT'
    source '$PROJECT_ROOT/lib/teams-connector.sh'
    _teams_scan_connectivity
  " 2>&1)" || true
  if echo "$output" | grep -q '"status":"ok"'; then
    _pass "_teams_scan_connectivity checks mock reachable"
  else
    _fail "_teams_scan_connectivity checks mock reachable (got: $output)"
  fi
else
  _fail "_teams_scan_connectivity checks mock reachable (mock server did not start)"
fi

# Stop mock server
if [[ -n "${MOCK_PID:-}" ]]; then
  kill "$MOCK_PID" 2>/dev/null || true
  wait "$MOCK_PID" 2>/dev/null || true
  MOCK_PID=""
fi

# ---------------------------------------------------------------------------
# Test 10: Alert card template is valid JSON
# ---------------------------------------------------------------------------
output="$(python3 -c "
import json
with open('$(_native_path "$PROJECT_ROOT/templates/teams/alert-card.json")') as f:
    card = json.load(f)
if card.get('type') == 'AdaptiveCard' and card.get('version') == '1.4':
    print('valid')
else:
    print('invalid')
" 2>&1)" || output="error"
if [[ "$output" == "valid" ]]; then
  _pass "Alert card template is valid Adaptive Card JSON"
else
  _fail "Alert card template is valid Adaptive Card JSON (got: $output)"
fi

# ---------------------------------------------------------------------------
# Test 11: Status card template is valid JSON
# ---------------------------------------------------------------------------
output="$(python3 -c "
import json
with open('$(_native_path "$PROJECT_ROOT/templates/teams/status-card.json")') as f:
    card = json.load(f)
if card.get('type') == 'AdaptiveCard' and card.get('version') == '1.4':
    print('valid')
else:
    print('invalid')
" 2>&1)" || output="error"
if [[ "$output" == "valid" ]]; then
  _pass "Status card template is valid Adaptive Card JSON"
else
  _fail "Status card template is valid Adaptive Card JSON (got: $output)"
fi

# ---------------------------------------------------------------------------
# Test 12: Summary card template is valid JSON
# ---------------------------------------------------------------------------
output="$(python3 -c "
import json
with open('$(_native_path "$PROJECT_ROOT/templates/teams/summary-card.json")') as f:
    card = json.load(f)
if card.get('type') == 'AdaptiveCard' and card.get('version') == '1.4':
    print('valid')
else:
    print('invalid')
" 2>&1)" || output="error"
if [[ "$output" == "valid" ]]; then
  _pass "Summary card template is valid Adaptive Card JSON"
else
  _fail "Summary card template is valid Adaptive Card JSON (got: $output)"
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
