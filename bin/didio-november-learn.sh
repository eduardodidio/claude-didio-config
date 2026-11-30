#!/usr/bin/env bash
# didio-november-learn.sh -- Black Hawk November cross-project learning CLI.
set -euo pipefail

DIDIO_HOME="${DIDIO_HOME:-$HOME/.claude-didio-config}"

_resolve_lib() {
  local name="$1"
  if [[ -f "$PWD/$name" ]]; then echo "$PWD/$name"
  elif [[ -f "$DIDIO_HOME/$name" ]]; then echo "$DIDIO_HOME/$name"
  else echo ""; fi
}

CONFIG_LIB="$(_resolve_lib bin/didio-config-lib.sh)"
NOV_LIB="$(_resolve_lib lib/november-learning.sh)"

if [[ -z "$CONFIG_LIB" ]]; then echo "[november] config library not found" >&2; exit 2; fi
if [[ -z "$NOV_LIB" ]]; then echo "[november] learning library not found" >&2; exit 2; fi

# shellcheck disable=SC1090
source "$CONFIG_LIB"
# shellcheck disable=SC1090
source "$NOV_LIB"

SUBCMD="${1:-scan}"
shift || true

if [[ "$SUBCMD" == "--help" || "$SUBCMD" == "-h" ]]; then
  cat <<'EOF'
USAGE:
  didio learn <subcommand> [OPTIONS]

SUBCOMMANDS:
  scan       Run all cross-project learning scanners (default)
  patterns   Show detected cross-project patterns
  seed       Seed learnings into a target project
  export     Export current project learnings to global store

OPTIONS:
  --dry-run      Scan and report but do NOT create cards

SCANNERS:
  1. Patterns       Recurring learnings across 2+ projects
  2. Effectiveness  Correlate learnings with pipeline success rates
  3. Gaps           Learnings in global store missing from this project
  4. Seed           Generate seed data for new projects
EOF
  exit 0
fi

PROJECT_ROOT="${DIDIO_PROJECT_ROOT:-$PWD}"
CONFIG_FILE="$PROJECT_ROOT/didio.config.json"

if [[ ! -f "$CONFIG_FILE" ]]; then echo "[november] didio.config.json not found" >&2; exit 2; fi
if ! command -v python3 &>/dev/null; then echo "[november] python3 not found" >&2; exit 2; fi

DRY_RUN=0
for arg in "$@"; do
  case "$arg" in
    --dry-run) DRY_RUN=1 ;;
  esac
done

case "$SUBCMD" in
  scan)
    if [[ $DRY_RUN -eq 1 ]]; then november_scan_all --dry-run
    else november_scan_all; fi
    ;;
  patterns)
    november_patterns
    ;;
  seed)
    TARGET="${1:-}"
    if [[ -z "$TARGET" ]]; then
      echo "[november] Usage: didio learn seed <project-path>" >&2
      exit 1
    fi
    november_seed "$TARGET"
    ;;
  export)
    november_export
    ;;
  *)
    echo "[november] Unknown subcommand: $SUBCMD. Try 'didio learn --help'." >&2
    exit 1
    ;;
esac
