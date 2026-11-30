#!/usr/bin/env bash
# india-analytics.sh -- Black Hawk India analytics scanner library.
#
# Source this file (do NOT execute directly):
#   source "$DIDIO_HOME/lib/india-analytics.sh"
#
# Scanners:
#   _india_scan_velocity       Velocity metrics (features/week over rolling windows)
#   _india_scan_bottlenecks    Stage bottleneck detection (slowest stages)
#   _india_scan_trends         Trend analysis (cycle time, throughput linear regression)
#   _india_scan_forecast       Sprint forecasting (backlog vs velocity)
#
# Main entry:
#   india_scan_all [--dry-run]   Run all scanners, write report, create cards

# -- Resolve lib dir for didio_filelock --
_INDIA_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export PYTHONPATH="${_INDIA_LIB_DIR}${PYTHONPATH:+:$PYTHONPATH}"

_india_project_root() {
  if [[ -n "${DIDIO_PROJECT_ROOT:-}" ]]; then echo "$DIDIO_PROJECT_ROOT"
  elif [[ -n "${PROJECT_ROOT:-}" ]]; then echo "$PROJECT_ROOT"
  else echo "$PWD"; fi
}

_india_native_path() {
  if command -v cygpath &>/dev/null; then cygpath -m "$1"; else echo "$1"; fi
}

# Scanner result variables
_INDIA_VELOCITY_STATUS="ok";     _INDIA_VELOCITY_FINDINGS="[]"
_INDIA_BOTTLENECK_STATUS="ok";   _INDIA_BOTTLENECK_FINDINGS="[]"
_INDIA_TREND_STATUS="ok";        _INDIA_TREND_FINDINGS="[]"
_INDIA_FORECAST_STATUS="ok";     _INDIA_FORECAST_FINDINGS="[]"

_india_now_iso() { date -u +"%Y-%m-%dT%H:%M:%SZ"; }
_india_timestamp_id() { date -u +"%Y%m%d-%H%M%S"; }

