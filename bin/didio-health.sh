#!/usr/bin/env bash
# didio-health.sh -- Oscar system health dashboard CLI.
set -euo pipefail

DIDIO_HOME="${DIDIO_HOME:-$HOME/.claude-didio-config}"

_resolve_lib() {
  local name="$1"
  if [[ -f "$PWD/$name" ]]; then echo "$PWD/$name"
  elif [[ -f "$DIDIO_HOME/$name" ]]; then echo "$DIDIO_HOME/$name"
  else echo ""; fi
}

CONFIG_LIB="$(_resolve_lib bin/didio-config-lib.sh)"
OSCAR_LIB="$(_resolve_lib lib/oscar-health.sh)"

if [[ -z "$CONFIG_LIB" ]]; then echo "[oscar] config library not found" >&2; exit 2; fi
if [[ -z "$OSCAR_LIB" ]]; then echo "[oscar] health library not found" >&2; exit 2; fi

# shellcheck disable=SC1090
source "$CONFIG_LIB"
# shellcheck disable=SC1090
source "$OSCAR_LIB"

SUBCMD="${1:-summary}"
shift || true

if [[ "$SUBCMD" == "--help" || "$SUBCMD" == "-h" ]]; then
  cat <<'EOF'
USAGE:
  didio health [subcommand] [OPTIONS]

SUBCOMMANDS:
  summary    Show system health summary with colored output (default)
  scan       Run detailed health scanners and write JSON report
  --json     Machine-readable JSON output

OPTIONS:
  --json     Output in JSON format (with summary subcommand)

SCANNERS:
  1. Pipelines       Check pipeline state files for active/stuck/failed
  2. Agents          Check if meta agent configs are enabled
  3. Integrations    Check MCP connector configs (slack/jira/confluence/teams)
  4. Subsystems      Check SLA, telemetry, healing, scheduler, audit
  5. Config          Validate config structure and required keys
EOF
  exit 0
fi

PROJECT_ROOT="${DIDIO_PROJECT_ROOT:-$PWD}"
CONFIG_FILE="$PROJECT_ROOT/didio.config.json"

if [[ ! -f "$CONFIG_FILE" ]]; then echo "[oscar] didio.config.json not found" >&2; exit 2; fi
if ! command -v python3 &>/dev/null; then echo "[oscar] python3 not found" >&2; exit 2; fi

# Check if health is enabled
health_enabled="$(python3 -c "
import json, sys
try:
    with open(sys.argv[1], 'r') as f: d = json.load(f)
    print(str(d.get('health',{}).get('enabled', True)).lower())
except: print('true')
" "$CONFIG_FILE" 2>/dev/null || echo "true")"

if [[ "$health_enabled" != "true" ]]; then echo "[oscar] Health dashboard is disabled" >&2; exit 2; fi

JSON_MODE=0
for arg in "$@"; do
  case "$arg" in
    --json) JSON_MODE=1 ;;
  esac
done

case "$SUBCMD" in
  summary)
    oscar_collect_health
    if [[ $JSON_MODE -eq 1 ]]; then
      oscar_compute_score
    else
      oscar_generate_text
    fi
    ;;
  scan)
    oscar_collect_health
    if [[ $JSON_MODE -eq 1 ]]; then
      oscar_compute_score
    else
      local_report="$(oscar_generate_report)"
      oscar_generate_text
      echo "[oscar] Report written: ${local_report}"
    fi
    ;;
  *)
    echo "[oscar] Unknown subcommand: $SUBCMD. Try 'didio health --help'." >&2
    exit 1
    ;;
esac
