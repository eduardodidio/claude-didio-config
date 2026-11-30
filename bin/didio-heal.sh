#!/usr/bin/env bash
# didio-heal.sh -- Squad Auto-Healing CLI.
set -euo pipefail

DIDIO_HOME="${DIDIO_HOME:-$HOME/.claude-didio-config}"

_resolve_lib() {
  local name="$1"
  if [[ -f "$PWD/$name" ]]; then echo "$PWD/$name"
  elif [[ -f "$DIDIO_HOME/$name" ]]; then echo "$DIDIO_HOME/$name"
  else echo ""; fi
}

CONFIG_LIB="$(_resolve_lib bin/didio-config-lib.sh)"
HEAL_LIB="$(_resolve_lib lib/auto-healing.sh)"

if [[ -z "$CONFIG_LIB" ]]; then echo "[heal] config library not found" >&2; exit 2; fi
if [[ -z "$HEAL_LIB" ]]; then echo "[heal] auto-healing library not found" >&2; exit 2; fi

# shellcheck disable=SC1090
source "$CONFIG_LIB"
# shellcheck disable=SC1090
source "$HEAL_LIB"

SUBCMD="${1:-scan}"
shift || true

if [[ "$SUBCMD" == "--help" || "$SUBCMD" == "-h" ]]; then
  cat <<'EOF'
USAGE:
  didio heal <subcommand> [OPTIONS]

SUBCOMMANDS:
  scan       Detect stuck pipelines and health issues (default)
  heal       Detect + attempt automatic recovery
  status     Show healing status report

OPTIONS:
  --once         Scan once and exit (default)
  --dry-run      Scan and report but do NOT attempt recovery or create cards
  --json         Output JSON report path only

SCANNERS:
  1. Stuck Pipelines    Stale running pipelines, zombie signals, orphan locks
  2. Agent Health       Squad agent report aggregation and critical streaks
  3. Recovery           Safe recovery actions (mark stale, remove locks)
  4. Verification       Re-scan to confirm recovery success
EOF
  exit 0
fi

PROJECT_ROOT="${DIDIO_PROJECT_ROOT:-$PWD}"
CONFIG_FILE="$PROJECT_ROOT/didio.config.json"

if [[ ! -f "$CONFIG_FILE" ]]; then echo "[heal] didio.config.json not found" >&2; exit 2; fi

heal_enabled="$(python3 -c "
import json, sys
try:
    with open(sys.argv[1], 'r') as f: d = json.load(f)
    print(str(d.get('auto_healing',{}).get('enabled',True)).lower())
except: print('true')
" "$CONFIG_FILE" 2>/dev/null || echo "true")"

if [[ "$heal_enabled" != "true" ]]; then echo "[heal] Auto-healing is disabled" >&2; exit 2; fi
if ! command -v python3 &>/dev/null; then echo "[heal] python3 not found" >&2; exit 2; fi

DRY_RUN=0; JSON_OUT=0
for arg in "$@"; do
  case "$arg" in
    --dry-run) DRY_RUN=1 ;; --json) JSON_OUT=1 ;; --once) ;;
  esac
done

case "$SUBCMD" in
  scan)
    if [[ $DRY_RUN -eq 1 ]]; then heal_scan_all --dry-run
    else heal_scan_all; fi
    ;;
  heal)
    if [[ $DRY_RUN -eq 1 ]]; then heal_scan_all --heal --dry-run
    else heal_scan_all --heal; fi
    ;;
  status)
    heal_generate_status_report
    ;;
  *)
    echo "[heal] Unknown subcommand: $SUBCMD. Try 'didio heal --help'." >&2
    exit 1
    ;;
esac
