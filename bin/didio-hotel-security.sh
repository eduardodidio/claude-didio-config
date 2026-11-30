#!/usr/bin/env bash
# didio-hotel-security.sh -- Black Hawk Hotel advanced security scanner CLI.
set -euo pipefail

DIDIO_HOME="${DIDIO_HOME:-$HOME/.claude-didio-config}"

_resolve_lib() {
  local name="$1"
  if [[ -f "$PWD/$name" ]]; then echo "$PWD/$name"
  elif [[ -f "$DIDIO_HOME/$name" ]]; then echo "$DIDIO_HOME/$name"
  else echo ""; fi
}

CONFIG_LIB="$(_resolve_lib bin/didio-config-lib.sh)"
HOTEL_LIB="$(_resolve_lib lib/hotel-security.sh)"

if [[ -z "$CONFIG_LIB" ]]; then echo "[hotel] config library not found" >&2; exit 2; fi
if [[ -z "$HOTEL_LIB" ]]; then echo "[hotel] security library not found" >&2; exit 2; fi

# shellcheck disable=SC1090
source "$CONFIG_LIB"
# shellcheck disable=SC1090
source "$HOTEL_LIB"

SUBCMD="${1:-scan}"
shift || true

if [[ "$SUBCMD" == "--help" || "$SUBCMD" == "-h" ]]; then
  cat <<'EOF'
USAGE:
  didio hotel <subcommand> [OPTIONS]

SUBCOMMANDS:
  scan       Run all 4 scanners and produce JSON report (default)
  owasp      Generate human-readable OWASP Top 10 report
  posture    Generate security posture report

OPTIONS:
  --once         Scan once and exit (default)
  --continuous   Loop every N minutes
  --dry-run      Scan and report but do NOT create War Room cards
  --json         Output JSON instead of human-readable (for owasp/posture)

SCANNERS:
  1. OWASP Top 10        Code patterns for injection, XSS, auth, etc.
  2. Dependencies        Known vulnerable packages, missing lockfiles
  3. Security Posture    Aggregate Delta + Hotel score (0-100)
  4. Remediation         Fix suggestions with priority levels
EOF
  exit 0
fi

PROJECT_ROOT="${DIDIO_PROJECT_ROOT:-$PWD}"
CONFIG_FILE="$PROJECT_ROOT/didio.config.json"

if [[ ! -f "$CONFIG_FILE" ]]; then echo "[hotel] didio.config.json not found" >&2; exit 2; fi

hotel_enabled="$(python3 -c "
import json, sys
try:
    with open(sys.argv[1], 'r') as f: d = json.load(f)
    print(str(d.get('meta_agents',{}).get('blackhawk_hotel',{}).get('enabled',False)).lower())
except: print('false')
" "$CONFIG_FILE" 2>/dev/null || echo "false")"

if [[ "$hotel_enabled" != "true" ]]; then echo "[hotel] Hotel is disabled" >&2; exit 2; fi
if ! command -v python3 &>/dev/null; then echo "[hotel] python3 not found" >&2; exit 2; fi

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
    print(d.get('meta_agents',{}).get('blackhawk_hotel',{}).get('scan_interval_minutes',30))
except: print(30)
" "$CONFIG_FILE" 2>/dev/null || echo "30")"

case "$SUBCMD" in
  scan)
    _run_once() {
      if [[ $DRY_RUN -eq 1 ]]; then hotel_scan_all --dry-run
      else hotel_scan_all; fi
    }
    if [[ $CONTINUOUS -eq 1 ]]; then
      echo "[hotel] Starting continuous scanning (interval: ${INTERVAL}m)"
      while true; do _run_once; sleep "$((INTERVAL * 60))"; done
    else _run_once; fi
    ;;
  owasp)
    hotel_generate_owasp_report
    ;;
  posture)
    hotel_generate_posture_report
    ;;
  *)
    echo "[hotel] Unknown subcommand: $SUBCMD. Try 'didio hotel --help'." >&2
    exit 1
    ;;
esac
