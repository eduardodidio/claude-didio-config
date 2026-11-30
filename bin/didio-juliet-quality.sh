#!/usr/bin/env bash
# didio-juliet-quality.sh -- Black Hawk Juliet quality intelligence scanner CLI.
set -euo pipefail

DIDIO_HOME="${DIDIO_HOME:-$HOME/.claude-didio-config}"

_resolve_lib() {
  local name="$1"
  if [[ -f "$PWD/$name" ]]; then echo "$PWD/$name"
  elif [[ -f "$DIDIO_HOME/$name" ]]; then echo "$DIDIO_HOME/$name"
  else echo ""; fi
}

CONFIG_LIB="$(_resolve_lib bin/didio-config-lib.sh)"
JULIET_LIB="$(_resolve_lib lib/juliet-quality.sh)"

if [[ -z "$CONFIG_LIB" ]]; then echo "[juliet] config library not found" >&2; exit 2; fi
if [[ -z "$JULIET_LIB" ]]; then echo "[juliet] quality library not found" >&2; exit 2; fi

# shellcheck disable=SC1090
source "$CONFIG_LIB"
# shellcheck disable=SC1090
source "$JULIET_LIB"

SUBCMD="${1:-scan}"
shift || true

if [[ "$SUBCMD" == "--help" || "$SUBCMD" == "-h" ]]; then
  cat <<'EOF'
USAGE:
  didio juliet <subcommand> [OPTIONS]

SUBCOMMANDS:
  scan       Run all 4 scanners and produce JSON report (default)
  coverage   Generate human-readable test coverage report
  gates      Check quality gates (exit 1 if any gate fails)
  predict    Generate regression prediction report

OPTIONS:
  --once         Scan once and exit (default)
  --dry-run      Scan and report but do NOT create War Room cards
  --json         Output JSON instead of human-readable

SCANNERS:
  1. Coverage Analysis      Test-to-source module mapping
  2. Flaky Test Detection   Inconsistent test results across runs
  3. Quality Gates          Threshold checks (coverage, flaky rate, cycle time, test count)
  4. Regression Prediction  Changed modules at risk of regression
EOF
  exit 0
fi

PROJECT_ROOT="${DIDIO_PROJECT_ROOT:-$PWD}"
CONFIG_FILE="$PROJECT_ROOT/didio.config.json"

if [[ ! -f "$CONFIG_FILE" ]]; then echo "[juliet] didio.config.json not found" >&2; exit 2; fi

juliet_enabled="$(python3 -c "
import json, sys
try:
    with open(sys.argv[1], 'r') as f: d = json.load(f)
    print(str(d.get('meta_agents',{}).get('blackhawk_juliet',{}).get('enabled',False)).lower())
except: print('false')
" "$CONFIG_FILE" 2>/dev/null || echo "false")"

if [[ "$juliet_enabled" != "true" ]]; then echo "[juliet] Juliet is disabled" >&2; exit 2; fi
if ! command -v python3 &>/dev/null; then echo "[juliet] python3 not found" >&2; exit 2; fi

DRY_RUN=0; JSON_OUT=0
for arg in "$@"; do
  case "$arg" in
    --dry-run) DRY_RUN=1 ;; --json) JSON_OUT=1 ;; --once) ;;
  esac
done

INTERVAL="$(python3 -c "
import json, sys
try:
    with open(sys.argv[1], 'r') as f: d = json.load(f)
    print(d.get('meta_agents',{}).get('blackhawk_juliet',{}).get('monitoring_interval_minutes',30))
except: print(30)
" "$CONFIG_FILE" 2>/dev/null || echo "30")"

case "$SUBCMD" in
  scan)
    if [[ $DRY_RUN -eq 1 ]]; then juliet_scan_all --dry-run
    else juliet_scan_all; fi
    ;;
  coverage)
    juliet_generate_coverage_report
    ;;
  gates)
    _juliet_scan_gates
    # Exit 1 if any gate failed
    gate_failed="$(echo "$_JULIET_GATES_FINDINGS" | python3 -c "
import json,sys
findings = json.load(sys.stdin)
failed = [f for f in findings if f.get('type') == 'gate_failure']
print('yes' if failed else 'no')
" 2>/dev/null || echo "no")"
    juliet_generate_gates_report
    if [[ "$gate_failed" == "yes" ]]; then
      exit 1
    fi
    ;;
  predict)
    _juliet_scan_regression
    python3 -c "
import json, sys

findings = json.loads(sys.argv[1])

print('=' * 60)
print('  REGRESSION PREDICTION')
print('=' * 60)
print()

for f in findings:
    if f.get('type') == 'regression_risks':
        risks = f.get('risks', [])
        print(f'{len(risks)} regression risk(s) detected:')
        print()
        for r in risks:
            print(f'  [{r.get(\"type\",\"?\").upper()}] {r.get(\"detail\",\"\")}')
            if r.get('files'):
                for fl in r['files'][:3]:
                    print(f'    -> {fl}')
        print()
    elif f.get('type') == 'no_regression_risk':
        print(f'  {f.get(\"detail\",\"No risks detected\")}')
        print()
    elif f.get('type') == 'no_change_data':
        print(f'  {f.get(\"detail\",\"No data available\")}')
        print()

print('=' * 60)
" "$_JULIET_REGRESSION_FINDINGS"
    ;;
  *)
    echo "[juliet] Unknown subcommand: $SUBCMD. Try 'didio juliet --help'." >&2
    exit 1
    ;;
esac
