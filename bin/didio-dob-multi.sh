#!/usr/bin/env bash
# didio-dob-multi.sh — Run DOB benchmark across multiple fixtures and produce comparison
# Usage: didio dob-multi --fixtures F46-real,F47-real,F55-real [--k 3]
set -euo pipefail

DIDIO_HOME="${DIDIO_HOME:-$HOME/.claude-didio-config}"

# --- help ---
if [[ "${1:-}" == "--help" || "${1:-}" == "-h" ]]; then
  cat <<'HELP'
USAGE:
  didio dob-multi --fixtures <name1,name2,...> [--k <N>]

FLAGS:
  --fixtures <list>   Comma-separated list of fixture names (without .json)
  --k <N>             Number of runs per fixture (overrides dob.k, default: 3)
  --help, -h          Show this help and exit

OUTPUT:
  Runs dob-run + dob-score for each fixture, then generates a comparison report:
  logs/dob-results/multi-feature-<timestamp>/comparison.json
  Exit 0 on success, exit 1 on any fixture failure.
HELP
  exit 0
fi

# --- read config ---
read_cfg() {
  python3 -c "
import json, sys
try:
    c = json.load(open('didio.config.json'))
    keys = '$1'.split('.')
    v = c
    for k in keys:
        v = v[k]
    print(v)
except Exception:
    print('$2')
" 2>/dev/null
}

K=$(read_cfg "dob.k" "3")
RESULTS_DIR=$(read_cfg "dob.results_dir" "logs/dob-results")

# --- parse args ---
FIXTURES=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --fixtures) FIXTURES="$2"; shift 2 ;;
    --k)        K="$2"; shift 2 ;;
    *)          echo "[dob-multi] Unknown flag: $1" >&2; exit 2 ;;
  esac
done

if [[ -z "$FIXTURES" ]]; then
  echo "[dob-multi] ERROR: --fixtures is required" >&2
  exit 2
fi

# Split fixtures into array
IFS=',' read -ra FIXTURE_LIST <<< "$FIXTURES"

TIMESTAMP=$(date +%Y%m%d-%H%M%S)
MULTI_DIR="$RESULTS_DIR/multi-feature-$TIMESTAMP"
mkdir -p "$MULTI_DIR"

echo "[dob-multi] fixtures=${FIXTURE_LIST[*]} k=$K output=$MULTI_DIR"

# --- locate runner and scorer ---
RUNNER="$DIDIO_HOME/bin/didio-dob-runner.sh"
SCORER="$DIDIO_HOME/bin/didio-dob-scorer.sh"

# Allow local dev fallback
if [[ ! -f "$RUNNER" ]]; then
  SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
  RUNNER="$SCRIPT_DIR/didio-dob-runner.sh"
  SCORER="$SCRIPT_DIR/didio-dob-scorer.sh"
fi

# --- run each fixture ---
declare -a SUMMARY_FILES=()
FAILURES=0

for FIXTURE in "${FIXTURE_LIST[@]}"; do
  echo ""
  echo "[dob-multi] === Running fixture: $FIXTURE (k=$K) ==="

  if ! bash "$RUNNER" --fixture "$FIXTURE" --k "$K"; then
    echo "[dob-multi] ERROR: dob-run failed for $FIXTURE" >&2
    FAILURES=$((FAILURES + 1))
    continue
  fi

  # Find the latest results directory for this fixture
  LATEST_DIR=$(ls -dt "$RESULTS_DIR/$FIXTURE/"* 2>/dev/null | head -1)
  if [[ -z "$LATEST_DIR" || ! -d "$LATEST_DIR" ]]; then
    echo "[dob-multi] ERROR: no results directory found for $FIXTURE" >&2
    FAILURES=$((FAILURES + 1))
    continue
  fi

  echo "[dob-multi] Scoring: $LATEST_DIR"
  if ! bash "$SCORER" "$LATEST_DIR"; then
    echo "[dob-multi] ERROR: dob-score failed for $FIXTURE" >&2
    FAILURES=$((FAILURES + 1))
    continue
  fi

  SUMMARY_FILE="$LATEST_DIR/summary.json"
  if [[ -f "$SUMMARY_FILE" ]]; then
    SUMMARY_FILES+=("$SUMMARY_FILE")
  else
    echo "[dob-multi] ERROR: no summary.json for $FIXTURE" >&2
    FAILURES=$((FAILURES + 1))
  fi
