#!/usr/bin/env bash
# bin/didio-slack.sh — CLI for Slack integration
#
# Usage:
#   didio slack status          — show config and connection status
#   didio slack send "<msg>"    — send a message to alerts channel
#   didio slack test            — send a test message to verify connectivity
#   didio slack listen          — start polling for commands (foreground loop)
#   didio slack listen --once   — poll once and exit
#   didio slack notify          — send pending alert summary to Slack

set -euo pipefail

# -- Resolve project root --
PROJECT_ROOT="${DIDIO_PROJECT_ROOT:-$PWD}"

# -- Source libraries --
_SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
_LIB_DIR="$(cd "$_SCRIPT_DIR/../lib" && pwd)"

source "$_LIB_DIR/slack-connector.sh"
source "$_LIB_DIR/slack-notify.sh"

# ---------------------------------------------------------------------------
# Subcommand: status
# ---------------------------------------------------------------------------
cmd_status() {
  slack_config_summary
}

# ---------------------------------------------------------------------------
# Subcommand: send
# ---------------------------------------------------------------------------
cmd_send() {
  if [[ $# -lt 1 ]]; then
    echo "Usage: didio slack send \"<message>\"" >&2
    exit 1
  fi

  if ! slack_is_enabled; then
    echo "[slack] Integration disabled. Enable in didio.config.json (integrations.slack.enabled: true)"
    exit 0
  fi

  local channel
  channel="$(_sc_channel_alerts)"

  slack_send_message "$channel" "$1"
  echo "Message sent to $channel"
}

# ---------------------------------------------------------------------------
# Subcommand: test
# ---------------------------------------------------------------------------
cmd_test() {
  if ! slack_is_enabled; then
    echo "[slack] Integration disabled. Enable in didio.config.json (integrations.slack.enabled: true)"
    exit 0
  fi

  local channel
  channel="$(_sc_channel_alerts)"

  local timestamp
  timestamp="$(date -u +"%Y-%m-%dT%H:%M:%SZ")"

  local test_msg="Black Hawk connectivity test at ${timestamp}"

  echo "Sending test message to $channel..."
  local result
  result="$(slack_send_message "$channel" "$test_msg")" || {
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
# Subcommand: listen
# ---------------------------------------------------------------------------
cmd_listen() {
  local once=false
  for arg in "$@"; do
    case "$arg" in
      --once) once=true ;;
    esac
  done

  if ! slack_is_enabled; then
    echo "[slack] Integration disabled. Enable in didio.config.json (integrations.slack.enabled: true)"
    exit 0
  fi

  local interval
  interval="$(_sc_poll_interval)"

  echo "[slack] Listening for commands on $(_sc_channel_commands)..."

  if [[ "$once" == "true" ]]; then
    echo "[slack] Single poll mode (--once)"
    local commands
    commands="$(slack_poll_commands)" || true

    if [[ -z "$commands" ]]; then
      echo "[slack] No commands found"
      return 0
    fi

    while IFS= read -r cmd; do
      [[ -z "$cmd" ]] && continue
      echo "[slack] Executing: $cmd"
      slack_execute_command "$cmd" || true
    done <<< "$commands"
    return 0
  fi

  # Foreground polling loop
  while true; do
    local commands
    commands="$(slack_poll_commands)" || true

    if [[ -n "$commands" ]]; then
      while IFS= read -r cmd; do
        [[ -z "$cmd" ]] && continue
        echo "[slack] Executing: $cmd"
        slack_execute_command "$cmd" || true
      done <<< "$commands"
    fi

    sleep "$interval"
  done
}

# ---------------------------------------------------------------------------
# Subcommand: notify
# ---------------------------------------------------------------------------
cmd_notify() {
  if ! slack_is_enabled; then
    echo "[slack] Integration disabled. Enable in didio.config.json (integrations.slack.enabled: true)"
    exit 0
  fi

  slack_notify_pending_alerts
}

# ---------------------------------------------------------------------------
# Help
# ---------------------------------------------------------------------------
cmd_help() {
  cat <<'EOF'
USAGE:
  didio slack status
      Show Slack integration configuration and connection status.
      Displays: enabled state, webhook URL, channels, bot token status.

  didio slack send "<message>"
      Send a text message to the alerts channel.

  didio slack test
      Send a test message to the alerts channel to verify connectivity.

  didio slack listen [--once]
      Start polling the commands channel for @blackhawk mentions.
      Recognized commands: scan, status, approve <FXX>, queue, help.
      --once polls a single time and exits.

  didio slack notify
      Send a summary of all pending alerts to Slack.

CONFIGURATION:
  Set in didio.config.json under integrations.slack:
    enabled              - true/false (default: false)
    webhook_url          - Slack incoming webhook URL
    bot_token            - Slack Bot User OAuth Token (xoxb-...)
    channel_alerts       - Channel for alerts (default: #blackhawk-alerts)
    channel_commands     - Channel for commands (default: #blackhawk-commands)
    mention_prefix       - Mention trigger (default: @blackhawk)
    notify_on            - Event types to notify on
    poll_interval_seconds - Command poll interval (default: 30)

  Environment variables:
    SLACK_BOT_TOKEN      - Bot token (overrides config)
    SLACK_MOCK_MODE=1    - Return synthetic responses (for testing)

SUPPORTED COMMANDS (via Slack mentions):
    @blackhawk scan          - Run squad scan
    @blackhawk status        - Show Black Hawk status
    @blackhawk approve <FXX> - Approve a pending item
    @blackhawk queue         - Show scheduler queue
    @blackhawk help          - List available commands

EXAMPLES:
  didio slack status
  didio slack send "Pipeline F76 completed successfully"
  didio slack test
  didio slack listen --once
  didio slack notify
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
  listen)  cmd_listen "$@" ;;
  notify)  cmd_notify "$@" ;;
  help|""|--help|-h)
    cmd_help
    ;;
  *)
    echo "didio slack: unknown subcommand '$SUBCMD'. Try 'didio slack --help'." >&2
    exit 1
    ;;
esac
