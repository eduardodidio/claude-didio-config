#!/usr/bin/env bash
# bin/didio-confluence.sh — CLI for Confluence integration
#
# Usage:
#   didio confluence status               — show config and sync status
#   didio confluence push <filepath>      — push local doc to Confluence
#   didio confluence pull <page_id>       — pull Confluence page to local doc
#   didio confluence link <filepath> <id> — link local doc to Confluence page
#   didio confluence sync                 — bidirectional sync

set -euo pipefail

# -- Resolve project root --
PROJECT_ROOT="${DIDIO_PROJECT_ROOT:-$PWD}"

# -- Source libraries --
_SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
_LIB_DIR="$(cd "$_SCRIPT_DIR/../lib" && pwd)"

source "$_LIB_DIR/confluence-connector.sh"
source "$_LIB_DIR/confluence-sync.sh"

# ---------------------------------------------------------------------------
# Subcommand: status
# ---------------------------------------------------------------------------
cmd_status() {
  confluence_config_summary
  confluence_sync_status
}

# ---------------------------------------------------------------------------
# Subcommand: push
# ---------------------------------------------------------------------------
cmd_push() {
  if [[ $# -lt 1 ]]; then
    echo "Usage: didio confluence push <filepath>" >&2
    exit 1
  fi

  if ! confluence_is_enabled; then
    echo "[confluence] Integration disabled. Enable in didio.config.json (integrations.confluence.enabled: true)"
    exit 0
  fi

  confluence_push_doc "$1"
}

# ---------------------------------------------------------------------------
# Subcommand: pull
# ---------------------------------------------------------------------------
cmd_pull() {
  if [[ $# -lt 1 ]]; then
    echo "Usage: didio confluence pull <page_id>" >&2
    exit 1
  fi

  if ! confluence_is_enabled; then
    echo "[confluence] Integration disabled. Enable in didio.config.json (integrations.confluence.enabled: true)"
    exit 0
  fi

  confluence_pull_page "$1"
}

# ---------------------------------------------------------------------------
# Subcommand: link
# ---------------------------------------------------------------------------
cmd_link() {
  if [[ $# -lt 2 ]]; then
    echo "Usage: didio confluence link <filepath> <page_id>" >&2
    exit 1
  fi

  confluence_link_doc "$1" "$2"
}

# ---------------------------------------------------------------------------
# Subcommand: sync
# ---------------------------------------------------------------------------
cmd_sync() {
  if ! confluence_is_enabled; then
    echo "[confluence] Integration disabled. Enable in didio.config.json (integrations.confluence.enabled: true)"
    exit 0
  fi

  confluence_sync_all
}

# ---------------------------------------------------------------------------
# Help
# ---------------------------------------------------------------------------
cmd_help() {
  cat <<'EOF'
USAGE:
  didio confluence status
      Show Confluence integration configuration and sync status.
      Displays: enabled state, base URL, space key, auth status,
      number of linked/unlinked docs.

  didio confluence push <filepath>
      Push a local markdown doc to Confluence. If the doc has a sidecar
      .confluence-meta.json with a page_id, updates the linked page.
      Otherwise, creates a new Confluence page and links it.

  didio confluence pull <page_id>
      Pull a Confluence page into local docs. If a local doc already
      links to this page, updates it. Otherwise, creates a new local doc.

  didio confluence link <filepath> <page_id>
      Manually link a local doc to a Confluence page. Does not push
      or pull data — just stores the association in a sidecar meta file.

  didio confluence sync
      Run bidirectional sync:
        Phase 1: Push all linked docs to Confluence (update existing pages)
        Phase 2: Pull new pages from Confluence space into local docs

CONFIGURATION:
  Set in didio.config.json under integrations.confluence:
    enabled         - true/false (default: false)
    base_url        - Confluence instance URL (e.g. https://mycompany.atlassian.net)
    space_key       - Confluence space key (e.g. ENG)
    auth_method     - "token" or "pat"
    parent_page_id  - Parent page for new pages (optional)
    sync_dirs       - Directories to sync (default: ["docs/adr", "docs/prd"])
    page_prefix     - Prefix for page titles (default: "didio-")

  Environment variables:
    CONFLUENCE_USER_EMAIL - Email for token auth
    CONFLUENCE_API_TOKEN  - API token for token auth
    CONFLUENCE_PAT        - Personal access token for PAT auth

EXAMPLES:
  didio confluence status
  didio confluence push docs/adr/0001-initial-architecture.md
  didio confluence pull 12345678
  didio confluence link docs/adr/0001-initial-architecture.md 12345678
  didio confluence sync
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
    echo "didio confluence: unknown subcommand '$SUBCMD'. Try 'didio confluence --help'." >&2
    exit 1
    ;;
esac
