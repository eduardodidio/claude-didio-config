#!/usr/bin/env bash
# didio-multiproject.sh -- Multi-Project Dashboard CLI.
set -euo pipefail

DIDIO_HOME="${DIDIO_HOME:-$HOME/.claude-didio-config}"

_resolve_lib() {
  local name="$1"
  if [[ -f "$PWD/$name" ]]; then echo "$PWD/$name"
  elif [[ -f "$DIDIO_HOME/$name" ]]; then echo "$DIDIO_HOME/$name"
  else echo ""; fi
}

CONFIG_LIB="$(_resolve_lib bin/didio-config-lib.sh)"
MPD_LIB="$(_resolve_lib lib/multi-project-dashboard.sh)"

if [[ -z "$CONFIG_LIB" ]]; then echo "[mpd] config library not found" >&2; exit 2; fi
if [[ -z "$MPD_LIB" ]]; then echo "[mpd] multi-project-dashboard library not found" >&2; exit 2; fi

# shellcheck disable=SC1090
source "$CONFIG_LIB"
# shellcheck disable=SC1090
source "$MPD_LIB"

SUBCMD="${1:-scan}"
shift || true

if [[ "$SUBCMD" == "--help" || "$SUBCMD" == "-h" ]]; then
  cat <<'EOF'
USAGE:
  didio multiproject <subcommand> [OPTIONS]

SUBCOMMANDS:
  scan        Scan all registered projects (default)
  overview    Print human-readable project overview
  dashboard   Generate and serve multi-project dashboard

OPTIONS:
  --dry-run      Scan and report but do NOT create War Room cards
  --json         Output raw JSON (scan only)
  --port <N>     Dashboard server port (default: 8855)

ALIAS:
  didio mp

SCANNERS:
  1. Projects     Discover registered projects from mesh registry
  2. Velocity     Compute per-project velocity (features/week)
  3. Health       Aggregate squad health across projects
  4. War Room     Aggregate War Room card counts
EOF
  exit 0
fi

PROJECT_ROOT="${DIDIO_PROJECT_ROOT:-$PWD}"
CONFIG_FILE="$PROJECT_ROOT/didio.config.json"

if [[ ! -f "$CONFIG_FILE" ]]; then echo "[mpd] didio.config.json not found" >&2; exit 2; fi

if ! command -v python3 &>/dev/null; then echo "[mpd] python3 not found" >&2; exit 2; fi

DRY_RUN=0; JSON_OUTPUT=0; PORT=8855
for arg in "$@"; do
  case "$arg" in
    --dry-run) DRY_RUN=1 ;;
    --json) JSON_OUTPUT=1 ;;
    --port) ;; # handled below
  esac
done

# Parse --port value
while [[ $# -gt 0 ]]; do
  case "$1" in
    --port) shift; PORT="${1:-8855}" ;;
  esac
  shift || true
done

case "$SUBCMD" in
  scan)
    if [[ $DRY_RUN -eq 1 ]]; then mpd_scan_all --dry-run
    else mpd_scan_all; fi
    ;;
  overview)
    mpd_generate_overview
    ;;
  dashboard)
    # Run all scanners first
    _mpd_scan_projects
    _mpd_scan_velocity
    _mpd_scan_health
    _mpd_scan_warroom

    # Generate HTML
    html_file="$(mpd_generate_dashboard_html)"
    echo "[mpd] Dashboard generated: $html_file"
    echo "[mpd] Serving on http://localhost:${PORT}"

    # Serve via Python HTTP server
    html_dir="$(dirname "$html_file")"
    html_name="$(basename "$html_file")"

    # Try to open browser
    if command -v xdg-open &>/dev/null; then
      xdg-open "http://localhost:${PORT}/${html_name}" 2>/dev/null &
    elif command -v open &>/dev/null; then
      open "http://localhost:${PORT}/${html_name}" 2>/dev/null &
    elif command -v start &>/dev/null; then
      start "http://localhost:${PORT}/${html_name}" 2>/dev/null &
    fi

    cd "$html_dir" && python3 -m http.server "$PORT"
    ;;
  *)
    echo "[mpd] Unknown subcommand: $SUBCMD. Try 'didio multiproject --help'." >&2
    exit 1
    ;;
esac
