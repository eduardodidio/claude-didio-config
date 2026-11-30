#!/usr/bin/env bash
# mike-cost-optimizer.sh -- Intelligent cost optimization scanner library.
#
# Source this file (do NOT execute directly):
#   source "$DIDIO_HOME/lib/mike-cost-optimizer.sh"
#
# Scanners:
#   _mike_scan_usage          Per-role token breakdown from pipeline state files
#   _mike_scan_savings        Calculate potential savings with model auto-optimization
#   _mike_scan_complexity     Task complexity scoring (line count + keyword density)
#   _mike_scan_recommendations Model downgrade recommendations based on complexity
#
# Main entry:
#   mike_scan_all [--dry-run]   Run all scanners, write report

[[ -n "${_MIKE_COST_LOADED:-}" ]] && return 0; _MIKE_COST_LOADED=1

# -- Resolve lib dir for didio_filelock --
_MIKE_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export PYTHONPATH="${_MIKE_LIB_DIR}${PYTHONPATH:+:$PYTHONPATH}"

_mike_project_root() {
  if [[ -n "${DIDIO_PROJECT_ROOT:-}" ]]; then echo "$DIDIO_PROJECT_ROOT"
  elif [[ -n "${PROJECT_ROOT:-}" ]]; then echo "$PROJECT_ROOT"
  else echo "$PWD"; fi
}

_mike_native_path() {
  if command -v cygpath &>/dev/null; then cygpath -m "$1"; else echo "$1"; fi
}

# Scanner result variables
_MIKE_USAGE_STATUS="ok";           _MIKE_USAGE_FINDINGS="[]"
_MIKE_SAVINGS_STATUS="ok";         _MIKE_SAVINGS_FINDINGS="[]"
_MIKE_COMPLEXITY_STATUS="ok";      _MIKE_COMPLEXITY_FINDINGS="[]"
_MIKE_RECOMMENDATIONS_STATUS="ok"; _MIKE_RECOMMENDATIONS_FINDINGS="[]"

_mike_now_iso() { date -u +"%Y-%m-%dT%H:%M:%SZ"; }
_mike_timestamp_id() { date -u +"%Y%m%d-%H%M%S"; }

_mike_worst_status() {
  local worst="ok"
  for s in "$@"; do
    case "$s" in
      critical) echo "critical"; return 0 ;;
      warning)  worst="warning" ;;
    esac
  done
  echo "$worst"
}

# ---------------------------------------------------------------------------
# Config reader: cost rates and thresholds
# ---------------------------------------------------------------------------
_mike_read_config() {
  local root; root="$(_mike_project_root)"
  local config_file="$root/didio.config.json"
  local config_py; config_py="$(_mike_native_path "$config_file")"

  if [[ ! -f "$config_file" ]]; then
    # Defaults
    _MIKE_OPUS_RATE="0.015"
    _MIKE_SONNET_RATE="0.003"
    _MIKE_HAIKU_RATE="0.00025"
    _MIKE_THRESHOLD_OPUS="150"
    _MIKE_THRESHOLD_SONNET="50"
    return 0
  fi

  eval "$(python3 -c "
import json, sys
try:
    with open(sys.argv[1], 'r') as f: d = json.load(f)
    co = d.get('cost_optimizer', {})
    rates = co.get('cost_rates', {})
    print(f'_MIKE_OPUS_RATE={rates.get(\"opus\", 0.015)}')
    print(f'_MIKE_SONNET_RATE={rates.get(\"sonnet\", 0.003)}')
    print(f'_MIKE_HAIKU_RATE={rates.get(\"haiku\", 0.00025)}')
    print(f'_MIKE_THRESHOLD_OPUS={co.get(\"complexity_threshold_opus\", 150)}')
    print(f'_MIKE_THRESHOLD_SONNET={co.get(\"complexity_threshold_sonnet\", 50)}')
except Exception:
    print('_MIKE_OPUS_RATE=0.015')
    print('_MIKE_SONNET_RATE=0.003')
    print('_MIKE_HAIKU_RATE=0.00025')
    print('_MIKE_THRESHOLD_OPUS=150')
    print('_MIKE_THRESHOLD_SONNET=50')
" "$config_py" 2>/dev/null)"
}

