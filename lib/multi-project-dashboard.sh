#!/usr/bin/env bash
# multi-project-dashboard.sh -- Multi-Project Dashboard scanner library.
#
# Source this file (do NOT execute directly):
#   source "$DIDIO_HOME/lib/multi-project-dashboard.sh"
#
# Scanners:
#   _mpd_scan_projects    Discover registered projects from mesh registry
#   _mpd_scan_velocity    Compute per-project velocity metrics
#   _mpd_scan_health      Aggregate squad health across projects
#   _mpd_scan_warroom     Aggregate War Room card counts across projects
#
# Main entry:
#   mpd_scan_all [--dry-run]   Run all scanners, write report, create cards

# -- Resolve lib dir for didio_filelock --
_MPD_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export PYTHONPATH="${_MPD_LIB_DIR}${PYTHONPATH:+:$PYTHONPATH}"

_mpd_project_root() {
  if [[ -n "${DIDIO_PROJECT_ROOT:-}" ]]; then echo "$DIDIO_PROJECT_ROOT"
  elif [[ -n "${PROJECT_ROOT:-}" ]]; then echo "$PROJECT_ROOT"
  else echo "$PWD"; fi
}

_mpd_native_path() {
  if command -v cygpath &>/dev/null; then cygpath -m "$1"; else echo "$1"; fi
}

# Scanner result variables
_MPD_PROJECTS_STATUS="ok";   _MPD_PROJECTS_FINDINGS="[]"
_MPD_VELOCITY_STATUS="ok";   _MPD_VELOCITY_FINDINGS="[]"
_MPD_HEALTH_STATUS="ok";     _MPD_HEALTH_FINDINGS="[]"
_MPD_WARROOM_STATUS="ok";    _MPD_WARROOM_FINDINGS="[]"

_mpd_now_iso() { date -u +"%Y-%m-%dT%H:%M:%SZ"; }
_mpd_timestamp_id() { date -u +"%Y%m%d-%H%M%S"; }

