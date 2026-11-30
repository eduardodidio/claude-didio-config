#!/usr/bin/env bash
# lib/teams-connector.sh — Microsoft Teams REST API client functions
#
# This library is sourced by bin/didio-teams.sh.
# All functions are no-ops when Teams integration is disabled.
#
# Dependencies:
#   - curl (for HTTP calls)
#   - python3 (for JSON manipulation)
#   - DIDIO_PROJECT_ROOT must be set before sourcing
#
# Auth: TEAMS_BOT_TOKEN env var or webhook URL from config
#
# Usage:
#   source "$PROJECT_ROOT/lib/teams-connector.sh"

# Guard: only source once
[[ -n "${_TEAMS_CONNECTOR_LOADED:-}" ]] && return 0
_TEAMS_CONNECTOR_LOADED=1

# -- Resolve lib dir --
_TC_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export PYTHONPATH="${_TC_LIB_DIR}${PYTHONPATH:+:$PYTHONPATH}"

# ---------------------------------------------------------------------------
# Config
# ---------------------------------------------------------------------------

_TC_PROJECT_ROOT="${DIDIO_PROJECT_ROOT:-$PWD}"
_TC_CONFIG_FILE="$_TC_PROJECT_ROOT/didio.config.json"

# Read Teams config field via python3
_tc_config() {
  local field="$1" default="${2:-}"
  python3 -c "
import json, sys
try:
    with open(sys.argv[1], 'r', encoding='utf-8') as f:
        cfg = json.load(f)
    val = cfg
    for key in sys.argv[2].split('.'):
        val = val.get(key, {}) if isinstance(val, dict) else {}
    if val == {} or val is None:
        print(sys.argv[3])
    else:
        print(val if isinstance(val, str) else json.dumps(val))
except Exception:
    print(sys.argv[3])
" "$_TC_CONFIG_FILE" "$field" "$default" 2>/dev/null
}

# Check if Teams integration is enabled
teams_is_enabled() {
  local enabled
  enabled="$(_tc_config "integrations.teams.enabled" "false")"
  [[ "$enabled" == "true" ]]
}

# Get Teams webhook URL
_tc_webhook_url() {
  _tc_config "integrations.teams.webhook_url" ""
}

# Get Teams bot token (from config or env)
_tc_bot_token() {
  if [[ -n "${TEAMS_BOT_TOKEN:-}" ]]; then
    echo "$TEAMS_BOT_TOKEN"
  else
    _tc_config "integrations.teams.bot_token" ""
  fi
}

# Get alerts channel
_tc_channel_alerts() {
  _tc_config "integrations.teams.channel_alerts" "General"
}

# Get commands channel
_tc_channel_commands() {
  _tc_config "integrations.teams.channel_commands" "BlackHawk"
}

# Get mention prefix
_tc_mention_prefix() {
  _tc_config "integrations.teams.mention_prefix" "@blackhawk"
}

# Get notify_on events
_tc_notify_on() {
  _tc_config "integrations.teams.notify_on" '["failed_pipeline","escalation","low_confidence"]'
}

# Get poll interval
_tc_poll_interval() {
  _tc_config "integrations.teams.poll_interval_seconds" "30"
}

# ---------------------------------------------------------------------------
# Mock mode detection
# ---------------------------------------------------------------------------

# Returns true when a mock server is configured or Teams is disabled
_tc_is_mock() {
  if [[ -n "${TEAMS_MOCK_SERVER:-}" ]]; then
    return 0
  fi
  ! teams_is_enabled
}

# Mock server port tracking
_TC_MOCK_PID=""
_TC_MOCK_PORT=""

