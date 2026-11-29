#!/usr/bin/env bash
# didio-echo-comms.sh -- Black Hawk Echo communications scanner CLI.
set -euo pipefail

DIDIO_HOME="${DIDIO_HOME:-$HOME/.claude-didio-config}"

_resolve_lib() {
  local name="$1"
  if [[ -f "$PWD/$name" ]]; then echo "$PWD/$name"
  elif [[ -f "$DIDIO_HOME/$name" ]]; then echo "$DIDIO_HOME/$name"
  else echo ""; fi
}

CONFIG_LIB="$(_resolve_lib bin/didio-config-lib.sh)"
ECHO_LIB="$(_resolve_lib lib/echo-communications.sh)"

if [[ -z "$CONFIG_LIB" ]]; then echo "[echo] config library not found" >&2; exit 2; fi
if [[ -z "$ECHO_LIB" ]]; then echo "[echo] communications library not found" >&2; exit 2; fi

# shellcheck disable=SC1090
source "$CONFIG_LIB"
# shellcheck disable=SC1090
source "$ECHO_LIB"

SUBCMD="${1:-scan}"
shift || true

if [[ "$SUBCMD" == "--help" || "$SUBCMD" == "-h" ]]; then
  cat <<'EOF'
USAGE:
  didio echo <subcommand> [OPTIONS]

SUBCOMMANDS:
  scan       Run all 4 scanners and produce JSON report (default)
  report     Generate human-readable feature delivery report
  digest     Generate learnings digest

OPTIONS:
  --once         Scan once and exit (default)
  --continuous   Loop every N minutes
  --dry-run      Scan and report but do NOT create War Room cards

SCANNERS:
  1. Delivery Report   Completed feature pipeline summaries
  2. Sprint Summary    Velocity metrics over configurable time window
  3. Learnings Digest  Recent entries across all roles
  4. Stale Cards       War Room cards stuck in incoming/triaging
EOF
  exit 0
fi

PROJECT_ROOT="${DIDIO_PROJECT_ROOT:-$PWD}"
CONFIG_FILE="$PROJECT_ROOT/didio.config.json"

if [[ ! -f "$CONFIG_FILE" ]]; then echo "[echo] didio.config.json not found" >&2; exit 2; fi

echo_enabled="$(python3 -c "
import json, sys
try:
    with open(sys.argv[1], 'r') as f: d = json.load(f)
    print(str(d.get('meta_agents',{}).get('blackhawk_echo',{}).get('enabled',False)).lower())
except: print('false')
" "$CONFIG_FILE" 2>/dev/null || echo "false")"

if [[ "$echo_enabled" != "true" ]]; then echo "[echo] Echo is disabled" >&2; exit 2; fi
if ! command -v python3 &>/dev/null; then echo "[echo] python3 not found" >&2; exit 2; fi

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
    print(d.get('meta_agents',{}).get('blackhawk_echo',{}).get('monitoring_interval_minutes',15))
except: print(15)
" "$CONFIG_FILE" 2>/dev/null || echo "15")"

case "$SUBCMD" in
  scan)
    _run_once() {
      if [[ $DRY_RUN -eq 1 ]]; then echo_scan_all --dry-run
      else echo_scan_all; fi
    }
    if [[ $CONTINUOUS -eq 1 ]]; then
      echo "[echo] Starting continuous scanning (interval: ${INTERVAL}m)"
      while true; do _run_once; sleep "$((INTERVAL * 60))"; done
    else _run_once; fi
    ;;
  report)
    echo_generate_report
    ;;
  digest)
    echo_generate_digest
    ;;
  *)
    echo "[echo] Unknown subcommand: $SUBCMD. Try 'didio echo --help'." >&2
    exit 1
    ;;
esac