done

if [[ ${#SUMMARY_FILES[@]} -eq 0 ]]; then
  echo "[dob-multi] ERROR: no summaries produced" >&2
  exit 1
fi

# --- generate comparison report ---
echo ""
echo "[dob-multi] Generating comparison report..."

# Build the list of summary file paths for Python
SUMMARY_PATHS=""
for sf in "${SUMMARY_FILES[@]}"; do
  SUMMARY_PATHS="$SUMMARY_PATHS $sf"
done

python3 -c "
import json, sys, math

summary_paths = '$SUMMARY_PATHS'.strip().split()
multi_dir = '$MULTI_DIR'

# Size category mapping
SIZE_CATEGORIES = {
    'F46-real': 'large',
    'F47-real': 'small',
    'F55-real': 'medium',
    'F45-real': 'medium'
}

summaries = []
for sp in summary_paths:
    s = json.load(open(sp))
    s['source_path'] = sp
    s['size_category'] = SIZE_CATEGORIES.get(s.get('fixture', ''), 'unknown')
    summaries.append(s)

# Per-fixture summaries
fixtures = {}
for s in summaries:
    name = s['fixture']
    fixtures[name] = {
        'fixture': name,
        'size_category': s['size_category'],
        'k': s['k'],
        'overall_score': s['overall_score'],
        'overall_max': s['overall_max'],
        'overall_pct': round(s['overall_score'] / s['overall_max'] * 100, 1) if s['overall_max'] > 0 else 0,
        'dimensions': s['dimensions']
    }

# Cross-fixture comparison (per dimension)
all_dims = set()
for s in summaries:
    all_dims.update(s['dimensions'].keys())

cross_comparison = {}
for dim in sorted(all_dims):
    dim_data = {}
    for s in summaries:
        name = s['fixture']
        if dim in s['dimensions']:
            dim_data[name] = {
                'mean': s['dimensions'][dim]['mean'],
                'stddev': s['dimensions'][dim]['stddev']
            }
    cross_comparison[dim] = dim_data

# Size category analysis
size_groups = {}
for s in summaries:
    cat = s['size_category']
    if cat not in size_groups:
        size_groups[cat] = []
    size_groups[cat].append({
        'fixture': s['fixture'],
        'overall_score': s['overall_score'],
        'overall_pct': round(s['overall_score'] / s['overall_max'] * 100, 1) if s['overall_max'] > 0 else 0
    })

# Sort by size for display
size_order = {'small': 0, 'medium': 1, 'large': 2, 'unknown': 3}
sorted_sizes = sorted(size_groups.items(), key=lambda x: size_order.get(x[0], 99))

comparison = {
    'timestamp': '$TIMESTAMP',
    'k': int('$K'),
    'fixture_count': len(summaries),
    'fixtures': fixtures,
    'cross_comparison': cross_comparison,
    'size_category_analysis': dict(sorted_sizes),
    'summary_paths': summary_paths
}

out_path = multi_dir + '/comparison.json'
with open(out_path, 'w') as f:
    json.dump(comparison, f, indent=2)

print(f'[dob-multi] comparison written to {out_path}')
print()
print('=== Multi-Feature DOB Comparison ===')
for name, data in sorted(fixtures.items(), key=lambda x: size_order.get(x[1]['size_category'], 99)):
    print(f'  {name} ({data[\"size_category\"]}): {data[\"overall_score\"]}/{data[\"overall_max\"]} ({data[\"overall_pct\"]}%)')
print()
"

if [[ $FAILURES -gt 0 ]]; then
  echo "[dob-multi] WARNING: $FAILURES fixture(s) had errors" >&2
fi

echo "[dob-multi] done: comparison at $MULTI_DIR/comparison.json"
exit $FAILURES