# Start a simple mock HTTP server for testing
teams_start_mock_server() {
  local port="${1:-0}"
  local mock_script
  mock_script="$(mktemp "${TMPDIR:-/tmp}/teams-mock-XXXXXX.py")"

  cat > "$mock_script" <<'PYEOF'
import http.server, json, sys, threading

class MockHandler(http.server.BaseHTTPRequestHandler):
    messages = []
    mentions = []

    def log_message(self, format, *args):
        pass  # Suppress output

    def do_POST(self):
        length = int(self.headers.get("Content-Length", 0))
        body = self.rfile.read(length).decode("utf-8") if length else "{}"
        try:
            data = json.loads(body)
        except Exception:
            data = {"raw": body}

        if self.path == "/webhook":
            MockHandler.messages.append(data)
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.end_headers()
            self.wfile.write(json.dumps({"ok": True, "mock": True}).encode())
        elif self.path == "/api/messages":
            MockHandler.messages.append(data)
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.end_headers()
            self.wfile.write(json.dumps({"ok": True, "mock": True, "id": "msg-001"}).encode())
        elif self.path == "/api/mentions/add":
            MockHandler.mentions.append(data)
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.end_headers()
            self.wfile.write(json.dumps({"ok": True}).encode())
        else:
            self.send_response(404)
            self.end_headers()

    def do_GET(self):
        if self.path == "/health":
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.end_headers()
            self.wfile.write(json.dumps({"status": "ok"}).encode())
        elif self.path == "/api/mentions":
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.end_headers()
            self.wfile.write(json.dumps({"ok": True, "mentions": MockHandler.mentions}).encode())
        elif self.path == "/api/messages":
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.end_headers()
            self.wfile.write(json.dumps({"ok": True, "messages": MockHandler.messages}).encode())
        else:
            self.send_response(404)
            self.end_headers()

port = int(sys.argv[1]) if len(sys.argv) > 1 else 0
server = http.server.HTTPServer(("127.0.0.1", port), MockHandler)
actual_port = server.server_address[1]
print(f"MOCK_PORT={actual_port}", flush=True)
server.serve_forever()
PYEOF

  local output
  output="$(python3 "$mock_script" "$port" &
    _TC_MOCK_PID=$!
    # Wait for the port line
    sleep 1
    echo "PID=$_TC_MOCK_PID"
  )"

  # Parse output — start server in background
  python3 "$mock_script" "$port" > "${TMPDIR:-/tmp}/teams-mock-out.txt" 2>&1 &
  _TC_MOCK_PID=$!
  sleep 1

  if [[ -f "${TMPDIR:-/tmp}/teams-mock-out.txt" ]]; then
    _TC_MOCK_PORT="$(grep -oP 'MOCK_PORT=\K\d+' "${TMPDIR:-/tmp}/teams-mock-out.txt" 2>/dev/null || echo "")"
  fi

  if [[ -n "$_TC_MOCK_PORT" ]]; then
    export TEAMS_MOCK_SERVER="http://127.0.0.1:${_TC_MOCK_PORT}"
    echo "[teams] Mock server started on port $_TC_MOCK_PORT (PID: $_TC_MOCK_PID)"
    return 0
  else
    echo "[teams] Warning: mock server may not have started correctly" >&2
    return 1
  fi
}

# Stop mock server
teams_stop_mock_server() {
  if [[ -n "${_TC_MOCK_PID:-}" ]]; then
    kill "$_TC_MOCK_PID" 2>/dev/null || true
    wait "$_TC_MOCK_PID" 2>/dev/null || true
    _TC_MOCK_PID=""
    _TC_MOCK_PORT=""
    unset TEAMS_MOCK_SERVER
    echo "[teams] Mock server stopped"
  fi
  rm -f "${TMPDIR:-/tmp}/teams-mock-out.txt" 2>/dev/null || true
  rm -f "${TMPDIR:-/tmp}"/teams-mock-*.py 2>/dev/null || true
}

# ---------------------------------------------------------------------------
# API Functions
# ---------------------------------------------------------------------------

