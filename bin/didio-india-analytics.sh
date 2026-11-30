#!/usr/bin/env bash
# didio-india-analytics.sh -- Black Hawk India analytics scanner CLI.
set -euo pipefail

DIDIO_HOME="${DIDIO_HOME:-$HOME/.claude-didio-config}"

_resolve_lib() {
  local name="$1"
  if [[ -f "$PWD/$name" ]]; then echo "$PWD/$name"
  elif [[ -f "$DIDIO_HOME/$name" ]]; then echo "$DIDIO_HOME/$name"
  else echo ""; fi
}

CONFIG_LIB="$(_resolve_lib bin/didio-config-lib.sh)"
INDIA_LIB="$(_resolve_lib lib/india-analytics.sh)"

if [[ -z "$CONFIG_LIB" ]]; then echo "[india] config library not found" >&2; exit 2; fi
if [[ -z "$INDIA_LIB" ]]; then echo "[india] analytics library not found" >&2; exit 2; fi

# shellcheck disable=SC1090
source "$CONFIG_LIB"
# shellcheck disable=SC1090
source "$INDIA_LIB"

SUBCMD="${1:-scan}"
shift || true

if [[ "$SUBCMD" == "--help" || "$SUBCMD" == "-h" ]]; then
  cat <<'EOF'
USAGE:
  didio india <subcommand> [OPTIONS]

SUBCOMMANDS:
  scan         Run all 4 scanners and produce JSON report (default)
  forecast     Generate human-readable velocity forecast report
  bottlenecks  Generate bottleneck analysis report
  trends       Generate trend analysis (runs trend scanner only)

OPTIONS:
  --once         Scan once and exit (default)
  --dry-run      Scan and report but do NOT create War Room cards
  --json         Output raw JSON findings to stdout

SCANNERS:
  1. Velocity      Features/week over rolling windows (7d, 14d, 30d)
  2. Bottlenecks   Stage duration ranking and bottleneck detection
  3. Trends        Cycle time and throughput linear regression
  4. Forecast      Sprint completion projection from velocity + backlog
EOF
  exit 0
fi

PROJECT_ROOT="${DIDIO_PROJECT_ROOT:-$PWD}"
CONFIG_FILE="$PROJECT_ROOT/didio.config.json"

if [[ ! -f "$CONFIG_FILE" ]]; then echo "[india] didio.config.json not found" >&2; exit 2; fi

india_enabled="$(python3 -c "
import json, sys
try:
    with open(sys.argv[1], 'r') as f: d = json.load(f)
    print(str(d.get('meta_agents',{}).get('blackhawk_india',{}).get('enabled',False)).lower())
except: print('false')
" "$CONFIG_FILE" 2>/dev/null || echo "false")"

if [[ "$india_enabled" != "true" ]]; then echo "[india] India is disabled" >&2; exit 2; fi
if ! command -v python3 &>/dev/null; then echo "[india] python3 not found" >&2; exit 2; fi

DRY_RUN=0; JSON_OUT=0
for arg in "$@"; do
  case "$arg" in
    --dry-run) DRY_RUN=1 ;; --json) JSON_OUT=1 ;; --once) ;;
  esac
done

case "$SUBCMD" in
  scan)
    if [[ $DRY_RUN -eq 1 ]]; then india_scan_all --dry-run
    else india_scan_all; fi
    ;;
  forecast)
    india_generate_forecast
    ;;
  bottlenecks)
    india_generate_bottleneck_report
    ;;
  trends)
    _india_scan_trends
    if [[ $JSON_OUT -eq 1 ]]; then
      echo "$_INDIA_TREND_FINDINGS"
    else
      python3 -c "
import json, sys
findings = json.loads(sys.argv[1])
print('=' * 60)
print('  TREND ANALYSIS')
print('=' * 60)
print()
for f in findings:
    print(f'  {f.get(\"type\",\"?\")}: {f.get(\"detail\",\"\")}')
    print()
print('=' * 60)
" "$_INDIA_TREND_FINDINGS"
    fi
    ;;
  *)
    echo "[india] Unknown subcommand: $SUBCMD. Try 'didio india --help'." >&2
    exit 1
    ;;
esac
