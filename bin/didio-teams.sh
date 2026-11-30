#!/usr/bin/env bash
# bin/didio-teams.sh — CLI for Microsoft Teams integration
#
# Usage:
#   didio teams status          — show config and connection status
#   didio teams send <channel> "<msg>" — send a message to a Teams channel
#   didio teams test            — send a test message to verify connectivity
#   didio teams scan            — run Teams connector scanners

set -euo pipefail

# -- Resolve project root --
PROJECT_ROOT="${DIDIO_PROJECT_ROOT:-$PWD}"

# -- Source libraries --
_SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
_LIB_DIR="$(cd "$_SCRIPT_DIR/../lib" && pwd)"

DIDIO_HOME="${DIDIO_HOME:-$(cd "$_SCRIPT_DIR/.." && pwd)}"

# Source config library if available
CONFIG_LIB=""
if [[ -f "$_SCRIPT_DIR/didio-config-lib.sh" ]]; then
  CONFIG_LIB="$_SCRIPT_DIR/didio-config-lib.sh"
elif [[ -f "$DIDIO_HOME/bin/didio-config-lib.sh" ]]; then
  CONFIG_LIB="$DIDIO_HOME/bin/didio-config-lib.sh"
fi
[[ -n "$CONFIG_LIB" ]] && source "$CONFIG_LIB"

source "$_LIB_DIR/teams-connector.sh"

# ---------------------------------------------------------------------------
# Subcommand: status
# ---------------------------------------------------------------------------
cmd_status() {
  teams_config_summary
}

# ---------------------------------------------------------------------------
# Subcommand: send
# ---------------------------------------------------------------------------
cmd_send() {
  if [[ $# -lt 1 ]]; then
    echo "Usage: didio teams send <channel> <message>" >&2
    echo "   or: didio teams send <message>  (sends to alerts channel)" >&2
    exit 1
  fi

  local channel message
  if [[ $# -ge 2 ]]; then
    channel="$1"
    shift
    message="$*"
  else
    channel="$(_tc_channel_alerts)"
    message="$1"
  fi

  if ! teams_is_enabled && [[ -z "${TEAMS_MOCK_SERVER:-}" ]]; then
    echo "[teams] Integration disabled. Enable in didio.config.json (integrations.teams.enabled: true)"
    exit 0
  fi

  teams_send_message "$channel" "$message"
  echo "Message sent to $channel"
}

# ---------------------------------------------------------------------------
# Subcommand: test
# ---------------------------------------------------------------------------
cmd_test() {
  if ! teams_is_enabled && [[ -z "${TEAMS_MOCK_SERVER:-}" ]]; then
    echo "[teams] Integration disabled. Enable in didio.config.json (integrations.teams.enabled: true)"
    exit 0
  fi

  local channel
  channel="$(_tc_channel_alerts)"

  local timestamp
  timestamp="$(date -u +"%Y-%m-%dT%H:%M:%SZ")"

  local test_msg="Black Hawk connectivity test at ${timestamp}"

  echo "Sending test message to $channel..."
  local result
  result="$(teams_send_message "$channel" "$test_msg")" || {
    echo "FAILED: Could not send test message" >&2
    exit 1
  }

  local ok
  ok="$(python3 -c "import json,sys; print(json.loads(sys.argv[1]).get('ok',False))" "$result" 2>/dev/null || echo "false")"

  if [[ "$ok" == "True" || "$ok" == "true" ]]; then
    echo "SUCCESS: Test message delivered"
  else
    echo "WARNING: Message sent but response was: $result" >&2
  fi
}

# ---------------------------------------------------------------------------
# Subcommand: scan
# ---------------------------------------------------------------------------
cmd_scan() {
  echo "{"
  echo "  \"feature\": \"F93\","
  echo "  \"connector\": \"teams\","
  echo "  \"scanners\": ["

  local config_result connectivity_result messages_result errors_result
  config_result="$(_teams_scan_config)"
  connectivity_result="$(_teams_scan_connectivity)"
  messages_result="$(_teams_scan_messages)"
  errors_result="$(_teams_scan_errors)"

  echo "    $config_result,"
  echo "    $connectivity_result,"
  echo "    $messages_result,"
  echo "    $errors_result"
  echo "  ]"
  echo "}"
}

# ---------------------------------------------------------------------------
# Help
# ---------------------------------------------------------------------------
cmd_help() {
  cat <<'EOF'
USAGE:
  didio teams status
      Show Teams integration configuration and connection status.
      Displays: enabled state, webhook URL, channels, bot token status.

  didio teams send [<channel>] "<message>"
      Send a text message to a Teams channel.
      If channel is omitted, sends to the configured alerts channel.

  didio teams test
      Send a test message to the alerts channel to verify connectivity.

  didio teams scan
      Run all Teams connector scanners (config, connectivity, messages, errors).

CONFIGURATION:
  Set in didio.config.json under integrations.teams:
    enabled              - true/false (default: false)
    webhook_url          - Teams Incoming Webhook URL
    bot_token            - Bot Framework token
    channel_alerts       - Channel for alerts (default: General)
    channel_commands     - Channel for commands (default: BlackHawk)
    mention_prefix       - Mention trigger (default: @blackhawk)
    notify_on            - Event types to notify on
    poll_interval_seconds - Command poll interval (default: 30)

  Environment variables:
    TEAMS_BOT_TOKEN      - Bot token (overrides config)
    TEAMS_MOCK_SERVER    - Mock server URL (for testing)

ADAPTIVE CARDS:
  Teams uses Adaptive Cards for rich formatting. Card templates
  are available under templates/teams/:
    alert-card.json      - Alert notification card
    status-card.json     - Pipeline status card
    summary-card.json    - Pipeline summary card

EXAMPLES:
  didio teams status
  didio teams send "Pipeline F93 completed"
  didio teams send General "Build succeeded"
  didio teams test
  didio teams scan
EOF
}

# ---------------------------------------------------------------------------
# Main dispatcher
# ---------------------------------------------------------------------------

if [[ "${1:-}" == "--help" || "${1:-}" == "-h" ]]; then
  cmd_help
  exit 0
fi

SUBCMD="${1:-}"
shift || true

case "$SUBCMD" in
  status)  cmd_status "$@" ;;
  send)    cmd_send "$@" ;;
  test)    cmd_test "$@" ;;
  scan)    cmd_scan "$@" ;;
  help|""|--help|-h)
    cmd_help
    ;;
  *)
    echo "didio teams: unknown subcommand '$SUBCMD'. Try 'didio teams --help'." >&2
    exit 1
    ;;
esac