# ---------------------------------------------------------------------------
# Scanner: Per-role token usage breakdown
# ---------------------------------------------------------------------------
_mike_scan_usage() {
  local root; root="$(_mike_project_root)"
  local root_py; root_py="$(_mike_native_path "$root")"
  local state_dir="$root/logs/agents"
  local state_dir_py; state_dir_py="$(_mike_native_path "$state_dir")"

  _mike_read_config

  local result
  result="$(python3 -c "
import json, glob, sys, os

state_dir = sys.argv[1]
root = sys.argv[2]
findings = []

role_tokens = {}
role_stages = {}

for f in sorted(glob.glob(os.path.join(state_dir, 'pipeline-*.state.json'))):
    try:
        with open(f, 'r') as fh:
            d = json.load(fh)
    except Exception:
        continue

    feature = d.get('feature', os.path.basename(f))
    stages = d.get('stages', {})

    for stage_name, stage_data in stages.items():
        if not isinstance(stage_data, dict):
            continue
        tokens = stage_data.get('token_count', 0)
        duration = stage_data.get('duration_seconds', 0)
        model = stage_data.get('model', 'unknown')

        role = stage_name.lower()
        if role not in role_tokens:
            role_tokens[role] = 0
            role_stages[role] = []
        role_tokens[role] += tokens
        role_stages[role].append({
            'feature': feature,
            'tokens': tokens,
            'duration': duration,
            'model': model
        })

if role_tokens:
    total = sum(role_tokens.values())
    breakdown = []
    for role, tokens in sorted(role_tokens.items(), key=lambda x: -x[1]):
        pct = (tokens / total * 100) if total > 0 else 0
        breakdown.append({
            'role': role,
            'tokens': tokens,
            'percentage': round(pct, 1),
            'stages': len(role_stages[role])
        })

    findings.append({
        'type': 'usage_breakdown',
        'detail': f'Total tokens: {total} across {len(role_tokens)} roles',
        'severity': 'info',
        'total_tokens': total,
        'by_role': breakdown
    })

    # Warn if any role uses >50% of total
    for b in breakdown:
        if b['percentage'] > 50:
            findings.append({
                'type': 'usage_hotspot',
                'detail': f'Role {b[\"role\"]} uses {b[\"percentage\"]}% of total tokens',
                'severity': 'warning',
                'role': b['role'],
                'percentage': b['percentage']
            })
else:
    findings.append({
        'type': 'no_usage_data',
        'detail': 'No pipeline state files with token data found',
        'severity': 'info'
    })

worst = 'ok'
for f in findings:
    if f.get('severity') == 'critical': worst = 'critical'; break
    elif f.get('severity') == 'warning': worst = 'warning'
print(json.dumps({'status': worst, 'findings': findings}))
" "$state_dir_py" "$root_py" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _MIKE_USAGE_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _MIKE_USAGE_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Scanner: Savings calculation
# ---------------------------------------------------------------------------
_mike_scan_savings() {
  local root; root="$(_mike_project_root)"
  local root_py; root_py="$(_mike_native_path "$root")"
  local state_dir="$root/logs/agents"
  local state_dir_py; state_dir_py="$(_mike_native_path "$state_dir")"
  local tasks_dir="$root/tasks/features"
  local tasks_dir_py; tasks_dir_py="$(_mike_native_path "$tasks_dir")"

  _mike_read_config

  local result
  result="$(python3 -c "
import json, glob, sys, os

state_dir = sys.argv[1]
root = sys.argv[2]
tasks_dir = sys.argv[3]
opus_rate = float(sys.argv[4])
sonnet_rate = float(sys.argv[5])
haiku_rate = float(sys.argv[6])
threshold_opus = int(sys.argv[7])
threshold_sonnet = int(sys.argv[8])

findings = []

rates = {'opus': opus_rate, 'sonnet': sonnet_rate, 'haiku': haiku_rate}
actual_cost = 0.0
optimized_cost = 0.0

# Build complexity map from task files
complexity_map = {}  # feature -> complexity level
if os.path.isdir(tasks_dir):
    for feat_dir in os.listdir(tasks_dir):
        feat_path = os.path.join(tasks_dir, feat_dir)
        if not os.path.isdir(feat_path):
            continue
        total_lines = 0
        complex_keywords = 0
        for tf in glob.glob(os.path.join(feat_path, '*.md')):
            try:
                with open(tf, 'r', errors='replace') as fh:
                    content = fh.read()
                    total_lines += content.count(chr(10))
                    for kw in ['architecture', 'refactor', 'migration', 'security', 'redesign']:
                        complex_keywords += content.lower().count(kw)
            except Exception:
                continue
        if total_lines >= threshold_opus or complex_keywords >= 3:
            complexity_map[feat_dir] = 'complex'
        elif total_lines >= threshold_sonnet:
            complexity_map[feat_dir] = 'medium'
        else:
            complexity_map[feat_dir] = 'small'

for f in sorted(glob.glob(os.path.join(state_dir, 'pipeline-*.state.json'))):
    try:
        with open(f, 'r') as fh:
            d = json.load(fh)
    except Exception:
        continue

    feature = d.get('feature', os.path.basename(f).replace('pipeline-','').replace('.state.json',''))
    stages = d.get('stages', {})
    complexity = complexity_map.get(feature, 'medium')

    for stage_name, stage_data in stages.items():
        if not isinstance(stage_data, dict):
            continue
        tokens = stage_data.get('token_count', 0)
        model = stage_data.get('model', 'sonnet').lower()
        if model not in rates:
            model = 'sonnet'

        cost = (tokens / 1000.0) * rates.get(model, sonnet_rate)
        actual_cost += cost

        # Determine optimal model based on complexity
        if complexity == 'complex':
            optimal = 'opus'
        elif complexity == 'medium':
            optimal = 'sonnet'
        else:
            optimal = 'haiku'

        opt_cost = (tokens / 1000.0) * rates.get(optimal, sonnet_rate)
        optimized_cost += opt_cost

savings = actual_cost - optimized_cost
savings_pct = (savings / actual_cost * 100) if actual_cost > 0 else 0

findings.append({
    'type': 'savings_analysis',
    'detail': f'Actual cost: \${actual_cost:.4f}, Optimized: \${optimized_cost:.4f}, Savings: \${savings:.4f} ({savings_pct:.1f}%)',
    'severity': 'warning' if savings_pct > 20 else 'info',
    'actual_cost': round(actual_cost, 4),
    'optimized_cost': round(optimized_cost, 4),
    'savings': round(savings, 4),
    'savings_pct': round(savings_pct, 1)
})

worst = 'ok'
for f in findings:
    if f.get('severity') == 'critical': worst = 'critical'; break
    elif f.get('severity') == 'warning': worst = 'warning'
print(json.dumps({'status': worst, 'findings': findings}))
" "$state_dir_py" "$root_py" "$tasks_dir_py" \
  "$_MIKE_OPUS_RATE" "$_MIKE_SONNET_RATE" "$_MIKE_HAIKU_RATE" \
  "$_MIKE_THRESHOLD_OPUS" "$_MIKE_THRESHOLD_SONNET" \
  2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _MIKE_SAVINGS_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _MIKE_SAVINGS_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Scanner: Task complexity scoring
# ---------------------------------------------------------------------------
_mike_scan_complexity() {
  local root; root="$(_mike_project_root)"
  local root_py; root_py="$(_mike_native_path "$root")"
  local tasks_dir="$root/tasks/features"
  local tasks_dir_py; tasks_dir_py="$(_mike_native_path "$tasks_dir")"

  _mike_read_config

  local result
  result="$(python3 -c "
import json, glob, sys, os

tasks_dir = sys.argv[1]
root = sys.argv[2]
threshold_opus = int(sys.argv[3])
threshold_sonnet = int(sys.argv[4])

findings = []

if not os.path.isdir(tasks_dir):
    print(json.dumps({'status': 'ok', 'findings': [{'type': 'no_tasks', 'detail': 'No tasks directory found', 'severity': 'info'}]}))
    sys.exit(0)

scores = []
for feat_dir in sorted(os.listdir(tasks_dir)):
    feat_path = os.path.join(tasks_dir, feat_dir)
    if not os.path.isdir(feat_path):
        continue

    total_lines = 0
    complex_keywords = 0
    file_count = 0
    keyword_details = {}

    for tf in sorted(glob.glob(os.path.join(feat_path, '*.md'))):
        try:
            with open(tf, 'r', errors='replace') as fh:
                content = fh.read()
                total_lines += content.count(chr(10))
                file_count += 1
                for kw in ['architecture', 'refactor', 'migration', 'security', 'redesign']:
                    count = content.lower().count(kw)
                    if count > 0:
                        complex_keywords += count
                        keyword_details[kw] = keyword_details.get(kw, 0) + count
        except Exception:
            continue

    if total_lines >= threshold_opus or complex_keywords >= 3:
        level = 'complex'
    elif total_lines >= threshold_sonnet:
        level = 'medium'
    else:
        level = 'small'

    scores.append({
        'feature': feat_dir,
        'lines': total_lines,
        'files': file_count,
        'complex_keywords': complex_keywords,
        'keyword_details': keyword_details,
        'complexity': level
    })

if scores:
    by_level = {}
    for s in scores:
        by_level.setdefault(s['complexity'], []).append(s['feature'])

    summary_parts = []
    for level in ['complex', 'medium', 'small']:
        if level in by_level:
            summary_parts.append(f'{level}={len(by_level[level])}')

    findings.append({
        'type': 'complexity_scores',
        'detail': f'{len(scores)} features scored: {', '.join(summary_parts)}',
        'severity': 'info',
        'scores': scores,
        'summary': by_level
    })
else:
    findings.append({
        'type': 'no_tasks',
        'detail': 'No task directories found under tasks/features/',
        'severity': 'info'
    })

worst = 'ok'
for f in findings:
    if f.get('severity') == 'critical': worst = 'critical'; break
    elif f.get('severity') == 'warning': worst = 'warning'
print(json.dumps({'status': worst, 'findings': findings}))
" "$tasks_dir_py" "$root_py" "$_MIKE_THRESHOLD_OPUS" "$_MIKE_THRESHOLD_SONNET" \
  2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _MIKE_COMPLEXITY_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _MIKE_COMPLEXITY_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Scanner: Model recommendations
# ---------------------------------------------------------------------------
_mike_scan_recommendations() {
  local root; root="$(_mike_project_root)"
  local root_py; root_py="$(_mike_native_path "$root")"
  local state_dir="$root/logs/agents"
  local state_dir_py; state_dir_py="$(_mike_native_path "$state_dir")"
  local tasks_dir="$root/tasks/features"
  local tasks_dir_py; tasks_dir_py="$(_mike_native_path "$tasks_dir")"

  _mike_read_config

  local result
  result="$(python3 -c "
import json, glob, sys, os

state_dir = sys.argv[1]
root = sys.argv[2]
tasks_dir = sys.argv[3]
threshold_opus = int(sys.argv[4])
threshold_sonnet = int(sys.argv[5])

findings = []

# Build complexity map
complexity_map = {}
if os.path.isdir(tasks_dir):
    for feat_dir in os.listdir(tasks_dir):
        feat_path = os.path.join(tasks_dir, feat_dir)
        if not os.path.isdir(feat_path):
            continue
        total_lines = 0
        complex_keywords = 0
        for tf in glob.glob(os.path.join(feat_path, '*.md')):
            try:
                with open(tf, 'r', errors='replace') as fh:
                    content = fh.read()
                    total_lines += content.count(chr(10))
                    for kw in ['architecture', 'refactor', 'migration', 'security', 'redesign']:
                        complex_keywords += content.lower().count(kw)
            except Exception:
                continue
        if total_lines >= threshold_opus or complex_keywords >= 3:
            complexity_map[feat_dir] = 'complex'
        elif total_lines >= threshold_sonnet:
            complexity_map[feat_dir] = 'medium'
        else:
            complexity_map[feat_dir] = 'small'

recommendations = []
for f in sorted(glob.glob(os.path.join(state_dir, 'pipeline-*.state.json'))):
    try:
        with open(f, 'r') as fh:
            d = json.load(fh)
    except Exception:
        continue

    feature = d.get('feature', os.path.basename(f).replace('pipeline-','').replace('.state.json',''))
    stages = d.get('stages', {})
    complexity = complexity_map.get(feature, 'medium')

    # Determine recommended model
    if complexity == 'complex':
        recommended = 'opus'
    elif complexity == 'medium':
        recommended = 'sonnet'
    else:
        recommended = 'haiku'

    for stage_name, stage_data in stages.items():
        if not isinstance(stage_data, dict):
            continue
        current_model = stage_data.get('model', 'sonnet').lower()
        tokens = stage_data.get('token_count', 0)

        if current_model != recommended:
            # Only recommend downgrades (cheaper models)
            model_rank = {'haiku': 0, 'sonnet': 1, 'opus': 2}
            cur_rank = model_rank.get(current_model, 1)
            rec_rank = model_rank.get(recommended, 1)

            if rec_rank < cur_rank:
                recommendations.append({
                    'feature': feature,
                    'stage': stage_name,
                    'current_model': current_model,
                    'recommended_model': recommended,
                    'complexity': complexity,
                    'tokens': tokens,
                    'reason': f'{stage_name} for {feature} could use {recommended} (complexity={complexity}, currently {current_model})'
                })

if recommendations:
    findings.append({
        'type': 'model_recommendations',
        'detail': f'{len(recommendations)} model downgrade(s) recommended',
        'severity': 'warning',
        'recommendations': recommendations
    })
else:
    findings.append({
        'type': 'no_recommendations',
        'detail': 'All stages are using optimal or lower models',
        'severity': 'info'
    })

worst = 'ok'
for f in findings:
    if f.get('severity') == 'critical': worst = 'critical'; break
    elif f.get('severity') == 'warning': worst = 'warning'
print(json.dumps({'status': worst, 'findings': findings}))
" "$state_dir_py" "$root_py" "$tasks_dir_py" \
  "$_MIKE_THRESHOLD_OPUS" "$_MIKE_THRESHOLD_SONNET" \
  2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _MIKE_RECOMMENDATIONS_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _MIKE_RECOMMENDATIONS_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Report writer
# ---------------------------------------------------------------------------
_mike_write_report() {
  local root; root="$(_mike_project_root)"
  local report_dir="$root/logs/agents"
  local report_dir_py; report_dir_py="$(_mike_native_path "$report_dir")"
  local ts; ts="$(_mike_timestamp_id)"
  local report_file="$report_dir/mike-report-${ts}.json"
  local report_file_py; report_file_py="$(_mike_native_path "$report_file")"
  local overall="$1"

  mkdir -p "$report_dir"

  python3 -c "
import json, sys, glob, os
from datetime import datetime, timezone

report_file = sys.argv[1]; report_dir = sys.argv[2]; overall = sys.argv[3]
usage_s = sys.argv[4]; usage_f = sys.argv[5]
savings_s = sys.argv[6]; savings_f = sys.argv[7]
complexity_s = sys.argv[8]; complexity_f = sys.argv[9]
recommendations_s = sys.argv[10]; recommendations_f = sys.argv[11]

now = datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')
all_f = json.loads(usage_f) + json.loads(savings_f) + json.loads(complexity_f) + json.loads(recommendations_f)

report = {
    'agent': 'mike',
    'report_id': 'MK-' + os.path.basename(report_file).replace('mike-report-','').replace('.json',''),
    'timestamp': now,
    'scanners': {
        'usage': {'status': usage_s, 'findings': json.loads(usage_f)},
        'savings': {'status': savings_s, 'findings': json.loads(savings_f)},
        'complexity': {'status': complexity_s, 'findings': json.loads(complexity_f)},
        'recommendations': {'status': recommendations_s, 'findings': json.loads(recommendations_f)}
    },
    'overall_status': overall,
    'summary': {
        'total_findings': len(all_f),
        'critical': sum(1 for f in all_f if f.get('severity') == 'critical')
    },
    'cards_created': []
}

with open(report_file, 'w') as f:
    json.dump(report, f, indent=2); f.write('\n')

reports = sorted(glob.glob(os.path.join(report_dir, 'mike-report-*.json')))
while len(reports) > 50: os.remove(reports.pop(0))

print(report_file)
" "$report_file_py" "$report_dir_py" "$overall" \
  "$_MIKE_USAGE_STATUS" "$_MIKE_USAGE_FINDINGS" \
  "$_MIKE_SAVINGS_STATUS" "$_MIKE_SAVINGS_FINDINGS" \
  "$_MIKE_COMPLEXITY_STATUS" "$_MIKE_COMPLEXITY_FINDINGS" \
  "$_MIKE_RECOMMENDATIONS_STATUS" "$_MIKE_RECOMMENDATIONS_FINDINGS"
}

# ---------------------------------------------------------------------------
# Human-readable report generator
# ---------------------------------------------------------------------------
mike_generate_report() {
  local root; root="$(_mike_project_root)"

  # Run all scanners to get data
  _mike_scan_usage
  _mike_scan_savings
  _mike_scan_complexity
  _mike_scan_recommendations

  python3 -c "
import json, sys

usage = json.loads(sys.argv[1])
savings = json.loads(sys.argv[2])
complexity = json.loads(sys.argv[3])
recommendations = json.loads(sys.argv[4])

print('=' * 60)
print('  COST OPTIMIZATION REPORT')
print('=' * 60)
print()

# Usage section
print('TOKEN USAGE:')
for f in usage:
    if f.get('type') == 'usage_breakdown':
        print(f'  Total tokens: {f.get(\"total_tokens\", 0)}')
        for r in f.get('by_role', []):
            print(f'    {r[\"role\"]}: {r[\"tokens\"]} ({r[\"percentage\"]}%)')
    elif f.get('type') == 'no_usage_data':
        print(f'  {f.get(\"detail\",\"\")}')
print()

# Savings section
print('SAVINGS ANALYSIS:')
for f in savings:
    if f.get('type') == 'savings_analysis':
        print(f'  Actual cost:    \${f.get(\"actual_cost\", 0):.4f}')
        print(f'  Optimized cost: \${f.get(\"optimized_cost\", 0):.4f}')
        print(f'  Potential savings: \${f.get(\"savings\", 0):.4f} ({f.get(\"savings_pct\", 0):.1f}%)')
print()

# Complexity section
print('COMPLEXITY SCORES:')
for f in complexity:
    if f.get('type') == 'complexity_scores':
        for s in f.get('scores', []):
            print(f'  {s[\"feature\"]}: {s[\"complexity\"]} ({s[\"lines\"]} lines, {s[\"complex_keywords\"]} keywords)')
    elif f.get('type') == 'no_tasks':
        print(f'  {f.get(\"detail\",\"\")}')
print()

# Recommendations section
print('RECOMMENDATIONS:')
for f in recommendations:
    if f.get('type') == 'model_recommendations':
        for r in f.get('recommendations', []):
            print(f'  [{r[\"feature\"]}] {r[\"reason\"]}')
    elif f.get('type') == 'no_recommendations':
        print(f'  {f.get(\"detail\",\"\")}')
print()

print('=' * 60)
" "$_MIKE_USAGE_FINDINGS" "$_MIKE_SAVINGS_FINDINGS" \
  "$_MIKE_COMPLEXITY_FINDINGS" "$_MIKE_RECOMMENDATIONS_FINDINGS"
}

# ---------------------------------------------------------------------------
# Main entry point
# ---------------------------------------------------------------------------
mike_scan_all() {
  local dry_run=0
  [[ "${1:-}" == "--dry-run" || "${1:-}" == "1" ]] && dry_run=1

  _mike_scan_usage
  _mike_scan_savings
  _mike_scan_complexity
  _mike_scan_recommendations

  local overall
  overall="$(_mike_worst_status "$_MIKE_USAGE_STATUS" "$_MIKE_SAVINGS_STATUS" "$_MIKE_COMPLEXITY_STATUS" "$_MIKE_RECOMMENDATIONS_STATUS")"

  local report_file
  report_file="$(_mike_write_report "$overall")"

  local mode="Scan"
  [[ $dry_run -eq 1 ]] && mode="DRY RUN"
  echo "[mike] ${mode} complete: usage=${_MIKE_USAGE_STATUS} savings=${_MIKE_SAVINGS_STATUS} complexity=${_MIKE_COMPLEXITY_STATUS} recommendations=${_MIKE_RECOMMENDATIONS_STATUS} overall=${overall}"
  if [[ -n "${report_file:-}" ]]; then
    echo "[mike] Report: ${report_file}"
  fi
}
