#!/usr/bin/env bash
# lib/slack-notify.sh — Slack notification and command polling logic
#
# This library is sourced by bin/didio-slack.sh.
# Requires lib/slack-connector.sh to be sourced first.
#
# Dependencies:
#   - python3 (for JSON manipulation)
#   - DIDIO_PROJECT_ROOT must be set before sourcing
#
# Usage:
#   source "$PROJECT_ROOT/lib/slack-connector.sh"
#   source "$PROJECT_ROOT/lib/slack-notify.sh"

# Guard: only source once
[[ -n "${_SLACK_NOTIFY_LOADED:-}" ]] && return 0
_SLACK_NOTIFY_LOADED=1

# -- Resolve lib dir --
_SN_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export PYTHONPATH="${_SN_LIB_DIR}${PYTHONPATH:+:$PYTHONPATH}"

# ---------------------------------------------------------------------------
# Config
# ---------------------------------------------------------------------------

_SN_PROJECT_ROOT="${DIDIO_PROJECT_ROOT:-$PWD}"
_SN_ALERTS_DIR="$_SN_PROJECT_ROOT/logs/warroom/alerts"

# ---------------------------------------------------------------------------
# Notification Functions
# ---------------------------------------------------------------------------

# slack_notify_alert(alert_json)
# Send alert notification to Slack.
# Format: color-coded attachment (red=failed_pipeline, yellow=low_confidence,
# orange=escalation).
# Fields: alert_id, type, title, confidence, suggestion.
slack_notify_alert() {
  local alert_json="${1:-}"

  if ! slack_is_enabled; then
    echo "[slack-notify] Integration disabled -- skipping alert notification" >&2
    return 0
  fi

  slack_send_alert "$alert_json"
}

# slack_notify_pipeline_status(feature, status)
# Send pipeline status update to Slack.
slack_notify_pipeline_status() {
  local feature="${1:-}" status="${2:-}"

  if ! slack_is_enabled; then
    echo "[slack-notify] Integration disabled -- skipping pipeline notification" >&2
    return 0
  fi

  local channel
  channel="$(_sc_channel_alerts)"

  local text="Pipeline ${feature}: ${status}"

  local blocks_json
  blocks_json="$(python3 -c "
import json, sys

feature = sys.argv[1]
status = sys.argv[2]

# Color by status
emoji = {'running': ':arrows_counterclockwise:', 'done': ':white_check_mark:', 'failed': ':x:', 'paused': ':pause_button:'}.get(status, ':information_source:')

blocks = [
    {
        'type': 'section',
        'text': {'type': 'mrkdwn', 'text': f'{emoji} *Pipeline Update*\n*Feature:* {feature}\n*Status:* {status}'}
    }
]
print(json.dumps(blocks))
" "$feature" "$status")"

  slack_send_message "$channel" "$text" "$blocks_json"
}

# slack_notify_approval_needed(items_json)
# Send batch approval request to Slack.
slack_notify_approval_needed() {
  local items_json="${1:-[]}"

  if ! slack_is_enabled; then
    echo "[slack-notify] Integration disabled -- skipping approval notification" >&2
    return 0
  fi

  local channel
  channel="$(_sc_channel_alerts)"

  local text count
  count="$(python3 -c "import json,sys; print(len(json.loads(sys.argv[1])))" "$items_json" 2>/dev/null || echo "0")"
  text="Approval needed: ${count} item(s) pending operator review"

  local blocks_json
  blocks_json="$(python3 -c "
import json, sys

items = json.loads(sys.argv[1])
lines = []
for item in items[:10]:
    item_id = item.get('item_id', item.get('alert_id', 'unknown'))
    title = item.get('title', '')
    lines.append(f'- {item_id}: {title}')

summary = '\n'.join(lines) if lines else '(no items)'

blocks = [
    {
        'type': 'header',
        'text': {'type': 'plain_text', 'text': 'Approval Needed'}
    },
    {
        'type': 'section',
        'text': {'type': 'mrkdwn', 'text': f'*{len(items)} item(s)* pending operator review:\n{summary}'}
    },
    {
        'type': 'section',
        'text': {'type': 'mrkdwn', 'text': 'Use \`didio approve <FXX>\` or \`didio approve --all\` to approve.'}
    }
]
print(json.dumps(blocks))
" "$items_json")"

  slack_send_message "$channel" "$text" "$blocks_json"
}

# slack_poll_commands()
# Poll channel for new @blackhawk mentions, return parsed commands.
# Prints one command per line to stdout.
slack_poll_commands() {
  if ! slack_is_enabled; then
    echo "[slack-notify] Integration disabled -- skipping command poll" >&2
    return 0
  fi

  local channel
  channel="$(_sc_channel_commands)"

  local messages_json
  messages_json="$(slack_list_messages "$channel" 10)" || return 1

  python3 -c "
import json, sys

data = json.loads(sys.argv[1])
messages = data.get('messages', [])
prefix = sys.argv[2].strip().lower()

for msg in messages:
    text = msg.get('text', '').strip()
    if text.lower().startswith(prefix):
        cmd = text[len(prefix):].strip()
        if cmd:
            print(cmd)
" "$messages_json" "$(_sc_mention_prefix)" 2>/dev/null
}