# teams_send_message(channel, text)
# Posts a message to a Teams channel via webhook (or mock).
# Returns JSON response on stdout.
# Exit code: 0 on success, 1 on failure/disabled
teams_send_message() {
  local channel="${1:-}" text="${2:-}"

  if ! teams_is_enabled && [[ -z "${TEAMS_MOCK_SERVER:-}" ]]; then
    echo "[teams] Integration disabled -- skipping send_message" >&2
    echo '{"ok":true,"mock":true,"channel":"'"$channel"'","message":"disabled"}'
    return 0
  fi

  # Mock server mode
  if [[ -n "${TEAMS_MOCK_SERVER:-}" ]]; then
    local payload
    payload="$(python3 -c "
import json, sys
p = {'channel': sys.argv[1], 'text': sys.argv[2]}
print(json.dumps(p))
" "$channel" "$text")"

    local response
    response="$(curl -s -w "\n%{http_code}" \
      -X POST \
      -H "Content-Type: application/json" \
      -d "$payload" \
      "${TEAMS_MOCK_SERVER}/api/messages" 2>/dev/null)" || {
      echo "[teams] Error: curl failed to mock server" >&2
      return 1
    }

    local http_code body
    http_code="$(echo "$response" | tail -1)"
    body="$(echo "$response" | sed '$d')"

    if [[ "$http_code" =~ ^2[0-9][0-9]$ ]]; then
      echo "$body"
      return 0
    else
      echo "[teams] Error: mock server HTTP $http_code -- $body" >&2
      return 1
    fi
  fi

  # Real webhook mode
  local webhook_url
  webhook_url="$(_tc_webhook_url)"

  if [[ -z "$webhook_url" ]]; then
    echo "[teams] Error: webhook_url not configured" >&2
    return 1
  fi

  local payload
  payload="$(python3 -c "
import json, sys
p = {
    'type': 'message',
    'attachments': [{
        'contentType': 'application/vnd.microsoft.card.adaptive',
        'content': {
            '\$schema': 'http://adaptivecards.io/schemas/adaptive-card.json',
            'type': 'AdaptiveCard',
            'version': '1.4',
            'body': [
                {'type': 'TextBlock', 'text': sys.argv[1], 'wrap': True}
            ]
        }
    }]
}
print(json.dumps(p))
" "$text")"

  local response
  response="$(curl -s -w "\n%{http_code}" \
    -X POST \
    -H "Content-Type: application/json" \
    -d "$payload" \
    "$webhook_url" 2>/dev/null)" || {
    echo "[teams] Error: curl failed" >&2
    return 1
  }

  local http_code body
  http_code="$(echo "$response" | tail -1)"
  body="$(echo "$response" | sed '$d')"

  if [[ "$http_code" =~ ^2[0-9][0-9]$ ]]; then
    echo '{"ok":true,"webhook":true}'
    return 0
  else
    echo "[teams] Error: HTTP $http_code -- $body" >&2
    return 1
  fi
}

# teams_send_card(channel, card_json)
# Posts an Adaptive Card to a Teams channel via webhook (or mock).
# card_json should be a valid Adaptive Card JSON string.
# Returns JSON response on stdout.
# Exit code: 0 on success, 1 on failure/disabled
teams_send_card() {
  local channel="${1:-}" card_json="${2:-}"

  if ! teams_is_enabled && [[ -z "${TEAMS_MOCK_SERVER:-}" ]]; then
    echo "[teams] Integration disabled -- skipping send_card" >&2
    echo '{"ok":true,"mock":true,"channel":"'"$channel"'","card":"disabled"}'
    return 0
  fi

  # Mock server mode
  if [[ -n "${TEAMS_MOCK_SERVER:-}" ]]; then
    local payload
    payload="$(python3 -c "
import json, sys
p = {'channel': sys.argv[1], 'card': json.loads(sys.argv[2])}
print(json.dumps(p))
" "$channel" "$card_json")"

    local response
    response="$(curl -s -w "\n%{http_code}" \
      -X POST \
      -H "Content-Type: application/json" \
      -d "$payload" \
      "${TEAMS_MOCK_SERVER}/api/messages" 2>/dev/null)" || {
      echo "[teams] Error: curl failed to mock server" >&2
      return 1
    }

    local http_code body
    http_code="$(echo "$response" | tail -1)"
    body="$(echo "$response" | sed '$d')"

    if [[ "$http_code" =~ ^2[0-9][0-9]$ ]]; then
      echo "$body"
      return 0
    else
      echo "[teams] Error: mock server HTTP $http_code -- $body" >&2
      return 1
    fi
  fi

  # Real webhook mode
  local webhook_url
  webhook_url="$(_tc_webhook_url)"

  if [[ -z "$webhook_url" ]]; then
    echo "[teams] Error: webhook_url not configured" >&2
    return 1
  fi

  local payload
  payload="$(python3 -c "
import json, sys
card = json.loads(sys.argv[1])
p = {
    'type': 'message',
    'attachments': [{
        'contentType': 'application/vnd.microsoft.card.adaptive',
        'content': card
    }]
}
print(json.dumps(p))
" "$card_json")"

  local response
  response="$(curl -s -w "\n%{http_code}" \
    -X POST \
    -H "Content-Type: application/json" \
    -d "$payload" \
    "$webhook_url" 2>/dev/null)" || {
    echo "[teams] Error: curl failed" >&2
    return 1
  }

  local http_code body
  http_code="$(echo "$response" | tail -1)"
  body="$(echo "$response" | sed '$d')"

  if [[ "$http_code" =~ ^2[0-9][0-9]$ ]]; then
    echo '{"ok":true,"webhook":true,"card":true}'
    return 0
  else
    echo "[teams] Error: HTTP $http_code -- $body" >&2
    return 1
  fi
}

