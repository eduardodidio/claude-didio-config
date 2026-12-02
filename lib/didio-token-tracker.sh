#!/usr/bin/env bash
# didio-token-tracker.sh — Aggregate token usage per feature/role/task
# Usage: didio-token-tracker.sh <feature-id> | --all | --compare <F1> <F2>
#        didio-token-tracker.sh F42
#        didio-token-tracker.sh F42 --json
#        didio-token-tracker.sh --all
#        didio-token-tracker.sh --compare F42 F43
set -euo pipefail

LOGS_DIR="${PROJECT_ROOT:-$(pwd)}/logs/agents"
OUTPUT_MODE="table"
FEATURE_ID=""
COMPARE_A=""
COMPARE_B=""
ALL_MODE=0

# --- Argument parsing ---
while [[ $# -gt 0 ]]; do
  case "$1" in
    --json)    OUTPUT_MODE="json"; shift ;;
    --all)     ALL_MODE=1; shift ;;
    --compare)
      shift
      COMPARE_A="${1:-}"
      COMPARE_B="${2:-}"
      if [[ -z "$COMPARE_A" || -z "$COMPARE_B" ]]; then
        echo "ERROR: --compare requires two feature IDs (e.g., --compare F42 F43)" >&2
        exit 1
      fi
      shift 2
      ;;
    -h|--help)
      echo "Usage: didio token-report <feature-id> [--json]"
      echo "       didio token-report --all [--json]"
      echo "       didio token-report --compare <F1> <F2> [--json]"
      echo ""
      echo "Aggregate token usage per feature from agent meta.json logs."
      exit 0
      ;;
    *)
      if [[ -z "$FEATURE_ID" ]]; then
        FEATURE_ID="$1"
      else
        echo "ERROR: unexpected argument '$1'" >&2
        exit 1
      fi
      shift
      ;;
  esac
done

# Validate args
if [[ "$ALL_MODE" == "0" && -z "$FEATURE_ID" && -z "$COMPARE_A" ]]; then
  echo "ERROR: provide a feature ID, --all, or --compare <F1> <F2>" >&2
  echo "Run 'didio token-report --help' for usage." >&2
  exit 1
fi

# --- Helper: compute LOC for a feature from git ---
compute_loc() {
  local fid="$1"
  local commit_hash
  commit_hash=$(git log --oneline --all 2>/dev/null | grep -i "$fid" | head -1 | awk '{print $1}')
  if [[ -z "$commit_hash" ]]; then
    echo "0"
    return
  fi
  local loc
  loc=$(git diff --stat "${commit_hash}^..${commit_hash}" 2>/dev/null | tail -1 | grep -oE '[0-9]+ insertion' | grep -oE '[0-9]+' || echo "0")
  echo "${loc:-0}"
}

