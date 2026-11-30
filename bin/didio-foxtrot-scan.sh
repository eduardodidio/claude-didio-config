#!/usr/bin/env bash
# didio-foxtrot-scan.sh -- Black Hawk Foxtrot engineering scanner CLI.
set -euo pipefail

DIDIO_HOME="${DIDIO_HOME:-$HOME/.claude-didio-config}"

_resolve_lib() {
  local name="$1"
  if [[ -f "$PWD/$name" ]]; then echo "$PWD/$name"
  elif [[ -f "$DIDIO_HOME/$name" ]]; then echo "$DIDIO_HOME/$name"
  else echo ""; fi
}

CONFIG_LIB="$(_resolve_lib bin/didio-config-lib.sh)"
FOXTROT_LIB="$(_resolve_lib lib/foxtrot-engineering.sh)"

if [[ -z "$CONFIG_LIB" ]]; then echo "[foxtrot] config library not found" >&2; exit 2; fi
if [[ -z "$FOXTROT_LIB" ]]; then echo "[foxtrot] engineering library not found" >&2; exit 2; fi

# shellcheck disable=SC1090
source "$CONFIG_LIB"
# shellcheck disable=SC1090
source "$FOXTROT_LIB"

SUBCMD="${1:-scan}"
shift || true

if [[ "$SUBCMD" == "--help" || "$SUBCMD" == "-h" ]]; then
  cat <<'EOF'
USAGE:
  didio foxtrot <subcommand> [OPTIONS]

SUBCOMMANDS:
  scan       Run all 4 scanners and produce JSON report (default)
  health     Generate human-readable code health report
  readiness  Generate human-readable implementation readiness report

OPTIONS:
  --once         Scan once and exit (default)
  --continuous   Loop every N minutes
  --dry-run      Scan and report but do NOT create War Room cards
  --json         Output raw JSON (scan only)

SCANNERS:
  1. Quick Fix Detection    War Room cards + backlog quick-fix candidates
  2. Code Health            TODO/FIXME/HACK/XXX patterns in codebase
  3. Plan Validation        Architect plan consistency checks
  4. Implementation Readiness   Feature prerequisite checks
EOF
  exit 0
fi

PROJECT_ROOT="${DIDIO_PROJECT_ROOT:-$PWD}"
CONFIG_FILE="$PROJECT_ROOT/didio.config.json"

if [[ ! -f "$CONFIG_FILE" ]]; then echo "[foxtrot] didio.config.json not found" >&2; exit 2; fi

foxtrot_enabled="$(python3 -c "
import json, sys
try:
    with open(sys.argv[1], 'r') as f: d = json.load(f)
    print(str(d.get('meta_agents',{}).get('blackhawk_foxtrot',{}).get('enabled',False)).lower())
except: print('false')
" "$CONFIG_FILE" 2>/dev/null || echo "false")"

if [[ "$foxtrot_enabled" != "true" ]]; then echo "[foxtrot] Foxtrot is disabled" >&2; exit 2; fi
if ! command -v python3 &>/dev/null; then echo "[foxtrot] python3 not found" >&2; exit 2; fi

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
    print(d.get('meta_agents',{}).get('blackhawk_foxtrot',{}).get('monitoring_interval_minutes',15))
except: print(15)
" "$CONFIG_FILE" 2>/dev/null || echo "15")"

case "$SUBCMD" in
  scan)
    _run_once() {
      if [[ $DRY_RUN -eq 1 ]]; then foxtrot_scan_all --dry-run
      else foxtrot_scan_all; fi
    }
    if [[ $CONTINUOUS -eq 1 ]]; then
      echo "[foxtrot] Starting continuous scanning (interval: ${INTERVAL}m)"
      while true; do _run_once; sleep "$((INTERVAL * 60))"; done
    else _run_once; fi
    ;;
  health)
    foxtrot_generate_health_report
    ;;
  readiness)
    foxtrot_generate_readiness_report
    ;;
  *)
    echo "[foxtrot] Unknown subcommand: $SUBCMD. Try 'didio foxtrot --help'." >&2
    exit 1
    ;;
esac
