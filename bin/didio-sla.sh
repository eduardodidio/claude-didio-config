#!/usr/bin/env bash
# didio-sla.sh -- SLA Monitor CLI: pipeline time targets + breach alerts.
set -euo pipefail

DIDIO_HOME="${DIDIO_HOME:-$HOME/.claude-didio-config}"

_resolve_lib() {
  local name="$1"
  if [[ -f "$PWD/$name" ]]; then echo "$PWD/$name"
  elif [[ -f "$DIDIO_HOME/$name" ]]; then echo "$DIDIO_HOME/$name"
  else echo ""; fi
}

_sla_native() {
  if command -v cygpath &>/dev/null; then cygpath -m "$1"; else echo "$1"; fi
}

CONFIG_LIB="$(_resolve_lib bin/didio-config-lib.sh)"
SLA_LIB="$(_resolve_lib lib/sla-monitor.sh)"

if [[ -z "$CONFIG_LIB" ]]; then echo "[sla] config library not found" >&2; exit 2; fi
if [[ -z "$SLA_LIB" ]]; then echo "[sla] SLA monitor library not found" >&2; exit 2; fi

# shellcheck disable=SC1090
source "$CONFIG_LIB"
# shellcheck disable=SC1090
source "$SLA_LIB"

SUBCMD="${1:-scan}"
shift || true

if [[ "$SUBCMD" == "--help" || "$SUBCMD" == "-h" ]]; then
  cat <<'EOF'
USAGE:
  didio sla <subcommand> [OPTIONS]

SUBCOMMANDS:
  scan       Run all 4 SLA scanners and produce JSON report (default)
  report     Generate human-readable SLA compliance report
  breaches   Show current SLA breaches
  latency    Show P50/P90/P99 latency metrics per stage

OPTIONS:
  --once         Scan once and exit (default)
  --dry-run      Scan and report but do NOT create War Room cards
  --json         Output raw JSON findings (breaches/latency only)

SCANNERS:
  1. Breaches     Stage durations exceeding SLA targets
  2. Compliance   % of stages within target over time window
  3. Latency      P50/P90/P99 percentile metrics per stage
  4. Targets      Validate SLA targets exist for all pipeline stages
EOF
  exit 0
fi

PROJECT_ROOT="${DIDIO_PROJECT_ROOT:-$PWD}"
CONFIG_FILE="$PROJECT_ROOT/didio.config.json"

if [[ ! -f "$CONFIG_FILE" ]]; then echo "[sla] didio.config.json not found" >&2; exit 2; fi

sla_enabled="$(python3 -c "
import json, sys
try:
    with open(sys.argv[1], 'r') as f: d = json.load(f)
    print(str(d.get('sla',{}).get('enabled',False)).lower())
except: print('false')
" "$(_sla_native "$CONFIG_FILE")" 2>/dev/null || echo "false")"

if [[ "$sla_enabled" != "true" ]]; then echo "[sla] SLA monitor is disabled (sla.enabled=false)" >&2; exit 2; fi
if ! command -v python3 &>/dev/null; then echo "[sla] python3 not found" >&2; exit 2; fi

DRY_RUN=0; JSON_OUT=0
for arg in "$@"; do
  case "$arg" in
    --dry-run) DRY_RUN=1 ;; --json) JSON_OUT=1 ;; --once) ;;
  esac
done

case "$SUBCMD" in
  scan)
    if [[ $DRY_RUN -eq 1 ]]; then sla_scan_all --dry-run
    else sla_scan_all; fi
    ;;
  report)
    sla_generate_compliance_report
    ;;
  breaches)
    _sla_scan_breaches
    if [[ $JSON_OUT -eq 1 ]]; then
      echo "$_SLA_BREACHES_FINDINGS"
    else
      python3 -c "
import json, sys
findings = json.loads(sys.argv[1])
print('=' * 60)
print('  SLA BREACHES')
print('=' * 60)
print()
breaches = [f for f in findings if f.get('type') == 'sla_breach']
warnings = [f for f in findings if f.get('type') == 'sla_warning']
if breaches:
    print(f'CRITICAL BREACHES ({len(breaches)}):')
    for b in breaches:
        print(f'  [BREACH] {b.get(\"detail\",\"\")}')
    print()
if warnings:
    print(f'WARNINGS ({len(warnings)}):')
    for w in warnings:
        print(f'  [WARN] {w.get(\"detail\",\"\")}')
    print()
if not breaches and not warnings:
    print('  No SLA breaches detected.')
    print()
print('=' * 60)
" "$_SLA_BREACHES_FINDINGS"
    fi
    ;;
  latency)
    if [[ $JSON_OUT -eq 1 ]]; then
      _sla_scan_latency
      echo "$_SLA_LATENCY_FINDINGS"
    else
      sla_generate_latency_report
    fi
    ;;
  *)
    echo "[sla] Unknown subcommand: $SUBCMD. Try 'didio sla --help'." >&2
    exit 1
    ;;
esac
