#!/usr/bin/env bash
# predictive-scheduler.sh -- Predictive Scheduler library (F87).
#
# Source this file (do NOT execute directly):
#   source "$DIDIO_HOME/lib/predictive-scheduler.sh"
#
# Scanners:
#   _pred_scan_schedule     Read predicted schedule, report totals and risks
#   _pred_scan_conflicts    Run conflict detection, report conflicts found
#   _pred_scan_accuracy     Compare past predictions with actuals
#   _pred_scan_capacity     Compute peak parallelism and idle periods
#
# Main entry:
#   pred_scan_all [--dry-run]   Run all scanners, write report, create cards

# -- Guard: only source once --
[[ -n "${_PRED_SCHEDULER_LOADED:-}" ]] && return 0
_PRED_SCHEDULER_LOADED=1

# -- Resolve lib dir for didio_filelock --
_PRED_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export PYTHONPATH="${_PRED_LIB_DIR}${PYTHONPATH:+:$PYTHONPATH}"

_pred_project_root() {
  if [[ -n "${DIDIO_PROJECT_ROOT:-}" ]]; then echo "$DIDIO_PROJECT_ROOT"
  elif [[ -n "${PROJECT_ROOT:-}" ]]; then echo "$PROJECT_ROOT"
  else echo "$PWD"; fi
}

_pred_native_path() {
  if command -v cygpath &>/dev/null; then cygpath -m "$1"; else echo "$1"; fi
}

# Scanner result variables
_PRED_SCHEDULE_STATUS="ok";   _PRED_SCHEDULE_FINDINGS="[]"
_PRED_CONFLICTS_STATUS="ok";  _PRED_CONFLICTS_FINDINGS="[]"
_PRED_ACCURACY_STATUS="ok";   _PRED_ACCURACY_FINDINGS="[]"
_PRED_CAPACITY_STATUS="ok";   _PRED_CAPACITY_FINDINGS="[]"

_pred_now_iso() { date -u +"%Y-%m-%dT%H:%M:%SZ"; }
_pred_timestamp_id() { date -u +"%Y%m%d-%H%M%S"; }

