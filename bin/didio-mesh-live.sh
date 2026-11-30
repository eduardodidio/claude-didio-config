#!/usr/bin/env bash
# didio-mesh-live.sh -- Knowledge Mesh Live: real-time cross-project sync CLI.
set -euo pipefail

DIDIO_HOME="${DIDIO_HOME:-$HOME/.claude-didio-config}"

_resolve_lib() {
  local name="$1"
  if [[ -f "$PWD/$name" ]]; then echo "$PWD/$name"
  elif [[ -f "$DIDIO_HOME/$name" ]]; then echo "$DIDIO_HOME/$name"
  else echo ""; fi
}

CONFIG_LIB="$(_resolve_lib bin/didio-config-lib.sh)"
MESH_LIVE_LIB="$(_resolve_lib lib/mesh-live.sh)"

if [[ -z "$CONFIG_LIB" ]]; then echo "[mesh-live] config library not found" >&2; exit 2; fi
if [[ -z "$MESH_LIVE_LIB" ]]; then echo "[mesh-live] mesh-live library not found" >&2; exit 2; fi

# shellcheck disable=SC1090
source "$CONFIG_LIB"
# shellcheck disable=SC1090
source "$MESH_LIVE_LIB"

SUBCMD="${1:-scan}"
shift || true

if [[ "$SUBCMD" == "--help" || "$SUBCMD" == "-h" ]]; then
  cat <<'EOF'
USAGE:
  didio mesh-live <subcommand> [OPTIONS]

SUBCOMMANDS:
  scan       Detect sync needs and patterns (default)
  sync       Perform live sync now
  patterns   Show cross-project patterns report
  status     Show sync status per project

OPTIONS:
  --once         Scan once and exit (default)
  --dry-run      Scan and report but do NOT create War Room cards or sync
  --json         Output raw JSON (for scan subcommand)

SCANNERS:
  1. Sync Status        Detect projects with unsynced learnings
  2. Pattern Detection  Find common lessons across 2+ projects
  3. Drift Detection    Find practices adopted by some but not all
  4. Recommendations    Generate actionable suggestions
EOF
  exit 0
fi

PROJECT_ROOT="${DIDIO_PROJECT_ROOT:-$PWD}"
CONFIG_FILE="$PROJECT_ROOT/didio.config.json"

if [[ ! -f "$CONFIG_FILE" ]]; then echo "[mesh-live] didio.config.json not found" >&2; exit 2; fi
if ! command -v python3 &>/dev/null; then echo "[mesh-live] python3 not found" >&2; exit 2; fi

DRY_RUN=0; JSON_MODE=0
for arg in "$@"; do
  case "$arg" in
    --dry-run) DRY_RUN=1 ;; --json) JSON_MODE=1 ;; --once) ;;
  esac
done

case "$SUBCMD" in
  scan)
    if [[ $DRY_RUN -eq 1 ]]; then mesh_live_scan_all --dry-run
    else mesh_live_scan_all; fi
    ;;
  sync)
    if [[ $DRY_RUN -eq 1 ]]; then
      echo "[mesh-live] DRY RUN: would perform live sync"
      mesh_live_scan_all --dry-run
    else
      mesh_live_sync_now
    fi
    ;;
  patterns)
    mesh_live_generate_patterns_report
    ;;
  status)
    mesh_live_generate_status
    ;;
  *)
    echo "[mesh-live] Unknown subcommand: $SUBCMD. Try 'didio mesh-live --help'." >&2
    exit 1
    ;;
esac
