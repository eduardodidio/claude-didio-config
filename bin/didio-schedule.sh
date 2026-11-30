#!/usr/bin/env bash
# didio-schedule.sh -- Predictive Scheduler CLI (F87).
set -euo pipefail

DIDIO_HOME="${DIDIO_HOME:-$HOME/.claude-didio-config}"

_resolve_lib() {
  local name="$1"
  if [[ -f "$PWD/$name" ]]; then echo "$PWD/$name"
  elif [[ -f "$DIDIO_HOME/$name" ]]; then echo "$DIDIO_HOME/$name"
  else echo ""; fi
}

CONFIG_LIB="$(_resolve_lib bin/didio-config-lib.sh)"
PRED_LIB="$(_resolve_lib lib/predictive-scheduler.sh)"

if [[ -z "$CONFIG_LIB" ]]; then echo "[schedule] config library not found" >&2; exit 2; fi
if [[ -z "$PRED_LIB" ]]; then echo "[schedule] predictive-scheduler library not found" >&2; exit 2; fi

# shellcheck disable=SC1090
source "$CONFIG_LIB"
# shellcheck disable=SC1090
source "$PRED_LIB"

SUBCMD="${1:-scan}"
shift || true

if [[ "$SUBCMD" == "--help" || "$SUBCMD" == "-h" ]]; then
  cat <<'EOF'
USAGE:
  didio schedule <subcommand> [OPTIONS]

SUBCOMMANDS:
  scan        Run all 4 predictive scanners and produce JSON report (default)
  plan        Create predicted schedule from backlog
  calendar    Show day-by-day calendar view
  conflicts   Detect scheduling conflicts
  accuracy    Show prediction accuracy metrics

OPTIONS:
  --dry-run      Scan and report but do NOT create War Room cards
  --json         Output raw JSON (for plan, conflicts, accuracy)
EOF
  exit 0
fi

PROJECT_ROOT="${DIDIO_PROJECT_ROOT:-$PWD}"
CONFIG_FILE="$PROJECT_ROOT/didio.config.json"

if [[ ! -f "$CONFIG_FILE" ]]; then echo "[schedule] didio.config.json not found" >&2; exit 2; fi
if ! command -v python3 &>/dev/null; then echo "[schedule] python3 not found" >&2; exit 2; fi

DRY_RUN=0; JSON_OUT=0
for arg in "$@"; do
  case "$arg" in
    --dry-run) DRY_RUN=1 ;; --json) JSON_OUT=1 ;;
  esac
done

case "$SUBCMD" in
  scan)
    if [[ $DRY_RUN -eq 1 ]]; then pred_scan_all --dry-run
    else pred_scan_all; fi
    ;;
  plan)
    result="$(pred_plan_schedule)"
    if [[ $JSON_OUT -eq 1 ]]; then
      echo "$result"
    else
      total="$(echo "$result" | python3 -c "import json,sys; d=json.load(sys.stdin); print(d.get('summary',{}).get('total_features',0))" 2>/dev/null || echo "0")"
      echo "[schedule] Created predicted schedule with $total features"
      echo "[schedule] File: $PROJECT_ROOT/logs/agents/predicted-schedule.json"
    fi
    ;;
  calendar)
    pred_generate_calendar_view
    ;;
  conflicts)
    result="$(pred_detect_conflicts)"
    if [[ $JSON_OUT -eq 1 ]]; then
      echo "$result"
    else
      total="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin).get('total',0))" 2>/dev/null || echo "0")"
      if [[ "$total" -gt 0 ]]; then
        echo "[schedule] $total conflict(s) detected:"
        echo "$result" | python3 -c "
import json, sys
data = json.load(sys.stdin)
for c in data.get('conflicts', []):
    sev = c.get('severity', 'info').upper()
    print(f'  [{sev}] {c.get(\"detail\",\"\")}')
" 2>/dev/null
      else
        echo "[schedule] No conflicts detected"
      fi
    fi
    ;;
  accuracy)
    result="$(pred_compare_actual)"
    if [[ $JSON_OUT -eq 1 ]]; then
      echo "$result"
    else
      echo "$result" | python3 -c "
import json, sys
data = json.load(sys.stdin)
comparisons = data.get('comparisons', [])
accuracy = data.get('accuracy', {})
print('=' * 60)
print('  PREDICTION ACCURACY REPORT')
print('=' * 60)
print()
if not comparisons:
    print('  No completed features to compare against.')
else:
    print(f'  Mean Absolute Error: {accuracy.get(\"mean_absolute_error_minutes\",0):.1f} minutes')
    print(f'  Within target ({accuracy.get(\"target_pct\",20)}%): {accuracy.get(\"within_target_pct\",0):.0f}%')
    print(f'  Compared: {accuracy.get(\"total_compared\",0)} features')
    print(f'  Over-estimated: {accuracy.get(\"over_estimated\",0)}')
    print(f'  Under-estimated: {accuracy.get(\"under_estimated\",0)}')
    print()
    for c in comparisons:
        d = c.get('direction', '?')
        sym = '+' if d == 'under' else '-' if d == 'over' else '='
        print(f'  {c[\"feature_id\"]:10} predicted={c[\"predicted_minutes\"]:6.0f}min actual={c[\"actual_minutes\"]:6.1f}min error={sym}{c[\"abs_error_minutes\"]:5.1f}min ({c[\"pct_error\"]:4.1f}%)')
print()
print('=' * 60)
" 2>/dev/null
    fi
    ;;
  *)
    echo "[schedule] Unknown subcommand: $SUBCMD. Try 'didio schedule --help'." >&2
    exit 1
    ;;
esac