_pred_worst_status() {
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
# Config reader helper
# ---------------------------------------------------------------------------
_pred_read_config() {
  local root; root="$(_pred_project_root)"
  local config_file="$root/didio.config.json"
  local config_py; config_py="$(_pred_native_path "$config_file")"

  python3 -c "
import json, sys
try:
    with open(sys.argv[1], 'r') as f: d = json.load(f)
    ps = d.get('predictive_scheduler', {})
    print(json.dumps(ps))
except: print('{}')
" "$config_py" 2>/dev/null || echo "{}"
}

# ---------------------------------------------------------------------------
# Core: Estimate duration for a feature
# ---------------------------------------------------------------------------
pred_estimate_duration() {
  local feature_id="${1:?pred_estimate_duration requires feature_id}"
  local root; root="$(_pred_project_root)"
  local root_py; root_py="$(_pred_native_path "$root")"

  python3 -c "
import json, sys, os, glob

feature_id = sys.argv[1]
root = sys.argv[2]

# Read config
config_path = os.path.join(root, 'didio.config.json')
config = {}
try:
    with open(config_path, 'r') as f: config = json.load(f)
except: pass

ps = config.get('predictive_scheduler', {})
defaults = ps.get('default_duration_minutes', {'small': 30, 'medium': 60, 'large': 120})
thresholds = ps.get('size_threshold_tasks', {'small': 3, 'medium': 6})

# Try to find plan/task count for the feature
task_count = 0
plan_found = False

# Check tasks/features/<FXX>/ directory for task files
feat_dir = os.path.join(root, 'tasks', 'features', feature_id)
if os.path.isdir(feat_dir):
    # Count task files (*.md excluding README)
    task_files = [f for f in os.listdir(feat_dir) if f.endswith('.md') and 'README' not in f.upper()]
    if task_files:
        task_count = len(task_files)
        plan_found = True

# Also check pipeline state for stage count
if not plan_found:
    state_path = os.path.join(root, 'logs', 'agents', f'pipeline-{feature_id}.state.json')
    if os.path.isfile(state_path):
        try:
            with open(state_path) as f:
                state = json.load(f)
            stages = state.get('stages', {})
            if stages:
                task_count = len(stages)
                plan_found = True
        except: pass

# Determine size category
if not plan_found:
    # Default to medium when no plan exists
    size = 'medium'
else:
    small_max = thresholds.get('small', 3)
    medium_max = thresholds.get('medium', 6)
    if task_count <= small_max:
        size = 'small'
    elif task_count <= medium_max:
        size = 'medium'
    else:
        size = 'large'

duration = defaults.get(size, 60)
result = {
    'feature_id': feature_id,
    'task_count': task_count,
    'plan_found': plan_found,
    'size_category': size,
    'estimated_minutes': duration
}
print(json.dumps(result))
" "$feature_id" "$root_py" 2>/dev/null || echo '{"feature_id":"'$feature_id'","task_count":0,"plan_found":false,"size_category":"medium","estimated_minutes":60}'
}

# ---------------------------------------------------------------------------
# Core: Plan schedule from backlog
# ---------------------------------------------------------------------------
pred_plan_schedule() {
  local root; root="$(_pred_project_root)"
  local root_py; root_py="$(_pred_native_path "$root")"

  python3 -c "
import json, sys, os, glob
from datetime import datetime, timezone, timedelta

root = sys.argv[1]

# Read config
config_path = os.path.join(root, 'didio.config.json')
config = {}
try:
    with open(config_path, 'r') as f: config = json.load(f)
except: pass

ps = config.get('predictive_scheduler', {})
defaults = ps.get('default_duration_minutes', {'small': 30, 'medium': 60, 'large': 120})
thresholds = ps.get('size_threshold_tasks', {'small': 3, 'medium': 6})
max_parallel = ps.get('max_parallel_features', 2)
buffer_minutes = ps.get('conflict_buffer_minutes', 10)

now = datetime.now(timezone.utc)
schedule = []

# Find features with plans (task dirs) but no pipeline state (not started)
tasks_dir = os.path.join(root, 'tasks', 'features')
state_dir = os.path.join(root, 'logs', 'agents')

planned_features = []
if os.path.isdir(tasks_dir):
    for feat_name in sorted(os.listdir(tasks_dir)):
        feat_path = os.path.join(tasks_dir, feat_name)
        if not os.path.isdir(feat_path): continue
        # Check it has task files
        task_files = [f for f in os.listdir(feat_path) if f.endswith('.md') and 'README' not in f.upper()]
        if not task_files: continue
        # Check no pipeline state (not yet started)
        state_file = os.path.join(state_dir, f'pipeline-{feat_name}.state.json')
        if os.path.isfile(state_file):
            try:
                with open(state_file) as f:
                    st = json.load(f)
                if st.get('status') in ('done', 'running', 'failed'): continue
            except: pass
        task_count = len(task_files)
        small_max = thresholds.get('small', 3)
        medium_max = thresholds.get('medium', 6)
        if task_count <= small_max: size = 'small'
        elif task_count <= medium_max: size = 'medium'
        else: size = 'large'
        duration = defaults.get(size, 60)
        planned_features.append({
            'feature_id': feat_name,
            'task_count': task_count,
            'size_category': size,
            'estimated_minutes': duration
        })

# Schedule features with parallelism constraints
# Simple slot-based scheduler
slots = [now] * max_parallel  # each slot tracks when it becomes free

for feat in planned_features:
    # Pick the earliest available slot
    earliest_idx = 0
    for i, t in enumerate(slots):
        if t < slots[earliest_idx]:
            earliest_idx = i
    start_time = slots[earliest_idx]
    end_time = start_time + timedelta(minutes=feat['estimated_minutes'] + buffer_minutes)
    slots[earliest_idx] = end_time

    schedule.append({
        'feature_id': feat['feature_id'],
        'task_count': feat['task_count'],
        'size_category': feat['size_category'],
        'estimated_minutes': feat['estimated_minutes'],
        'estimated_start': start_time.strftime('%Y-%m-%dT%H:%M:%SZ'),
        'estimated_end': end_time.strftime('%Y-%m-%dT%H:%M:%SZ'),
        'slot': earliest_idx
    })

# Write schedule file
schedule_data = {
    'generated_at': now.strftime('%Y-%m-%dT%H:%M:%SZ'),
    'config': {
        'max_parallel': max_parallel,
        'buffer_minutes': buffer_minutes,
        'defaults': defaults,
        'thresholds': thresholds
    },
    'features': schedule,
    'summary': {
        'total_features': len(schedule),
        'total_estimated_minutes': sum(f['estimated_minutes'] for f in schedule),
        'estimated_completion': max((f['estimated_end'] for f in schedule), default=now.strftime('%Y-%m-%dT%H:%M:%SZ'))
    }
}

schedule_path = os.path.join(root, 'logs', 'agents', 'predicted-schedule.json')
os.makedirs(os.path.dirname(schedule_path), exist_ok=True)
with open(schedule_path, 'w') as f:
    json.dump(schedule_data, f, indent=2)
    f.write('\n')

print(json.dumps(schedule_data))
" "$root_py" 2>/dev/null || echo '{"features":[],"summary":{"total_features":0}}'
}

# ---------------------------------------------------------------------------
# Core: Detect scheduling conflicts
# ---------------------------------------------------------------------------
pred_detect_conflicts() {
  local root; root="$(_pred_project_root)"
  local root_py; root_py="$(_pred_native_path "$root")"

  python3 -c "
import json, sys, os
from datetime import datetime, timezone

root = sys.argv[1]
schedule_path = os.path.join(root, 'logs', 'agents', 'predicted-schedule.json')

if not os.path.isfile(schedule_path):
    print(json.dumps({'conflicts': [], 'total': 0}))
    sys.exit(0)

try:
    with open(schedule_path) as f:
        data = json.load(f)
except:
    print(json.dumps({'conflicts': [], 'total': 0}))
    sys.exit(0)

features = data.get('features', [])
conflicts = []

# Check for time overlaps within same slot
slot_features = {}
for feat in features:
    slot = feat.get('slot', 0)
    slot_features.setdefault(slot, []).append(feat)

# Features in different slots that overlap in time
for i, f1 in enumerate(features):
    for f2 in features[i+1:]:
        if f1.get('slot') == f2.get('slot'): continue
        # Check time overlap
        s1 = f1.get('estimated_start', '')
        e1 = f1.get('estimated_end', '')
        s2 = f2.get('estimated_start', '')
        e2 = f2.get('estimated_end', '')
        try:
            start1 = datetime.fromisoformat(s1.replace('Z', '+00:00'))
            end1 = datetime.fromisoformat(e1.replace('Z', '+00:00'))
            start2 = datetime.fromisoformat(s2.replace('Z', '+00:00'))
            end2 = datetime.fromisoformat(e2.replace('Z', '+00:00'))
        except: continue
        if start1 < end2 and start2 < end1:
            conflicts.append({
                'type': 'parallel_overlap',
                'features': [f1['feature_id'], f2['feature_id']],
                'detail': f'{f1[\"feature_id\"]} (slot {f1.get(\"slot\",0)}) overlaps with {f2[\"feature_id\"]} (slot {f2.get(\"slot\",0)})',
                'severity': 'info'
            })

# Check for large features competing for agent time
large_parallel = [f for f in features if f.get('size_category') == 'large']
if len(large_parallel) > 1:
    # Check if any two large features overlap
    for i, f1 in enumerate(large_parallel):
        for f2 in large_parallel[i+1:]:
            try:
                s1 = datetime.fromisoformat(f1['estimated_start'].replace('Z', '+00:00'))
                e1 = datetime.fromisoformat(f1['estimated_end'].replace('Z', '+00:00'))
                s2 = datetime.fromisoformat(f2['estimated_start'].replace('Z', '+00:00'))
                e2 = datetime.fromisoformat(f2['estimated_end'].replace('Z', '+00:00'))
            except: continue
            if s1 < e2 and s2 < e1:
                conflicts.append({
                    'type': 'large_feature_contention',
                    'features': [f1['feature_id'], f2['feature_id']],
                    'detail': f'Large features {f1[\"feature_id\"]} and {f2[\"feature_id\"]} compete for agent time simultaneously',
                    'severity': 'warning'
                })

result = {'conflicts': conflicts, 'total': len(conflicts)}
print(json.dumps(result))
" "$root_py" 2>/dev/null || echo '{"conflicts":[],"total":0}'
}

# ---------------------------------------------------------------------------
# Core: Generate calendar view
# ---------------------------------------------------------------------------
pred_generate_calendar() {
  local root; root="$(_pred_project_root)"
  local root_py; root_py="$(_pred_native_path "$root")"

  python3 -c "
import json, sys, os
from datetime import datetime, timezone, timedelta

root = sys.argv[1]

# Read config for calendar_days_ahead
config_path = os.path.join(root, 'didio.config.json')
config = {}
try:
    with open(config_path, 'r') as f: config = json.load(f)
except: pass
ps = config.get('predictive_scheduler', {})
days_ahead = ps.get('calendar_days_ahead', 14)

schedule_path = os.path.join(root, 'logs', 'agents', 'predicted-schedule.json')
if not os.path.isfile(schedule_path):
    print('No predicted schedule found. Run \"didio schedule plan\" first.')
    sys.exit(0)

try:
    with open(schedule_path) as f:
        data = json.load(f)
except:
    print('Error reading predicted schedule.')
    sys.exit(1)

features = data.get('features', [])
now = datetime.now(timezone.utc)

print('=' * 60)
print('  PREDICTIVE SCHEDULE - CALENDAR VIEW')
print('=' * 60)
print()
print(f'Generated: {now.strftime(\"%Y-%m-%d %H:%M UTC\")}')
print(f'Features planned: {len(features)}')
summary = data.get('summary', {})
if summary.get('total_estimated_minutes'):
    hours = summary['total_estimated_minutes'] / 60
    print(f'Total estimated time: {hours:.1f} hours')
print()

if not features:
    print('No features in schedule.')
    sys.exit(0)

# Group features by day
by_day = {}
for feat in features:
    try:
        start = datetime.fromisoformat(feat['estimated_start'].replace('Z', '+00:00'))
        end = datetime.fromisoformat(feat['estimated_end'].replace('Z', '+00:00'))
    except: continue
    day_key = start.strftime('%Y-%m-%d')
    by_day.setdefault(day_key, []).append(feat)

# Print day by day
current = now.replace(hour=0, minute=0, second=0, microsecond=0)
for day_offset in range(days_ahead):
    day = current + timedelta(days=day_offset)
    day_key = day.strftime('%Y-%m-%d')
    day_name = day.strftime('%A')
    feats = by_day.get(day_key, [])
    if not feats: continue

    print(f'--- {day_key} ({day_name}) ---')
    for feat in feats:
        try:
            start = datetime.fromisoformat(feat['estimated_start'].replace('Z', '+00:00'))
            end = datetime.fromisoformat(feat['estimated_end'].replace('Z', '+00:00'))
            start_str = start.strftime('%H:%M')
            end_str = end.strftime('%H:%M')
        except:
            start_str = '??:??'
            end_str = '??:??'
        size_badge = feat.get('size_category', '?')[0].upper()
        print(f'  [{size_badge}] {feat[\"feature_id\"]:8} {start_str}-{end_str} ({feat.get(\"estimated_minutes\",\"?\")}min, slot {feat.get(\"slot\",\"?\")})')
    print()

print('=' * 60)
print('Legend: [S]=Small [M]=Medium [L]=Large')
print('=' * 60)
" "$root_py" 2>/dev/null
}

# ---------------------------------------------------------------------------
# Core: Compare predicted vs actual
# ---------------------------------------------------------------------------
pred_compare_actual() {
  local root; root="$(_pred_project_root)"
  local root_py; root_py="$(_pred_native_path "$root")"

  python3 -c "
import json, sys, os, glob
from datetime import datetime, timezone

root = sys.argv[1]
schedule_path = os.path.join(root, 'logs', 'agents', 'predicted-schedule.json')
state_dir = os.path.join(root, 'logs', 'agents')

if not os.path.isfile(schedule_path):
    print(json.dumps({'comparisons': [], 'accuracy': {}}))
    sys.exit(0)

try:
    with open(schedule_path) as f:
        sched = json.load(f)
except:
    print(json.dumps({'comparisons': [], 'accuracy': {}}))
    sys.exit(0)

comparisons = []
errors = []

for feat in sched.get('features', []):
    fid = feat.get('feature_id', '')
    state_path = os.path.join(state_dir, f'pipeline-{fid}.state.json')
    if not os.path.isfile(state_path): continue

    try:
        with open(state_path) as f:
            state = json.load(f)
    except: continue

    if state.get('status') != 'done': continue

    # Try to compute actual duration from state timestamps
    created = state.get('created_at', '')
    updated = state.get('updated_at', '')
    if not created or not updated: continue

    try:
        start_t = datetime.fromisoformat(created.replace('Z', '+00:00'))
        end_t = datetime.fromisoformat(updated.replace('Z', '+00:00'))
        actual_minutes = (end_t - start_t).total_seconds() / 60
    except: continue

    predicted_minutes = feat.get('estimated_minutes', 0)
    error = actual_minutes - predicted_minutes
    abs_error = abs(error)
    pct_error = (abs_error / actual_minutes * 100) if actual_minutes > 0 else 0

    comparisons.append({
        'feature_id': fid,
        'predicted_minutes': predicted_minutes,
        'actual_minutes': round(actual_minutes, 1),
        'error_minutes': round(error, 1),
        'abs_error_minutes': round(abs_error, 1),
        'pct_error': round(pct_error, 1),
        'direction': 'over' if error < 0 else 'under' if error > 0 else 'exact'
    })
    errors.append(abs_error)

# Compute accuracy metrics
accuracy = {}
if errors:
    mean_abs_error = sum(errors) / len(errors)
    # Read accuracy target from config
    config_path = os.path.join(root, 'didio.config.json')
    target_pct = 20
    try:
        with open(config_path) as f:
            cfg = json.load(f)
        target_pct = cfg.get('predictive_scheduler', {}).get('accuracy_target_pct', 20)
    except: pass

    within_target = sum(1 for c in comparisons if c['pct_error'] <= target_pct)
    accuracy = {
        'mean_absolute_error_minutes': round(mean_abs_error, 1),
        'within_target_pct': round(within_target / len(comparisons) * 100, 1) if comparisons else 0,
        'target_pct': target_pct,
        'total_compared': len(comparisons),
        'over_estimated': sum(1 for c in comparisons if c['direction'] == 'over'),
        'under_estimated': sum(1 for c in comparisons if c['direction'] == 'under')
    }

result = {'comparisons': comparisons, 'accuracy': accuracy}
print(json.dumps(result))
" "$root_py" 2>/dev/null || echo '{"comparisons":[],"accuracy":{}}'
}

# ---------------------------------------------------------------------------
# Scanner: Schedule
# ---------------------------------------------------------------------------
_pred_scan_schedule() {
  local root; root="$(_pred_project_root)"
  local root_py; root_py="$(_pred_native_path "$root")"

  local result
  result="$(python3 -c "
import json, sys, os
from datetime import datetime, timezone

root = sys.argv[1]
schedule_path = os.path.join(root, 'logs', 'agents', 'predicted-schedule.json')
findings = []

if not os.path.isfile(schedule_path):
    findings.append({
        'type': 'no_schedule',
        'detail': 'No predicted schedule found. Run \"didio schedule plan\" to create one.',
        'severity': 'info'
    })
    print(json.dumps({'status': 'ok', 'findings': findings}))
    sys.exit(0)

try:
    with open(schedule_path) as f:
        data = json.load(f)
except:
    findings.append({'type': 'schedule_error', 'detail': 'Error reading predicted schedule', 'severity': 'warning'})
    print(json.dumps({'status': 'warning', 'findings': findings}))
    sys.exit(0)

features = data.get('features', [])
summary = data.get('summary', {})

total = summary.get('total_features', len(features))
total_min = summary.get('total_estimated_minutes', 0)
completion = summary.get('estimated_completion', 'unknown')

findings.append({
    'type': 'schedule_summary',
    'detail': f'{total} features planned, {total_min} estimated minutes, completion: {completion}',
    'severity': 'info',
    'total_features': total,
    'total_minutes': total_min,
    'completion': completion
})

# Flag features at risk (large + late in schedule)
for feat in features:
    if feat.get('size_category') == 'large':
        findings.append({
            'type': 'feature_at_risk',
            'detail': f'{feat[\"feature_id\"]} is large ({feat.get(\"estimated_minutes\",0)}min) and may impact schedule',
            'severity': 'warning',
            'feature_id': feat['feature_id']
        })

worst = 'ok'
for f in findings:
    if f.get('severity') == 'critical': worst = 'critical'; break
    elif f.get('severity') == 'warning': worst = 'warning'
print(json.dumps({'status': worst, 'findings': findings}))
" "$root_py" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _PRED_SCHEDULE_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _PRED_SCHEDULE_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Scanner: Conflicts
# ---------------------------------------------------------------------------
_pred_scan_conflicts() {
  local root; root="$(_pred_project_root)"

  local conflicts_json
  conflicts_json="$(pred_detect_conflicts)"

  local result
  result="$(python3 -c "
import json, sys

data = json.loads(sys.argv[1])
conflicts = data.get('conflicts', [])
total = data.get('total', 0)
findings = []

if total > 0:
    warnings = [c for c in conflicts if c.get('severity') == 'warning']
    infos = [c for c in conflicts if c.get('severity') == 'info']
    findings.append({
        'type': 'conflicts_found',
        'detail': f'{total} scheduling conflict(s) found ({len(warnings)} warning, {len(infos)} info)',
        'severity': 'warning' if warnings else 'info',
        'total': total
    })
    for c in conflicts:
        findings.append({
            'type': c.get('type', 'conflict'),
            'detail': c.get('detail', ''),
            'severity': c.get('severity', 'info'),
            'features': c.get('features', [])
        })
else:
    findings.append({
        'type': 'no_conflicts',
        'detail': 'No scheduling conflicts detected',
        'severity': 'info'
    })

worst = 'ok'
for f in findings:
    if f.get('severity') == 'critical': worst = 'critical'; break
    elif f.get('severity') == 'warning': worst = 'warning'
print(json.dumps({'status': worst, 'findings': findings}))
" "$conflicts_json" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _PRED_CONFLICTS_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _PRED_CONFLICTS_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Scanner: Accuracy
# ---------------------------------------------------------------------------
_pred_scan_accuracy() {
  local root; root="$(_pred_project_root)"

  local comparison_json
  comparison_json="$(pred_compare_actual)"

  local result
  result="$(python3 -c "
import json, sys

data = json.loads(sys.argv[1])
comparisons = data.get('comparisons', [])
accuracy = data.get('accuracy', {})
findings = []

if not comparisons:
    findings.append({
        'type': 'no_accuracy_data',
        'detail': 'No completed features to compare predictions against',
        'severity': 'info'
    })
else:
    mae = accuracy.get('mean_absolute_error_minutes', 0)
    within = accuracy.get('within_target_pct', 0)
    target = accuracy.get('target_pct', 20)
    total = accuracy.get('total_compared', 0)
    over = accuracy.get('over_estimated', 0)
    under = accuracy.get('under_estimated', 0)

    findings.append({
        'type': 'accuracy_summary',
        'detail': f'Prediction accuracy: MAE={mae:.1f}min, {within:.0f}% within {target}% target ({total} features compared, {over} over-estimated, {under} under-estimated)',
        'severity': 'info' if within >= 50 else 'warning',
        'mae': mae,
        'within_target_pct': within,
        'total_compared': total
    })

    if within < 50:
        findings.append({
            'type': 'low_accuracy',
            'detail': f'Prediction accuracy ({within:.0f}%) is below 50% threshold',
            'severity': 'warning'
        })

worst = 'ok'
for f in findings:
    if f.get('severity') == 'critical': worst = 'critical'; break
    elif f.get('severity') == 'warning': worst = 'warning'
print(json.dumps({'status': worst, 'findings': findings}))
" "$comparison_json" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _PRED_ACCURACY_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _PRED_ACCURACY_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Scanner: Capacity
# ---------------------------------------------------------------------------
_pred_scan_capacity() {
  local root; root="$(_pred_project_root)"
  local root_py; root_py="$(_pred_native_path "$root")"

  local result
  result="$(python3 -c "
import json, sys, os
from datetime import datetime, timezone, timedelta

root = sys.argv[1]
schedule_path = os.path.join(root, 'logs', 'agents', 'predicted-schedule.json')
findings = []

if not os.path.isfile(schedule_path):
    findings.append({
        'type': 'no_capacity_data',
        'detail': 'No predicted schedule found for capacity analysis',
        'severity': 'info'
    })
    print(json.dumps({'status': 'ok', 'findings': findings}))
    sys.exit(0)

try:
    with open(schedule_path) as f:
        data = json.load(f)
except:
    findings.append({'type': 'capacity_error', 'detail': 'Error reading schedule', 'severity': 'warning'})
    print(json.dumps({'status': 'warning', 'findings': findings}))
    sys.exit(0)

features = data.get('features', [])
config = data.get('config', {})
max_parallel = config.get('max_parallel', 2)

if not features:
    findings.append({
        'type': 'no_features',
        'detail': 'No features in schedule for capacity analysis',
        'severity': 'info'
    })
    print(json.dumps({'status': 'ok', 'findings': findings}))
    sys.exit(0)

# Compute peak parallelism at any point in time
# Sample every 10 minutes
time_points = []
for feat in features:
    try:
        start = datetime.fromisoformat(feat['estimated_start'].replace('Z', '+00:00'))
        end = datetime.fromisoformat(feat['estimated_end'].replace('Z', '+00:00'))
        time_points.append(('start', start, feat['feature_id']))
        time_points.append(('end', end, feat['feature_id']))
    except: continue

time_points.sort(key=lambda x: x[1])

peak_parallel = 0
current_parallel = 0
active_features = set()
for event_type, _, fid in time_points:
    if event_type == 'start':
        active_features.add(fid)
        current_parallel = len(active_features)
    else:
        active_features.discard(fid)
        current_parallel = len(active_features)
    peak_parallel = max(peak_parallel, current_parallel)

# Compute total scheduled time and total calendar time
try:
    first_start = min(datetime.fromisoformat(f['estimated_start'].replace('Z', '+00:00')) for f in features)
    last_end = max(datetime.fromisoformat(f['estimated_end'].replace('Z', '+00:00')) for f in features)
    calendar_minutes = (last_end - first_start).total_seconds() / 60
except:
    calendar_minutes = 0

total_work_minutes = sum(f.get('estimated_minutes', 0) for f in features)
utilization_pct = (total_work_minutes / (calendar_minutes * max_parallel) * 100) if (calendar_minutes > 0 and max_parallel > 0) else 0

findings.append({
    'type': 'capacity_summary',
    'detail': f'Peak parallelism: {peak_parallel} (configured max: {max_parallel}). Utilization: {utilization_pct:.0f}%',
    'severity': 'info',
    'peak_parallel': peak_parallel,
    'max_parallel': max_parallel,
    'utilization_pct': round(utilization_pct, 1),
    'total_work_minutes': total_work_minutes,
    'calendar_minutes': round(calendar_minutes, 1)
})

# Suggest adjustments
if peak_parallel < max_parallel and utilization_pct < 50:
    findings.append({
        'type': 'low_utilization',
        'detail': f'Low utilization ({utilization_pct:.0f}%). Consider reducing max_parallel_features from {max_parallel} to {peak_parallel}',
        'severity': 'info'
    })
elif peak_parallel >= max_parallel and total_work_minutes > calendar_minutes * max_parallel * 0.8:
    findings.append({
        'type': 'high_utilization',
        'detail': f'High utilization ({utilization_pct:.0f}%). Consider increasing max_parallel_features from {max_parallel}',
        'severity': 'warning'
    })

worst = 'ok'
for f in findings:
    if f.get('severity') == 'critical': worst = 'critical'; break
    elif f.get('severity') == 'warning': worst = 'warning'
print(json.dumps({'status': worst, 'findings': findings}))
" "$root_py" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _PRED_CAPACITY_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _PRED_CAPACITY_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Report writer
# ---------------------------------------------------------------------------
_pred_write_report() {
  local root; root="$(_pred_project_root)"
  local report_dir="$root/logs/agents"
  local report_dir_py; report_dir_py="$(_pred_native_path "$report_dir")"
  local ts; ts="$(_pred_timestamp_id)"
  local report_file="$report_dir/pred-report-${ts}.json"
  local report_file_py; report_file_py="$(_pred_native_path "$report_file")"
  local overall="$1"

  mkdir -p "$report_dir"

  python3 -c "
import json, sys, glob, os
from datetime import datetime, timezone

report_file = sys.argv[1]; report_dir = sys.argv[2]; overall = sys.argv[3]
schedule_s = sys.argv[4]; schedule_f = sys.argv[5]
conflicts_s = sys.argv[6]; conflicts_f = sys.argv[7]
accuracy_s = sys.argv[8]; accuracy_f = sys.argv[9]
capacity_s = sys.argv[10]; capacity_f = sys.argv[11]

now = datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')
all_f = json.loads(schedule_f) + json.loads(conflicts_f) + json.loads(accuracy_f) + json.loads(capacity_f)

report = {
    'agent': 'predictive-scheduler',
    'report_id': 'PS-' + os.path.basename(report_file).replace('pred-report-','').replace('.json',''),
    'timestamp': now,
    'scanners': {
        'schedule': {'status': schedule_s, 'findings': json.loads(schedule_f)},
        'conflicts': {'status': conflicts_s, 'findings': json.loads(conflicts_f)},
        'accuracy': {'status': accuracy_s, 'findings': json.loads(accuracy_f)},
        'capacity': {'status': capacity_s, 'findings': json.loads(capacity_f)}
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

reports = sorted(glob.glob(os.path.join(report_dir, 'pred-report-*.json')))
while len(reports) > 50: os.remove(reports.pop(0))

print(report_file)
" "$report_file_py" "$report_dir_py" "$overall" \
  "$_PRED_SCHEDULE_STATUS" "$_PRED_SCHEDULE_FINDINGS" \
  "$_PRED_CONFLICTS_STATUS" "$_PRED_CONFLICTS_FINDINGS" \
  "$_PRED_ACCURACY_STATUS" "$_PRED_ACCURACY_FINDINGS" \
  "$_PRED_CAPACITY_STATUS" "$_PRED_CAPACITY_FINDINGS"
}

# ---------------------------------------------------------------------------
# Card creator
# ---------------------------------------------------------------------------
_pred_create_cards() {
  local root; root="$(_pred_project_root)"
  local cards_dir="$root/logs/warroom/cards"
  local cards_dir_py; cards_dir_py="$(_pred_native_path "$cards_dir")"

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
    title = f'[PredScheduler] {ft.replace(\"_\",\" \").title()}'
    if title in existing_titles: continue
    worst_sev = 'critical' if any(f.get('severity')=='critical' for f in findings) else 'warning'
    priority = 'high' if worst_sev == 'critical' else 'medium'
    lines = [f'Predictive scheduler detected {len(findings)} finding(s):','']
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
        'tags': ['predictive-scheduler', ft], 'source_agent': 'predictive-scheduler',
        'source_feature': None
    }
    atomic_write_json(filepath, card)
    created.append(card_id)

if created: print(f'[pred] Created {len(created)} War Room card(s): {\" \".join(created)}')
else: print('[pred] No new cards created')
" "$cards_dir_py" \
  "$_PRED_SCHEDULE_FINDINGS" "$_PRED_CONFLICTS_FINDINGS" \
  "$_PRED_ACCURACY_FINDINGS" "$_PRED_CAPACITY_FINDINGS"
}

# ---------------------------------------------------------------------------
# Human-readable report generators
# ---------------------------------------------------------------------------
pred_generate_schedule_report() {
  local root; root="$(_pred_project_root)"
  local root_py; root_py="$(_pred_native_path "$root")"

  _pred_scan_schedule

  python3 -c "
import json, sys

findings = json.loads(sys.argv[1])

print('=' * 60)
print('  PREDICTIVE SCHEDULE REPORT')
print('=' * 60)
print()

for f in findings:
    sev = f.get('severity', 'info').upper()
    print(f'  [{sev:8}] {f.get(\"detail\",\"\")}')

print()
print('=' * 60)
" "$_PRED_SCHEDULE_FINDINGS"
}

pred_generate_calendar_view() {
  pred_generate_calendar
}

# ---------------------------------------------------------------------------
# Main entry point
# ---------------------------------------------------------------------------
pred_scan_all() {
  local dry_run=0
  [[ "${1:-}" == "--dry-run" || "${1:-}" == "1" ]] && dry_run=1

  _pred_scan_schedule
  _pred_scan_conflicts
  _pred_scan_accuracy
  _pred_scan_capacity

  local overall
  overall="$(_pred_worst_status "$_PRED_SCHEDULE_STATUS" "$_PRED_CONFLICTS_STATUS" "$_PRED_ACCURACY_STATUS" "$_PRED_CAPACITY_STATUS")"

  local report_file
  report_file="$(_pred_write_report "$overall")"

  if [[ $dry_run -eq 0 ]]; then
    _pred_create_cards
  fi

  local mode="Scan"
  [[ $dry_run -eq 1 ]] && mode="DRY RUN"
  echo "[pred] ${mode} complete: schedule=${_PRED_SCHEDULE_STATUS} conflicts=${_PRED_CONFLICTS_STATUS} accuracy=${_PRED_ACCURACY_STATUS} capacity=${_PRED_CAPACITY_STATUS} overall=${overall}"
  if [[ -n "${report_file:-}" ]]; then
    echo "[pred] Report: ${report_file}"
  fi
}
