#!/usr/bin/env bash
# sla-monitor.sh -- SLA Monitor: pipeline time targets + breach alerts.
#
# Source this file (do NOT execute directly):
#   source "$DIDIO_HOME/lib/sla-monitor.sh"
#
# Scanners:
#   _sla_scan_breaches      Compare stage durations against SLA targets
#   _sla_scan_compliance    Compute SLA compliance rate per stage type
#   _sla_scan_latency       Compute P50/P90/P99 latency per stage type
#   _sla_scan_targets       Validate SLA targets are defined for all stages
#
# Main entry:
#   sla_scan_all [--dry-run]   Run all scanners, write report, create cards
#
# Reports:
#   sla_generate_compliance_report   Human-readable compliance report
#   sla_generate_latency_report      Human-readable latency report

# -- Resolve lib dir for didio_filelock --
_SLA_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export PYTHONPATH="${_SLA_LIB_DIR}${PYTHONPATH:+:$PYTHONPATH}"

_sla_project_root() {
  if [[ -n "${DIDIO_PROJECT_ROOT:-}" ]]; then echo "$DIDIO_PROJECT_ROOT"
  elif [[ -n "${PROJECT_ROOT:-}" ]]; then echo "$PROJECT_ROOT"
  else echo "$PWD"; fi
}

_sla_native_path() {
  if command -v cygpath &>/dev/null; then cygpath -m "$1"; else echo "$1"; fi
}

# Scanner result variables
_SLA_BREACHES_STATUS="ok";     _SLA_BREACHES_FINDINGS="[]"
_SLA_COMPLIANCE_STATUS="ok";   _SLA_COMPLIANCE_FINDINGS="[]"
_SLA_LATENCY_STATUS="ok";      _SLA_LATENCY_FINDINGS="[]"
_SLA_TARGETS_STATUS="ok";      _SLA_TARGETS_FINDINGS="[]"

_sla_now_iso() { date -u +"%Y-%m-%dT%H:%M:%SZ"; }
_sla_timestamp_id() { date -u +"%Y%m%d-%H%M%S"; }