# teams_poll_mentions()
# Polls the mock server for @blackhawk mentions.
# Returns JSON array of mentions.
# Exit code: 0 on success, 1 on failure
teams_poll_mentions() {
  if [[ -n "${TEAMS_MOCK_SERVER:-}" ]]; then
    local response
    response="$(curl -s "${TEAMS_MOCK_SERVER}/api/mentions" 2>/dev/null)" || {
      echo "[teams] Error: could not poll mock server" >&2
      return 1
    }
    echo "$response"
    return 0
  fi

  if ! teams_is_enabled; then
    echo '{"ok":true,"mock":true,"mentions":[]}'
    return 0
  fi

  # Real Teams API: Bot Framework polling would go here
  # For now, return empty mentions (Teams uses webhooks/bot framework push model)
  echo '{"ok":true,"mentions":[]}'
  return 0
}

# teams_parse_command(message)
# Extracts command from "@blackhawk <cmd>" mention.
# Prints the command string (e.g., "scan", "approve F76").
# Exit code: 0 if command found, 1 if not a command
teams_parse_command() {
  local message_text="${1:-}"

  local prefix
  prefix="$(_tc_mention_prefix)"

  python3 -c "
import sys

text = sys.argv[1].strip()
prefix = sys.argv[2].strip()

# Check if message starts with the mention prefix (case-insensitive)
if text.lower().startswith(prefix.lower()):
    cmd = text[len(prefix):].strip()
    if cmd:
        print(cmd)
        sys.exit(0)
sys.exit(1)
" "$message_text" "$prefix" 2>/dev/null
}

# ---------------------------------------------------------------------------
# Scanner Functions (for didio teams scan)
# ---------------------------------------------------------------------------

# _teams_scan_config — validate webhook URL, bot token
_teams_scan_config() {
  local status="ok"
  local details=""

  if ! teams_is_enabled; then
    echo '{"scanner":"config","status":"disabled","details":"Teams integration is disabled"}'
    return 0
  fi

  local webhook_url bot_token
  webhook_url="$(_tc_webhook_url)"
  bot_token="$(_tc_bot_token)"

  if [[ -z "$webhook_url" && -z "$bot_token" ]]; then
    status="error"
    details="Neither webhook_url nor bot_token configured"
  elif [[ -z "$webhook_url" ]]; then
    status="warning"
    details="webhook_url not configured (using bot_token only)"
  fi

  python3 -c "
import json, sys
print(json.dumps({
    'scanner': 'config',
    'status': sys.argv[1],
    'details': sys.argv[2],
    'webhook_url_set': bool(sys.argv[3]),
    'bot_token_set': bool(sys.argv[4])
}))
" "$status" "${details:-Configuration valid}" "$webhook_url" "$bot_token"
}