_india_worst_status() {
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
# Scanner: Velocity
# ---------------------------------------------------------------------------
_india_scan_velocity() {
  local root; root="$(_india_project_root)"
  local root_py; root_py="$(_india_native_path "$root")"
  local state_dir="$root/logs/agents"
  local state_dir_py; state_dir_py="$(_india_native_path "$state_dir")"
  local config_file="$root/didio.config.json"
  local config_py; config_py="$(_india_native_path "$config_file")"

  local result
  result="$(python3 -c "
import json, glob, sys, os
from datetime import datetime, timezone, timedelta

state_dir = sys.argv[1]
config_file = sys.argv[2]

# Read velocity windows from config
windows = [7, 14, 30]
try:
    with open(config_file, 'r') as f:
        cfg = json.load(f)
    w = cfg.get('meta_agents', {}).get('blackhawk_india', {}).get('velocity_windows_days', [])
    if w:
        windows = [int(x) for x in w]
except Exception:
    pass

findings = []
now = datetime.now(timezone.utc)

# Collect completed features with timestamps
completed = []
if os.path.isdir(state_dir):
    for f in sorted(glob.glob(os.path.join(state_dir, 'pipeline-*.state.json'))):
        try:
            with open(f, 'r') as fh:
                d = json.load(fh)
        except Exception:
            continue

        status = d.get('status', '')
        exit_code = d.get('exit_code')
        updated_at = d.get('updated_at', '')

        if status == 'done' and (exit_code is None or exit_code == 0):
            try:
                ts = datetime.fromisoformat(updated_at.replace('Z', '+00:00'))
                completed.append({'feature': d.get('feature', '?'), 'completed_at': ts})
            except Exception:
                continue

if not completed:
    findings.append({
        'type': 'no_velocity_data',
        'detail': 'No completed pipelines found for velocity calculation',
        'severity': 'info'
    })
    print(json.dumps({'status': 'ok', 'findings': findings}))
    sys.exit(0)

# Compute velocity per window
velocities = {}
for w in windows:
    cutoff = now - timedelta(days=w)
    count = sum(1 for c in completed if c['completed_at'] >= cutoff)
    vel = count / (w / 7) if w > 0 else 0
    velocities[w] = {'count': count, 'velocity_per_week': round(vel, 2)}

# Detect acceleration/deceleration
accel = 'stable'
if len(windows) >= 2:
    short_w = min(windows)
    long_w = max(windows)
    short_vel = velocities[short_w]['velocity_per_week']
    long_vel = velocities[long_w]['velocity_per_week']
    if long_vel > 0:
        ratio = short_vel / long_vel
        if ratio > 1.2:
            accel = 'accelerating'
        elif ratio < 0.8:
            accel = 'decelerating'

detail_parts = []
for w in sorted(windows):
    v = velocities[w]
    detail_parts.append(f'{w}d: {v[\"count\"]} features ({v[\"velocity_per_week\"]}/week)')

severity = 'info'
if accel == 'decelerating':
    severity = 'warning'

findings.append({
    'type': 'velocity_metrics',
    'detail': f'Velocity: {\" | \".join(detail_parts)} -- {accel}',
    'severity': severity,
    'metrics': {
        'windows': velocities,
        'acceleration': accel,
        'total_completed': len(completed)
    }
})

if accel == 'decelerating':
    findings.append({
        'type': 'velocity_deceleration',
        'detail': f'Delivery velocity is decelerating: short-term ({min(windows)}d) slower than long-term ({max(windows)}d)',
        'severity': 'warning'
    })

worst = 'ok'
for f in findings:
    if f.get('severity') == 'critical': worst = 'critical'; break
    elif f.get('severity') == 'warning': worst = 'warning'
print(json.dumps({'status': worst, 'findings': findings}))
" "$state_dir_py" "$config_py" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _INDIA_VELOCITY_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _INDIA_VELOCITY_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Scanner: Bottlenecks
# ---------------------------------------------------------------------------
_india_scan_bottlenecks() {
  local root; root="$(_india_project_root)"
  local root_py; root_py="$(_india_native_path "$root")"
  local state_dir="$root/logs/agents"
  local state_dir_py; state_dir_py="$(_india_native_path "$state_dir")"
  local config_file="$root/didio.config.json"
  local config_py; config_py="$(_india_native_path "$config_file")"

  local result
  result="$(python3 -c "
import json, glob, sys, os
from datetime import datetime, timezone

state_dir = sys.argv[1]
config_file = sys.argv[2]

# Read threshold multiplier from config
threshold_mult = 2.0
try:
    with open(config_file, 'r') as f:
        cfg = json.load(f)
    threshold_mult = float(cfg.get('meta_agents', {}).get('blackhawk_india', {}).get('bottleneck_threshold_multiplier', 2.0))
except Exception:
    pass

findings = []
stage_durations = {}  # stage_name -> list of durations in seconds

if not os.path.isdir(state_dir):
    print(json.dumps({'status': 'ok', 'findings': []}))
    sys.exit(0)

for f in sorted(glob.glob(os.path.join(state_dir, 'pipeline-*.state.json'))):
    try:
        with open(f, 'r') as fh:
            d = json.load(fh)
    except Exception:
        continue

    stages = d.get('stages', {})
    if not isinstance(stages, dict):
        continue

    for stage_name, stage_data in stages.items():
        if not isinstance(stage_data, dict):
            continue

        duration = None
        # Try explicit duration field
        if 'duration' in stage_data:
            try:
                duration = float(stage_data['duration'])
            except (ValueError, TypeError):
                pass
        # Try started_at / completed_at
        if duration is None:
            started = stage_data.get('started_at', '')
            completed = stage_data.get('completed_at', '')
            if started and completed:
                try:
                    t1 = datetime.fromisoformat(started.replace('Z', '+00:00'))
                    t2 = datetime.fromisoformat(completed.replace('Z', '+00:00'))
                    duration = (t2 - t1).total_seconds()
                except Exception:
                    pass

        if duration is not None and duration >= 0:
            stage_durations.setdefault(stage_name, []).append(duration)

if not stage_durations:
    findings.append({
        'type': 'no_stage_timing',
        'detail': 'No stage timing data found in pipeline states',
        'severity': 'info'
    })
    print(json.dumps({'status': 'ok', 'findings': findings}))
    sys.exit(0)

# Compute averages
stage_avgs = {}
for name, durs in stage_durations.items():
    avg = sum(durs) / len(durs) if durs else 0
    stage_avgs[name] = {'avg_seconds': round(avg, 1), 'sample_count': len(durs)}

# Compute median of averages
all_avgs = sorted(stage_avgs[n]['avg_seconds'] for n in stage_avgs)
n = len(all_avgs)
if n % 2 == 0:
    median_avg = (all_avgs[n//2 - 1] + all_avgs[n//2]) / 2
else:
    median_avg = all_avgs[n//2]

# Rank by avg duration
ranked = sorted(stage_avgs.items(), key=lambda x: x[1]['avg_seconds'], reverse=True)

# Flag bottlenecks (>threshold_mult x median)
worst = 'ok'
bottlenecks = []
for name, data in ranked:
    avg_min = data['avg_seconds'] / 60
    is_bottleneck = median_avg > 0 and data['avg_seconds'] > threshold_mult * median_avg
    entry = {
        'stage': name,
        'avg_seconds': data['avg_seconds'],
        'avg_minutes': round(avg_min, 1),
        'sample_count': data['sample_count'],
        'is_bottleneck': is_bottleneck
    }
    if is_bottleneck:
        ratio = data['avg_seconds'] / median_avg if median_avg > 0 else 0
        entry['ratio_to_median'] = round(ratio, 1)
    bottlenecks.append(entry)

bottleneck_stages = [b for b in bottlenecks if b.get('is_bottleneck')]
if bottleneck_stages:
    worst = 'warning'
    for b in bottleneck_stages:
        findings.append({
            'type': 'bottleneck_detected',
            'detail': f'{b[\"stage\"]} stage averages {b[\"avg_minutes\"]}min, {b.get(\"ratio_to_median\",0)}x median of {round(median_avg/60,1)}min',
            'severity': 'warning',
            'stage': b['stage'],
            'avg_minutes': b['avg_minutes'],
            'ratio_to_median': b.get('ratio_to_median', 0)
        })

findings.append({
    'type': 'bottleneck_ranking',
    'detail': f'Stage ranking by avg duration: {\" > \".join(b[\"stage\"] + \"(\" + str(b[\"avg_minutes\"]) + \"min)\" for b in bottlenecks[:5])}',
    'severity': 'info',
    'ranking': bottlenecks,
    'median_seconds': round(median_avg, 1)
})

print(json.dumps({'status': worst, 'findings': findings}))
" "$state_dir_py" "$config_py" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _INDIA_BOTTLENECK_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _INDIA_BOTTLENECK_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Scanner: Trends
# ---------------------------------------------------------------------------
_india_scan_trends() {
  local root; root="$(_india_project_root)"
  local root_py; root_py="$(_india_native_path "$root")"
  local state_dir="$root/logs/agents"
  local state_dir_py; state_dir_py="$(_india_native_path "$state_dir")"
  local config_file="$root/didio.config.json"
  local config_py; config_py="$(_india_native_path "$config_file")"

  local result
  result="$(python3 -c "
import json, glob, sys, os
from datetime import datetime, timezone, timedelta

state_dir = sys.argv[1]
config_file = sys.argv[2]

# Read min datapoints from config
min_datapoints = 5
try:
    with open(config_file, 'r') as f:
        cfg = json.load(f)
    min_datapoints = int(cfg.get('meta_agents', {}).get('blackhawk_india', {}).get('trend_min_datapoints', 5))
except Exception:
    pass

findings = []
now = datetime.now(timezone.utc)

# Collect completed features with cycle times
features = []
if os.path.isdir(state_dir):
    for f in sorted(glob.glob(os.path.join(state_dir, 'pipeline-*.state.json'))):
        try:
            with open(f, 'r') as fh:
                d = json.load(fh)
        except Exception:
            continue

        status = d.get('status', '')
        exit_code = d.get('exit_code')
        if status != 'done' or (exit_code is not None and exit_code != 0):
            continue

        created_at = d.get('created_at', '')
        updated_at = d.get('updated_at', '')
        if not created_at or not updated_at:
            continue

        try:
            t1 = datetime.fromisoformat(created_at.replace('Z', '+00:00'))
            t2 = datetime.fromisoformat(updated_at.replace('Z', '+00:00'))
            cycle_seconds = (t2 - t1).total_seconds()
            features.append({
                'feature': d.get('feature', '?'),
                'completed_at': t2,
                'cycle_seconds': cycle_seconds,
                'index': len(features)
            })
        except Exception:
            continue

if len(features) < min_datapoints:
    findings.append({
        'type': 'insufficient_trend_data',
        'detail': f'Only {len(features)} completed features, need {min_datapoints} for trend analysis',
        'severity': 'info'
    })
    print(json.dumps({'status': 'ok', 'findings': findings}))
    sys.exit(0)

# Simple linear regression (numpy-free)
# y = mx + b, where x=index, y=cycle_seconds
def linear_regression(xs, ys):
    n = len(xs)
    if n < 2:
        return 0, 0, 0
    sum_x = sum(xs)
    sum_y = sum(ys)
    sum_xy = sum(x * y for x, y in zip(xs, ys))
    sum_x2 = sum(x * x for x in xs)
    denom = n * sum_x2 - sum_x * sum_x
    if denom == 0:
        return 0, sum_y / n if n > 0 else 0, 0
    m = (n * sum_xy - sum_x * sum_y) / denom
    b = (sum_y - m * sum_x) / n
    # R-squared
    mean_y = sum_y / n
    ss_tot = sum((y - mean_y) ** 2 for y in ys)
    ss_res = sum((y - (m * x + b)) ** 2 for x, y in zip(xs, ys))
    r2 = 1 - (ss_res / ss_tot) if ss_tot > 0 else 0
    return m, b, r2

# Cycle time trend
xs = [f['index'] for f in features]
ys = [f['cycle_seconds'] for f in features]
m, b, r2 = linear_regression(xs, ys)

avg_cycle = sum(ys) / len(ys)
avg_cycle_min = avg_cycle / 60

# Percentage change over the dataset range
if b > 0:
    pct_change = (m * len(features)) / b * 100
else:
    pct_change = 0

cycle_trend = 'stable'
if abs(pct_change) > 15:
    cycle_trend = 'increasing' if pct_change > 0 else 'decreasing'

severity = 'info'
if cycle_trend == 'increasing':
    severity = 'warning'

findings.append({
    'type': 'cycle_time_trend',
    'detail': f'Cycle time {cycle_trend}: avg {avg_cycle_min:.1f}min, change {pct_change:+.1f}% over last {len(features)} features (R2={r2:.2f})',
    'severity': severity,
    'metrics': {
        'trend': cycle_trend,
        'avg_cycle_minutes': round(avg_cycle_min, 1),
        'pct_change': round(pct_change, 1),
        'r_squared': round(r2, 3),
        'slope_seconds_per_feature': round(m, 2),
        'sample_count': len(features)
    }
})

# Throughput trend: features per week
# Group features by week
weeks = {}
for feat in features:
    week_key = feat['completed_at'].isocalendar()[:2]  # (year, week)
    weeks.setdefault(week_key, 0)
    weeks[week_key] += 1

if len(weeks) >= 3:
    sorted_weeks = sorted(weeks.items())
    xs_w = list(range(len(sorted_weeks)))
    ys_w = [v for _, v in sorted_weeks]
    m_w, b_w, r2_w = linear_regression(xs_w, ys_w)
    avg_throughput = sum(ys_w) / len(ys_w)

    tp_trend = 'stable'
    if avg_throughput > 0:
        tp_pct = (m_w * len(xs_w)) / avg_throughput * 100
    else:
        tp_pct = 0
    if abs(tp_pct) > 15:
        tp_trend = 'increasing' if tp_pct > 0 else 'decreasing'

    tp_sev = 'info'
    if tp_trend == 'decreasing':
        tp_sev = 'warning'

    findings.append({
        'type': 'throughput_trend',
        'detail': f'Throughput {tp_trend} at {avg_throughput:.1f}/week over {len(sorted_weeks)} weeks',
        'severity': tp_sev,
        'metrics': {
            'trend': tp_trend,
            'avg_per_week': round(avg_throughput, 1),
            'weeks_analyzed': len(sorted_weeks)
        }
    })

worst = 'ok'
for f in findings:
    if f.get('severity') == 'critical': worst = 'critical'; break
    elif f.get('severity') == 'warning': worst = 'warning'
print(json.dumps({'status': worst, 'findings': findings}))
" "$state_dir_py" "$config_py" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _INDIA_TREND_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _INDIA_TREND_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Scanner: Forecast
# ---------------------------------------------------------------------------
_india_scan_forecast() {
  local root; root="$(_india_project_root)"
  local root_py; root_py="$(_india_native_path "$root")"
  local state_dir="$root/logs/agents"
  local state_dir_py; state_dir_py="$(_india_native_path "$state_dir")"
  local tasks_dir="$root/tasks/features"
  local tasks_dir_py; tasks_dir_py="$(_india_native_path "$tasks_dir")"
  local config_file="$root/didio.config.json"
  local config_py; config_py="$(_india_native_path "$config_file")"

  local result
  result="$(python3 -c "
import json, glob, sys, os
from datetime import datetime, timezone, timedelta

state_dir = sys.argv[1]
tasks_dir = sys.argv[2]
config_file = sys.argv[3]

# Read sprint days from config
sprint_days = 7
try:
    with open(config_file, 'r') as f:
        cfg = json.load(f)
    sprint_days = int(cfg.get('meta_agents', {}).get('blackhawk_india', {}).get('forecast_sprint_days', 7))
except Exception:
    pass

findings = []
now = datetime.now(timezone.utc)

# Count completed features (have pipeline-done state)
completed_features = set()
if os.path.isdir(state_dir):
    for f in sorted(glob.glob(os.path.join(state_dir, 'pipeline-*.state.json'))):
        try:
            with open(f, 'r') as fh:
                d = json.load(fh)
        except Exception:
            continue
        feature = d.get('feature', '')
        status = d.get('status', '')
        exit_code = d.get('exit_code')
        if status == 'done' and (exit_code is None or exit_code == 0):
            completed_features.add(feature)

# Count total feature dirs in tasks/features
backlog_items = []
if os.path.isdir(tasks_dir):
    for entry in os.listdir(tasks_dir):
        full = os.path.join(tasks_dir, entry)
        if os.path.isdir(full) and not entry.startswith('.'):
            # Check if this feature has a completed pipeline
            # Feature name is typically the dir name (e.g., F76)
            feature_id = entry.upper()
            if feature_id not in completed_features:
                backlog_items.append(entry)

backlog_size = len(backlog_items)

# Compute velocity over last 14 days
completed_recent = []
if os.path.isdir(state_dir):
    for f in sorted(glob.glob(os.path.join(state_dir, 'pipeline-*.state.json'))):
        try:
            with open(f, 'r') as fh:
                d = json.load(fh)
        except Exception:
            continue
        status = d.get('status', '')
        exit_code = d.get('exit_code')
        updated_at = d.get('updated_at', '')
        if status == 'done' and (exit_code is None or exit_code == 0) and updated_at:
            try:
                ts = datetime.fromisoformat(updated_at.replace('Z', '+00:00'))
                cutoff = now - timedelta(days=14)
                if ts >= cutoff:
                    completed_recent.append(ts)
            except Exception:
                pass

velocity_per_week = len(completed_recent) / 2.0 if completed_recent else 0
velocity_per_sprint = velocity_per_week * (sprint_days / 7) if velocity_per_week > 0 else 0

# Forecast
if velocity_per_sprint > 0:
    sprints_remaining = backlog_size / velocity_per_sprint
    est_days = sprints_remaining * sprint_days
    est_completion = now + timedelta(days=est_days)
    est_date_str = est_completion.strftime('%Y-%m-%d')
else:
    sprints_remaining = float('inf')
    est_days = float('inf')
    est_date_str = 'N/A (zero velocity)'

severity = 'info'
if backlog_size > 0 and velocity_per_week == 0:
    severity = 'warning'

findings.append({
    'type': 'sprint_forecast',
    'detail': f'Backlog: {backlog_size} items | Velocity: {velocity_per_week:.1f}/week | Est. completion: {est_date_str} ({sprints_remaining:.1f} sprints)',
    'severity': severity,
    'metrics': {
        'backlog_size': backlog_size,
        'completed_total': len(completed_features),
        'velocity_per_week': round(velocity_per_week, 1),
        'velocity_per_sprint': round(velocity_per_sprint, 1),
        'sprints_remaining': round(sprints_remaining, 1) if sprints_remaining != float('inf') else None,
        'estimated_completion': est_date_str,
        'sprint_days': sprint_days
    }
})

# Scope creep detection: compare recent backlog growth vs delivery
# (simple heuristic: if backlog > 2x recent completions, warn)
if backlog_size > 0 and len(completed_recent) > 0 and backlog_size > 2 * len(completed_recent):
    findings.append({
        'type': 'scope_creep_warning',
        'detail': f'Backlog ({backlog_size}) is growing faster than delivery ({len(completed_recent)} in 14d) -- scope creep risk',
        'severity': 'warning'
    })
    severity = 'warning'

worst = 'ok'
for f in findings:
    if f.get('severity') == 'critical': worst = 'critical'; break
    elif f.get('severity') == 'warning': worst = 'warning'
print(json.dumps({'status': worst, 'findings': findings}))
" "$state_dir_py" "$tasks_dir_py" "$config_py" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _INDIA_FORECAST_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _INDIA_FORECAST_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Report writer
# ---------------------------------------------------------------------------
_india_write_report() {
  local root; root="$(_india_project_root)"
  local report_dir="$root/logs/agents"
  local report_dir_py; report_dir_py="$(_india_native_path "$report_dir")"
  local ts; ts="$(_india_timestamp_id)"
  local report_file="$report_dir/india-report-${ts}.json"
  local report_file_py; report_file_py="$(_india_native_path "$report_file")"
  local overall="$1"

  mkdir -p "$report_dir"

  python3 -c "
import json, sys, glob, os
from datetime import datetime, timezone

report_file = sys.argv[1]; report_dir = sys.argv[2]; overall = sys.argv[3]
velocity_s = sys.argv[4]; velocity_f = sys.argv[5]
bottleneck_s = sys.argv[6]; bottleneck_f = sys.argv[7]
trend_s = sys.argv[8]; trend_f = sys.argv[9]
forecast_s = sys.argv[10]; forecast_f = sys.argv[11]

now = datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')
all_f = json.loads(velocity_f) + json.loads(bottleneck_f) + json.loads(trend_f) + json.loads(forecast_f)

report = {
    'agent': 'india',
    'report_id': 'IN-' + os.path.basename(report_file).replace('india-report-','').replace('.json',''),
    'timestamp': now,
    'scanners': {
        'velocity': {'status': velocity_s, 'findings': json.loads(velocity_f)},
        'bottlenecks': {'status': bottleneck_s, 'findings': json.loads(bottleneck_f)},
        'trends': {'status': trend_s, 'findings': json.loads(trend_f)},
        'forecast': {'status': forecast_s, 'findings': json.loads(forecast_f)}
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

reports = sorted(glob.glob(os.path.join(report_dir, 'india-report-*.json')))
while len(reports) > 50: os.remove(reports.pop(0))

print(report_file)
" "$report_file_py" "$report_dir_py" "$overall" \
  "$_INDIA_VELOCITY_STATUS" "$_INDIA_VELOCITY_FINDINGS" \
  "$_INDIA_BOTTLENECK_STATUS" "$_INDIA_BOTTLENECK_FINDINGS" \
  "$_INDIA_TREND_STATUS" "$_INDIA_TREND_FINDINGS" \
  "$_INDIA_FORECAST_STATUS" "$_INDIA_FORECAST_FINDINGS"
}

# ---------------------------------------------------------------------------
# Card creator
# ---------------------------------------------------------------------------
_india_create_cards() {
  local root; root="$(_india_project_root)"
  local cards_dir="$root/logs/warroom/cards"
  local cards_dir_py; cards_dir_py="$(_india_native_path "$cards_dir")"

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
    title = f'[India] {ft.replace(\"_\",\" \").title()}'
    if title in existing_titles: continue
    worst_sev = 'critical' if any(f.get('severity')=='critical' for f in findings) else 'warning'
    priority = 'high' if worst_sev == 'critical' else 'medium'
    lines = [f'India analytics scanner detected {len(findings)} finding(s):','']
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
        'tags': ['india','analytics',ft], 'source_agent': 'blackhawk-india',
        'source_feature': None
    }
    atomic_write_json(filepath, card)
    created.append(card_id)

if created: print(f'[india] Created {len(created)} War Room card(s): {\" \".join(created)}')
else: print('[india] No new cards created')
" "$cards_dir_py" \
  "$_INDIA_VELOCITY_FINDINGS" "$_INDIA_BOTTLENECK_FINDINGS" \
  "$_INDIA_TREND_FINDINGS" "$_INDIA_FORECAST_FINDINGS"
}

# ---------------------------------------------------------------------------
# Human-readable: Forecast report
# ---------------------------------------------------------------------------
india_generate_forecast() {
  local root; root="$(_india_project_root)"

  _india_scan_velocity
  _india_scan_forecast

  python3 -c "
import json, sys

vel_findings = json.loads(sys.argv[1])
fc_findings = json.loads(sys.argv[2])

print('=' * 60)
print('  VELOCITY & SPRINT FORECAST')
print('=' * 60)
print()

for f in vel_findings:
    if f.get('type') == 'velocity_metrics':
        m = f.get('metrics', {})
        print(f'  Total completed: {m.get(\"total_completed\", 0)}')
        print(f'  Acceleration:    {m.get(\"acceleration\", \"?\")}')
        for w, data in m.get('windows', {}).items():
            print(f'  {w}d window:      {data.get(\"count\",0)} features ({data.get(\"velocity_per_week\",0)}/week)')
        print()

for f in fc_findings:
    if f.get('type') == 'sprint_forecast':
        m = f.get('metrics', {})
        print(f'  Backlog:              {m.get(\"backlog_size\", 0)} items')
        print(f'  Velocity:             {m.get(\"velocity_per_week\", 0)}/week')
        print(f'  Sprints remaining:    {m.get(\"sprints_remaining\", \"?\")}')
        print(f'  Est. completion:      {m.get(\"estimated_completion\", \"?\")}')
        print(f'  Sprint length:        {m.get(\"sprint_days\", 7)} days')
        print()
    elif f.get('type') == 'scope_creep_warning':
        print(f'  WARNING: {f.get(\"detail\", \"\")}')
        print()

print('=' * 60)
" "$_INDIA_VELOCITY_FINDINGS" "$_INDIA_FORECAST_FINDINGS"
}

# ---------------------------------------------------------------------------
# Human-readable: Bottleneck report
# ---------------------------------------------------------------------------
india_generate_bottleneck_report() {
  local root; root="$(_india_project_root)"

  _india_scan_bottlenecks

  python3 -c "
import json, sys

findings = json.loads(sys.argv[1])

print('=' * 60)
print('  BOTTLENECK ANALYSIS')
print('=' * 60)
print()

for f in findings:
    if f.get('type') == 'bottleneck_detected':
        print(f'  BOTTLENECK: {f.get(\"detail\", \"\")}')
    elif f.get('type') == 'bottleneck_ranking':
        ranking = f.get('ranking', [])
        if ranking:
            print()
            print('  Stage Ranking (by avg duration):')
            for i, r in enumerate(ranking, 1):
                flag = ' *** BOTTLENECK' if r.get('is_bottleneck') else ''
                print(f'    {i}. {r[\"stage\"]:20} {r[\"avg_minutes\"]:8.1f} min  (n={r[\"sample_count\"]}){flag}')
            print()
            print(f'  Median avg: {f.get(\"median_seconds\", 0) / 60:.1f} min')
    elif f.get('type') == 'no_stage_timing':
        print(f'  {f.get(\"detail\", \"\")}')

print()
print('=' * 60)
" "$_INDIA_BOTTLENECK_FINDINGS"
}

# ---------------------------------------------------------------------------
# Main entry point
# ---------------------------------------------------------------------------
india_scan_all() {
  local dry_run=0
  [[ "${1:-}" == "--dry-run" || "${1:-}" == "1" ]] && dry_run=1

  _india_scan_velocity
  _india_scan_bottlenecks
  _india_scan_trends
  _india_scan_forecast

  local overall
  overall="$(_india_worst_status "$_INDIA_VELOCITY_STATUS" "$_INDIA_BOTTLENECK_STATUS" "$_INDIA_TREND_STATUS" "$_INDIA_FORECAST_STATUS")"

  local report_file
  report_file="$(_india_write_report "$overall")"

  if [[ $dry_run -eq 0 ]]; then
    _india_create_cards
  fi

  local mode="Scan"
  [[ $dry_run -eq 1 ]] && mode="DRY RUN"
  echo "[india] ${mode} complete: velocity=${_INDIA_VELOCITY_STATUS} bottlenecks=${_INDIA_BOTTLENECK_STATUS} trends=${_INDIA_TREND_STATUS} forecast=${_INDIA_FORECAST_STATUS} overall=${overall}"
  if [[ -n "${report_file:-}" ]]; then
    echo "[india] Report: ${report_file}"
  fi
}
