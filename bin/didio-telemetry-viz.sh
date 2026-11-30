#!/usr/bin/env bash
# didio-telemetry-viz.sh -- Telemetry flame chart visualization CLI.
set -euo pipefail

DIDIO_HOME="${DIDIO_HOME:-$HOME/.claude-didio-config}"

_resolve_lib() {
  local name="$1"
  if [[ -f "$PWD/$name" ]]; then echo "$PWD/$name"
  elif [[ -f "$DIDIO_HOME/$name" ]]; then echo "$DIDIO_HOME/$name"
  else echo ""; fi
}

CONFIG_LIB="$(_resolve_lib bin/didio-config-lib.sh)"
VIZ_LIB="$(_resolve_lib lib/telemetry-viz.sh)"
TELEMETRY_LIB="$(_resolve_lib lib/telemetry.sh)"

if [[ -z "$CONFIG_LIB" ]]; then echo "[viz] config library not found" >&2; exit 2; fi
if [[ -z "$VIZ_LIB" ]]; then echo "[viz] telemetry-viz library not found" >&2; exit 2; fi

# shellcheck disable=SC1090
source "$CONFIG_LIB"
# shellcheck disable=SC1090
if [[ -n "$TELEMETRY_LIB" ]]; then source "$TELEMETRY_LIB"; fi
# shellcheck disable=SC1090
source "$VIZ_LIB"

SUBCMD="${1:-viz}"
shift || true

if [[ "$SUBCMD" == "--help" || "$SUBCMD" == "-h" ]]; then
  cat <<'EOF'
USAGE:
  didio telemetry viz <trace_id>    Generate flame chart HTML
  didio telemetry list              List available traces
  didio telemetry summary           Show trace summary stats
  didio lima scan                   Run Lima observability scanners

SUBCOMMANDS:
  viz <id>    Generate self-contained HTML flame chart for a trace
  list        List all traces as JSON array
  summary     Show summary stats across all traces
  scan        Run all Lima scanners (trace inventory, slow spans, error rate, depth)

OPTIONS:
  --threshold <ms>  Set slow span threshold in ms (default: 5000)
EOF
  exit 0
fi

PROJECT_ROOT="${DIDIO_PROJECT_ROOT:-$PWD}"
CONFIG_FILE="$PROJECT_ROOT/didio.config.json"

if [[ ! -f "$CONFIG_FILE" ]]; then echo "[viz] didio.config.json not found" >&2; exit 2; fi

tel_enabled="$(python3 -c "
import json, sys
try:
    with open(sys.argv[1], 'r') as f: d = json.load(f)
    print(str(d.get('telemetry',{}).get('enabled',False)).lower())
except: print('false')
" "$CONFIG_FILE" 2>/dev/null || echo "false")"

if [[ "$tel_enabled" != "true" ]]; then echo "[viz] Telemetry is disabled" >&2; exit 2; fi
if ! command -v python3 &>/dev/null; then echo "[viz] python3 not found" >&2; exit 2; fi

# Parse threshold from args
for arg in "$@"; do
  case "$arg" in
    --threshold)
      shift
      _LIMA_SLOW_SPAN_THRESHOLD_MS="${1:-5000}"
      shift || true
      ;;
  esac
done

case "$SUBCMD" in
  viz)
    TRACE_ID="${1:?trace ID required}"
    telemetry_viz_generate "$TRACE_ID"
    ;;
  list)
    telemetry_viz_list
    ;;
  summary)
    telemetry_viz_summary
    ;;
  scan)
    lima_scan_all
    ;;
  *)
    echo "[viz] Unknown subcommand: $SUBCMD. Try 'didio telemetry viz --help'." >&2
    exit 1
    ;;
esac