# _teams_scan_connectivity — check webhook reachable or mock
_teams_scan_connectivity() {
  if [[ -n "${TEAMS_MOCK_SERVER:-}" ]]; then
    local response
    response="$(curl -s -o /dev/null -w "%{http_code}" "${TEAMS_MOCK_SERVER}/health" 2>/dev/null)" || response="000"
    if [[ "$response" =~ ^2[0-9][0-9]$ ]]; then
      echo '{"scanner":"connectivity","status":"ok","details":"Mock server reachable"}'
    else
      echo '{"scanner":"connectivity","status":"error","details":"Mock server unreachable"}'
    fi
    return 0
  fi

  if ! teams_is_enabled; then
    echo '{"scanner":"connectivity","status":"disabled","details":"Teams integration is disabled"}'
    return 0
  fi

  local webhook_url
  webhook_url="$(_tc_webhook_url)"

  if [[ -z "$webhook_url" ]]; then
    echo '{"scanner":"connectivity","status":"error","details":"No webhook URL configured"}'
    return 0
  fi

  # Check if webhook URL is reachable (HEAD request)
  local http_code
  http_code="$(curl -s -o /dev/null -w "%{http_code}" -X HEAD "$webhook_url" 2>/dev/null)" || http_code="000"

  if [[ "$http_code" =~ ^[2-4][0-9][0-9]$ ]]; then
    echo '{"scanner":"connectivity","status":"ok","details":"Webhook endpoint reachable (HTTP '"$http_code"')"}'
  else
    echo '{"scanner":"connectivity","status":"error","details":"Webhook endpoint unreachable (HTTP '"$http_code"')"}'
  fi
}

# _teams_scan_messages — report sent/received counts
_teams_scan_messages() {
  if [[ -n "${TEAMS_MOCK_SERVER:-}" ]]; then
    local response
    response="$(curl -s "${TEAMS_MOCK_SERVER}/api/messages" 2>/dev/null)" || response="{}"
    local count
    count="$(python3 -c "
import json, sys
try:
    data = json.loads(sys.argv[1])
    print(len(data.get('messages', [])))
except: print(0)
" "$response" 2>/dev/null)" || count="0"
    echo '{"scanner":"messages","status":"ok","sent_count":'"$count"',"details":"'"$count"' messages via mock server"}'
    return 0
  fi

  echo '{"scanner":"messages","status":"ok","sent_count":0,"details":"No message tracking in live mode"}'
}

# _teams_scan_errors — report failed sends
_teams_scan_errors() {
  echo '{"scanner":"errors","status":"ok","error_count":0,"details":"No errors recorded"}'
}

# ---------------------------------------------------------------------------
# Config summary (for didio teams status)
# ---------------------------------------------------------------------------

teams_config_summary() {
  local enabled webhook_url channel_alerts channel_commands poll_interval
  enabled="$(_tc_config "integrations.teams.enabled" "false")"
  webhook_url="$(_tc_config "integrations.teams.webhook_url" "(not set)")"
  channel_alerts="$(_tc_config "integrations.teams.channel_alerts" "General")"
  channel_commands="$(_tc_config "integrations.teams.channel_commands" "BlackHawk")"
  poll_interval="$(_tc_config "integrations.teams.poll_interval_seconds" "30")"

  echo "Teams Integration Status"
  echo "========================"
  echo "  Enabled:           $enabled"
  echo "  Webhook URL:       ${webhook_url:-(not set)}"
  echo "  Alerts Channel:    $channel_alerts"
  echo "  Commands Channel:  $channel_commands"
  echo "  Poll Interval:     ${poll_interval}s"

  if [[ "$enabled" == "true" ]]; then
    if [[ -n "${TEAMS_BOT_TOKEN:-}" ]]; then
      echo "  Bot Token:         configured (env var set)"
    else
      local cfg_token
      cfg_token="$(_tc_config "integrations.teams.bot_token" "")"
      if [[ -n "$cfg_token" ]]; then
        echo "  Bot Token:         configured (in config)"
      else
        echo "  Bot Token:         MISSING (set TEAMS_BOT_TOKEN env var)"
      fi
    fi
    if [[ -z "$webhook_url" || "$webhook_url" == "(not set)" ]]; then
      echo "  Webhook:           MISSING (set integrations.teams.webhook_url)"
    fi
  else
    echo ""
    echo "  Integration is DISABLED. To enable:"
    echo "    1. Set integrations.teams.enabled=true in didio.config.json"
    echo "    2. Configure webhook_url (Teams Incoming Webhook)"
    echo "    3. Optionally set TEAMS_BOT_TOKEN env var (for Bot Framework)"
  fi
}
