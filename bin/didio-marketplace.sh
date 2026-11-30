#!/usr/bin/env bash
# bin/didio-marketplace.sh -- Agent Marketplace CLI
#
# Usage:
#   didio marketplace browse [--tag TAG]     List available plugins
#   didio marketplace publish <dir>          Publish plugin to marketplace
#   didio marketplace install <name>         Install plugin from marketplace
#   didio marketplace rate <name> <1-5>      Rate a plugin
#   didio marketplace search <query>         Search plugins
#   didio marketplace info <name>            Show plugin details
#   didio marketplace scan [--dry-run]       Scan marketplace health
#   didio marketplace --help                 Full help text
#
# F83: Agent Marketplace -- Share Agents Across Teams

set -euo pipefail

DIDIO_HOME="${DIDIO_HOME:-$HOME/.claude-didio-config}"
PROJECT_ROOT="${DIDIO_PROJECT_ROOT:-$PWD}"
export DIDIO_PROJECT_ROOT="$PROJECT_ROOT"

# -- Help ---------------------------------------------------------------
show_help() {
  cat <<'EOF'
USAGE:
  didio marketplace <subcommand> [args...]
  didio mkt <subcommand> [args...]

SUBCOMMANDS:
  browse [--tag TAG]     List available plugins from registry. Optional tag filter.
  publish <dir>          Register a plugin in the marketplace (reads dir/plugin.json).
  install <name>         Copy plugin from marketplace to local plugins/ directory.
  rate <name> <1-5>      Add a star rating to a plugin.
  search <query>         Search plugins by name, description, or tags.
  info <name>            Show detailed info about a marketplace plugin.
  scan [--dry-run]       Run marketplace health scanners (registry, installed, quality, adoption).
  --help, -h             Show this help text.

OPTIONS:
  --tag TAG              Filter browse results by tag.
  --json                 Output in JSON format (scan subcommand).
  --dry-run              Preview scan without writing reports or creating cards.

CONFIGURATION:
  Marketplace settings are in didio.config.json under the "marketplace" key.
  Set marketplace.enabled=true to activate.
    marketplace.registry_path       Path to shared registry (default: ~/.didio/marketplace-registry.json)
    marketplace.auto_update_registry  Auto-update registry on scan
    marketplace.min_quality_score     Minimum quality rating threshold (default: 3.0)
    marketplace.allow_publish         Allow publishing from this project

PLUGIN FORMAT:
  Each plugin must have a plugin.json in its root directory:
    {
      "name": "my-plugin",
      "version": "1.0.0",
      "description": "What this plugin does",
      "author": "team-name",
      "tags": ["security", "scanning"]
    }

EXAMPLES:
  didio mkt browse
  didio mkt browse --tag security
  didio mkt publish ./my-plugin
  didio mkt install my-plugin
  didio mkt rate my-plugin 5
  didio mkt search security
  didio mkt info my-plugin
  didio mkt scan --dry-run
EOF
}

# -- Source library -------------------------------------------------------
source "$DIDIO_HOME/lib/marketplace.sh"

# -- Parse subcommand ----------------------------------------------------
SUBCMD="${1:-}"
shift || true

case "$SUBCMD" in
  browse)
    mkt_browse "$@"
    ;;

  publish)
    PLUGIN_DIR="${1:?publish requires a plugin directory}"
    shift || true
    mkt_publish "$PLUGIN_DIR"
    ;;

  install)
    PLUGIN_NAME="${1:?install requires a plugin name}"
    shift || true
    mkt_install "$PLUGIN_NAME"
    ;;

  rate)
    PLUGIN_NAME="${1:?rate requires a plugin name}"
    SCORE="${2:?rate requires a score (1-5)}"
    shift 2 || true
    mkt_rate "$PLUGIN_NAME" "$SCORE"
    ;;

  search)
    QUERY="${1:?search requires a query}"
    shift || true
    mkt_search "$QUERY"
    ;;

  info)
    PLUGIN_NAME="${1:?info requires a plugin name}"
    shift || true
    mkt_info "$PLUGIN_NAME"
    ;;

  scan)
    mkt_scan_all "$@"
    ;;

  help|--help|-h)
    show_help
    ;;

  "")
    show_help
    ;;

  *)
    echo "didio marketplace: unknown subcommand '$SUBCMD'. Try 'didio mkt --help'." >&2
    exit 1
    ;;
esac