_sla_worst_status() {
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
# Scanner: Breaches -- compare stage durations against SLA targets
# ---------------------------------------------------------------------------
_sla_scan_breaches() {
  local root; root="$(_sla_project_root)"
  local root_py; root_py="$(_sla_native_path "$root")"
  local state_dir="$root/logs/agents"
  local state_dir_py; state_dir_py="$(_sla_native_path "$state_dir")"
  local config_file="$root/didio.config.json"
  local config_py; config_py="$(_sla_native_path "$config_file")"

  local result
  result="$(python3 -c "
import json, glob, sys, os
from datetime import datetime, timezone

state_dir = sys.argv[1]
root = sys.argv[2]
config_file = sys.argv[3]
findings = []

# Read SLA targets from config
targets = {}
warning_pct = 80
try:
    with open(config_file, 'r') as f:
        cfg = json.load(f)
    sla = cfg.get('sla', {})
    targets = sla.get('targets_minutes', {})
    warning_pct = sla.get('warning_pct', 80)
except Exception:
    pass

if not targets:
    print(json.dumps({'status': 'ok', 'findings': []}))
    sys.exit(0)

if not os.path.isdir(state_dir):
    print(json.dumps({'status': 'ok', 'findings': []}))
    sys.exit(0)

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
        duration_min = stage_data.get('duration_minutes')
        if duration_min is None:
            continue

        target = targets.get(stage_name)
        if target is None:
            continue

        warning_threshold = target * warning_pct / 100.0

        if duration_min >= target:
            findings.append({
                'type': 'sla_breach',
                'feature': feature,
                'stage': stage_name,
                'actual_minutes': duration_min,
                'target_minutes': target,
                'pct_of_target': round(duration_min / target * 100, 1),
                'severity': 'critical',
                'detail': f'{feature}/{stage_name}: {duration_min}m exceeds target {target}m ({round(duration_min/target*100,1)}%)',
                'file': os.path.relpath(f, root)
            })
        elif duration_min >= warning_threshold:
            findings.append({
                'type': 'sla_warning',
                'feature': feature,
                'stage': stage_name,
                'actual_minutes': duration_min,
                'target_minutes': target,
                'pct_of_target': round(duration_min / target * 100, 1),
                'severity': 'warning',
                'detail': f'{feature}/{stage_name}: {duration_min}m approaching target {target}m ({round(duration_min/target*100,1)}%)',
                'file': os.path.relpath(f, root)
            })

worst = 'ok'
for f in findings:
    if f.get('severity') == 'critical': worst = 'critical'; break
    elif f.get('severity') == 'warning': worst = 'warning'
print(json.dumps({'status': worst, 'findings': findings}))
" "$state_dir_py" "$root_py" "$config_py" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _SLA_BREACHES_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _SLA_BREACHES_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Scanner: Compliance -- % of stages within target over window
# ---------------------------------------------------------------------------
_sla_scan_compliance() {
  local root; root="$(_sla_project_root)"
  local root_py; root_py="$(_sla_native_path "$root")"
  local state_dir="$root/logs/agents"
  local state_dir_py; state_dir_py="$(_sla_native_path "$state_dir")"
  local config_file="$root/didio.config.json"
  local config_py; config_py="$(_sla_native_path "$config_file")"

  local result
  result="$(python3 -c "
import json, glob, sys, os
from datetime import datetime, timezone, timedelta

state_dir = sys.argv[1]
root = sys.argv[2]
config_file = sys.argv[3]
findings = []

# Read config
targets = {}
window_days = 14
min_compliance_pct = 80
try:
    with open(config_file, 'r') as f:
        cfg = json.load(f)
    sla = cfg.get('sla', {})
    targets = sla.get('targets_minutes', {})
    window_days = sla.get('compliance_window_days', 14)
    min_compliance_pct = sla.get('min_compliance_pct', 80)
except Exception:
    pass

if not targets:
    print(json.dumps({'status': 'ok', 'findings': []}))
    sys.exit(0)

if not os.path.isdir(state_dir):
    print(json.dumps({'status': 'ok', 'findings': []}))
    sys.exit(0)

now = datetime.now(timezone.utc)
window_start = now - timedelta(days=window_days)

# Collect per-stage stats
stage_stats = {}  # stage_name -> {'within': N, 'exceeded': N}

for f in sorted(glob.glob(os.path.join(state_dir, 'pipeline-*.state.json'))):
    try:
        with open(f, 'r') as fh:
            d = json.load(fh)
    except Exception:
        continue

    # Filter by window
    updated_at = d.get('updated_at', '')
    try:
        up = datetime.fromisoformat(updated_at.replace('Z', '+00:00'))
    except Exception:
        continue
    if up < window_start:
        continue

    stages = d.get('stages', {})
    for stage_name, stage_data in stages.items():
        if not isinstance(stage_data, dict):
            continue
        duration_min = stage_data.get('duration_minutes')
        if duration_min is None:
            continue
        target = targets.get(stage_name)
        if target is None:
            continue

        if stage_name not in stage_stats:
            stage_stats[stage_name] = {'within': 0, 'exceeded': 0}

        if duration_min <= target:
            stage_stats[stage_name]['within'] += 1
        else:
            stage_stats[stage_name]['exceeded'] += 1

# Compute compliance rates
total_within = 0
total_total = 0
low_compliance_stages = []

for stage_name, stats in sorted(stage_stats.items()):
    total = stats['within'] + stats['exceeded']
    total_within += stats['within']
    total_total += total
    if total == 0:
        continue
    compliance_pct = round(stats['within'] / total * 100, 1)
    if compliance_pct < min_compliance_pct:
        low_compliance_stages.append({
            'stage': stage_name,
            'compliance_pct': compliance_pct,
            'within': stats['within'],
            'exceeded': stats['exceeded'],
            'total': total
        })

overall_pct = round(total_within / total_total * 100, 1) if total_total > 0 else 100.0

findings.append({
    'type': 'compliance_summary',
    'detail': f'SLA compliance: {overall_pct}% over {window_days}d ({total_within}/{total_total} stages within target)',
    'severity': 'info',
    'overall_compliance_pct': overall_pct,
    'window_days': window_days,
    'total_within': total_within,
    'total_stages': total_total,
    'per_stage': {sn: {'within': st['within'], 'exceeded': st['exceeded'],
                       'compliance_pct': round(st['within']/(st['within']+st['exceeded'])*100,1) if (st['within']+st['exceeded'])>0 else 100.0}
                  for sn, st in sorted(stage_stats.items())}
})

for lcs in low_compliance_stages:
    findings.append({
        'type': 'low_compliance',
        'stage': lcs['stage'],
        'compliance_pct': lcs['compliance_pct'],
        'within': lcs['within'],
        'exceeded': lcs['exceeded'],
        'total': lcs['total'],
        'severity': 'warning',
        'detail': f'{lcs[\"stage\"]}: {lcs[\"compliance_pct\"]}% compliance ({lcs[\"within\"]}/{lcs[\"total\"]} within target, threshold: {min_compliance_pct}%)'
    })

worst = 'ok'
for f in findings:
    if f.get('severity') == 'critical': worst = 'critical'; break
    elif f.get('severity') == 'warning': worst = 'warning'
print(json.dumps({'status': worst, 'findings': findings}))
" "$state_dir_py" "$root_py" "$config_py" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _SLA_COMPLIANCE_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _SLA_COMPLIANCE_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Scanner: Latency -- P50/P90/P99 per stage type
# ---------------------------------------------------------------------------
_sla_scan_latency() {
  local root; root="$(_sla_project_root)"
  local root_py; root_py="$(_sla_native_path "$root")"
  local state_dir="$root/logs/agents"
  local state_dir_py; state_dir_py="$(_sla_native_path "$state_dir")"
  local config_file="$root/didio.config.json"
  local config_py; config_py="$(_sla_native_path "$config_file")"

  local result
  result="$(python3 -c "
import json, glob, sys, os, math

state_dir = sys.argv[1]
root = sys.argv[2]
config_file = sys.argv[3]
findings = []

# Read config
targets = {}
try:
    with open(config_file, 'r') as f:
        cfg = json.load(f)
    sla = cfg.get('sla', {})
    targets = sla.get('targets_minutes', {})
except Exception:
    pass

if not os.path.isdir(state_dir):
    print(json.dumps({'status': 'ok', 'findings': []}))
    sys.exit(0)

# Collect durations per stage type
stage_durations = {}  # stage_name -> [duration_minutes...]

for f in sorted(glob.glob(os.path.join(state_dir, 'pipeline-*.state.json'))):
    try:
        with open(f, 'r') as fh:
            d = json.load(fh)
    except Exception:
        continue

    stages = d.get('stages', {})
    for stage_name, stage_data in stages.items():
        if not isinstance(stage_data, dict):
            continue
        duration_min = stage_data.get('duration_minutes')
        if duration_min is None:
            continue
        stage_durations.setdefault(stage_name, []).append(duration_min)

def percentile(sorted_data, pct):
    if not sorted_data:
        return 0
    idx = (pct / 100.0) * (len(sorted_data) - 1)
    lower = int(math.floor(idx))
    upper = min(lower + 1, len(sorted_data) - 1)
    if lower == upper:
        return sorted_data[lower]
    frac = idx - lower
    return round(sorted_data[lower] * (1 - frac) + sorted_data[upper] * frac, 1)

for stage_name in sorted(stage_durations.keys()):
    durations = sorted(stage_durations[stage_name])
    p50 = percentile(durations, 50)
    p90 = percentile(durations, 90)
    p99 = percentile(durations, 99)
    target = targets.get(stage_name)

    severity = 'info'
    detail = f'{stage_name}: P50={p50}m P90={p90}m P99={p99}m (n={len(durations)})'
    if target is not None and p90 > target:
        severity = 'warning'
        detail += f' -- P90 exceeds target {target}m'

    findings.append({
        'type': 'latency_metrics',
        'stage': stage_name,
        'p50': p50,
        'p90': p90,
        'p99': p99,
        'count': len(durations),
        'target_minutes': target,
        'severity': severity,
        'detail': detail
    })

worst = 'ok'
for f in findings:
    if f.get('severity') == 'critical': worst = 'critical'; break
    elif f.get('severity') == 'warning': worst = 'warning'
print(json.dumps({'status': worst, 'findings': findings}))
" "$state_dir_py" "$root_py" "$config_py" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _SLA_LATENCY_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _SLA_LATENCY_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Scanner: Targets -- validate targets exist for all pipeline stages
# ---------------------------------------------------------------------------
_sla_scan_targets() {
  local root; root="$(_sla_project_root)"
  local root_py; root_py="$(_sla_native_path "$root")"
  local state_dir="$root/logs/agents"
  local state_dir_py; state_dir_py="$(_sla_native_path "$state_dir")"
  local config_file="$root/didio.config.json"
  local config_py; config_py="$(_sla_native_path "$config_file")"

  local result
  result="$(python3 -c "
import json, glob, sys, os, math

state_dir = sys.argv[1]
root = sys.argv[2]
config_file = sys.argv[3]
findings = []

# Read config
targets = {}
try:
    with open(config_file, 'r') as f:
        cfg = json.load(f)
    sla = cfg.get('sla', {})
    targets = sla.get('targets_minutes', {})
except Exception:
    pass

if not os.path.isdir(state_dir):
    print(json.dumps({'status': 'ok', 'findings': []}))
    sys.exit(0)

# Discover all stage names from pipeline data
stage_durations = {}  # stage -> [durations]
for f in sorted(glob.glob(os.path.join(state_dir, 'pipeline-*.state.json'))):
    try:
        with open(f, 'r') as fh:
            d = json.load(fh)
    except Exception:
        continue
    stages = d.get('stages', {})
    for stage_name, stage_data in stages.items():
        if not isinstance(stage_data, dict):
            continue
        duration_min = stage_data.get('duration_minutes')
        if duration_min is not None:
            stage_durations.setdefault(stage_name, []).append(duration_min)

def percentile(sorted_data, pct):
    if not sorted_data:
        return 0
    idx = (pct / 100.0) * (len(sorted_data) - 1)
    lower = int(math.floor(idx))
    upper = min(lower + 1, len(sorted_data) - 1)
    if lower == upper:
        return sorted_data[lower]
    frac = idx - lower
    return round(sorted_data[lower] * (1 - frac) + sorted_data[upper] * frac, 1)

# Check for missing targets
missing = []
for stage_name in sorted(stage_durations.keys()):
    if stage_name not in targets:
        durations = sorted(stage_durations[stage_name])
        p90 = percentile(durations, 90)
        suggested = int(math.ceil(p90)) if p90 > 0 else 10
        missing.append({
            'stage': stage_name,
            'suggested_target_minutes': suggested,
            'based_on_p90': p90,
            'sample_count': len(durations)
        })

if missing:
    for m in missing:
        findings.append({
            'type': 'missing_target',
            'stage': m['stage'],
            'suggested_target_minutes': m['suggested_target_minutes'],
            'based_on_p90': m['based_on_p90'],
            'sample_count': m['sample_count'],
            'severity': 'warning',
            'detail': f'No SLA target for stage \"{m[\"stage\"]}\". Suggested: {m[\"suggested_target_minutes\"]}m (based on P90={m[\"based_on_p90\"]}m, n={m[\"sample_count\"]})'
        })

# Also report defined targets for reference
if targets:
    findings.append({
        'type': 'defined_targets',
        'targets': targets,
        'severity': 'info',
        'detail': f'{len(targets)} SLA targets defined: {', '.join(f\"{k}={v}m\" for k,v in sorted(targets.items()))}'
    })

worst = 'ok'
for f in findings:
    if f.get('severity') == 'critical': worst = 'critical'; break
    elif f.get('severity') == 'warning': worst = 'warning'
print(json.dumps({'status': worst, 'findings': findings}))
" "$state_dir_py" "$root_py" "$config_py" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _SLA_TARGETS_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _SLA_TARGETS_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Report writer
# ---------------------------------------------------------------------------
_sla_write_report() {
  local root; root="$(_sla_project_root)"
  local report_dir="$root/logs/agents"
  local report_dir_py; report_dir_py="$(_sla_native_path "$report_dir")"
  local ts; ts="$(_sla_timestamp_id)"
  local report_file="$report_dir/sla-report-${ts}.json"
  local report_file_py; report_file_py="$(_sla_native_path "$report_file")"
  local overall="$1"

  mkdir -p "$report_dir"

  python3 -c "
import json, sys, glob, os
from datetime import datetime, timezone

report_file = sys.argv[1]; report_dir = sys.argv[2]; overall = sys.argv[3]
breaches_s = sys.argv[4]; breaches_f = sys.argv[5]
compliance_s = sys.argv[6]; compliance_f = sys.argv[7]
latency_s = sys.argv[8]; latency_f = sys.argv[9]
targets_s = sys.argv[10]; targets_f = sys.argv[11]

now = datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')
all_f = json.loads(breaches_f) + json.loads(compliance_f) + json.loads(latency_f) + json.loads(targets_f)

report = {
    'agent': 'sla-monitor',
    'report_id': 'SLA-' + os.path.basename(report_file).replace('sla-report-','').replace('.json',''),
    'timestamp': now,
    'scanners': {
        'breaches': {'status': breaches_s, 'findings': json.loads(breaches_f)},
        'compliance': {'status': compliance_s, 'findings': json.loads(compliance_f)},
        'latency': {'status': latency_s, 'findings': json.loads(latency_f)},
        'targets': {'status': targets_s, 'findings': json.loads(targets_f)}
    },
    'overall_status': overall,
    'summary': {
        'total_findings': len(all_f),
        'critical': sum(1 for f in all_f if f.get('severity') == 'critical'),
        'warning': sum(1 for f in all_f if f.get('severity') == 'warning')
    },
    'cards_created': []
}

with open(report_file, 'w') as f:
    json.dump(report, f, indent=2); f.write('\n')

reports = sorted(glob.glob(os.path.join(report_dir, 'sla-report-*.json')))
while len(reports) > 50: os.remove(reports.pop(0))

print(report_file)
" "$report_file_py" "$report_dir_py" "$overall" \
  "$_SLA_BREACHES_STATUS" "$_SLA_BREACHES_FINDINGS" \
  "$_SLA_COMPLIANCE_STATUS" "$_SLA_COMPLIANCE_FINDINGS" \
  "$_SLA_LATENCY_STATUS" "$_SLA_LATENCY_FINDINGS" \
  "$_SLA_TARGETS_STATUS" "$_SLA_TARGETS_FINDINGS"
}

# ---------------------------------------------------------------------------
# Card creator
# ---------------------------------------------------------------------------
_sla_create_cards() {
  local root; root="$(_sla_project_root)"
  local cards_dir="$root/logs/warroom/cards"
  local cards_dir_py; cards_dir_py="$(_sla_native_path "$cards_dir")"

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
    title = f'[SLA] {ft.replace(\"_\",\" \").title()}'
    if title in existing_titles: continue
    worst_sev = 'critical' if any(f.get('severity')=='critical' for f in findings) else 'warning'
    priority = 'high' if worst_sev == 'critical' else 'medium'
    lines = [f'SLA monitor detected {len(findings)} finding(s):','']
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
        'tags': ['sla','monitor',ft], 'source_agent': 'sla-monitor',
        'source_feature': None
    }
    atomic_write_json(filepath, card)
    created.append(card_id)

if created: print(f'[sla] Created {len(created)} War Room card(s): {\" \".join(created)}')
else: print('[sla] No new cards created')
" "$cards_dir_py" \
  "$_SLA_BREACHES_FINDINGS" "$_SLA_COMPLIANCE_FINDINGS" \
  "$_SLA_LATENCY_FINDINGS" "$_SLA_TARGETS_FINDINGS"
}

# ---------------------------------------------------------------------------
# Human-readable compliance report
# ---------------------------------------------------------------------------
sla_generate_compliance_report() {
  local root; root="$(_sla_project_root)"

  _sla_scan_compliance

  python3 -c "
import json, sys

findings = json.loads(sys.argv[1])

print('=' * 60)
print('  SLA COMPLIANCE REPORT')
print('=' * 60)
print()

summary = [f for f in findings if f.get('type') == 'compliance_summary']
low = [f for f in findings if f.get('type') == 'low_compliance']

if summary:
    s = summary[0]
    print(f'Overall compliance: {s.get(\"overall_compliance_pct\",0)}%')
    print(f'Window: {s.get(\"window_days\",14)} days')
    print(f'Stages measured: {s.get(\"total_stages\",0)} total, {s.get(\"total_within\",0)} within target')
    print()
    per_stage = s.get('per_stage', {})
    if per_stage:
        print(f'{\"STAGE\":15} {\"COMPLIANCE\":>12} {\"WITHIN\":>8} {\"EXCEEDED\":>10}')
        print('-' * 50)
        for sn, data in sorted(per_stage.items()):
            print(f'{sn:15} {data.get(\"compliance_pct\",0):>11.1f}% {data.get(\"within\",0):>8} {data.get(\"exceeded\",0):>10}')
        print()

if low:
    print('LOW COMPLIANCE STAGES:')
    for lc in low:
        print(f'  [WARN] {lc.get(\"detail\",\"\")}')
    print()

if not summary:
    print('  No compliance data available.')
    print()

print('=' * 60)
" "$_SLA_COMPLIANCE_FINDINGS"
}

# ---------------------------------------------------------------------------
# Human-readable latency report
# ---------------------------------------------------------------------------
sla_generate_latency_report() {
  local root; root="$(_sla_project_root)"

  _sla_scan_latency

  python3 -c "
import json, sys

findings = json.loads(sys.argv[1])

print('=' * 60)
print('  SLA LATENCY REPORT (P50/P90/P99)')
print('=' * 60)
print()

metrics = [f for f in findings if f.get('type') == 'latency_metrics']

if metrics:
    print(f'{\"STAGE\":15} {\"P50\":>8} {\"P90\":>8} {\"P99\":>8} {\"COUNT\":>7} {\"TARGET\":>8} {\"STATUS\":>10}')
    print('-' * 70)
    for m in metrics:
        target_str = f'{m.get(\"target_minutes\",\"--\")}m' if m.get('target_minutes') is not None else '--'
        status = 'BREACH' if m.get('severity') == 'warning' else 'OK'
        print(f'{m.get(\"stage\",\"?\"):15} {m.get(\"p50\",0):>7.1f}m {m.get(\"p90\",0):>7.1f}m {m.get(\"p99\",0):>7.1f}m {m.get(\"count\",0):>7} {target_str:>8} {status:>10}')
    print()
else:
    print('  No latency data available.')
    print()

print('=' * 60)
" "$_SLA_LATENCY_FINDINGS"
}

# ---------------------------------------------------------------------------
# Main entry point
# ---------------------------------------------------------------------------
sla_scan_all() {
  local dry_run=0
  [[ "${1:-}" == "--dry-run" || "${1:-}" == "1" ]] && dry_run=1

  _sla_scan_breaches
  _sla_scan_compliance
  _sla_scan_latency
  _sla_scan_targets

  local overall
  overall="$(_sla_worst_status "$_SLA_BREACHES_STATUS" "$_SLA_COMPLIANCE_STATUS" "$_SLA_LATENCY_STATUS" "$_SLA_TARGETS_STATUS")"

  local report_file
  report_file="$(_sla_write_report "$overall")"

  if [[ $dry_run -eq 0 ]]; then
    _sla_create_cards
  fi

  local mode="Scan"
  [[ $dry_run -eq 1 ]] && mode="DRY RUN"
  echo "[sla] ${mode} complete: breaches=${_SLA_BREACHES_STATUS} compliance=${_SLA_COMPLIANCE_STATUS} latency=${_SLA_LATENCY_STATUS} targets=${_SLA_TARGETS_STATUS} overall=${overall}"
  if [[ -n "${report_file:-}" ]]; then
    echo "[sla] Report: ${report_file}"
  fi
}
