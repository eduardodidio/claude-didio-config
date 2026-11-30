#!/usr/bin/env bash
# golf-logistics.sh -- Black Hawk Golf logistics scanner library.
#
# Source this file (do NOT execute directly):
#   source "$DIDIO_HOME/lib/golf-logistics.sh"
#
# Scanners:
#   _golf_scan_token_budget    Token usage tracking across pipeline runs
#   _golf_scan_resources       Resource utilization (parallelism, capacity)
#   _golf_scan_cost_projection Cost projection based on historical data
#   _golf_scan_schedule        Schedule optimization (timing patterns)
#
# Main entry:
#   golf_scan_all [--dry-run]   Run all scanners, write report, create cards

# -- Resolve lib dir for didio_filelock --
_GOLF_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export PYTHONPATH="${_GOLF_LIB_DIR}${PYTHONPATH:+:$PYTHONPATH}"

_golf_project_root() {
  if [[ -n "${DIDIO_PROJECT_ROOT:-}" ]]; then echo "$DIDIO_PROJECT_ROOT"
  elif [[ -n "${PROJECT_ROOT:-}" ]]; then echo "$PROJECT_ROOT"
  else echo "$PWD"; fi
}

_golf_native_path() {
  if command -v cygpath &>/dev/null; then cygpath -m "$1"; else echo "$1"; fi
}

# Scanner result variables
_GOLF_TOKEN_STATUS="ok";     _GOLF_TOKEN_FINDINGS="[]"
_GOLF_RESOURCE_STATUS="ok";  _GOLF_RESOURCE_FINDINGS="[]"
_GOLF_COST_STATUS="ok";      _GOLF_COST_FINDINGS="[]"
_GOLF_SCHEDULE_STATUS="ok";  _GOLF_SCHEDULE_FINDINGS="[]"

_golf_now_iso() { date -u +"%Y-%m-%dT%H:%M:%SZ"; }
_golf_timestamp_id() { date -u +"%Y%m%d-%H%M%S"; }

