#!/usr/bin/env bash
# lib/slack-connector.sh — Slack REST API client functions
#
# This library is sourced by lib/slack-notify.sh and bin/didio-slack.sh.
# All functions are no-ops when Slack integration is disabled.
#
# Dependencies:
#   - curl (for HTTP calls)
#   - python3 (for JSON manipulation)
#   - DIDIO_PROJECT_ROOT must be set before sourcing
#
# Auth: SLACK_BOT_TOKEN env var (for API calls) or webhook URL (for posting)
#
# Usage:
#   source "$PROJECT_ROOT/lib/slack-connector.sh"

# Guard: only source once
[[ -n "${_SLACK_CONNECTOR_LOADED:-}" ]] && return 0
_SLACK_CONNECTOR_LOADED=1

# -- Resolve lib dir --
_SC_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export PYTHONPATH="${_SC_LIB_DIR}${PYTHONPATH:+:$PYTHONPATH}"

# ---------------------------------------------------------------------------
# Config
# ---------------------------------------------------------------------------

_SC_PROJECT_ROOT="${DIDIO_PROJECT_ROOT:-$PWD}"
_SC_CONFIG_FILE="$_SC_PROJECT_ROOT/didio.config.json"

# Read Slack config field via python3
_sc_config() {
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
" "$_SC_CONFIG_FILE" "$field" "$default" 2>/dev/null
}

# Check if Slack integration is enabled
slack_is_enabled() {
  local enabled
  enabled="$(_sc_config "integrations.slack.enabled" "false")"
  [[ "$enabled" == "true" ]]
}

# Get Slack webhook URL
_sc_webhook_url() {
  _sc_config "integrations.slack.webhook_url" ""
}

# Get Slack bot token (from config or env)
_sc_bot_token() {
  if [[ -n "${SLACK_BOT_TOKEN:-}" ]]; then
    echo "$SLACK_BOT_TOKEN"
  else
    _sc_config "integrations.slack.bot_token" ""
  fi
}

# Get alerts channel
_sc_channel_alerts() {
  _sc_config "integrations.slack.channel_alerts" "#blackhawk-alerts"
}

# Get commands channel
_sc_channel_commands() {
  _sc_config "integrations.slack.channel_commands" "#blackhawk-commands"
}

# Get mention prefix
_sc_mention_prefix() {
  _sc_config "integrations.slack.mention_prefix" "@blackhawk"
}

# Get notify_on events
_sc_notify_on() {
  _sc_config "integrations.slack.notify_on" '["failed_pipeline","escalation","low_confidence"]'
}

# Get poll interval
_sc_poll_interval() {
  _sc_config "integrations.slack.poll_interval_seconds" "30"
}

# ---------------------------------------------------------------------------
# Mock mode detection
# ---------------------------------------------------------------------------

# Returns true when Slack is disabled or SLACK_MOCK_MODE=1
_sc_is_mock() {
  if ! slack_is_enabled; then
    return 0
  fi
  [[ "${SLACK_MOCK_MODE:-0}" == "1" ]]
}

# ---------------------------------------------------------------------------
# API Functions
# ---------------------------------------------------------------------------