_mpd_worst_status() {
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
# Registry path resolution
# ---------------------------------------------------------------------------
_mpd_registry_path() {
  local root; root="$(_mpd_project_root)"
  local config_file="$root/didio.config.json"
  local config_py; config_py="$(_mpd_native_path "$config_file")"

  python3 -c "
import json, sys, os
try:
    with open(sys.argv[1], 'r') as f: d = json.load(f)
    p = d.get('multi_project', {}).get('registry_path', '') or d.get('mesh', {}).get('registry_path', '')
    if not p: p = '~/.didio/mesh-registry.json'
    print(os.path.expanduser(p))
except: print(os.path.expanduser('~/.didio/mesh-registry.json'))
" "$config_py" 2>/dev/null || echo "$HOME/.didio/mesh-registry.json"
}

# ---------------------------------------------------------------------------
# Scanner: Project Discovery
# ---------------------------------------------------------------------------
_mpd_scan_projects() {
  local registry; registry="$(_mpd_registry_path)"
  local registry_py; registry_py="$(_mpd_native_path "$registry")"

  local result
  result="$(python3 -c "
import json, glob, sys, os
from datetime import datetime, timezone, timedelta

registry_path = sys.argv[1]
findings = []
now = datetime.now(timezone.utc)
stale_days = 7

if not os.path.isfile(registry_path):
    findings.append({
        'type': 'no_registry',
        'detail': f'Mesh registry not found at {registry_path}',
        'severity': 'warning'
    })
    print(json.dumps({'status': 'warning', 'findings': findings}))
    sys.exit(0)

try:
    with open(registry_path, 'r') as f:
        registry = json.load(f)
except Exception as e:
    findings.append({
        'type': 'registry_error',
        'detail': f'Failed to read registry: {e}',
        'severity': 'warning'
    })
    print(json.dumps({'status': 'warning', 'findings': findings}))
    sys.exit(0)

projects = registry if isinstance(registry, list) else registry.get('projects', [])
if isinstance(registry, dict) and not isinstance(registry.get('projects'), list):
    # Try treating registry as a dict of project_name -> project_data
    projects = []
    for k, v in registry.items():
        if isinstance(v, dict):
            v['name'] = v.get('name', k)
            projects.append(v)

active = 0
stale = 0
unknown = 0
inventory = []

for proj in projects:
    name = proj.get('name', proj.get('project', 'unknown'))
    path = proj.get('path', proj.get('project_root', ''))
    path = os.path.expanduser(path) if path else ''

    status = 'unknown'
    latest_feature = None
    latest_updated = None

    if path and os.path.isdir(path):
        state_dir = os.path.join(path, 'logs', 'agents')
        if os.path.isdir(state_dir):
            state_files = sorted(glob.glob(os.path.join(state_dir, 'pipeline-*.state.json')))
            if state_files:
                # Check the most recent state file
                try:
                    with open(state_files[-1], 'r') as fh:
                        d = json.load(fh)
                    latest_feature = d.get('feature', os.path.basename(state_files[-1]))
                    latest_updated = d.get('updated_at', '')
                    if latest_updated:
                        try:
                            up = datetime.fromisoformat(latest_updated.replace('Z', '+00:00'))
                            age = (now - up).days
                            status = 'active' if age <= stale_days else 'stale'
                        except Exception:
                            status = 'unknown'
                    else:
                        status = 'unknown'
                except Exception:
                    status = 'unknown'
            else:
                status = 'unknown'
        else:
            status = 'unknown'
    elif path:
        status = 'unreachable'

    if status == 'active': active += 1
    elif status == 'stale': stale += 1
    else: unknown += 1

    inventory.append({
        'name': name,
        'path': path,
        'status': status,
        'latest_feature': latest_feature,
        'latest_updated': latest_updated
    })

findings.append({
    'type': 'project_inventory',
    'detail': f'{len(inventory)} project(s): {active} active, {stale} stale, {unknown} unknown/unreachable',
    'severity': 'warning' if stale > 0 else 'info',
    'inventory': inventory,
    'counts': {'total': len(inventory), 'active': active, 'stale': stale, 'unknown': unknown}
})

if stale > 0:
    for p in inventory:
        if p['status'] == 'stale':
            findings.append({
                'type': 'stale_project',
                'detail': f'Project \"{p[\"name\"]}\" has no pipeline activity in >{stale_days} days',
                'severity': 'warning',
                'project': p['name']
            })

worst = 'ok'
for f in findings:
    if f.get('severity') == 'critical': worst = 'critical'; break
    elif f.get('severity') == 'warning': worst = 'warning'
print(json.dumps({'status': worst, 'findings': findings}))
" "$registry_py" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _MPD_PROJECTS_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _MPD_PROJECTS_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Scanner: Velocity
# ---------------------------------------------------------------------------
_mpd_scan_velocity() {
  local registry; registry="$(_mpd_registry_path)"
  local registry_py; registry_py="$(_mpd_native_path "$registry")"

  local result
  result="$(python3 -c "
import json, glob, sys, os
from datetime import datetime, timezone, timedelta

registry_path = sys.argv[1]
window_days = 14
findings = []
now = datetime.now(timezone.utc)
window_start = now - timedelta(days=window_days)

if not os.path.isfile(registry_path):
    print(json.dumps({'status': 'ok', 'findings': []}))
    sys.exit(0)

try:
    with open(registry_path, 'r') as f:
        registry = json.load(f)
except Exception:
    print(json.dumps({'status': 'ok', 'findings': []}))
    sys.exit(0)

projects = registry if isinstance(registry, list) else registry.get('projects', [])
if isinstance(registry, dict) and not isinstance(registry.get('projects'), list):
    projects = []
    for k, v in registry.items():
        if isinstance(v, dict):
            v['name'] = v.get('name', k)
            projects.append(v)

velocity_data = []
total_delivered = 0

for proj in projects:
    name = proj.get('name', proj.get('project', 'unknown'))
    path = proj.get('path', proj.get('project_root', ''))
    path = os.path.expanduser(path) if path else ''

    if not path or not os.path.isdir(path):
        continue

    state_dir = os.path.join(path, 'logs', 'agents')
    if not os.path.isdir(state_dir):
        velocity_data.append({'project': name, 'delivered': 0, 'failed': 0, 'velocity_per_week': 0.0})
        continue

    delivered = 0
    failed = 0

    for f in glob.glob(os.path.join(state_dir, 'pipeline-*.state.json')):
        try:
            with open(f, 'r') as fh:
                d = json.load(fh)
        except Exception:
            continue

        updated_at = d.get('updated_at', '')
        try:
            up = datetime.fromisoformat(updated_at.replace('Z', '+00:00'))
        except Exception:
            continue

        if up < window_start:
            continue

        status = d.get('status', '')
        exit_code = d.get('exit_code')

        if status == 'done' and (exit_code is None or exit_code == 0):
            delivered += 1
        elif exit_code is not None and exit_code != 0 and exit_code != 2:
            failed += 1

    velocity = delivered / (window_days / 7) if window_days > 0 else 0
    total_delivered += delivered
    velocity_data.append({
        'project': name,
        'delivered': delivered,
        'failed': failed,
        'velocity_per_week': round(velocity, 1)
    })

total_velocity = total_delivered / (window_days / 7) if window_days > 0 else 0

findings.append({
    'type': 'velocity_summary',
    'detail': f'Cross-project velocity ({window_days}d): {total_delivered} delivered, {total_velocity:.1f}/week across {len(velocity_data)} projects',
    'severity': 'info',
    'per_project': velocity_data,
    'totals': {'delivered': total_delivered, 'velocity_per_week': round(total_velocity, 1), 'window_days': window_days}
})

# Flag projects with zero velocity
for vd in velocity_data:
    if vd['delivered'] == 0 and vd.get('failed', 0) > 0:
        findings.append({
            'type': 'zero_velocity_with_failures',
            'detail': f'Project \"{vd[\"project\"]}\" has 0 deliveries and {vd[\"failed\"]} failures in last {window_days} days',
            'severity': 'warning',
            'project': vd['project']
        })

worst = 'ok'
for f in findings:
    if f.get('severity') == 'critical': worst = 'critical'; break
    elif f.get('severity') == 'warning': worst = 'warning'
print(json.dumps({'status': worst, 'findings': findings}))
" "$registry_py" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _MPD_VELOCITY_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _MPD_VELOCITY_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Scanner: Health
# ---------------------------------------------------------------------------
_mpd_scan_health() {
  local registry; registry="$(_mpd_registry_path)"
  local registry_py; registry_py="$(_mpd_native_path "$registry")"

  local result
  result="$(python3 -c "
import json, glob, sys, os
from datetime import datetime, timezone

registry_path = sys.argv[1]
findings = []

if not os.path.isfile(registry_path):
    print(json.dumps({'status': 'ok', 'findings': []}))
    sys.exit(0)

try:
    with open(registry_path, 'r') as f:
        registry = json.load(f)
except Exception:
    print(json.dumps({'status': 'ok', 'findings': []}))
    sys.exit(0)

projects = registry if isinstance(registry, list) else registry.get('projects', [])
if isinstance(registry, dict) and not isinstance(registry.get('projects'), list):
    projects = []
    for k, v in registry.items():
        if isinstance(v, dict):
            v['name'] = v.get('name', k)
            projects.append(v)

health_data = []
critical_count = 0
warning_count = 0

for proj in projects:
    name = proj.get('name', proj.get('project', 'unknown'))
    path = proj.get('path', proj.get('project_root', ''))
    path = os.path.expanduser(path) if path else ''

    if not path or not os.path.isdir(path):
        health_data.append({'project': name, 'status': 'unreachable', 'details': 'Project path not accessible'})
        continue

    state_dir = os.path.join(path, 'logs', 'agents')
    if not os.path.isdir(state_dir):
        health_data.append({'project': name, 'status': 'unknown', 'details': 'No agents directory'})
        continue

    # Find the latest squad report
    squad_reports = sorted(glob.glob(os.path.join(state_dir, 'squad-report-*.json')))
    if not squad_reports:
        health_data.append({'project': name, 'status': 'unknown', 'details': 'No squad reports found'})
        continue

    try:
        with open(squad_reports[-1], 'r') as fh:
            report = json.load(fh)
    except Exception:
        health_data.append({'project': name, 'status': 'unknown', 'details': 'Failed to read squad report'})
        continue

    overall = report.get('overall_status', report.get('status', 'unknown'))
    timestamp = report.get('timestamp', '')
    scanners = report.get('scanners', {})
    scanner_summary = []
    for sname, sdata in scanners.items():
        if isinstance(sdata, dict):
            scanner_summary.append(f'{sname}={sdata.get(\"status\",\"?\")}'  )

    health_data.append({
        'project': name,
        'status': overall,
        'details': ', '.join(scanner_summary) if scanner_summary else 'No scanner details',
        'report_timestamp': timestamp
    })

    if overall == 'critical': critical_count += 1
    elif overall == 'warning': warning_count += 1

findings.append({
    'type': 'health_summary',
    'detail': f'Squad health across {len(health_data)} projects: {critical_count} critical, {warning_count} warning',
    'severity': 'critical' if critical_count > 0 else ('warning' if warning_count > 0 else 'info'),
    'per_project': health_data,
    'counts': {'critical': critical_count, 'warning': warning_count, 'healthy': len(health_data) - critical_count - warning_count}
})

for hd in health_data:
    if hd['status'] == 'critical':
        findings.append({
            'type': 'critical_project',
            'detail': f'Project \"{hd[\"project\"]}\" has critical health status: {hd[\"details\"]}',
            'severity': 'critical',
            'project': hd['project']
        })

worst = 'ok'
for f in findings:
    if f.get('severity') == 'critical': worst = 'critical'; break
    elif f.get('severity') == 'warning': worst = 'warning'
print(json.dumps({'status': worst, 'findings': findings}))
" "$registry_py" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _MPD_HEALTH_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _MPD_HEALTH_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Scanner: War Room
# ---------------------------------------------------------------------------
_mpd_scan_warroom() {
  local registry; registry="$(_mpd_registry_path)"
  local registry_py; registry_py="$(_mpd_native_path "$registry")"

  local result
  result="$(python3 -c "
import json, glob, sys, os

registry_path = sys.argv[1]
findings = []

if not os.path.isfile(registry_path):
    print(json.dumps({'status': 'ok', 'findings': []}))
    sys.exit(0)

try:
    with open(registry_path, 'r') as f:
        registry = json.load(f)
except Exception:
    print(json.dumps({'status': 'ok', 'findings': []}))
    sys.exit(0)

projects = registry if isinstance(registry, list) else registry.get('projects', [])
if isinstance(registry, dict) and not isinstance(registry.get('projects'), list):
    projects = []
    for k, v in registry.items():
        if isinstance(v, dict):
            v['name'] = v.get('name', k)
            projects.append(v)

warroom_data = []
total_incoming = 0
total_triaging = 0
total_promoted = 0
total_deferred = 0
total_done = 0
total_archived = 0

for proj in projects:
    name = proj.get('name', proj.get('project', 'unknown'))
    path = proj.get('path', proj.get('project_root', ''))
    path = os.path.expanduser(path) if path else ''

    if not path or not os.path.isdir(path):
        continue

    cards_dir = os.path.join(path, 'logs', 'warroom', 'cards')
    if not os.path.isdir(cards_dir):
        warroom_data.append({'project': name, 'incoming': 0, 'triaging': 0, 'promoted': 0, 'deferred': 0, 'done': 0, 'archived': 0, 'total': 0})
        continue

    counts = {'incoming': 0, 'triaging': 0, 'promoted': 0, 'deferred': 0, 'done': 0, 'archived': 0}
    for card_file in glob.glob(os.path.join(cards_dir, '*.json')):
        try:
            with open(card_file, 'r') as fh:
                card = json.load(fh)
            status = card.get('status', 'unknown')
            if status in counts:
                counts[status] += 1
        except Exception:
            continue

    total = sum(counts.values())
    total_incoming += counts['incoming']
    total_triaging += counts['triaging']
    total_promoted += counts['promoted']
    total_deferred += counts['deferred']
    total_done += counts['done']
    total_archived += counts['archived']

    warroom_data.append({
        'project': name,
        **counts,
        'total': total
    })

grand_total = total_incoming + total_triaging + total_promoted + total_deferred + total_done + total_archived

findings.append({
    'type': 'warroom_summary',
    'detail': f'War Room across {len(warroom_data)} projects: {grand_total} total cards (incoming={total_incoming}, triaging={total_triaging}, promoted={total_promoted}, deferred={total_deferred}, done={total_done}, archived={total_archived})',
    'severity': 'warning' if total_incoming > 10 else 'info',
    'per_project': warroom_data,
    'totals': {
        'incoming': total_incoming, 'triaging': total_triaging,
        'promoted': total_promoted, 'deferred': total_deferred,
        'done': total_done, 'archived': total_archived,
        'grand_total': grand_total
    }
})

if total_incoming > 10:
    findings.append({
        'type': 'high_incoming_count',
        'detail': f'{total_incoming} incoming cards across all projects -- triage backlog accumulating',
        'severity': 'warning'
    })

worst = 'ok'
for f in findings:
    if f.get('severity') == 'critical': worst = 'critical'; break
    elif f.get('severity') == 'warning': worst = 'warning'
print(json.dumps({'status': worst, 'findings': findings}))
" "$registry_py" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _MPD_WARROOM_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _MPD_WARROOM_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Report writer
# ---------------------------------------------------------------------------
_mpd_write_report() {
  local root; root="$(_mpd_project_root)"
  local report_dir="$root/logs/agents"
  local report_dir_py; report_dir_py="$(_mpd_native_path "$report_dir")"
  local ts; ts="$(_mpd_timestamp_id)"
  local report_file="$report_dir/mpd-report-${ts}.json"
  local report_file_py; report_file_py="$(_mpd_native_path "$report_file")"
  local overall="$1"

  mkdir -p "$report_dir"

  python3 -c "
import json, sys, glob, os
from datetime import datetime, timezone

report_file = sys.argv[1]; report_dir = sys.argv[2]; overall = sys.argv[3]
projects_s = sys.argv[4]; projects_f = sys.argv[5]
velocity_s = sys.argv[6]; velocity_f = sys.argv[7]
health_s = sys.argv[8]; health_f = sys.argv[9]
warroom_s = sys.argv[10]; warroom_f = sys.argv[11]

now = datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')
all_f = json.loads(projects_f) + json.loads(velocity_f) + json.loads(health_f) + json.loads(warroom_f)

report = {
    'agent': 'multi-project-dashboard',
    'report_id': 'MPD-' + os.path.basename(report_file).replace('mpd-report-','').replace('.json',''),
    'timestamp': now,
    'scanners': {
        'projects': {'status': projects_s, 'findings': json.loads(projects_f)},
        'velocity': {'status': velocity_s, 'findings': json.loads(velocity_f)},
        'health': {'status': health_s, 'findings': json.loads(health_f)},
        'warroom': {'status': warroom_s, 'findings': json.loads(warroom_f)}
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

reports = sorted(glob.glob(os.path.join(report_dir, 'mpd-report-*.json')))
while len(reports) > 50: os.remove(reports.pop(0))

print(report_file)
" "$report_file_py" "$report_dir_py" "$overall" \
  "$_MPD_PROJECTS_STATUS" "$_MPD_PROJECTS_FINDINGS" \
  "$_MPD_VELOCITY_STATUS" "$_MPD_VELOCITY_FINDINGS" \
  "$_MPD_HEALTH_STATUS" "$_MPD_HEALTH_FINDINGS" \
  "$_MPD_WARROOM_STATUS" "$_MPD_WARROOM_FINDINGS"
}

# ---------------------------------------------------------------------------
# Card creator
# ---------------------------------------------------------------------------
_mpd_create_cards() {
  local root; root="$(_mpd_project_root)"
  local cards_dir="$root/logs/warroom/cards"
  local cards_dir_py; cards_dir_py="$(_mpd_native_path "$cards_dir")"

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
    title = f'[MultiProject] {ft.replace(\"_\",\" \").title()}'
    if title in existing_titles: continue
    worst_sev = 'critical' if any(f.get('severity')=='critical' for f in findings) else 'warning'
    priority = 'high' if worst_sev == 'critical' else 'medium'
    lines = [f'Multi-Project Dashboard scanner detected {len(findings)} finding(s):','']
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
        'tags': ['multi-project','dashboard',ft], 'source_agent': 'multi-project-dashboard',
        'source_feature': None
    }
    atomic_write_json(filepath, card)
    created.append(card_id)

if created: print(f'[mpd] Created {len(created)} War Room card(s): {\" \".join(created)}')
else: print('[mpd] No new cards created')
" "$cards_dir_py" \
  "$_MPD_PROJECTS_FINDINGS" "$_MPD_VELOCITY_FINDINGS" \
  "$_MPD_HEALTH_FINDINGS" "$_MPD_WARROOM_FINDINGS"
}

# ---------------------------------------------------------------------------
# Human-readable overview
# ---------------------------------------------------------------------------
mpd_generate_overview() {
  local root; root="$(_mpd_project_root)"

  _mpd_scan_projects
  _mpd_scan_warroom

  python3 -c "
import json, sys

projects_findings = json.loads(sys.argv[1])
warroom_findings = json.loads(sys.argv[2])

print('=' * 60)
print('  MULTI-PROJECT OVERVIEW')
print('=' * 60)
print()

for f in projects_findings:
    if f.get('type') == 'project_inventory':
        counts = f.get('counts', {})
        print(f'Projects: {counts.get(\"total\",0)} total ({counts.get(\"active\",0)} active, {counts.get(\"stale\",0)} stale, {counts.get(\"unknown\",0)} unknown)')
        print()
        inventory = f.get('inventory', [])
        if inventory:
            print(f'{\"NAME\":30} {\"STATUS\":12} {\"LATEST FEATURE\":20} {\"UPDATED\"}')
            print('-' * 80)
            for p in inventory:
                name = p.get('name','?')[:30]
                status = p.get('status','?')
                feat = (p.get('latest_feature') or '-')[:20]
                updated = (p.get('latest_updated') or '-')[:20]
                print(f'{name:30} {status:12} {feat:20} {updated}')
            print()
    elif f.get('type') == 'no_registry':
        print(f'  {f.get(\"detail\",\"\")}')
        print()

for f in warroom_findings:
    if f.get('type') == 'warroom_summary':
        totals = f.get('totals', {})
        print('War Room Summary:')
        print(f'  Incoming: {totals.get(\"incoming\",0)}  Triaging: {totals.get(\"triaging\",0)}  Promoted: {totals.get(\"promoted\",0)}')
        print(f'  Deferred: {totals.get(\"deferred\",0)}  Done: {totals.get(\"done\",0)}  Archived: {totals.get(\"archived\",0)}')
        print()

print('=' * 60)
" "$_MPD_PROJECTS_FINDINGS" "$_MPD_WARROOM_FINDINGS"
}

# ---------------------------------------------------------------------------
# Velocity report
# ---------------------------------------------------------------------------
mpd_generate_velocity_report() {
  local root; root="$(_mpd_project_root)"

  _mpd_scan_velocity

  python3 -c "
import json, sys

findings = json.loads(sys.argv[1])

print('=' * 60)
print('  CROSS-PROJECT VELOCITY REPORT')
print('=' * 60)
print()

for f in findings:
    if f.get('type') == 'velocity_summary':
        totals = f.get('totals', {})
        print(f'Window: {totals.get(\"window_days\",14)} days')
        print(f'Total delivered: {totals.get(\"delivered\",0)}')
        print(f'Aggregate velocity: {totals.get(\"velocity_per_week\",0)}/week')
        print()
        per_proj = f.get('per_project', [])
        if per_proj:
            print(f'{\"PROJECT\":30} {\"DELIVERED\":10} {\"FAILED\":10} {\"VEL/WK\":10}')
            print('-' * 60)
            for p in per_proj:
                name = p.get('project','?')[:30]
                print(f'{name:30} {p.get(\"delivered\",0):<10} {p.get(\"failed\",0):<10} {p.get(\"velocity_per_week\",0):<10}')
            print()

print('=' * 60)
" "$_MPD_VELOCITY_FINDINGS"
}

# ---------------------------------------------------------------------------
# Dashboard HTML generator
# ---------------------------------------------------------------------------
mpd_generate_dashboard_html() {
  local root; root="$(_mpd_project_root)"
  local html_file="$root/logs/agents/multi-project-dashboard.html"
  local html_py; html_py="$(_mpd_native_path "$html_file")"

  mkdir -p "$root/logs/agents"

  python3 -c "
import json, sys

html_file = sys.argv[1]
projects_f = json.loads(sys.argv[2])
velocity_f = json.loads(sys.argv[3])
health_f = json.loads(sys.argv[4])
warroom_f = json.loads(sys.argv[5])

# Extract data
inventory = []
for f in projects_f:
    if f.get('type') == 'project_inventory':
        inventory = f.get('inventory', [])

velocity_data = []
velocity_totals = {}
for f in velocity_f:
    if f.get('type') == 'velocity_summary':
        velocity_data = f.get('per_project', [])
        velocity_totals = f.get('totals', {})

health_data = []
health_counts = {}
for f in health_f:
    if f.get('type') == 'health_summary':
        health_data = f.get('per_project', [])
        health_counts = f.get('counts', {})

warroom_data = []
warroom_totals = {}
for f in warroom_f:
    if f.get('type') == 'warroom_summary':
        warroom_data = f.get('per_project', [])
        warroom_totals = f.get('totals', {})

# Build inventory rows
inv_rows = ''
for p in inventory:
    status = p.get('status', '?')
    cls = 'active' if status == 'active' else ('stale' if status == 'stale' else 'unknown')
    inv_rows += f'''<tr>
      <td>{p.get('name','?')}</td>
      <td><span class=\"badge badge-{cls}\">{status}</span></td>
      <td>{p.get('latest_feature') or '-'}</td>
      <td>{(p.get('latest_updated') or '-')[:19]}</td>
    </tr>'''

# Build velocity bars (simple CSS bars)
vel_bars = ''
max_vel = max((v.get('delivered', 0) for v in velocity_data), default=1) or 1
for v in velocity_data:
    pct = int((v.get('delivered', 0) / max_vel) * 100) if max_vel else 0
    vel_bars += f'''<div class=\"vel-row\">
      <span class=\"vel-label\">{v.get('project','?')}</span>
      <div class=\"vel-bar-bg\"><div class=\"vel-bar\" style=\"width:{pct}%\">{v.get('delivered',0)}</div></div>
      <span class=\"vel-rate\">{v.get('velocity_per_week',0)}/wk</span>
    </div>'''

# Build health grid
health_grid = ''
for h in health_data:
    status = h.get('status', '?')
    cls = 'critical' if status == 'critical' else ('warning' if status == 'warning' else ('active' if status == 'ok' else 'unknown'))
    health_grid += f'''<div class=\"health-card health-{cls}\">
      <div class=\"health-name\">{h.get('project','?')}</div>
      <div class=\"health-status\">{status.upper()}</div>
      <div class=\"health-detail\">{h.get('details','')[:60]}</div>
    </div>'''

# Build warroom summary table
wr_rows = ''
for w in warroom_data:
    wr_rows += f'''<tr>
      <td>{w.get('project','?')}</td>
      <td>{w.get('incoming',0)}</td>
      <td>{w.get('triaging',0)}</td>
      <td>{w.get('promoted',0)}</td>
      <td>{w.get('deferred',0)}</td>
      <td>{w.get('done',0)}</td>
      <td>{w.get('archived',0)}</td>
      <td><strong>{w.get('total',0)}</strong></td>
    </tr>'''

wr_tot = warroom_totals

html = f'''<!DOCTYPE html>
<html lang=\"en\">
<head>
  <meta charset=\"UTF-8\">
  <meta name=\"viewport\" content=\"width=device-width, initial-scale=1.0\">
  <meta http-equiv=\"refresh\" content=\"30\">
  <title>Multi-Project Dashboard</title>
  <style>
    :root {{
      --bg: #1a1a2e; --surface: #16213e; --card: #0f3460;
      --text: #e0e0e0; --text2: #a0a0a0; --accent: #00d2ff;
      --ok: #00c853; --warn: #ffd600; --crit: #ff1744; --muted: #546e7a;
    }}
    .light {{
      --bg: #f5f5f5; --surface: #ffffff; --card: #e8eaf6;
      --text: #212121; --text2: #616161; --accent: #1565c0;
      --ok: #2e7d32; --warn: #f57f17; --crit: #c62828; --muted: #90a4ae;
    }}
    * {{ margin: 0; padding: 0; box-sizing: border-box; }}
    body {{ font-family: -apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, monospace; background: var(--bg); color: var(--text); padding: 20px; }}
    .header {{ display: flex; justify-content: space-between; align-items: center; margin-bottom: 24px; }}
    h1 {{ font-size: 1.5rem; color: var(--accent); }}
    .theme-toggle {{ cursor: pointer; padding: 6px 12px; border: 1px solid var(--accent); background: transparent; color: var(--accent); border-radius: 4px; font-size: 0.85rem; }}
    .section {{ background: var(--surface); border-radius: 8px; padding: 16px; margin-bottom: 20px; }}
    .section h2 {{ font-size: 1.1rem; margin-bottom: 12px; color: var(--accent); }}
    table {{ width: 100%; border-collapse: collapse; font-size: 0.9rem; }}
    th, td {{ padding: 8px 12px; text-align: left; border-bottom: 1px solid var(--card); }}
    th {{ color: var(--text2); font-weight: 600; }}
    .badge {{ padding: 2px 8px; border-radius: 3px; font-size: 0.8rem; font-weight: 600; }}
    .badge-active {{ background: var(--ok); color: #fff; }}
    .badge-stale {{ background: var(--warn); color: #000; }}
    .badge-unknown {{ background: var(--muted); color: #fff; }}
    .vel-row {{ display: flex; align-items: center; margin: 6px 0; }}
    .vel-label {{ width: 180px; font-size: 0.85rem; color: var(--text2); overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }}
    .vel-bar-bg {{ flex: 1; background: var(--card); border-radius: 4px; height: 24px; margin: 0 10px; overflow: hidden; }}
    .vel-bar {{ background: var(--accent); height: 100%; border-radius: 4px; display: flex; align-items: center; justify-content: center; font-size: 0.75rem; color: #fff; min-width: 20px; }}
    .vel-rate {{ width: 70px; text-align: right; font-size: 0.85rem; color: var(--text2); }}
    .health-grid {{ display: grid; grid-template-columns: repeat(auto-fill, minmax(200px, 1fr)); gap: 12px; }}
    .health-card {{ padding: 12px; border-radius: 6px; background: var(--card); }}
    .health-card.health-critical {{ border-left: 4px solid var(--crit); }}
    .health-card.health-warning {{ border-left: 4px solid var(--warn); }}
    .health-card.health-active {{ border-left: 4px solid var(--ok); }}
    .health-card.health-unknown {{ border-left: 4px solid var(--muted); }}
    .health-name {{ font-weight: 600; margin-bottom: 4px; }}
    .health-status {{ font-size: 0.8rem; font-weight: 700; margin-bottom: 4px; }}
    .health-critical .health-status {{ color: var(--crit); }}
    .health-warning .health-status {{ color: var(--warn); }}
    .health-active .health-status {{ color: var(--ok); }}
    .health-unknown .health-status {{ color: var(--muted); }}
    .health-detail {{ font-size: 0.75rem; color: var(--text2); }}
    .summary-cards {{ display: grid; grid-template-columns: repeat(auto-fill, minmax(150px, 1fr)); gap: 12px; margin-bottom: 20px; }}
    .sum-card {{ background: var(--surface); border-radius: 8px; padding: 16px; text-align: center; }}
    .sum-card .num {{ font-size: 2rem; font-weight: 700; color: var(--accent); }}
    .sum-card .label {{ font-size: 0.8rem; color: var(--text2); }}
    .footer {{ text-align: center; color: var(--text2); font-size: 0.75rem; margin-top: 20px; }}
    @media (max-width: 768px) {{
      .summary-cards {{ grid-template-columns: repeat(2, 1fr); }}
      .health-grid {{ grid-template-columns: 1fr; }}
      .vel-label {{ width: 100px; }}
    }}
  </style>
</head>
<body>
  <div class=\"header\">
    <h1>Multi-Project Dashboard</h1>
    <button class=\"theme-toggle\" onclick=\"toggleTheme()\">Toggle Theme</button>
  </div>

  <div class=\"summary-cards\">
    <div class=\"sum-card\"><div class=\"num\">{len(inventory)}</div><div class=\"label\">Projects</div></div>
    <div class=\"sum-card\"><div class=\"num\">{velocity_totals.get('delivered', 0)}</div><div class=\"label\">Delivered ({velocity_totals.get('window_days', 14)}d)</div></div>
    <div class=\"sum-card\"><div class=\"num\">{velocity_totals.get('velocity_per_week', 0)}</div><div class=\"label\">Velocity/wk</div></div>
    <div class=\"sum-card\"><div class=\"num\">{wr_tot.get('grand_total', 0)}</div><div class=\"label\">War Room Cards</div></div>
  </div>

  <div class=\"section\">
    <h2>Project Inventory</h2>
    <table>
      <thead><tr><th>Project</th><th>Status</th><th>Latest Feature</th><th>Updated</th></tr></thead>
      <tbody>{inv_rows if inv_rows else '<tr><td colspan=\"4\">No projects discovered</td></tr>'}</tbody>
    </table>
  </div>

  <div class=\"section\">
    <h2>Velocity (last {velocity_totals.get('window_days', 14)} days)</h2>
    {vel_bars if vel_bars else '<p style=\"color:var(--text2)\">No velocity data available</p>'}
  </div>

  <div class=\"section\">
    <h2>Squad Health</h2>
    <div class=\"health-grid\">
      {health_grid if health_grid else '<p style=\"color:var(--text2)\">No health data available</p>'}
    </div>
  </div>

  <div class=\"section\">
    <h2>War Room Summary</h2>
    <table>
      <thead><tr><th>Project</th><th>Incoming</th><th>Triaging</th><th>Promoted</th><th>Deferred</th><th>Done</th><th>Archived</th><th>Total</th></tr></thead>
      <tbody>{wr_rows if wr_rows else '<tr><td colspan=\"8\">No War Room data</td></tr>'}</tbody>
    </table>
  </div>

  <div class=\"footer\">
    Auto-refreshes every 30 seconds | Generated by didio multi-project-dashboard
  </div>

  <script>
    function toggleTheme() {{
      document.body.classList.toggle('light');
      localStorage.setItem('mpd-theme', document.body.classList.contains('light') ? 'light' : 'dark');
    }}
    if (localStorage.getItem('mpd-theme') === 'light') document.body.classList.add('light');
  </script>
</body>
</html>'''

with open(html_file, 'w', encoding='utf-8') as f:
    f.write(html)

print(html_file)
" "$html_py" \
  "$_MPD_PROJECTS_FINDINGS" "$_MPD_VELOCITY_FINDINGS" \
  "$_MPD_HEALTH_FINDINGS" "$_MPD_WARROOM_FINDINGS"
}

# ---------------------------------------------------------------------------
# Main entry point
# ---------------------------------------------------------------------------
mpd_scan_all() {
  local dry_run=0
  [[ "${1:-}" == "--dry-run" || "${1:-}" == "1" ]] && dry_run=1

  _mpd_scan_projects
  _mpd_scan_velocity
  _mpd_scan_health
  _mpd_scan_warroom

  local overall
  overall="$(_mpd_worst_status "$_MPD_PROJECTS_STATUS" "$_MPD_VELOCITY_STATUS" "$_MPD_HEALTH_STATUS" "$_MPD_WARROOM_STATUS")"

  local report_file
  report_file="$(_mpd_write_report "$overall")"

  if [[ $dry_run -eq 0 ]]; then
    _mpd_create_cards
  fi

  local mode="Scan"
  [[ $dry_run -eq 1 ]] && mode="DRY RUN"
  echo "[mpd] ${mode} complete: projects=${_MPD_PROJECTS_STATUS} velocity=${_MPD_VELOCITY_STATUS} health=${_MPD_HEALTH_STATUS} warroom=${_MPD_WARROOM_STATUS} overall=${overall}"
  if [[ -n "${report_file:-}" ]]; then
    echo "[mpd] Report: ${report_file}"
  fi
}
