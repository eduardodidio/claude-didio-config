#!/usr/bin/env bash
# didio-rollback.sh -- Safe rollback engine CLI.
set -euo pipefail

DIDIO_HOME="${DIDIO_HOME:-$HOME/.claude-didio-config}"

_resolve_lib() {
  local name="$1"
  if [[ -f "$PWD/$name" ]]; then echo "$PWD/$name"
  elif [[ -f "$DIDIO_HOME/$name" ]]; then echo "$DIDIO_HOME/$name"
  else echo ""; fi
}

CONFIG_LIB="$(_resolve_lib bin/didio-config-lib.sh)"
RB_LIB="$(_resolve_lib lib/rollback-engine.sh)"

if [[ -z "$CONFIG_LIB" ]]; then echo "[rollback] config library not found" >&2; exit 2; fi
if [[ -z "$RB_LIB" ]]; then echo "[rollback] rollback engine library not found" >&2; exit 2; fi

# shellcheck disable=SC1090
source "$CONFIG_LIB"
# shellcheck disable=SC1090
source "$RB_LIB"

SUBCMD="${1:-list}"
shift || true

if [[ "$SUBCMD" == "--help" || "$SUBCMD" == "-h" ]]; then
  cat <<'EOF'
USAGE:
  didio rollback <subcommand> [OPTIONS]

SUBCOMMANDS:
  preview <FXX>     Show what would be reverted
  execute <FXX>     Revert to savepoint (requires --confirm)
  list              List all savepoints as JSON
  scan              Run rollback scanners (savepoints, stale, candidates)
  cleanup           Remove stale savepoints [--older-than-days N]

SAFETY:
  The execute subcommand uses git revert (not reset) to create a new
  commit, preserving history. It REQUIRES --confirm flag.
EOF
  exit 0
fi

PROJECT_ROOT="${DIDIO_PROJECT_ROOT:-$PWD}"
CONFIG_FILE="$PROJECT_ROOT/didio.config.json"

# Check if rollback is enabled (default: false)
if [[ -f "$CONFIG_FILE" ]]; then
  rb_enabled="$(python3 -c "
import json, sys
try:
    with open(sys.argv[1], 'r') as f: d = json.load(f)
    print(str(d.get('rollback',{}).get('enabled',False)).lower())
except: print('false')
" "$CONFIG_FILE" 2>/dev/null || echo "false")"

  if [[ "$rb_enabled" != "true" ]]; then
    echo "[rollback] Rollback engine is disabled. Set rollback.enabled=true in didio.config.json" >&2
    exit 2
  fi
fi

if ! command -v python3 &>/dev/null; then echo "[rollback] python3 not found" >&2; exit 2; fi
if ! command -v git &>/dev/null; then echo "[rollback] git not found" >&2; exit 2; fi

case "$SUBCMD" in
  preview)
    FEATURE="${1:?Usage: didio rollback preview <FXX>}"
    rollback_preview "$FEATURE"
    ;;
  execute)
    FEATURE="${1:?Usage: didio rollback execute <FXX> [--confirm]}"
    shift
    rollback_execute "$FEATURE" "$@"
    ;;
  list)
    rollback_list
    ;;
  scan)
    rollback_scan_all
    ;;
  cleanup)
    rollback_cleanup "$@"
    ;;
  *)
    echo "[rollback] Unknown subcommand: $SUBCMD. Try 'didio rollback --help'." >&2
    exit 1
    ;;
esac
