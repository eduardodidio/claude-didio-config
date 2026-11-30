#!/usr/bin/env bash
# didio-golf-logistics.sh -- Black Hawk Golf logistics scanner CLI.
set -euo pipefail

DIDIO_HOME="${DIDIO_HOME:-$HOME/.claude-didio-config}"

_resolve_lib() {
  local name="$1"
  if [[ -f "$PWD/$name" ]]; then echo "$PWD/$name"
  elif [[ -f "$DIDIO_HOME/$name" ]]; then echo "$DIDIO_HOME/$name"
  else echo ""; fi
}

CONFIG_LIB="$(_resolve_lib bin/didio-config-lib.sh)"
GOLF_LIB="$(_resolve_lib lib/golf-logistics.sh)"

if [[ -z "$CONFIG_LIB" ]]; then echo "[golf] config library not found" >&2; exit 2; fi
if [[ -z "$GOLF_LIB" ]]; then echo "[golf] logistics library not found" >&2; exit 2; fi

# shellcheck disable=SC1090
source "$CONFIG_LIB"
# shellcheck disable=SC1090
source "$GOLF_LIB"

SUBCMD="${1:-scan}"
shift || true

if [[ "$SUBCMD" == "--help" || "$SUBCMD" == "-h" ]]; then
  cat <<'EOF'
USAGE:
  didio golf <subcommand> [OPTIONS]

SUBCOMMANDS:
  scan       Run all 4 scanners and produce JSON report (default)
  budget     Generate human-readable token budget report
  cost       Generate cost projection report

OPTIONS:
  --once         Scan once and exit (default)
  --continuous   Loop every N minutes
  --dry-run      Scan and report but do NOT create War Room cards
  --json         Output raw JSON (scan only)

SCANNERS:
  1. Token Budget        Track token usage and alert on thresholds
  2. Resource Util       Monitor parallelism and capacity
  3. Cost Projection     Project cost for backlog based on history
  4. Schedule Optimize   Recommend batching and timing
EOF
  exit 0
fi

PROJECT_ROOT="${DIDIO_PROJECT_ROOT:-$PWD}"
CONFIG_FILE="$PROJECT_ROOT/didio.config.json"

if [[ ! -f "$CONFIG_FILE" ]]; then echo "[golf] didio.config.json not found" >&2; exit 2; fi

golf_enabled="$(python3 -c "
import json, sys
try:
    with open(sys.argv[1], 'r') as f: d = json.load(f)
    print(str(d.get('meta_agents',{}).get('blackhawk_golf',{}).get('enabled',False)).lower())
except: print('false')
" "$CONFIG_FILE" 2>/dev/null || echo "false")"

if [[ "$golf_enabled" != "true" ]]; then echo "[golf] Golf is disabled" >&2; exit 2; fi
if ! command -v python3 &>/dev/null; then echo "[golf] python3 not found" >&2; exit 2; fi

DRY_RUN=0; CONTINUOUS=0
for arg in "$@"; do
  case "$arg" in
    --dry-run) DRY_RUN=1 ;; --continuous) CONTINUOUS=1 ;; --once) CONTINUOUS=0 ;;
  esac
done

INTERVAL="$(python3 -c "
import json, sys
try:
    with open(sys.argv[1], 'r') as f: d = json.load(f)
    print(d.get('meta_agents',{}).get('blackhawk_golf',{}).get('monitoring_interval_minutes',30))
except: print(30)
" "$CONFIG_FILE" 2>/dev/null || echo "30")"

case "$SUBCMD" in
  scan)
    _run_once() {
      if [[ $DRY_RUN -eq 1 ]]; then golf_scan_all --dry-run
      else golf_scan_all; fi
    }
    if [[ $CONTINUOUS -eq 1 ]]; then
      echo "[golf] Starting continuous scanning (interval: ${INTERVAL}m)"
      while true; do _run_once; sleep "$((INTERVAL * 60))"; done
    else _run_once; fi
    ;;
  budget)
    golf_generate_budget_report
    ;;
  cost)
    golf_generate_cost_report
    ;;
  *)
    echo "[golf] Unknown subcommand: $SUBCMD. Try 'didio golf --help'." >&2
    exit 1
    ;;
esac