# --- Main aggregation via python3 ---
aggregate_feature() {
  local fid="$1"
  local loc
  loc=$(compute_loc "$fid")

  local meta_files
  meta_files=$(ls "$LOGS_DIR"/${fid}-*.meta.json 2>/dev/null || true)

  if [[ -z "$meta_files" ]]; then
    # Return minimal JSON for no-data case
    python3 -c "
import json, sys
fid = sys.argv[1]
loc = int(sys.argv[2])
result = {
    'feature': fid,
    'total_prompt_bytes': 0,
    'by_role': {},
    'spawns_by_role': {},
    'cache_hits': 0,
    'cache_misses': 0,
    'total_spawns': 0,
    'loc': loc,
    'loc_note': 'no commit found' if loc == 0 else '',
    'tokens_per_loc': 0,
    'meta_files_found': 0
}
print(json.dumps(result))
" "$fid" "$loc"
    return
  fi

  # shellcheck disable=SC2086
  python3 -c "
import json, sys, glob, os

fid = sys.argv[1]
loc = int(sys.argv[2])
logs_dir = sys.argv[3]

pattern = os.path.join(logs_dir, fid + '-*.meta.json')
files = sorted(glob.glob(pattern))

total_bytes = 0
by_role = {}
spawns_by_role = {}
cache_hits = 0
cache_misses = 0

for fp in files:
    try:
        with open(fp) as f:
            meta = json.load(f)
    except (json.JSONDecodeError, OSError):
        continue

    role = meta.get('role', 'unknown')
    pb = meta.get('prompt_bytes', 0)
    total_bytes += pb
    by_role[role] = by_role.get(role, 0) + pb
    spawns_by_role[role] = spawns_by_role.get(role, 0) + 1

    cached = meta.get('prompt_cached')
    if cached is not None:
        if cached:
            cache_hits += 1
        else:
            cache_misses += 1

total_spawns = sum(spawns_by_role.values())
tpl = round(total_bytes / loc, 1) if loc > 0 else 0

result = {
    'feature': fid,
    'total_prompt_bytes': total_bytes,
    'by_role': by_role,
    'spawns_by_role': spawns_by_role,
    'cache_hits': cache_hits,
    'cache_misses': cache_misses,
    'total_spawns': total_spawns,
    'loc': loc,
    'loc_note': 'no commit found' if loc == 0 else '',
    'tokens_per_loc': tpl,
    'meta_files_found': len(files)
}
print(json.dumps(result))
" "$fid" "$loc" "$LOGS_DIR"
}

# --- Discover all feature IDs from meta files ---
discover_features() {
  ls "$LOGS_DIR"/*.meta.json 2>/dev/null \
    | sed 's|.*/||' \
    | grep -oE '^F[0-9]+' \
    | sort -t'F' -k1,1n -u
}

