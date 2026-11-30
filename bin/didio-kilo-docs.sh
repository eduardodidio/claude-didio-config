#!/usr/bin/env bash
# didio-kilo-docs.sh -- Black Hawk Kilo documentation automation scanner CLI.
set -euo pipefail

DIDIO_HOME="${DIDIO_HOME:-$HOME/.claude-didio-config}"

_resolve_lib() {
  local name="$1"
  if [[ -f "$PWD/$name" ]]; then echo "$PWD/$name"
  elif [[ -f "$DIDIO_HOME/$name" ]]; then echo "$DIDIO_HOME/$name"
  else echo ""; fi
}

CONFIG_LIB="$(_resolve_lib bin/didio-config-lib.sh)"
KILO_LIB="$(_resolve_lib lib/kilo-documentation.sh)"

if [[ -z "$CONFIG_LIB" ]]; then echo "[kilo] config library not found" >&2; exit 2; fi
if [[ -z "$KILO_LIB" ]]; then echo "[kilo] documentation library not found" >&2; exit 2; fi

# shellcheck disable=SC1090
source "$CONFIG_LIB"
# shellcheck disable=SC1090
source "$KILO_LIB"

SUBCMD="${1:-scan}"
shift || true

if [[ "$SUBCMD" == "--help" || "$SUBCMD" == "-h" ]]; then
  cat <<'EOF'
USAGE:
  didio kilo <subcommand> [OPTIONS]

SUBCOMMANDS:
  scan       Run all 4 scanners and produce JSON report (default)
  changelog  Generate human-readable changelog
  api-docs   Generate human-readable API reference
  freshness  Run doc freshness scanner only

OPTIONS:
  --once         Scan once and exit (default)
  --dry-run      Scan and report but do NOT create War Room cards
  --json         Output JSON format (for scan subcommand)

SCANNERS:
  1. Doc Freshness     Compare doc mtimes with source files
  2. API Doc           Exported functions + CLI command inventory
  3. Changelog         Feature changelog from git/pipeline history
  4. Doc Coverage      PRD, diagram, README mention per feature
EOF
  exit 0
fi

PROJECT_ROOT="${DIDIO_PROJECT_ROOT:-$PWD}"
CONFIG_FILE="$PROJECT_ROOT/didio.config.json"

if [[ ! -f "$CONFIG_FILE" ]]; then echo "[kilo] didio.config.json not found" >&2; exit 2; fi

kilo_enabled="$(python3 -c "
import json, sys
try:
    with open(sys.argv[1], 'r') as f: d = json.load(f)
    print(str(d.get('meta_agents',{}).get('blackhawk_kilo',{}).get('enabled',False)).lower())
except: print('false')
" "$CONFIG_FILE" 2>/dev/null || echo "false")"

if [[ "$kilo_enabled" != "true" ]]; then echo "[kilo] Kilo is disabled" >&2; exit 2; fi
if ! command -v python3 &>/dev/null; then echo "[kilo] python3 not found" >&2; exit 2; fi

DRY_RUN=0; JSON_OUT=0
for arg in "$@"; do
  case "$arg" in
    --dry-run) DRY_RUN=1 ;; --json) JSON_OUT=1 ;; --once) ;;
  esac
done

case "$SUBCMD" in
  scan)
    if [[ $DRY_RUN -eq 1 ]]; then kilo_scan_all --dry-run
    else kilo_scan_all; fi
    ;;
  changelog)
    kilo_generate_changelog
    ;;
  api-docs)
    kilo_generate_api_reference
    ;;
  freshness)
    _kilo_scan_freshness
    echo "[kilo] Freshness: $_KILO_FRESHNESS_STATUS"
    if [[ $JSON_OUT -eq 1 ]]; then
      echo "$_KILO_FRESHNESS_FINDINGS"
    else
      python3 -c "
import json, sys
findings = json.loads(sys.argv[1])
for f in findings:
    sev = f.get('severity','info').upper()
    print(f'  [{sev}] {f.get(\"detail\",\"\")}')
if not findings:
    print('  No freshness issues found.')
" "$_KILO_FRESHNESS_FINDINGS"
    fi
    ;;
  *)
    echo "[kilo] Unknown subcommand: $SUBCMD. Try 'didio kilo --help'." >&2
    exit 1
    ;;
esac
