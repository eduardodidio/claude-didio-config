#!/usr/bin/env bash
# agent-pool.sh -- Remote Agent Pool fleet management library.
#
# Source this file (do NOT execute directly):
#   source "$DIDIO_HOME/lib/agent-pool.sh"
#
# Scanners:
#   _pool_scan_capacity     VM pool capacity tracking (total/used/available)
#   _pool_scan_health       VM health state tracking (healthy/degraded/offline)
#   _pool_scan_balance      Agent distribution balance analysis
#   _pool_scan_scale        Auto-scaling recommendations
#
# Main entry:
#   pool_scan_all [--dry-run]   Run all scanners, write report, create cards

# -- Resolve lib dir for didio_filelock --
_POOL_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export PYTHONPATH="${_POOL_LIB_DIR}${PYTHONPATH:+:$PYTHONPATH}"

_pool_project_root() {
  if [[ -n "${DIDIO_PROJECT_ROOT:-}" ]]; then echo "$DIDIO_PROJECT_ROOT"
  elif [[ -n "${PROJECT_ROOT:-}" ]]; then echo "$PROJECT_ROOT"
  else echo "$PWD"; fi
}

_pool_native_path() {
  if command -v cygpath &>/dev/null; then cygpath -m "$1"; else echo "$1"; fi
}

# Scanner result variables
_POOL_CAPACITY_STATUS="ok";   _POOL_CAPACITY_FINDINGS="[]"
_POOL_HEALTH_STATUS="ok";     _POOL_HEALTH_FINDINGS="[]"
_POOL_BALANCE_STATUS="ok";    _POOL_BALANCE_FINDINGS="[]"
_POOL_SCALE_STATUS="ok";      _POOL_SCALE_FINDINGS="[]"

_pool_now_iso() { date -u +"%Y-%m-%dT%H:%M:%SZ"; }
_pool_timestamp_id() { date -u +"%Y%m%d-%H%M%S"; }

