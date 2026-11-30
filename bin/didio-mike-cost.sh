#!/usr/bin/env bash
# didio-mike-cost.sh -- Black Hawk Mike cost optimizer CLI.
set -euo pipefail

DIDIO_HOME="${DIDIO_HOME:-$HOME/.claude-didio-config}"

_resolve_lib() {
  local name="$1"
  if [[ -f "$PWD/$name" ]]; then echo "$PWD/$name"
  elif [[ -f "$DIDIO_HOME/$name" ]]; then echo "$DIDIO_HOME/$name"
  else echo ""; fi
}

CONFIG_LIB="$(_resolve_lib bin/didio-config-lib.sh)"
MIKE_LIB="$(_resolve_lib lib/mike-cost-optimizer.sh)"

if [[ -z "$CONFIG_LIB" ]]; then echo "[mike] config library not found" >&2; exit 2; fi
if [[ -z "$MIKE_LIB" ]]; then echo "[mike] cost optimizer library not found" >&2; exit 2; fi

# shellcheck disable=SC1090
source "$CONFIG_LIB"
# shellcheck disable=SC1090
source "$MIKE_LIB"

SUBCMD="${1:-scan}"
shift || true

if [[ "$SUBCMD" == "--help" || "$SUBCMD" == "-h" ]]; then
  cat <<'EOF'
USAGE:
  didio cost <subcommand> [OPTIONS]

SUBCOMMANDS:
  scan       Run all 4 cost scanners and produce JSON report (default)
  optimize   Generate model optimization plan [--dry-run]
  report     Show human-readable cost analysis report
  savings    Show potential and actual savings

OPTIONS:
  --dry-run      Scan and report but do NOT create War Room cards

SCANNERS:
  1. Usage         Per-role token breakdown from pipeline state files
  2. Savings       Calculate potential savings with model auto-optimization
  3. Complexity    Task complexity scoring (line count + keyword density)
  4. Recommendations  Model downgrade recommendations based on complexity
EOF
  exit 0
fi

PROJECT_ROOT="${DIDIO_PROJECT_ROOT:-$PWD}"
CONFIG_FILE="$PROJECT_ROOT/didio.config.json"

if [[ ! -f "$CONFIG_FILE" ]]; then echo "[mike] didio.config.json not found" >&2; exit 2; fi

mike_enabled="$(python3 -c "
import json, sys
try:
    with open(sys.argv[1], 'r') as f: d = json.load(f)
    co = d.get('cost_optimizer', {})
    print(str(co.get('enabled', False)).lower())
except: print('false')
" "$CONFIG_FILE" 2>/dev/null || echo "false")"

if [[ "$mike_enabled" != "true" ]]; then echo "[mike] Cost optimizer is disabled" >&2; exit 2; fi
if ! command -v python3 &>/dev/null; then echo "[mike] python3 not found" >&2; exit 2; fi

DRY_RUN=0
for arg in "$@"; do
  case "$arg" in
    --dry-run) DRY_RUN=1 ;;
  esac
done

case "$SUBCMD" in
  scan)
    if [[ $DRY_RUN -eq 1 ]]; then mike_scan_all --dry-run
    else mike_scan_all; fi
    ;;
  optimize)
    _mike_scan_complexity
    _mike_scan_recommendations
    echo "[mike] Optimization plan:"
    python3 -c "
import json, sys
recs = json.loads(sys.argv[1])
for f in recs:
    if f.get('type') == 'model_recommendations':
        for r in f.get('recommendations', []):
            print(f'  {r[\"reason\"]}')
    elif f.get('type') == 'no_recommendations':
        print(f'  {f.get(\"detail\",\"\")}')
" "$_MIKE_RECOMMENDATIONS_FINDINGS"
    ;;
  report)
    mike_generate_report
    ;;
  savings)
    _mike_scan_savings
    python3 -c "
import json, sys
findings = json.loads(sys.argv[1])
for f in findings:
    if f.get('type') == 'savings_analysis':
        print(f'Actual cost:      \${f.get(\"actual_cost\", 0):.4f}')
        print(f'Optimized cost:   \${f.get(\"optimized_cost\", 0):.4f}')
        print(f'Potential savings: \${f.get(\"savings\", 0):.4f} ({f.get(\"savings_pct\", 0):.1f}%)')
" "$_MIKE_SAVINGS_FINDINGS"
    ;;
  *)
    echo "[mike] Unknown subcommand: $SUBCMD. Try 'didio cost --help'." >&2
    exit 1
    ;;
esac
