#!/usr/bin/env bash
# bin/didio-plugin.sh -- Plugin SDK CLI
#
# Usage:
#   didio plugin create <name>       Scaffold a new plugin
#   didio plugin install <path>      Install plugin from external path
#   didio plugin remove <name>       Remove an installed plugin
#   didio plugin list [--json]       List installed plugins
#   didio plugin scan [--dry-run]    Scan plugin health
#   didio plugin validate <name>     Validate a plugin manifest
#   didio plugin help                Show this help text
#
# F82: Plugin SDK -- Custom Agent Creation API

set -euo pipefail

DIDIO_HOME="${DIDIO_HOME:-$HOME/.claude-didio-config}"
PROJECT_ROOT="${DIDIO_PROJECT_ROOT:-$PWD}"
export DIDIO_PROJECT_ROOT="$PROJECT_ROOT"

# -- Help ------------------------------------------------------------------
show_help() {
  cat <<'EOF'
USAGE:
  didio plugin <subcommand> [args...]

SUBCOMMANDS:
  create <name>          Scaffold a new plugin under plugins/<name>/
  install <path>         Install plugin from external directory
  remove <name>          Remove an installed plugin
  list [--json]          List installed plugins with status
  scan [--dry-run]       Run plugin health scanners
  validate <name>        Validate a plugin's manifest and structure
  help                   Show this help text

CONFIGURATION:
  Plugin settings are in didio.config.json under the "plugins" key.
  Set plugins.enabled=true to activate the plugin system.

EXAMPLES:
  didio plugin create my-scanner
  didio plugin list
  didio plugin list --json
  didio plugin validate my-scanner
  didio plugin scan --dry-run
  didio plugin install /tmp/external-plugin
  didio plugin remove my-scanner
EOF
}

# -- Source library ---------------------------------------------------------
source "$DIDIO_HOME/lib/plugin-loader.sh"

# -- Parse subcommand -------------------------------------------------------
SUBCMD="${1:-help}"
shift || true

case "$SUBCMD" in
  create)
    NAME="${1:?Usage: didio plugin create <name>}"
    plugin_create "$NAME"
    ;;
  install)
    SRC="${1:?Usage: didio plugin install <path>}"
    plugin_install "$SRC"
    ;;
  remove)
    NAME="${1:?Usage: didio plugin remove <name>}"
    plugin_remove "$NAME"
    ;;
  list)
    plugin_list "$@"
    ;;
  scan)
    plugin_scan_all "$@"
    ;;
  validate)
    NAME="${1:?Usage: didio plugin validate <name>}"
    plugin_validate "$NAME"
    ;;
  help|--help|-h)
    show_help
    ;;
  *)
    echo "didio plugin: unknown subcommand '$SUBCMD'. Try 'didio plugin help'." >&2
    exit 1
    ;;
esac
