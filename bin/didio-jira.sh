#!/usr/bin/env bash
# bin/didio-jira.sh — CLI for Jira integration
#
# Usage:
#   didio jira status               — show config and sync status
#   didio jira push <card_id>       — push card to Jira
#   didio jira pull <jira_key>      — pull Jira issue to War Room
#   didio jira link <card_id> <key> — link card to Jira issue
#   didio jira sync                 — bidirectional sync

set -euo pipefail

# -- Resolve project root --
PROJECT_ROOT="${DIDIO_PROJECT_ROOT:-$PWD}"

# -- Source libraries --
_SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
_LIB_DIR="$(cd "$_SCRIPT_DIR/../lib" && pwd)"

source "$_LIB_DIR/jira-connector.sh"
source "$_LIB_DIR/jira-sync.sh"

# ---------------------------------------------------------------------------
# Subcommand: status
# ---------------------------------------------------------------------------
cmd_status() {
  jira_config_summary
  jira_sync_status
}

# ---------------------------------------------------------------------------
# Subcommand: push
# ---------------------------------------------------------------------------
cmd_push() {
  if [[ $# -lt 1 ]]; then
    echo "Usage: didio jira push <card_id>" >&2
    exit 1
  fi

  if ! jira_is_enabled; then
    echo "[jira] Integration disabled. Enable in didio.config.json (integrations.jira.enabled: true)"
    exit 0
  fi

  jira_sync_card_to_jira "$1"
}

# ---------------------------------------------------------------------------
# Subcommand: pull
# ---------------------------------------------------------------------------
cmd_pull() {
  if [[ $# -lt 1 ]]; then
    echo "Usage: didio jira pull <jira_key>" >&2
    exit 1
  fi

  if ! jira_is_enabled; then
    echo "[jira] Integration disabled. Enable in didio.config.json (integrations.jira.enabled: true)"
    exit 0
  fi

  jira_sync_jira_to_card "$1"
}

# ---------------------------------------------------------------------------
# Subcommand: link
# ---------------------------------------------------------------------------
cmd_link() {
  if [[ $# -lt 2 ]]; then
    echo "Usage: didio jira link <card_id> <jira_key>" >&2
    exit 1
  fi

  jira_link_card "$1" "$2"
}

# ---------------------------------------------------------------------------
# Subcommand: sync
# ---------------------------------------------------------------------------
cmd_sync() {
  if ! jira_is_enabled; then
    echo "[jira] Integration disabled. Enable in didio.config.json (integrations.jira.enabled: true)"
    exit 0
  fi

  jira_sync_all
}

# ---------------------------------------------------------------------------
# Help
# ---------------------------------------------------------------------------
cmd_help() {
  cat <<'EOF'
USAGE:
  didio jira status
      Show Jira integration configuration and sync status.
      Displays: enabled state, base URL, project key, auth status,
      number of linked/unlinked cards.

  didio jira push <card_id>
      Push a War Room card to Jira. If the card has an existing jira_key,
      updates the linked issue. Otherwise, creates a new Jira issue and
      links it to the card.

  didio jira pull <jira_key>
      Pull a Jira issue into the War Room. If a card already links to
      this issue, updates it. Otherwise, creates a new War Room card.

  didio jira link <card_id> <jira_key>
      Manually link a War Room card to a Jira issue. Does not push
      or pull data — just stores the association.

  didio jira sync
      Run bidirectional sync:
        Phase 1: Push all linked cards to Jira (update existing issues)
        Phase 2: Pull new issues from Jira project into War Room

CONFIGURATION:
  Set in didio.config.json under integrations.jira:
    enabled         - true/false (default: false)
    base_url        - Jira instance URL (e.g. https://mycompany.atlassian.net)
    project_key     - Jira project key (e.g. PROJ)
    auth_method     - "token" or "pat"
    status_mapping  - Map card statuses to Jira statuses

  Environment variables:
    JIRA_USER_EMAIL - Email for token auth
    JIRA_API_TOKEN  - API token for token auth
    JIRA_PAT        - Personal access token for PAT auth

EXAMPLES:
  didio jira status
  didio jira push WR-20261129-001
  didio jira pull PROJ-123
  didio jira link WR-20261129-001 PROJ-123
  didio jira sync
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
  push)    cmd_push "$@" ;;
  pull)    cmd_pull "$@" ;;
  link)    cmd_link "$@" ;;
  sync)    cmd_sync "$@" ;;
  help|""|--help|-h)
    cmd_help
    ;;
  *)
    echo "didio jira: unknown subcommand '$SUBCMD'. Try 'didio jira --help'." >&2
    exit 1
    ;;
esac