# slack_send_message(channel, text, [blocks_json])
# Posts a message to a Slack channel via webhook or chat.postMessage API.
# Returns JSON response on stdout.
# Exit code: 0 on success, 1 on failure/disabled
slack_send_message() {
  local channel="${1:-}" text="${2:-}" blocks_json="${3:-}"

  if ! slack_is_enabled; then
    echo "[slack] Integration disabled -- skipping send_message" >&2
    # Return synthetic mock response
    echo '{"ok":true,"mock":true,"channel":"'"$channel"'","message":"disabled"}'
    return 0
  fi

  if _sc_is_mock; then
    echo '{"ok":true,"mock":true,"channel":"'"$channel"'","ts":"1234567890.123456"}'
    return 0
  fi

  local webhook_url bot_token
  webhook_url="$(_sc_webhook_url)"
  bot_token="$(_sc_bot_token)"

  # Prefer chat.postMessage if bot_token is available
  if [[ -n "$bot_token" ]]; then
    local payload
    if [[ -n "$blocks_json" ]]; then
      payload="$(python3 -c "
import json, sys
p = {'channel': sys.argv[1], 'text': sys.argv[2], 'blocks': json.loads(sys.argv[3])}
print(json.dumps(p))
" "$channel" "$text" "$blocks_json")"
    else
      payload="$(python3 -c "
import json, sys
p = {'channel': sys.argv[1], 'text': sys.argv[2]}
print(json.dumps(p))
" "$channel" "$text")"
    fi

    local response
    response="$(curl -s -w "\n%{http_code}" \
      -X POST \
      -H "Content-Type: application/json; charset=utf-8" \
      -H "Authorization: Bearer ${bot_token}" \
      -d "$payload" \
      "https://slack.com/api/chat.postMessage" 2>/dev/null)" || {
      echo "[slack] Error: curl failed" >&2
      return 1
    }

    local http_code body
    http_code="$(echo "$response" | tail -1)"
    body="$(echo "$response" | sed '$d')"

    if [[ "$http_code" =~ ^2[0-9][0-9]$ ]]; then
      echo "$body"
      return 0
    else
      echo "[slack] Error: HTTP $http_code -- $body" >&2
      return 1
    fi

  elif [[ -n "$webhook_url" ]]; then
    # Fallback to webhook (simpler, only supports text + blocks)
    local payload
    payload="$(python3 -c "
import json, sys
p = {'text': sys.argv[1]}
if sys.argv[2]:
    p['blocks'] = json.loads(sys.argv[2])
print(json.dumps(p))
" "$text" "${blocks_json:-}")"

    local response
    response="$(curl -s -w "\n%{http_code}" \
      -X POST \
      -H "Content-Type: application/json" \
      -d "$payload" \
      "$webhook_url" 2>/dev/null)" || {
      echo "[slack] Error: curl failed" >&2
      return 1
    }

    local http_code body
    http_code="$(echo "$response" | tail -1)"
    body="$(echo "$response" | sed '$d')"

    if [[ "$http_code" =~ ^2[0-9][0-9]$ ]]; then
      echo '{"ok":true,"webhook":true}'
      return 0
    else
      echo "[slack] Error: HTTP $http_code -- $body" >&2
      return 1
    fi
  else
    echo "[slack] Error: neither webhook_url nor bot_token configured" >&2
    return 1
  fi
}

# slack_send_alert(alert_json)
# Formats an alert into Slack blocks and sends to alerts channel.
# Exit code: 0 on success, 1 on failure/disabled
slack_send_alert() {
  local alert_json="${1:-}"

  if ! slack_is_enabled; then
    echo "[slack] Integration disabled -- skipping send_alert" >&2
    echo '{"ok":true,"mock":true,"alert":"disabled"}'
    return 0
  fi

  if _sc_is_mock; then
    echo '{"ok":true,"mock":true,"alert":"sent","ts":"1234567890.123456"}'
    return 0
  fi

  local channel
  channel="$(_sc_channel_alerts)"

  # Format alert into Slack blocks
  local blocks_json text
  blocks_json="$(python3 -c "
import json, sys

alert = json.loads(sys.argv[1])
alert_type = alert.get('type', 'unknown')
title = alert.get('title', 'Alert')
alert_id = alert.get('alert_id', 'unknown')
confidence = alert.get('confidence', 0.5)
suggestion = alert.get('suggestion', '')

# Color coding by alert type
colors = {
    'failed_pipeline': '#e74c3c',   # red
    'low_confidence': '#f39c12',     # yellow
    'escalation': '#e67e22',         # orange
    'needs_approval': '#3498db'      # blue
}
color = colors.get(alert_type, '#95a5a6')

blocks = [
    {
        'type': 'header',
        'text': {'type': 'plain_text', 'text': f'Black Hawk Alert: {title}'}
    },
    {
        'type': 'section',
        'fields': [
            {'type': 'mrkdwn', 'text': f'*Alert ID:*\n{alert_id}'},
            {'type': 'mrkdwn', 'text': f'*Type:*\n{alert_type}'},
            {'type': 'mrkdwn', 'text': f'*Confidence:*\n{confidence:.0%}'},
            {'type': 'mrkdwn', 'text': f'*Suggestion:*\n{suggestion or \"(none)\"}'}
        ]
    }
]
print(json.dumps(blocks))
" "$alert_json")"

  text="$(python3 -c "
import json, sys
a = json.loads(sys.argv[1])
print(f\"[{a.get('type','alert')}] {a.get('title','Alert')} (confidence: {a.get('confidence',0.5):.0%})\")
" "$alert_json")"

  slack_send_message "$channel" "$text" "$blocks_json"
}

# slack_list_messages(channel, limit)
# GET conversations.history (for polling commands).
# Returns JSON response on stdout.
# Exit code: 0 on success, 1 on failure/disabled
slack_list_messages() {
  local channel="${1:-}" limit="${2:-10}"

  if ! slack_is_enabled; then
    echo "[slack] Integration disabled -- skipping list_messages" >&2
    echo '{"ok":true,"mock":true,"messages":[]}'
    return 0
  fi

  if _sc_is_mock; then
    echo '{"ok":true,"mock":true,"messages":[{"text":"@blackhawk status","ts":"1234567890.123456","user":"U123"}]}'
    return 0
  fi

  local bot_token
  bot_token="$(_sc_bot_token)"

  if [[ -z "$bot_token" ]]; then
    echo "[slack] Error: bot_token required for list_messages (conversations.history)" >&2
    return 1
  fi

  local response
  response="$(curl -s -w "\n%{http_code}" \
    -X GET \
    -H "Authorization: Bearer ${bot_token}" \
    "https://slack.com/api/conversations.history?channel=${channel}&limit=${limit}" 2>/dev/null)" || {
    echo "[slack] Error: curl failed" >&2
    return 1
  }

  local http_code body
  http_code="$(echo "$response" | tail -1)"
  body="$(echo "$response" | sed '$d')"

  if [[ "$http_code" =~ ^2[0-9][0-9]$ ]]; then
    echo "$body"
    return 0
  else
    echo "[slack] Error: HTTP $http_code -- $body" >&2
    return 1
  fi
}