# --- Render a single feature as a table ---
render_table() {
  local json_data="$1"
  python3 -c "
import json, sys

d = json.loads(sys.argv[1])
fid = d['feature']
print(f\"Token Report: {fid}\")
print('=' * 60)
print(f\"  Meta files scanned : {d['meta_files_found']}\")
print(f\"  Total prompt bytes : {d['total_prompt_bytes']:,}\")
print(f\"  Total spawns       : {d['total_spawns']}\")
print()

roles = d.get('spawns_by_role', {})
by_role = d.get('by_role', {})
if roles:
    print(f\"  {'ROLE':<14} {'SPAWNS':>8} {'PROMPT BYTES':>14}\")
    print(f\"  {'-'*14} {'-'*8} {'-'*14}\")
    for r in sorted(roles.keys()):
        print(f\"  {r:<14} {roles[r]:>8} {by_role.get(r,0):>14,}\")
    print()

ch = d.get('cache_hits', 0)
cm = d.get('cache_misses', 0)
if ch + cm > 0:
    print(f\"  Cache hits   : {ch}\")
    print(f\"  Cache misses : {cm}\")
    print()

loc = d['loc']
note = d.get('loc_note', '')
loc_str = f\"{loc:,}\" + (f\" ({note})\" if note else '')
print(f\"  Delivered LOC      : {loc_str}\")
tpl = d['tokens_per_loc']
print(f\"  Tokens/LOC ratio   : {tpl}\")
print()
" "$json_data"
}

# --- Render comparison table ---
render_compare_table() {
  local json_a="$1"
  local json_b="$2"
  python3 -c "
import json, sys

a = json.loads(sys.argv[1])
b = json.loads(sys.argv[2])

fid_a = a['feature']
fid_b = b['feature']

print(f\"Token Comparison: {fid_a} vs {fid_b}\")
print('=' * 70)
print(f\"  {'METRIC':<22} {fid_a:>20} {fid_b:>20}\")
print(f\"  {'-'*22} {'-'*20} {'-'*20}\")

def row(label, va, vb, fmt=','):
    if fmt == ',':
        print(f\"  {label:<22} {va:>20,} {vb:>20,}\")
    else:
        print(f\"  {label:<22} {str(va):>20} {str(vb):>20}\")

row('Meta files', a['meta_files_found'], b['meta_files_found'])
row('Total prompt bytes', a['total_prompt_bytes'], b['total_prompt_bytes'])
row('Total spawns', a['total_spawns'], b['total_spawns'])
row('Cache hits', a['cache_hits'], b['cache_hits'])
row('Cache misses', a['cache_misses'], b['cache_misses'])
row('Delivered LOC', a['loc'], b['loc'])
row('Tokens/LOC', a['tokens_per_loc'], b['tokens_per_loc'], fmt='s')

# Role breakdown
all_roles = sorted(set(list(a.get('spawns_by_role',{}).keys()) + list(b.get('spawns_by_role',{}).keys())))
if all_roles:
    print()
    print(f\"  {'ROLE SPAWNS':<22} {fid_a:>20} {fid_b:>20}\")
    print(f\"  {'-'*22} {'-'*20} {'-'*20}\")
    for r in all_roles:
        sa = a.get('spawns_by_role',{}).get(r, 0)
        sb = b.get('spawns_by_role',{}).get(r, 0)
        row(r, sa, sb)

print()
" "$json_a" "$json_b"
}

# --- Main execution ---

if [[ -n "$COMPARE_A" ]]; then
  # Compare mode
  json_a=$(aggregate_feature "$COMPARE_A")
  json_b=$(aggregate_feature "$COMPARE_B")
  if [[ "$OUTPUT_MODE" == "json" ]]; then
    python3 -c "
import json, sys
a = json.loads(sys.argv[1])
b = json.loads(sys.argv[2])
print(json.dumps({'comparison': [a, b]}, indent=2))
" "$json_a" "$json_b"
  else
    render_compare_table "$json_a" "$json_b"
  fi

elif [[ "$ALL_MODE" == "1" ]]; then
  # All features mode
  features=$(discover_features)
  if [[ -z "$features" ]]; then
    echo "No meta.json files found in $LOGS_DIR" >&2
    exit 0
  fi

  all_json="["
  first=1
  while IFS= read -r fid; do
    result=$(aggregate_feature "$fid")
    if [[ "$first" == "1" ]]; then
      all_json+="$result"
      first=0
    else
      all_json+=",$result"
    fi
  done <<< "$features"
  all_json+="]"

  if [[ "$OUTPUT_MODE" == "json" ]]; then
    echo "$all_json" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin), indent=2))"
  else
    # Summary table
    python3 -c "
import json, sys

data = json.loads(sys.stdin.read())
print('Token Report: All Features')
print('=' * 76)
print(f\"  {'FEATURE':<10} {'FILES':>6} {'SPAWNS':>8} {'PROMPT BYTES':>14} {'LOC':>8} {'TOK/LOC':>10}\")
print(f\"  {'-'*10} {'-'*6} {'-'*8} {'-'*14} {'-'*8} {'-'*10}\")

grand_bytes = 0
grand_spawns = 0
grand_loc = 0
grand_files = 0

for d in data:
    f = d['feature']
    mf = d['meta_files_found']
    sp = d['total_spawns']
    pb = d['total_prompt_bytes']
    loc = d['loc']
    tpl = d['tokens_per_loc']
    note = '*' if d.get('loc_note') else ''
    print(f\"  {f:<10} {mf:>6} {sp:>8} {pb:>14,} {loc:>7}{note} {tpl:>10}\")
    grand_bytes += pb
    grand_spawns += sp
    grand_loc += loc
    grand_files += mf

print(f\"  {'-'*10} {'-'*6} {'-'*8} {'-'*14} {'-'*8} {'-'*10}\")
gtpl = round(grand_bytes / grand_loc, 1) if grand_loc > 0 else 0
print(f\"  {'TOTAL':<10} {grand_files:>6} {grand_spawns:>8} {grand_bytes:>14,} {grand_loc:>8} {gtpl:>10}\")
print()
print('  * = no commit found for LOC calculation')
print()
" <<< "$all_json"
  fi

else
  # Single feature mode
  result=$(aggregate_feature "$FEATURE_ID")
  if [[ "$OUTPUT_MODE" == "json" ]]; then
    echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin), indent=2))"
  else
    render_table "$result"
  fi
fi