# slack_execute_command(command)
# Route parsed command to didio CLI.
# Supported commands:
#   scan       -> didio squad scan --once
#   status     -> didio blackhawk status
#   approve XX -> didio approve XX
#   queue      -> didio blackhawk queue
#   help       -> list available commands
slack_execute_command() {
  local command="${1:-}"

  if [[ -z "$command" ]]; then
    echo "[slack-notify] Empty command, skipping" >&2
    return 1
  fi

  # Normalize to lowercase first word
  local cmd_word cmd_args
  cmd_word="$(echo "$command" | awk '{print tolower($1)}')"
  cmd_args="$(echo "$command" | cut -d' ' -f2- -s)"

  local didio_cmd=""
  local description=""

  case "$cmd_word" in
    scan)
      didio_cmd="didio squad scan --once"
      description="Running squad scan"
      ;;
    status)
      didio_cmd="didio blackhawk status"
      description="Checking Black Hawk status"
      ;;
    approve)
      if [[ -n "$cmd_args" ]]; then
        didio_cmd="didio approve ${cmd_args}"
        description="Approving ${cmd_args}"
      else
        echo "[slack-notify] 'approve' requires a feature ID (e.g., @blackhawk approve F76)" >&2
        return 1
      fi
      ;;
    queue)
      didio_cmd="didio blackhawk queue"
      description="Showing scheduler queue"
      ;;
    help)
      echo "Available commands:"
      echo "  @blackhawk scan          -- Run squad scan"
      echo "  @blackhawk status        -- Show Black Hawk status"
      echo "  @blackhawk approve <FXX> -- Approve a pending item"
      echo "  @blackhawk queue         -- Show scheduler queue"
      echo "  @blackhawk help          -- Show this help"
      return 0
      ;;
    *)
      echo "[slack-notify] Unknown command: $cmd_word. Use '@blackhawk help' for available commands." >&2
      return 1
      ;;
  esac

  if [[ -n "$didio_cmd" ]]; then
    echo "[slack-notify] $description: $didio_cmd" >&2
    local output
    output="$(eval "$didio_cmd" 2>&1)" || true

    # Send result back to Slack
    local channel
    channel="$(_sc_channel_commands)"
    slack_send_message "$channel" "Result of \`${command}\`:\n\`\`\`\n${output}\n\`\`\`" "" || true

    echo "$output"
    return 0
  fi
}

# slack_notify_pending_alerts()
# Send summary of all pending alerts to Slack.
slack_notify_pending_alerts() {
  if ! slack_is_enabled; then
    echo "[slack-notify] Integration disabled -- skipping pending alert summary" >&2
    return 0
  fi

  # Read pending alerts from alerts dir
  local alerts_json="[]"
  if [[ -d "$_SN_ALERTS_DIR" ]]; then
    alerts_json="$(python3 -c "
import json, os, glob, sys

alerts_dir = sys.argv[1]
pattern = os.path.join(alerts_dir, 'ALT-*.json')
pending = []

for fpath in sorted(glob.glob(pattern)):
    try:
        with open(fpath, 'r', encoding='utf-8') as f:
            alert = json.load(f)
        if alert.get('status') == 'pending':
            pending.append(alert)
    except (json.JSONDecodeError, IOError):
        continue

print(json.dumps(pending))
" "$_SN_ALERTS_DIR" 2>/dev/null)" || alerts_json="[]"
  fi

  local count
  count="$(python3 -c "import json,sys; print(len(json.loads(sys.argv[1])))" "$alerts_json" 2>/dev/null || echo "0")"

  if [[ "$count" == "0" ]]; then
    echo "[slack-notify] No pending alerts to notify"
    return 0
  fi

  local channel
  channel="$(_sc_channel_alerts)"

  local text="Black Hawk: ${count} pending alert(s) require attention"

  local blocks_json
  blocks_json="$(python3 -c "
import json, sys

alerts = json.loads(sys.argv[1])
lines = []
for a in alerts[:15]:
    aid = a.get('alert_id', '?')
    atype = a.get('type', '?')
    title = a.get('title', '?')
    conf = a.get('confidence', 0)
    lines.append(f'- \`{aid}\` [{atype}] {title} (confidence: {conf:.0%})')

blocks = [
    {
        'type': 'header',
        'text': {'type': 'plain_text', 'text': f'Pending Alerts Summary ({len(alerts)} total)'}
    },
    {
        'type': 'section',
        'text': {'type': 'mrkdwn', 'text': chr(10).join(lines)}
    }
]
print(json.dumps(blocks))
" "$alerts_json")"

  slack_send_message "$channel" "$text" "$blocks_json"
}
