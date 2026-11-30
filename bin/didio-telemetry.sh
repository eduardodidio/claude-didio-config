#!/usr/bin/env bash
# didio-telemetry.sh -- Agent telemetry tracing CLI.
set -euo pipefail

DIDIO_HOME="${DIDIO_HOME:-$HOME/.claude-didio-config}"

_resolve_lib() {
  local name="$1"
  if [[ -f "$PWD/$name" ]]; then echo "$PWD/$name"
  elif [[ -f "$DIDIO_HOME/$name" ]]; then echo "$DIDIO_HOME/$name"
  else echo ""; fi
}

CONFIG_LIB="$(_resolve_lib bin/didio-config-lib.sh)"
TELEMETRY_LIB="$(_resolve_lib lib/telemetry.sh)"

if [[ -z "$CONFIG_LIB" ]]; then echo "[telemetry] config library not found" >&2; exit 2; fi
if [[ -z "$TELEMETRY_LIB" ]]; then echo "[telemetry] telemetry library not found" >&2; exit 2; fi

# shellcheck disable=SC1090
source "$CONFIG_LIB"
# shellcheck disable=SC1090
source "$TELEMETRY_LIB"

SUBCMD="${1:-scan}"
shift || true

if [[ "$SUBCMD" == "--help" || "$SUBCMD" == "-h" ]]; then
  cat <<'EOF'
USAGE:
  didio telemetry <subcommand> [OPTIONS]

SUBCOMMANDS:
  scan              Run all telemetry scanners and report (default)
  trace <id>        Show full trace details as JSON
  waterfall <id>    Show text-based waterfall timeline
  stats             Show telemetry statistics

SCANNERS:
  1. Trace Stats       Total traces, spans, avg spans/trace
  2. Latency           P50/P90/P99 per span type
  3. Errors            Failed spans report
  4. Critical Path     Longest path in each trace
EOF
  exit 0
fi

PROJECT_ROOT="${DIDIO_PROJECT_ROOT:-$PWD}"
CONFIG_FILE="$PROJECT_ROOT/didio.config.json"

if [[ ! -f "$CONFIG_FILE" ]]; then echo "[telemetry] didio.config.json not found" >&2; exit 2; fi

tel_enabled="$(python3 -c "
import json, sys
try:
    with open(sys.argv[1], 'r') as f: d = json.load(f)
    print(str(d.get('telemetry',{}).get('enabled',False)).lower())
except: print('false')
" "$CONFIG_FILE" 2>/dev/null || echo "false")"

if [[ "$tel_enabled" != "true" ]]; then echo "[telemetry] Telemetry is disabled" >&2; exit 2; fi
if ! command -v python3 &>/dev/null; then echo "[telemetry] python3 not found" >&2; exit 2; fi

case "$SUBCMD" in
  scan)
    telemetry_scan_all
    ;;
  trace)
    TRACE_ID="${1:?trace ID required}"
    telemetry_get_trace "$TRACE_ID"
    ;;
  waterfall)
    TRACE_ID="${1:?trace ID required}"
    telemetry_generate_waterfall "$TRACE_ID"
    ;;
  stats)
    _telemetry_scan_traces
    _telemetry_scan_latency
    echo "[telemetry] Trace Stats:"
    echo "$_TEL_TRACES_FINDINGS" | python3 -c "
import json, sys
findings = json.load(sys.stdin)
for f in findings:
    print(f'  {f.get(\"detail\",\"\")}')
"
    echo "[telemetry] Latency:"
    echo "$_TEL_LATENCY_FINDINGS" | python3 -c "
import json, sys
findings = json.load(sys.stdin)
for f in findings:
    print(f'  {f.get(\"detail\",\"\")}')
"
    ;;
  *)
    echo "[telemetry] Unknown subcommand: $SUBCMD. Try 'didio telemetry --help'." >&2
    exit 1
    ;;
esac