_pool_worst_status() {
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
# Scanner: Capacity
# ---------------------------------------------------------------------------
_pool_scan_capacity() {
  local root; root="$(_pool_project_root)"
  local root_py; root_py="$(_pool_native_path "$root")"
  local config_file="$root/didio.config.json"
  local config_py; config_py="$(_pool_native_path "$config_file")"
  local state_dir="$root/logs/agents"
  local state_dir_py; state_dir_py="$(_pool_native_path "$state_dir")"

  local result
  result="$(python3 -c "
import json, glob, sys, os

config_path = sys.argv[1]
state_dir = sys.argv[2]

findings = []

# Read VM pool config
try:
    with open(config_path, 'r') as f:
        cfg = json.load(f)
except Exception:
    print(json.dumps({'status': 'ok', 'findings': []}))
    sys.exit(0)

pool = cfg.get('vm', {}).get('pool', [])
if not pool:
    findings.append({
        'type': 'empty_pool',
        'detail': 'No VMs configured in vm.pool',
        'severity': 'warning'
    })
    print(json.dumps({'status': 'warning', 'findings': findings}))
    sys.exit(0)

# Compute capacity per VM
total_capacity = 0
vm_capacity = {}
for vm in pool:
    name = vm.get('name', 'unknown')
    max_a = vm.get('max_agents', 1)
    total_capacity += max_a
    vm_capacity[name] = {'max': max_a, 'running': 0}

# Scan pipeline state files for running agents with vm_name
for f in sorted(glob.glob(os.path.join(state_dir, 'pipeline-*.state.json'))):
    try:
        with open(f, 'r') as fh:
            d = json.load(fh)
    except Exception:
        continue
    status = d.get('status', '')
    vm_name = d.get('vm_name', '')
    if status == 'running' and vm_name and vm_name in vm_capacity:
        vm_capacity[vm_name]['running'] += 1

used = sum(v['running'] for v in vm_capacity.values())
available = total_capacity - used
utilization = (used / total_capacity * 100) if total_capacity > 0 else 0

per_vm = []
for name, info in vm_capacity.items():
    vm_util = (info['running'] / info['max'] * 100) if info['max'] > 0 else 0
    per_vm.append({
        'name': name,
        'max_agents': info['max'],
        'running': info['running'],
        'available': info['max'] - info['running'],
        'utilization_pct': round(vm_util, 1)
    })

findings.append({
    'type': 'capacity_summary',
    'detail': f'Pool capacity: {used}/{total_capacity} used ({utilization:.0f}% utilization), {available} available across {len(pool)} VMs',
    'severity': 'info',
    'metrics': {
        'total_capacity': total_capacity,
        'used': used,
        'available': available,
        'utilization_pct': round(utilization, 1),
        'vm_count': len(pool),
        'per_vm': per_vm
    }
})

if utilization >= 90:
    findings.append({
        'type': 'capacity_critical',
        'detail': f'Pool utilization at {utilization:.0f}% - near capacity',
        'severity': 'critical'
    })
elif utilization >= 70:
    findings.append({
        'type': 'capacity_warning',
        'detail': f'Pool utilization at {utilization:.0f}% - getting busy',
        'severity': 'warning'
    })

worst = 'ok'
for f in findings:
    if f.get('severity') == 'critical': worst = 'critical'; break
    elif f.get('severity') == 'warning': worst = 'warning'
print(json.dumps({'status': worst, 'findings': findings}))
" "$config_py" "$state_dir_py" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _POOL_CAPACITY_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _POOL_CAPACITY_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Scanner: Health
# ---------------------------------------------------------------------------
_pool_scan_health() {
  local root; root="$(_pool_project_root)"
  local root_py; root_py="$(_pool_native_path "$root")"
  local config_file="$root/didio.config.json"
  local config_py; config_py="$(_pool_native_path "$config_file")"
  local health_file="$root/logs/agents/pool-health.json"
  local health_py; health_py="$(_pool_native_path "$health_file")"

  local result
  result="$(python3 -c "
import json, sys, os
from datetime import datetime, timezone, timedelta

config_path = sys.argv[1]
health_path = sys.argv[2]

findings = []

# Read config
try:
    with open(config_path, 'r') as f:
        cfg = json.load(f)
except Exception:
    print(json.dumps({'status': 'ok', 'findings': []}))
    sys.exit(0)

pool = cfg.get('vm', {}).get('pool', [])
fleet = cfg.get('vm', {}).get('fleet', {})
offline_threshold = fleet.get('offline_threshold_minutes', 15)
max_failures = fleet.get('max_consecutive_failures', 3)

if not pool:
    print(json.dumps({'status': 'ok', 'findings': []}))
    sys.exit(0)

# Read last known health
health_data = {}
if os.path.isfile(health_path):
    try:
        with open(health_path, 'r') as f:
            health_data = json.load(f)
    except Exception:
        pass

now = datetime.now(timezone.utc)
vm_health = []
unhealthy = 0

for vm in pool:
    name = vm.get('name', 'unknown')
    host = vm.get('host', '')
    h = health_data.get(name, {})
    last_seen = h.get('last_seen', '')
    failures = h.get('consecutive_failures', 0)
    status = 'healthy'

    # Check offline threshold
    if last_seen:
        try:
            ls = datetime.fromisoformat(last_seen.replace('Z', '+00:00'))
            age_minutes = (now - ls).total_seconds() / 60
            if age_minutes > offline_threshold:
                status = 'offline'
                unhealthy += 1
            elif failures >= max_failures:
                status = 'degraded'
                unhealthy += 1
        except Exception:
            pass
    else:
        # Never seen - mark as unknown (not offline, just new)
        status = 'unknown'

    # Loopback always healthy
    if host in ('localhost', '127.0.0.1', '::1'):
        status = 'healthy'

    vm_health.append({
        'name': name,
        'host': host,
        'status': status,
        'last_seen': last_seen or 'never',
        'consecutive_failures': failures
    })

findings.append({
    'type': 'health_summary',
    'detail': f'Pool health: {len(pool) - unhealthy}/{len(pool)} VMs healthy',
    'severity': 'info' if unhealthy == 0 else 'warning',
    'vm_health': vm_health,
    'healthy_count': len(pool) - unhealthy,
    'unhealthy_count': unhealthy,
    'total': len(pool)
})

for vh in vm_health:
    if vh['status'] == 'offline':
        findings.append({
            'type': 'vm_offline',
            'detail': f'VM {vh[\"name\"]} ({vh[\"host\"]}) is offline (last seen: {vh[\"last_seen\"]})',
            'severity': 'warning',
            'vm_name': vh['name']
        })
    elif vh['status'] == 'degraded':
        findings.append({
            'type': 'vm_degraded',
            'detail': f'VM {vh[\"name\"]} ({vh[\"host\"]}) is degraded ({vh[\"consecutive_failures\"]} consecutive failures)',
            'severity': 'warning',
            'vm_name': vh['name']
        })

worst = 'ok'
for f in findings:
    if f.get('severity') == 'critical': worst = 'critical'; break
    elif f.get('severity') == 'warning': worst = 'warning'
print(json.dumps({'status': worst, 'findings': findings}))
" "$config_py" "$health_py" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _POOL_HEALTH_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _POOL_HEALTH_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Pool health state updater
# ---------------------------------------------------------------------------
_pool_update_health() {
  local root; root="$(_pool_project_root)"
  local health_file="$root/logs/agents/pool-health.json"
  local health_py; health_py="$(_pool_native_path "$health_file")"
  local vm_name="${1:?vm_name required}"
  local status="${2:-healthy}"  # healthy, failed

  mkdir -p "$(dirname "$health_file")"

  python3 -c "
import json, sys, os
from datetime import datetime, timezone

health_path = sys.argv[1]
vm_name = sys.argv[2]
status = sys.argv[3]
now = datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')

data = {}
if os.path.isfile(health_path):
    try:
        with open(health_path, 'r') as f:
            data = json.load(f)
    except Exception:
        pass

entry = data.get(vm_name, {'last_seen': '', 'consecutive_failures': 0, 'total_checks': 0})

entry['total_checks'] = entry.get('total_checks', 0) + 1
entry['last_check'] = now

if status == 'healthy':
    entry['last_seen'] = now
    entry['consecutive_failures'] = 0
elif status == 'failed':
    entry['consecutive_failures'] = entry.get('consecutive_failures', 0) + 1

data[vm_name] = entry

with open(health_path, 'w') as f:
    json.dump(data, f, indent=2)
    f.write('\n')
" "$health_py" "$vm_name" "$status"
}

# ---------------------------------------------------------------------------
# Scanner: Balance
# ---------------------------------------------------------------------------
_pool_scan_balance() {
  local root; root="$(_pool_project_root)"
  local root_py; root_py="$(_pool_native_path "$root")"
  local config_file="$root/didio.config.json"
  local config_py; config_py="$(_pool_native_path "$config_file")"
  local state_dir="$root/logs/agents"
  local state_dir_py; state_dir_py="$(_pool_native_path "$state_dir")"

  local result
  result="$(python3 -c "
import json, glob, sys, os

config_path = sys.argv[1]
state_dir = sys.argv[2]

findings = []

try:
    with open(config_path, 'r') as f:
        cfg = json.load(f)
except Exception:
    print(json.dumps({'status': 'ok', 'findings': []}))
    sys.exit(0)

pool = cfg.get('vm', {}).get('pool', [])
fleet = cfg.get('vm', {}).get('fleet', {})
imbalance_threshold = fleet.get('imbalance_threshold_pct', 40)

if len(pool) < 2:
    findings.append({
        'type': 'balance_ok',
        'detail': 'Single VM pool - balance analysis not applicable',
        'severity': 'info'
    })
    print(json.dumps({'status': 'ok', 'findings': findings}))
    sys.exit(0)

# Build utilization map
vm_util = {}
for vm in pool:
    name = vm.get('name', 'unknown')
    max_a = vm.get('max_agents', 1)
    vm_util[name] = {'max': max_a, 'running': 0}

for f in sorted(glob.glob(os.path.join(state_dir, 'pipeline-*.state.json'))):
    try:
        with open(f, 'r') as fh:
            d = json.load(fh)
    except Exception:
        continue
    status = d.get('status', '')
    vm_name = d.get('vm_name', '')
    if status == 'running' and vm_name and vm_name in vm_util:
        vm_util[vm_name]['running'] += 1

# Compute per-VM utilization %
utilizations = {}
for name, info in vm_util.items():
    pct = (info['running'] / info['max'] * 100) if info['max'] > 0 else 0
    utilizations[name] = round(pct, 1)

max_util = max(utilizations.values()) if utilizations else 0
min_util = min(utilizations.values()) if utilizations else 0
spread = max_util - min_util

imbalanced = spread > imbalance_threshold and max_util > 0

if imbalanced:
    high_vms = [n for n, u in utilizations.items() if u > 70]
    low_vms = [n for n, u in utilizations.items() if u < 30]
    recommendations = []
    for hv in high_vms:
        for lv in low_vms:
            recommendations.append(f'Move agents from {hv} ({utilizations[hv]:.0f}%) to {lv} ({utilizations[lv]:.0f}%)')
    findings.append({
        'type': 'pool_imbalanced',
        'detail': f'Pool imbalanced: spread={spread:.0f}% (threshold={imbalance_threshold}%). High: {high_vms}, Low: {low_vms}',
        'severity': 'warning',
        'spread_pct': spread,
        'utilizations': utilizations,
        'recommendations': recommendations
    })
else:
    findings.append({
        'type': 'pool_balanced',
        'detail': f'Pool balanced: utilization spread={spread:.0f}% (threshold={imbalance_threshold}%)',
        'severity': 'info',
        'spread_pct': spread,
        'utilizations': utilizations
    })

worst = 'ok'
for f in findings:
    if f.get('severity') == 'critical': worst = 'critical'; break
    elif f.get('severity') == 'warning': worst = 'warning'
print(json.dumps({'status': worst, 'findings': findings}))
" "$config_py" "$state_dir_py" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _POOL_BALANCE_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _POOL_BALANCE_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Scanner: Scale
# ---------------------------------------------------------------------------
_pool_scan_scale() {
  local root; root="$(_pool_project_root)"
  local root_py; root_py="$(_pool_native_path "$root")"
  local config_file="$root/didio.config.json"
  local config_py; config_py="$(_pool_native_path "$config_file")"
  local state_dir="$root/logs/agents"
  local state_dir_py; state_dir_py="$(_pool_native_path "$state_dir")"

  local result
  result="$(python3 -c "
import json, glob, sys, os

config_path = sys.argv[1]
state_dir = sys.argv[2]

findings = []

try:
    with open(config_path, 'r') as f:
        cfg = json.load(f)
except Exception:
    print(json.dumps({'status': 'ok', 'findings': []}))
    sys.exit(0)

pool = cfg.get('vm', {}).get('pool', [])
fleet = cfg.get('vm', {}).get('fleet', {})
scale_up_multiplier = fleet.get('scale_up_queue_multiplier', 2)
scale_down_util_pct = fleet.get('scale_down_utilization_pct', 20)

total_capacity = sum(vm.get('max_agents', 1) for vm in pool)
used = 0
queued = 0

for f in sorted(glob.glob(os.path.join(state_dir, 'pipeline-*.state.json'))):
    try:
        with open(f, 'r') as fh:
            d = json.load(fh)
    except Exception:
        continue
    status = d.get('status', '')
    if status == 'running':
        vm_name = d.get('vm_name', '')
        if vm_name:
            used += 1
    elif status in ('queued', 'planned', 'pending'):
        queued += 1

utilization = (used / total_capacity * 100) if total_capacity > 0 else 0

# Scale-up: queue depth > multiplier * capacity
if total_capacity > 0 and queued > scale_up_multiplier * total_capacity:
    findings.append({
        'type': 'scale_up_recommended',
        'detail': f'Queue depth ({queued}) exceeds {scale_up_multiplier}x capacity ({total_capacity}). Consider adding VMs.',
        'severity': 'warning',
        'queue_depth': queued,
        'capacity': total_capacity,
        'multiplier': scale_up_multiplier
    })
# Scale-down: utilization below threshold
elif total_capacity > 0 and utilization < scale_down_util_pct and len(pool) > 1:
    findings.append({
        'type': 'scale_down_possible',
        'detail': f'Pool utilization ({utilization:.0f}%) below {scale_down_util_pct}% threshold. Consider removing idle VMs.',
        'severity': 'info',
        'utilization_pct': round(utilization, 1),
        'threshold_pct': scale_down_util_pct
    })
else:
    findings.append({
        'type': 'scale_ok',
        'detail': f'Pool sizing appropriate. Queue: {queued}, Capacity: {total_capacity}, Utilization: {utilization:.0f}%',
        'severity': 'info',
        'queue_depth': queued,
        'capacity': total_capacity,
        'utilization_pct': round(utilization, 1)
    })

worst = 'ok'
for f in findings:
    if f.get('severity') == 'critical': worst = 'critical'; break
    elif f.get('severity') == 'warning': worst = 'warning'
print(json.dumps({'status': worst, 'findings': findings}))
" "$config_py" "$state_dir_py" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _POOL_SCALE_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _POOL_SCALE_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Load Balancer: Least-loaded allocation
# ---------------------------------------------------------------------------
pool_allocate_balanced() {
  local capability="${1:-}"
  local root; root="$(_pool_project_root)"
  local config_file="$root/didio.config.json"
  local config_py; config_py="$(_pool_native_path "$config_file")"
  local state_dir="$root/logs/agents"
  local state_dir_py; state_dir_py="$(_pool_native_path "$state_dir")"

  local vm_name
  vm_name="$(python3 -c "
import json, glob, sys, os

config_path = sys.argv[1]
state_dir = sys.argv[2]
cap_filter = sys.argv[3]

try:
    with open(config_path, 'r') as f:
        cfg = json.load(f)
except Exception:
    sys.exit(1)

pool = cfg.get('vm', {}).get('pool', [])
if not pool:
    sys.exit(1)

# Count running agents per VM
running = {}
for f in sorted(glob.glob(os.path.join(state_dir, 'pipeline-*.state.json'))):
    try:
        with open(f, 'r') as fh:
            d = json.load(fh)
    except Exception:
        continue
    if d.get('status') == 'running':
        vn = d.get('vm_name', '')
        if vn:
            running[vn] = running.get(vn, 0) + 1

# Pick least-loaded VM
best = None
best_ratio = 999.0
for vm in pool:
    name = vm.get('name', '')
    max_a = vm.get('max_agents', 1)
    if cap_filter and cap_filter not in vm.get('capabilities', []):
        continue
    r = running.get(name, 0)
    if r >= max_a:
        continue  # Full
    ratio = r / max_a if max_a > 0 else 999
    if ratio < best_ratio:
        best_ratio = ratio
        best = name

if best:
    print(best)
else:
    sys.exit(1)
" "$config_py" "$state_dir_py" "$capability" 2>/dev/null || true)"

  if [[ -z "$vm_name" ]]; then
    # Fallback to vm_allocate if available
    if type -t vm_allocate &>/dev/null; then
      vm_allocate "$capability"
      return $?
    fi
    echo ""
    return 1
  fi
  echo "$vm_name"
  return 0
}

# ---------------------------------------------------------------------------
# Report writer
# ---------------------------------------------------------------------------
_pool_write_report() {
  local root; root="$(_pool_project_root)"
  local report_dir="$root/logs/agents"
  local report_dir_py; report_dir_py="$(_pool_native_path "$report_dir")"
  local ts; ts="$(_pool_timestamp_id)"
  local report_file="$report_dir/pool-report-${ts}.json"
  local report_file_py; report_file_py="$(_pool_native_path "$report_file")"
  local overall="$1"

  mkdir -p "$report_dir"

  python3 -c "
import json, sys, glob, os
from datetime import datetime, timezone

report_file = sys.argv[1]; report_dir = sys.argv[2]; overall = sys.argv[3]
capacity_s = sys.argv[4]; capacity_f = sys.argv[5]
health_s = sys.argv[6]; health_f = sys.argv[7]
balance_s = sys.argv[8]; balance_f = sys.argv[9]
scale_s = sys.argv[10]; scale_f = sys.argv[11]

now = datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')
all_f = json.loads(capacity_f) + json.loads(health_f) + json.loads(balance_f) + json.loads(scale_f)

report = {
    'agent': 'agent-pool',
    'report_id': 'AP-' + os.path.basename(report_file).replace('pool-report-','').replace('.json',''),
    'timestamp': now,
    'scanners': {
        'capacity': {'status': capacity_s, 'findings': json.loads(capacity_f)},
        'health': {'status': health_s, 'findings': json.loads(health_f)},
        'balance': {'status': balance_s, 'findings': json.loads(balance_f)},
        'scale': {'status': scale_s, 'findings': json.loads(scale_f)}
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

reports = sorted(glob.glob(os.path.join(report_dir, 'pool-report-*.json')))
while len(reports) > 50: os.remove(reports.pop(0))

print(report_file)
" "$report_file_py" "$report_dir_py" "$overall" \
  "$_POOL_CAPACITY_STATUS" "$_POOL_CAPACITY_FINDINGS" \
  "$_POOL_HEALTH_STATUS" "$_POOL_HEALTH_FINDINGS" \
  "$_POOL_BALANCE_STATUS" "$_POOL_BALANCE_FINDINGS" \
  "$_POOL_SCALE_STATUS" "$_POOL_SCALE_FINDINGS"
}

# ---------------------------------------------------------------------------
# Card creator
# ---------------------------------------------------------------------------
_pool_create_cards() {
  local root; root="$(_pool_project_root)"
  local cards_dir="$root/logs/warroom/cards"
  local cards_dir_py; cards_dir_py="$(_pool_native_path "$cards_dir")"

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
    title = f'[AgentPool] {ft.replace(\"_\",\" \").title()}'
    if title in existing_titles: continue
    worst_sev = 'critical' if any(f.get('severity')=='critical' for f in findings) else 'warning'
    priority = 'high' if worst_sev == 'critical' else 'medium'
    lines = [f'Agent Pool scanner detected {len(findings)} finding(s):','']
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
        'tags': ['agent-pool','fleet',ft], 'source_agent': 'agent-pool',
        'source_feature': None
    }
    atomic_write_json(filepath, card)
    created.append(card_id)

if created: print(f'[pool] Created {len(created)} War Room card(s): {\" \".join(created)}')
else: print('[pool] No new cards created')
" "$cards_dir_py" \
  "$_POOL_CAPACITY_FINDINGS" "$_POOL_HEALTH_FINDINGS" \
  "$_POOL_BALANCE_FINDINGS" "$_POOL_SCALE_FINDINGS"
}

# ---------------------------------------------------------------------------
# Human-readable: Pool status
# ---------------------------------------------------------------------------
pool_generate_status() {
  local root; root="$(_pool_project_root)"

  _pool_scan_capacity
  _pool_scan_health

  python3 -c "
import json, sys

cap_findings = json.loads(sys.argv[1])
health_findings = json.loads(sys.argv[2])

print('=' * 60)
print('  VM POOL STATUS')
print('=' * 60)
print()

for f in cap_findings:
    if f.get('type') == 'capacity_summary':
        m = f.get('metrics', {})
        print(f'Total VMs:      {m.get(\"vm_count\", 0)}')
        print(f'Total Capacity: {m.get(\"total_capacity\", 0)} agents')
        print(f'Used:           {m.get(\"used\", 0)}')
        print(f'Available:      {m.get(\"available\", 0)}')
        print(f'Utilization:    {m.get(\"utilization_pct\", 0):.1f}%')
        print()
        per_vm = m.get('per_vm', [])
        if per_vm:
            print(f'{\"VM\":<20} {\"Running\":<10} {\"Max\":<8} {\"Available\":<10} {\"Util %\"}')
            print('-' * 56)
            for vm in per_vm:
                print(f'{vm[\"name\"]:<20} {vm[\"running\"]:<10} {vm[\"max_agents\"]:<8} {vm[\"available\"]:<10} {vm[\"utilization_pct\"]:.0f}%')
            print()

for f in health_findings:
    if f.get('type') == 'health_summary':
        print(f'Health: {f.get(\"healthy_count\",0)}/{f.get(\"total\",0)} healthy')
        vms = f.get('vm_health', [])
        for vh in vms:
            status_icon = 'OK' if vh['status'] == 'healthy' else vh['status'].upper()
            print(f'  [{status_icon}] {vh[\"name\"]} ({vh[\"host\"]})')
        print()

print('=' * 60)
" "$_POOL_CAPACITY_FINDINGS" "$_POOL_HEALTH_FINDINGS"
}

# ---------------------------------------------------------------------------
# Human-readable: Capacity report
# ---------------------------------------------------------------------------
pool_generate_capacity_report() {
  local root; root="$(_pool_project_root)"

  _pool_scan_capacity
  _pool_scan_scale

  python3 -c "
import json, sys

cap_findings = json.loads(sys.argv[1])
scale_findings = json.loads(sys.argv[2])

print('=' * 60)
print('  CAPACITY REPORT')
print('=' * 60)
print()

for f in cap_findings:
    print(f'  {f.get(\"detail\", \"\")}')
print()

print('SCALING RECOMMENDATIONS:')
for f in scale_findings:
    sev = f.get('severity', 'info').upper()
    print(f'  [{sev}] {f.get(\"detail\", \"\")}')
print()

print('=' * 60)
" "$_POOL_CAPACITY_FINDINGS" "$_POOL_SCALE_FINDINGS"
}

# ---------------------------------------------------------------------------
# Main entry point
# ---------------------------------------------------------------------------
pool_scan_all() {
  local dry_run=0
  [[ "${1:-}" == "--dry-run" || "${1:-}" == "1" ]] && dry_run=1

  _pool_scan_capacity
  _pool_scan_health
  _pool_scan_balance
  _pool_scan_scale

  local overall
  overall="$(_pool_worst_status "$_POOL_CAPACITY_STATUS" "$_POOL_HEALTH_STATUS" "$_POOL_BALANCE_STATUS" "$_POOL_SCALE_STATUS")"

  local report_file
  report_file="$(_pool_write_report "$overall")"

  if [[ $dry_run -eq 0 ]]; then
    _pool_create_cards
  fi

  local mode="Scan"
  [[ $dry_run -eq 1 ]] && mode="DRY RUN"
  echo "[pool] ${mode} complete: capacity=${_POOL_CAPACITY_STATUS} health=${_POOL_HEALTH_STATUS} balance=${_POOL_BALANCE_STATUS} scale=${_POOL_SCALE_STATUS} overall=${overall}"
  if [[ -n "${report_file:-}" ]]; then
    echo "[pool] Report: ${report_file}"
  fi
}