_golf_worst_status() {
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
# Thresholds (read from config or use defaults)
# ---------------------------------------------------------------------------
_GOLF_TOKEN_WARNING_PCT=70
_GOLF_TOKEN_CRITICAL_PCT=90
_GOLF_COST_PER_1K=0.015

# ---------------------------------------------------------------------------
# Scanner: Token Budget
# ---------------------------------------------------------------------------
_golf_scan_token_budget() {
  local root; root="$(_golf_project_root)"
  local root_py; root_py="$(_golf_native_path "$root")"
  local state_dir="$root/logs/agents"
  local state_dir_py; state_dir_py="$(_golf_native_path "$state_dir")"
  local config_file="$root/didio.config.json"
  local config_py; config_py="$(_golf_native_path "$config_file")"

  local result
  result="$(python3 -c "
import json, glob, sys, os

state_dir = sys.argv[1]
root = sys.argv[2]
config_file = sys.argv[3]

findings = []

# Read thresholds from config
warning_pct = 70
critical_pct = 90
try:
    with open(config_file, 'r') as f:
        cfg = json.load(f)
    golf_cfg = cfg.get('meta_agents', {}).get('blackhawk_golf', {})
    warning_pct = golf_cfg.get('token_budget_warning_pct', 70)
    critical_pct = golf_cfg.get('token_budget_critical_pct', 90)
except Exception:
    pass

# Scan pipeline state files for token usage
total_tokens = 0
feature_tokens = {}
feature_count = 0

if os.path.isdir(state_dir):
    for f in sorted(glob.glob(os.path.join(state_dir, 'pipeline-*.state.json'))):
        try:
            with open(f, 'r') as fh:
                d = json.load(fh)
        except Exception:
            continue

        feature = d.get('feature', os.path.basename(f))
        tokens = d.get('tokens_used', 0)
        if not tokens:
            # Try alternate fields
            tokens = d.get('total_tokens', 0)
            if not tokens:
                for stage_name, stage_data in d.get('stages', {}).items():
                    if isinstance(stage_data, dict):
                        tokens += stage_data.get('tokens_used', 0)

        if tokens > 0:
            feature_tokens[feature] = tokens
            total_tokens += tokens
            feature_count += 1

# Check session budget
session_budget_file = os.path.join(state_dir, '..', 'session-budget.json')
alt_budget = os.path.join(root, 'logs', 'session-budget.json')
budget_limit = 0
budget_used = 0

for bf in [session_budget_file, alt_budget]:
    try:
        with open(bf, 'r') as fh:
            bd = json.load(fh)
        budget_limit = bd.get('limit', bd.get('budget_limit', 0))
        budget_used = bd.get('used', bd.get('tokens_used', total_tokens))
        break
    except Exception:
        continue

avg_per_feature = total_tokens // feature_count if feature_count > 0 else 0

findings.append({
    'type': 'token_budget_summary',
    'detail': f'Total tokens used: {total_tokens:,} across {feature_count} features. Avg per feature: {avg_per_feature:,}',
    'severity': 'info',
    'metrics': {
        'total_tokens': total_tokens,
        'feature_count': feature_count,
        'avg_per_feature': avg_per_feature,
        'budget_limit': budget_limit,
        'budget_used': budget_used
    }
})

# Check budget thresholds
if budget_limit > 0:
    usage_pct = (budget_used / budget_limit) * 100
    if usage_pct >= critical_pct:
        findings.append({
            'type': 'token_budget_critical',
            'detail': f'Token budget at {usage_pct:.0f}% ({budget_used:,}/{budget_limit:,}) -- CRITICAL threshold {critical_pct}%',
            'severity': 'critical'
        })
    elif usage_pct >= warning_pct:
        findings.append({
            'type': 'token_budget_warning',
            'detail': f'Token budget at {usage_pct:.0f}% ({budget_used:,}/{budget_limit:,}) -- warning threshold {warning_pct}%',
            'severity': 'warning'
        })

# Flag high-consumption features (> 2x average)
if avg_per_feature > 0:
    for feat, tok in feature_tokens.items():
        if tok > avg_per_feature * 2:
            findings.append({
                'type': 'high_token_feature',
                'detail': f'Feature {feat} used {tok:,} tokens ({tok/avg_per_feature:.1f}x average)',
                'severity': 'warning',
                'feature': feat
            })

worst = 'ok'
for f in findings:
    if f.get('severity') == 'critical': worst = 'critical'; break
    elif f.get('severity') == 'warning': worst = 'warning'
print(json.dumps({'status': worst, 'findings': findings}))
" "$state_dir_py" "$root_py" "$config_py" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _GOLF_TOKEN_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _GOLF_TOKEN_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Scanner: Resource Utilization
# ---------------------------------------------------------------------------
_golf_scan_resources() {
  local root; root="$(_golf_project_root)"
  local root_py; root_py="$(_golf_native_path "$root")"
  local state_dir="$root/logs/agents"
  local state_dir_py; state_dir_py="$(_golf_native_path "$state_dir")"
  local config_file="$root/didio.config.json"
  local config_py; config_py="$(_golf_native_path "$config_file")"

  local result
  result="$(python3 -c "
import json, glob, sys, os

state_dir = sys.argv[1]
root = sys.argv[2]
config_file = sys.argv[3]

findings = []

# Read max_parallel from config
max_parallel = 0
try:
    with open(config_file, 'r') as f:
        cfg = json.load(f)
    max_parallel = cfg.get('max_parallel', 0)
except Exception:
    pass

# Scan pipeline state files for parallelism data
active_pipelines = 0
queued_pipelines = 0
total_pipelines = 0
max_concurrent_seen = 0

if os.path.isdir(state_dir):
    for f in sorted(glob.glob(os.path.join(state_dir, 'pipeline-*.state.json'))):
        try:
            with open(f, 'r') as fh:
                d = json.load(fh)
        except Exception:
            continue

        total_pipelines += 1
        status = d.get('status', '')
        if status in ('running', 'in_progress'):
            active_pipelines += 1
        elif status in ('queued', 'pending', 'planning'):
            queued_pipelines += 1

        concurrent = d.get('max_concurrent_agents', 0)
        if concurrent > max_concurrent_seen:
            max_concurrent_seen = concurrent

findings.append({
    'type': 'resource_summary',
    'detail': f'Pipelines: {active_pipelines} active, {queued_pipelines} queued, {total_pipelines} total. Max parallel config: {max_parallel}',
    'severity': 'info',
    'metrics': {
        'active_pipelines': active_pipelines,
        'queued_pipelines': queued_pipelines,
        'total_pipelines': total_pipelines,
        'max_parallel_config': max_parallel,
        'max_concurrent_seen': max_concurrent_seen
    }
})

# Flag under-utilization: consistently below configured max
if max_parallel > 0 and active_pipelines == 0 and queued_pipelines > 0:
    findings.append({
        'type': 'resource_underutilized',
        'detail': f'{queued_pipelines} pipeline(s) queued but 0 active (max_parallel={max_parallel}) -- capacity under-utilized',
        'severity': 'warning'
    })

# Flag overload: more queued than max_parallel
if max_parallel > 0 and queued_pipelines > max_parallel:
    findings.append({
        'type': 'resource_overloaded',
        'detail': f'{queued_pipelines} pipeline(s) queued exceeds max_parallel={max_parallel} -- consider increasing capacity',
        'severity': 'warning'
    })

worst = 'ok'
for f in findings:
    if f.get('severity') == 'critical': worst = 'critical'; break
    elif f.get('severity') == 'warning': worst = 'warning'
print(json.dumps({'status': worst, 'findings': findings}))
" "$state_dir_py" "$root_py" "$config_py" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _GOLF_RESOURCE_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _GOLF_RESOURCE_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Scanner: Cost Projection
# ---------------------------------------------------------------------------
_golf_scan_cost_projection() {
  local root; root="$(_golf_project_root)"
  local root_py; root_py="$(_golf_native_path "$root")"
  local state_dir="$root/logs/agents"
  local state_dir_py; state_dir_py="$(_golf_native_path "$state_dir")"
  local config_file="$root/didio.config.json"
  local config_py; config_py="$(_golf_native_path "$config_file")"
  local tasks_dir="$root/tasks/features"
  local tasks_dir_py; tasks_dir_py="$(_golf_native_path "$tasks_dir")"
  local dob_dir="$root/logs/dob-results"
  local dob_dir_py; dob_dir_py="$(_golf_native_path "$dob_dir")"

  local result
  result="$(python3 -c "
import json, glob, sys, os

state_dir = sys.argv[1]
root = sys.argv[2]
config_file = sys.argv[3]
tasks_dir = sys.argv[4]
dob_dir = sys.argv[5]

findings = []

# Read cost config
cost_per_1k = 0.015
try:
    with open(config_file, 'r') as f:
        cfg = json.load(f)
    golf_cfg = cfg.get('meta_agents', {}).get('blackhawk_golf', {})
    cost_per_1k = golf_cfg.get('cost_per_1k_tokens', 0.015)
except Exception:
    pass

# Build historical token data from pipeline states
historical = {}  # feature -> tokens
if os.path.isdir(state_dir):
    for f in sorted(glob.glob(os.path.join(state_dir, 'pipeline-*.state.json'))):
        try:
            with open(f, 'r') as fh:
                d = json.load(fh)
        except Exception:
            continue

        feature = d.get('feature', '')
        tokens = d.get('tokens_used', 0)
        if not tokens:
            tokens = d.get('total_tokens', 0)
            if not tokens:
                for stage_name, stage_data in d.get('stages', {}).items():
                    if isinstance(stage_data, dict):
                        tokens += stage_data.get('tokens_used', 0)
        if feature and tokens > 0:
            historical[feature] = tokens

# Try to categorize by DOB size
size_tokens = {'small': [], 'medium': [], 'large': []}
if os.path.isdir(dob_dir):
    for comp_file in glob.glob(os.path.join(dob_dir, '**/comparison.json'), recursive=True):
        try:
            with open(comp_file, 'r') as fh:
                comp = json.load(fh)
            for item in comp.get('features', comp.get('fixtures', [])):
                cat = item.get('size_category', item.get('category', 'medium'))
                feat = item.get('feature', item.get('fixture', ''))
                if feat in historical:
                    size_tokens.setdefault(cat, []).append(historical[feat])
        except Exception:
            continue

# Fallback: categorize by task count
if not any(size_tokens.values()):
    if os.path.isdir(tasks_dir):
        for feat_dir in os.listdir(tasks_dir):
            feat_path = os.path.join(tasks_dir, feat_dir)
            if not os.path.isdir(feat_path):
                continue
            task_files = [f for f in os.listdir(feat_path) if f.endswith('.md') and '-T' in f]
            task_count = len(task_files)
            feat_key = feat_dir.split('-')[0] if '-' in feat_dir else feat_dir
            if feat_key in historical:
                if task_count <= 3:
                    size_tokens['small'].append(historical[feat_key])
                elif task_count <= 6:
                    size_tokens['medium'].append(historical[feat_key])
                else:
                    size_tokens['large'].append(historical[feat_key])

# Compute averages per size
avg_by_size = {}
for size, tokens_list in size_tokens.items():
    if tokens_list:
        avg_by_size[size] = int(sum(tokens_list) / len(tokens_list))

# Overall average fallback
all_tokens = list(historical.values())
overall_avg = int(sum(all_tokens) / len(all_tokens)) if all_tokens else 0

# Count backlog features (dirs in tasks/features without a done pipeline)
done_features = set()
if os.path.isdir(state_dir):
    for f in glob.glob(os.path.join(state_dir, 'pipeline-*.state.json')):
        try:
            with open(f, 'r') as fh:
                d = json.load(fh)
            if d.get('status') == 'done':
                done_features.add(d.get('feature', ''))
        except Exception:
            continue

backlog_count = 0
if os.path.isdir(tasks_dir):
    for feat_dir in os.listdir(tasks_dir):
        feat_key = feat_dir.split('-')[0] if '-' in feat_dir else feat_dir
        if feat_key not in done_features:
            backlog_count += 1

# Project cost for backlog
projected_tokens = backlog_count * overall_avg if overall_avg > 0 else 0
projected_cost = (projected_tokens / 1000) * cost_per_1k

# Historical cost
historical_total = sum(historical.values())
historical_cost = (historical_total / 1000) * cost_per_1k

findings.append({
    'type': 'cost_projection',
    'detail': f'Historical: {historical_total:,} tokens (\${historical_cost:.2f}). Backlog: {backlog_count} features, projected {projected_tokens:,} tokens (\${projected_cost:.2f})',
    'severity': 'info',
    'metrics': {
        'historical_tokens': historical_total,
        'historical_cost': round(historical_cost, 2),
        'backlog_count': backlog_count,
        'projected_tokens': projected_tokens,
        'projected_cost': round(projected_cost, 2),
        'avg_tokens_per_feature': overall_avg,
        'avg_by_size': avg_by_size,
        'cost_per_1k_tokens': cost_per_1k
    }
})

# Warn if projected cost is high (> 10x historical average)
if historical_cost > 0 and projected_cost > historical_cost * 2:
    findings.append({
        'type': 'cost_projection_warning',
        'detail': f'Projected backlog cost (\${projected_cost:.2f}) exceeds 2x historical spend (\${historical_cost:.2f})',
        'severity': 'warning'
    })

worst = 'ok'
for f in findings:
    if f.get('severity') == 'critical': worst = 'critical'; break
    elif f.get('severity') == 'warning': worst = 'warning'
print(json.dumps({'status': worst, 'findings': findings}))
" "$state_dir_py" "$root_py" "$config_py" "$tasks_dir_py" "$dob_dir_py" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _GOLF_COST_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _GOLF_COST_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Scanner: Schedule Optimization
# ---------------------------------------------------------------------------
_golf_scan_schedule() {
  local root; root="$(_golf_project_root)"
  local root_py; root_py="$(_golf_native_path "$root")"
  local state_dir="$root/logs/agents"
  local state_dir_py; state_dir_py="$(_golf_native_path "$state_dir")"

  local result
  result="$(python3 -c "
import json, glob, sys, os
from datetime import datetime, timezone

state_dir = sys.argv[1]
root = sys.argv[2]

findings = []

# Analyze pipeline timing data
durations = []
start_hours = []
features_by_hour = {}

if os.path.isdir(state_dir):
    for f in sorted(glob.glob(os.path.join(state_dir, 'pipeline-*.state.json'))):
        try:
            with open(f, 'r') as fh:
                d = json.load(fh)
        except Exception:
            continue

        created = d.get('created_at', d.get('started_at', ''))
        updated = d.get('updated_at', '')

        if not created or not updated:
            continue

        try:
            start = datetime.fromisoformat(created.replace('Z', '+00:00'))
            end = datetime.fromisoformat(updated.replace('Z', '+00:00'))
        except Exception:
            continue

        duration_min = (end - start).total_seconds() / 60
        if duration_min > 0:
            durations.append(duration_min)
            hour = start.hour
            start_hours.append(hour)
            features_by_hour.setdefault(hour, []).append(d.get('feature', ''))

if durations:
    avg_duration = sum(durations) / len(durations)
    min_duration = min(durations)
    max_duration = max(durations)

    # Find peak hours (hours with most pipeline starts)
    hour_counts = {}
    for h in start_hours:
        hour_counts[h] = hour_counts.get(h, 0) + 1

    peak_hours = sorted(hour_counts.items(), key=lambda x: x[1], reverse=True)[:3]
    peak_hour_strs = [f'{h:02d}:00 ({c} runs)' for h, c in peak_hours]

    findings.append({
        'type': 'schedule_summary',
        'detail': f'Analyzed {len(durations)} pipelines. Avg duration: {avg_duration:.0f}min (min {min_duration:.0f}, max {max_duration:.0f}). Peak hours: {', '.join(peak_hour_strs)}',
        'severity': 'info',
        'metrics': {
            'pipeline_count': len(durations),
            'avg_duration_min': round(avg_duration, 1),
            'min_duration_min': round(min_duration, 1),
            'max_duration_min': round(max_duration, 1),
            'peak_hours': [{'hour': h, 'count': c} for h, c in peak_hours]
        }
    })

    # Recommend batching if many short pipelines
    short_count = sum(1 for d in durations if d < avg_duration * 0.5)
    if short_count > len(durations) * 0.3 and len(durations) > 3:
        findings.append({
            'type': 'schedule_batch_recommendation',
            'detail': f'{short_count} of {len(durations)} pipelines are short (<{avg_duration*0.5:.0f}min). Consider batching small features for efficiency.',
            'severity': 'info'
        })

    # Warn if pipelines cluster at peak hours
    if peak_hours and peak_hours[0][1] > len(durations) * 0.4:
        findings.append({
            'type': 'schedule_peak_warning',
            'detail': f'{peak_hours[0][1]} of {len(durations)} pipelines started at {peak_hours[0][0]:02d}:00 -- consider spreading across hours',
            'severity': 'warning'
        })
else:
    findings.append({
        'type': 'schedule_no_data',
        'detail': 'No pipeline timing data available for schedule analysis',
        'severity': 'info'
    })

worst = 'ok'
for f in findings:
    if f.get('severity') == 'critical': worst = 'critical'; break
    elif f.get('severity') == 'warning': worst = 'warning'
print(json.dumps({'status': worst, 'findings': findings}))
" "$state_dir_py" "$root_py" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _GOLF_SCHEDULE_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _GOLF_SCHEDULE_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Report writer
# ---------------------------------------------------------------------------
_golf_write_report() {
  local root; root="$(_golf_project_root)"
  local report_dir="$root/logs/agents"
  local report_dir_py; report_dir_py="$(_golf_native_path "$report_dir")"
  local ts; ts="$(_golf_timestamp_id)"
  local report_file="$report_dir/golf-report-${ts}.json"
  local report_file_py; report_file_py="$(_golf_native_path "$report_file")"
  local overall="$1"

  mkdir -p "$report_dir"

  python3 -c "
import json, sys, glob, os
from datetime import datetime, timezone

report_file = sys.argv[1]; report_dir = sys.argv[2]; overall = sys.argv[3]
token_s = sys.argv[4]; token_f = sys.argv[5]
resource_s = sys.argv[6]; resource_f = sys.argv[7]
cost_s = sys.argv[8]; cost_f = sys.argv[9]
schedule_s = sys.argv[10]; schedule_f = sys.argv[11]

now = datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')
all_f = json.loads(token_f) + json.loads(resource_f) + json.loads(cost_f) + json.loads(schedule_f)

report = {
    'agent': 'golf',
    'report_id': 'GL-' + os.path.basename(report_file).replace('golf-report-','').replace('.json',''),
    'timestamp': now,
    'scanners': {
        'token_budget': {'status': token_s, 'findings': json.loads(token_f)},
        'resource_utilization': {'status': resource_s, 'findings': json.loads(resource_f)},
        'cost_projection': {'status': cost_s, 'findings': json.loads(cost_f)},
        'schedule_optimization': {'status': schedule_s, 'findings': json.loads(schedule_f)}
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

reports = sorted(glob.glob(os.path.join(report_dir, 'golf-report-*.json')))
while len(reports) > 50: os.remove(reports.pop(0))

print(report_file)
" "$report_file_py" "$report_dir_py" "$overall" \
  "$_GOLF_TOKEN_STATUS" "$_GOLF_TOKEN_FINDINGS" \
  "$_GOLF_RESOURCE_STATUS" "$_GOLF_RESOURCE_FINDINGS" \
  "$_GOLF_COST_STATUS" "$_GOLF_COST_FINDINGS" \
  "$_GOLF_SCHEDULE_STATUS" "$_GOLF_SCHEDULE_FINDINGS"
}

# ---------------------------------------------------------------------------
# Card creator
# ---------------------------------------------------------------------------
_golf_create_cards() {
  local root; root="$(_golf_project_root)"
  local cards_dir="$root/logs/warroom/cards"
  local cards_dir_py; cards_dir_py="$(_golf_native_path "$cards_dir")"

  python3 -c "
import json, sys, glob, os
from didio_filelock import next_seq_id, atomic_write_json
from datetime import datetime, timezone

cards_dir = sys.argv[1]
all_findings = json.loads(sys.argv[2]) + json.loads(sys.argv[3]) + json.loads(sys.argv[4]) + json.loads(sys.argv[5])
now = datetime.now(timezone.utc)

actionable = [f for f in all_findings if f.get('severity') in ('warning','critical')]
if not actionable: sys.exit(0)

by_type = {}
for f in actionable: by_type.setdefault(f.get('type','unknown'), []).append(f)

existing_titles = set()
if os.path.isdir(cards_dir):
    for cf in glob.glob(os.path.join(cards_dir, '*.json')):
        try:
            with open(cf, 'r') as fh:
                card = json.load(fh)
            if card.get('status') in ('incoming','triaging'):
                existing_titles.add(card.get('title',''))
        except Exception: pass

created = []
for ft, findings in by_type.items():
    title = f'[Golf] {ft.replace(\"_\",\" \").title()}'
    if title in existing_titles: continue
    worst_sev = 'critical' if any(f.get('severity')=='critical' for f in findings) else 'warning'
    priority = 'high' if worst_sev == 'critical' else 'medium'
    lines = [f'Golf logistics scanner detected {len(findings)} finding(s):','']
    for f in findings:
        lines.append(f'- **{f.get(\"severity\",\"?\").upper()}**: {f.get(\"detail\",\"\")}')
    body = chr(10).join(lines)

    date_str = now.strftime('%Y%m%d')
    prefix = f'WR-{date_str}-'
    card_id, filepath = next_seq_id(cards_dir, prefix)

    card = {
        'card_id': card_id, 'title': title, 'body': body,
        'source': 'agent', 'created_at': now.strftime('%Y-%m-%dT%H:%M:%SZ'),
        'updated_at': None, 'status': 'incoming', 'priority_suggestion': priority,
        'overlord_assessment': None, 'promoted_to': None,
        'tags': ['golf','logistics',ft], 'source_agent': 'blackhawk-golf',
        'source_feature': None
    }
    atomic_write_json(filepath, card)
    created.append(card_id)

if created: print(f'[golf] Created {len(created)} War Room card(s): {\" \".join(created)}')
else: print('[golf] No new cards created')
" "$cards_dir_py" \
  "$_GOLF_TOKEN_FINDINGS" "$_GOLF_RESOURCE_FINDINGS" \
  "$_GOLF_COST_FINDINGS" "$_GOLF_SCHEDULE_FINDINGS"
}

# ---------------------------------------------------------------------------
# Human-readable budget report generator
# ---------------------------------------------------------------------------
golf_generate_budget_report() {
  local root; root="$(_golf_project_root)"

  # Run token scanner to get data
  _golf_scan_token_budget

  python3 -c "
import json, sys

findings = json.loads(sys.argv[1])

print('=' * 60)
print('  TOKEN BUDGET REPORT')
print('=' * 60)
print()

for f in findings:
    if f.get('type') == 'token_budget_summary':
        m = f.get('metrics', {})
        print(f'Total tokens used:     {m.get(\"total_tokens\", 0):>12,}')
        print(f'Features tracked:      {m.get(\"feature_count\", 0):>12}')
        print(f'Avg per feature:       {m.get(\"avg_per_feature\", 0):>12,}')
        if m.get('budget_limit', 0) > 0:
            pct = (m['budget_used'] / m['budget_limit']) * 100
            print(f'Budget limit:          {m[\"budget_limit\"]:>12,}')
            print(f'Budget used:           {m[\"budget_used\"]:>12,} ({pct:.0f}%)')
        print()
    elif f.get('type') in ('token_budget_critical', 'token_budget_warning'):
        sev = f.get('severity', '?').upper()
        print(f'  [{sev}] {f.get(\"detail\", \"\")}')
        print()
    elif f.get('type') == 'high_token_feature':
        print(f'  [WARN] {f.get(\"detail\", \"\")}')

print('=' * 60)
" "$_GOLF_TOKEN_FINDINGS"
}

# ---------------------------------------------------------------------------
# Human-readable cost report generator
# ---------------------------------------------------------------------------
golf_generate_cost_report() {
  local root; root="$(_golf_project_root)"

  # Run cost scanner to get data
  _golf_scan_cost_projection

  python3 -c "
import json, sys

findings = json.loads(sys.argv[1])

print('=' * 60)
print('  COST PROJECTION REPORT')
print('=' * 60)
print()

for f in findings:
    if f.get('type') == 'cost_projection':
        m = f.get('metrics', {})
        print(f'Historical tokens:     {m.get(\"historical_tokens\", 0):>12,}')
        print(f'Historical cost:       \${m.get(\"historical_cost\", 0):>11.2f}')
        print(f'Avg tokens/feature:    {m.get(\"avg_tokens_per_feature\", 0):>12,}')
        print(f'Cost per 1K tokens:    \${m.get(\"cost_per_1k_tokens\", 0):>11.3f}')
        print()
        print(f'Backlog features:      {m.get(\"backlog_count\", 0):>12}')
        print(f'Projected tokens:      {m.get(\"projected_tokens\", 0):>12,}')
        print(f'Projected cost:        \${m.get(\"projected_cost\", 0):>11.2f}')
        print()
        avg_by_size = m.get('avg_by_size', {})
        if avg_by_size:
            print('Avg tokens by size:')
            for size, avg in sorted(avg_by_size.items()):
                cost = (avg / 1000) * m.get('cost_per_1k_tokens', 0.015)
                print(f'  {size:>8}: {avg:>10,} tokens (\${cost:.2f})')
            print()
    elif f.get('type') == 'cost_projection_warning':
        print(f'  [WARN] {f.get(\"detail\", \"\")}')
        print()

print('=' * 60)
" "$_GOLF_COST_FINDINGS"
}

# ---------------------------------------------------------------------------
# Main entry point
# ---------------------------------------------------------------------------
golf_scan_all() {
  local dry_run=0
  [[ "${1:-}" == "--dry-run" || "${1:-}" == "1" ]] && dry_run=1

  _golf_scan_token_budget
  _golf_scan_resources
  _golf_scan_cost_projection
  _golf_scan_schedule

  local overall
  overall="$(_golf_worst_status "$_GOLF_TOKEN_STATUS" "$_GOLF_RESOURCE_STATUS" "$_GOLF_COST_STATUS" "$_GOLF_SCHEDULE_STATUS")"

  local report_file
  report_file="$(_golf_write_report "$overall")"

  if [[ $dry_run -eq 0 ]]; then
    _golf_create_cards
  fi

  local mode="Scan"
  [[ $dry_run -eq 1 ]] && mode="DRY RUN"
  echo "[golf] ${mode} complete: token=${_GOLF_TOKEN_STATUS} resource=${_GOLF_RESOURCE_STATUS} cost=${_GOLF_COST_STATUS} schedule=${_GOLF_SCHEDULE_STATUS} overall=${overall}"
  if [[ -n "${report_file:-}" ]]; then
    echo "[golf] Report: ${report_file}"
  fi
}
