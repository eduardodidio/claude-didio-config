#!/usr/bin/env bash
# didio-tui.sh -- Interactive TUI dashboard CLI.
set -euo pipefail

DIDIO_HOME="${DIDIO_HOME:-$HOME/.claude-didio-config}"

_resolve_lib() {
  local name="$1"
  if [[ -f "$PWD/$name" ]]; then echo "$PWD/$name"
  elif [[ -f "$DIDIO_HOME/$name" ]]; then echo "$DIDIO_HOME/$name"
  else echo ""; fi
}

TUI_LIB="$(_resolve_lib lib/tui-manager.sh)"

if [[ -z "$TUI_LIB" ]]; then echo "[tui] tui-manager library not found" >&2; exit 2; fi

# shellcheck disable=SC1090
source "$TUI_LIB"

SUBCMD="${1:-launch}"
shift || true

if [[ "$SUBCMD" == "--help" || "$SUBCMD" == "-h" ]]; then
  cat <<'EOF'
USAGE:
  didio tui [subcommand] [OPTIONS]

SUBCOMMANDS:
  (default)  Launch interactive terminal dashboard
  launch     Launch interactive terminal dashboard
  scan       Check TUI environment readiness
  check      Verify python3 + curses available

OPTIONS:
  --refresh <secs>    Set auto-refresh interval (default: 5)
  --theme dark|light  Set color theme (default: dark)
  --dry-run           Scan only, do not create War Room cards

KEYBOARD (in TUI):
  q        Quit
  r        Refresh now
  Tab      Cycle focused panel
  1/2/3    Jump to panel
  ?        Help overlay
EOF
  exit 0
fi

PROJECT_ROOT="${DIDIO_PROJECT_ROOT:-$PWD}"
export DIDIO_PROJECT_ROOT="$PROJECT_ROOT"

# Parse options
REFRESH=""
THEME=""
DRY_RUN=0
EXTRA_ARGS=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    --refresh) REFRESH="$2"; shift 2 ;;
    --theme)   THEME="$2"; shift 2 ;;
    --dry-run) DRY_RUN=1; shift ;;
    *) EXTRA_ARGS+=("$1"); shift ;;
  esac
done

case "$SUBCMD" in
  launch)
    LAUNCH_ARGS=()
    [[ -n "$REFRESH" ]] && LAUNCH_ARGS+=("--refresh" "$REFRESH")
    [[ -n "$THEME" ]]   && LAUNCH_ARGS+=("--theme" "$THEME")
    tui_launch "${LAUNCH_ARGS[@]+"${LAUNCH_ARGS[@]}"}"
    ;;
  scan)
    if [[ $DRY_RUN -eq 1 ]]; then
      tui_scan_all --dry-run
    else
      tui_scan_all
    fi
    ;;
  check)
    echo "[tui] Checking TUI prerequisites..."
    if ! command -v python3 &>/dev/null; then
      echo "[tui] FAIL: python3 not found" >&2
      exit 1
    fi
    echo "[tui] OK: python3 found ($(python3 --version 2>&1))"

    if python3 -c "import curses" 2>/dev/null; then
      echo "[tui] OK: curses module available"
    else
      echo "[tui] FAIL: curses module not importable" >&2
      exit 1
    fi

    echo "[tui] All prerequisites met."
    ;;
  *)
    echo "didio tui: unknown subcommand '$SUBCMD'. Try 'didio tui help'." >&2
    exit 1
    ;;
esac