# slack_parse_command(message_text)
# Extracts command from "@blackhawk <cmd>" mention.
# Prints the command string (e.g., "scan", "approve F76").
# Exit code: 0 if command found, 1 if not a command
slack_parse_command() {
  local message_text="${1:-}"

  local prefix
  prefix="$(_sc_mention_prefix)"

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

# slack_config_summary()
# Prints a human-readable summary of the Slack config (for 'didio slack status').
slack_config_summary() {
  local enabled webhook_url channel_alerts channel_commands poll_interval
  enabled="$(_sc_config "integrations.slack.enabled" "false")"
  webhook_url="$(_sc_config "integrations.slack.webhook_url" "(not set)")"
  channel_alerts="$(_sc_config "integrations.slack.channel_alerts" "#blackhawk-alerts")"
  channel_commands="$(_sc_config "integrations.slack.channel_commands" "#blackhawk-commands")"
  poll_interval="$(_sc_config "integrations.slack.poll_interval_seconds" "30")"

  echo "Slack Integration Status"
  echo "========================"
  echo "  Enabled:           $enabled"
  echo "  Webhook URL:       ${webhook_url:-(not set)}"
  echo "  Alerts Channel:    $channel_alerts"
  echo "  Commands Channel:  $channel_commands"
  echo "  Poll Interval:     ${poll_interval}s"

  if [[ "$enabled" == "true" ]]; then
    if [[ -n "${SLACK_BOT_TOKEN:-}" ]]; then
      echo "  Bot Token:         configured (env var set)"
    else
      local cfg_token
      cfg_token="$(_sc_config "integrations.slack.bot_token" "")"
      if [[ -n "$cfg_token" ]]; then
        echo "  Bot Token:         configured (in config)"
      else
        echo "  Bot Token:         MISSING (set SLACK_BOT_TOKEN env var)"
      fi
    fi
    if [[ -z "$webhook_url" || "$webhook_url" == "(not set)" ]]; then
      echo "  Webhook:           MISSING (set integrations.slack.webhook_url)"
    fi
  else
    echo ""
    echo "  Integration is DISABLED. To enable:"
    echo "    1. Set integrations.slack.enabled=true in didio.config.json"
    echo "    2. Configure webhook_url or bot_token"
    echo "    3. Set SLACK_BOT_TOKEN env var (for API calls)"
  fi
}
