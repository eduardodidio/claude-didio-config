#!/usr/bin/env bash
# auto-healing.sh -- Squad Auto-Healing engine library.
#
# Source this file (do NOT execute directly):
#   source "$DIDIO_HOME/lib/auto-healing.sh"
#
# Scanners:
#   _heal_scan_stuck        Detect stuck/stale pipelines, zombie signals, orphan locks
#   _heal_scan_health       Aggregate health metrics across squad agents
#   _heal_attempt_recovery  Perform safe recovery actions on stuck items
#   _heal_verify_recovery   Re-scan to verify stuck items were resolved
#
# Main entry:
#   heal_scan_all [--dry-run]   Run all scanners, optionally attempt recovery

# -- Resolve lib dir for didio_filelock --
_HEAL_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export PYTHONPATH="${_HEAL_LIB_DIR}${PYTHONPATH:+:$PYTHONPATH}"

_heal_project_root() {
  if [[ -n "${DIDIO_PROJECT_ROOT:-}" ]]; then echo "$DIDIO_PROJECT_ROOT"
  elif [[ -n "${PROJECT_ROOT:-}" ]]; then echo "$PROJECT_ROOT"
  else echo "$PWD"; fi
}

_heal_native_path() {
  if command -v cygpath &>/dev/null; then cygpath -m "$1"; else echo "$1"; fi
}

# Scanner result variables
_HEAL_STUCK_STATUS="ok";      _HEAL_STUCK_FINDINGS="[]"
_HEAL_HEALTH_STATUS="ok";     _HEAL_HEALTH_FINDINGS="[]"
_HEAL_RECOVERY_STATUS="ok";   _HEAL_RECOVERY_FINDINGS="[]"
_HEAL_VERIFY_STATUS="ok";     _HEAL_VERIFY_FINDINGS="[]"

_heal_now_iso() { date -u +"%Y-%m-%dT%H:%M:%SZ"; }
_heal_timestamp_id() { date -u +"%Y%m%d-%H%M%S"; }

_heal_worst_status() {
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
# Config reader
# ---------------------------------------------------------------------------
_heal_read_config() {
  local root; root="$(_heal_project_root)"
  local config_file="$root/didio.config.json"
  local config_py; config_py="$(_heal_native_path "$config_file")"
  local key="$1"
  local default_val="$2"

  python3 -c "
import json, sys
try:
    with open(sys.argv[1], 'r') as f: d = json.load(f)
    val = d.get('auto_healing', {}).get(sys.argv[2], sys.argv[3])
    print(val)
except: print(sys.argv[3])
" "$config_py" "$key" "$default_val" 2>/dev/null || echo "$default_val"
}

# ---------------------------------------------------------------------------
# Scanner: Stuck Pipelines
# ---------------------------------------------------------------------------
_heal_scan_stuck() {
  local root; root="$(_heal_project_root)"
  local root_py; root_py="$(_heal_native_path "$root")"
  local state_dir="$root/logs/agents"
  local state_dir_py; state_dir_py="$(_heal_native_path "$state_dir")"
  local signal_dir="$root/logs/agents/signals"
  local signal_dir_py; signal_dir_py="$(_heal_native_path "$signal_dir")"
  local stale_minutes
  stale_minutes="$(_heal_read_config stale_pipeline_minutes 30)"

  local result
  result="$(python3 -c "
import json, glob, sys, os
from datetime import datetime, timezone, timedelta

state_dir = sys.argv[1]
root = sys.argv[2]
signal_dir = sys.argv[3]
stale_minutes = int(sys.argv[4])

findings = []
now = datetime.now(timezone.utc)
stale_threshold = now - timedelta(minutes=stale_minutes)

if not os.path.isdir(state_dir):
    print(json.dumps({'status': 'ok', 'findings': []}))
    sys.exit(0)

# Scan pipeline state files for stuck pipelines
stuck_count = 0
for f in sorted(glob.glob(os.path.join(state_dir, 'pipeline-*.state.json'))):
    try:
        with open(f, 'r') as fh:
            d = json.load(fh)
    except Exception:
        continue

    feature = d.get('feature', os.path.basename(f))
    status = d.get('status', '')
    updated_at = d.get('updated_at', '')

    if not updated_at:
        continue

    try:
        up = datetime.fromisoformat(updated_at.replace('Z', '+00:00'))
    except Exception:
        continue

    # Detect stale running pipelines
    if status == 'running' and up < stale_threshold:
        age_min = int((now - up).total_seconds() / 60)
        findings.append({
            'type': 'stuck_pipeline',
            'feature': feature,
            'detail': f'Pipeline {feature} running but not updated for {age_min}min (threshold: {stale_minutes}min)',
            'severity': 'warning',
            'age_minutes': age_min,
            'file': os.path.relpath(f, root)
        })
        stuck_count += 1

    # Detect zombie: stop signal exists but pipeline still running
    if status == 'running' and os.path.isdir(signal_dir):
        stop_file = os.path.join(signal_dir, f'{feature}.stop')
        if os.path.isfile(stop_file):
            findings.append({
                'type': 'zombie_pipeline',
                'feature': feature,
                'detail': f'Pipeline {feature} has stop signal but state is still running',
                'severity': 'warning',
                'file': os.path.relpath(f, root)
            })
            stuck_count += 1

# Detect orphan lock files
lock_pattern = os.path.join(state_dir, '*.lock')
for lf in sorted(glob.glob(lock_pattern)):
    lock_name = os.path.basename(lf).replace('.lock', '')
    # Check if there is a corresponding running pipeline
    state_file = os.path.join(state_dir, f'pipeline-{lock_name}.state.json')
    is_orphan = False
    if not os.path.isfile(state_file):
        is_orphan = True
    else:
        try:
            with open(state_file, 'r') as fh:
                d = json.load(fh)
            if d.get('status') in ('done', 'failed', 'cancelled', 'stopped'):
                is_orphan = True
        except Exception:
            is_orphan = True

    if is_orphan:
        findings.append({
            'type': 'orphan_lock',
            'detail': f'Orphan lock file: {os.path.basename(lf)} (no active pipeline)',
            'severity': 'warning',
            'file': os.path.relpath(lf, root)
        })

if stuck_count > 0:
    findings.insert(0, {
        'type': 'stuck_summary',
        'detail': f'{stuck_count} stuck/zombie pipeline(s) detected (threshold: {stale_minutes}min)',
        'severity': 'warning',
        'count': stuck_count
    })

worst = 'ok'
for f in findings:
    if f.get('severity') == 'critical': worst = 'critical'; break
    elif f.get('severity') == 'warning': worst = 'warning'
print(json.dumps({'status': worst, 'findings': findings}))
" "$state_dir_py" "$root_py" "$signal_dir_py" "$stale_minutes" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _HEAL_STUCK_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _HEAL_STUCK_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Scanner: Agent Health
# ---------------------------------------------------------------------------
_heal_scan_health() {
  local root; root="$(_heal_project_root)"
  local root_py; root_py="$(_heal_native_path "$root")"
  local report_dir="$root/logs/agents"
  local report_dir_py; report_dir_py="$(_heal_native_path "$report_dir")"
  local check_interval
  check_interval="$(_heal_read_config health_check_interval_minutes 15)"

  local result
  result="$(python3 -c "
import json, glob, sys, os
from datetime import datetime, timezone, timedelta

report_dir = sys.argv[1]
root = sys.argv[2]
check_interval = int(sys.argv[3])

findings = []
now = datetime.now(timezone.utc)

if not os.path.isdir(report_dir):
    print(json.dumps({'status': 'ok', 'findings': []}))
    sys.exit(0)

# Scan squad agent reports for health signals
agent_patterns = {
    'bravo': 'bravo-report-*.json',
    'charlie': 'charlie-report-*.json',
    'delta': 'delta-report-*.json',
    'echo': 'echo-report-*.json',
    'foxtrot': 'foxtrot-report-*.json',
    'golf': 'golf-report-*.json',
    'squad': 'squad-report-*.json'
}

agent_health = {}
critical_agents = []

for agent_name, pattern in agent_patterns.items():
    reports = sorted(glob.glob(os.path.join(report_dir, pattern)))
    if not reports:
        agent_health[agent_name] = {'status': 'no_reports', 'report_count': 0}
        continue

    # Check the most recent report
    latest = reports[-1]
    try:
        with open(latest, 'r') as f:
            data = json.load(f)
    except Exception:
        agent_health[agent_name] = {'status': 'unreadable', 'report_count': len(reports)}
        continue

    latest_status = data.get('overall_status', 'unknown')
    timestamp = data.get('timestamp', '')

    agent_health[agent_name] = {
        'status': latest_status,
        'report_count': len(reports),
        'latest_report': os.path.basename(latest),
        'latest_timestamp': timestamp
    }

    if latest_status == 'critical':
        critical_agents.append(agent_name)

    # Check last N reports for consistent critical status
    recent_reports = reports[-3:] if len(reports) >= 3 else reports
    critical_streak = 0
    for rpt in recent_reports:
        try:
            with open(rpt, 'r') as f:
                rd = json.load(f)
            if rd.get('overall_status') == 'critical':
                critical_streak += 1
        except Exception:
            pass

    if critical_streak >= 3:
        findings.append({
            'type': 'agent_critical_streak',
            'detail': f'Agent {agent_name} has been critical for {critical_streak} consecutive reports',
            'severity': 'critical',
            'agent': agent_name,
            'streak': critical_streak
        })

# Overall health summary
total_agents = len(agent_health)
healthy = sum(1 for v in agent_health.values() if v['status'] == 'ok')
warning_agents = sum(1 for v in agent_health.values() if v['status'] == 'warning')
critical_count = len(critical_agents)
no_reports = sum(1 for v in agent_health.values() if v['status'] == 'no_reports')

findings.append({
    'type': 'health_summary',
    'detail': f'Squad health: {healthy}/{total_agents} healthy, {warning_agents} warning, {critical_count} critical, {no_reports} no reports',
    'severity': 'critical' if critical_count > 0 else ('warning' if warning_agents > 0 or no_reports > 0 else 'info'),
    'metrics': {
        'total_agents': total_agents,
        'healthy': healthy,
        'warning': warning_agents,
        'critical': critical_count,
        'no_reports': no_reports
    },
    'agent_health': agent_health
})

if critical_agents:
    findings.append({
        'type': 'critical_agents',
        'detail': f'Critical agents: {', '.join(critical_agents)}',
        'severity': 'critical',
        'agents': critical_agents
    })

worst = 'ok'
for f in findings:
    if f.get('severity') == 'critical': worst = 'critical'; break
    elif f.get('severity') == 'warning': worst = 'warning'
print(json.dumps({'status': worst, 'findings': findings}))
" "$report_dir_py" "$root_py" "$check_interval" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _HEAL_HEALTH_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _HEAL_HEALTH_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Recovery: Attempt safe recovery actions
# ---------------------------------------------------------------------------
_heal_attempt_recovery() {
  local root; root="$(_heal_project_root)"
  local root_py; root_py="$(_heal_native_path "$root")"
  local state_dir="$root/logs/agents"
  local state_dir_py; state_dir_py="$(_heal_native_path "$state_dir")"
  local signal_dir="$root/logs/agents/signals"
  local signal_dir_py; signal_dir_py="$(_heal_native_path "$signal_dir")"
  local cards_dir="$root/logs/warroom/cards"
  local cards_dir_py; cards_dir_py="$(_heal_native_path "$cards_dir")"
  local healing_log="$root/logs/agents/healing-log.json"
  local healing_log_py; healing_log_py="$(_heal_native_path "$healing_log")"
  local max_recoveries
  max_recoveries="$(_heal_read_config max_auto_recoveries_per_hour 5)"

  mkdir -p "$state_dir" "$cards_dir" "$(dirname "$healing_log")"

  local result
  result="$(python3 -c "
import json, glob, sys, os
from datetime import datetime, timezone, timedelta

state_dir = sys.argv[1]
root = sys.argv[2]
signal_dir = sys.argv[3]
healing_log_path = sys.argv[4]
cards_dir = sys.argv[5]
max_recoveries = int(sys.argv[6])
stuck_findings = json.loads(sys.argv[7])

now = datetime.now(timezone.utc)
now_str = now.strftime('%Y-%m-%dT%H:%M:%SZ')
recovery_findings = []

# Load existing healing log
healing_log = []
if os.path.isfile(healing_log_path):
    try:
        with open(healing_log_path, 'r') as f:
            healing_log = json.load(f)
        if not isinstance(healing_log, list):
            healing_log = []
    except Exception:
        healing_log = []

# Check rate limit: how many recoveries in the last hour
one_hour_ago = now - timedelta(hours=1)
recent_recoveries = sum(1 for entry in healing_log
    if entry.get('action', '') != 'scan_only')
# More precise: check timestamp
recent_count = 0
for entry in healing_log:
    try:
        ts = datetime.fromisoformat(entry.get('timestamp', '').replace('Z', '+00:00'))
        if ts > one_hour_ago and entry.get('action', '') != 'scan_only':
            recent_count += 1
    except Exception:
        pass

if recent_count >= max_recoveries:
    recovery_findings.append({
        'type': 'rate_limited',
        'detail': f'Recovery rate limited: {recent_count}/{max_recoveries} recoveries in last hour',
        'severity': 'warning'
    })
    print(json.dumps({'status': 'warning', 'findings': recovery_findings}))
    sys.exit(0)

actions_taken = []

for finding in stuck_findings:
    ftype = finding.get('type', '')
    feature = finding.get('feature', '')
    file_path = finding.get('file', '')

    if ftype == 'stuck_pipeline' and feature:
        # Update stale pipeline status to failed
        full_path = os.path.join(root, file_path) if file_path else ''
        if full_path and os.path.isfile(full_path):
            try:
                with open(full_path, 'r') as f:
                    d = json.load(f)
                if d.get('status') == 'running':
                    d['status'] = 'failed'
                    d['exit_code'] = 1
                    d['updated_at'] = now_str
                    d['failure_reason'] = 'auto-healed: stale timeout'
                    with open(full_path, 'w') as f:
                        json.dump(d, f, indent=2)
                        f.write('\n')
                    actions_taken.append({
                        'action': 'mark_stale_failed',
                        'feature': feature,
                        'timestamp': now_str,
                        'detail': f'Marked {feature} as failed (stale timeout)'
                    })
                    recovery_findings.append({
                        'type': 'recovery_stale_marked',
                        'feature': feature,
                        'detail': f'Pipeline {feature} marked as failed (auto-healed: stale timeout)',
                        'severity': 'info'
                    })
            except Exception as e:
                recovery_findings.append({
                    'type': 'recovery_error',
                    'feature': feature,
                    'detail': f'Failed to update {feature}: {str(e)}',
                    'severity': 'warning'
                })

    elif ftype == 'zombie_pipeline' and feature:
        # Mark zombie pipeline as stopped
        full_path = os.path.join(root, file_path) if file_path else ''
        if full_path and os.path.isfile(full_path):
            try:
                with open(full_path, 'r') as f:
                    d = json.load(f)
                if d.get('status') == 'running':
                    d['status'] = 'stopped'
                    d['updated_at'] = now_str
                    d['failure_reason'] = 'auto-healed: zombie (stop signal present)'
                    with open(full_path, 'w') as f:
                        json.dump(d, f, indent=2)
                        f.write('\n')
                    actions_taken.append({
                        'action': 'mark_zombie_stopped',
                        'feature': feature,
                        'timestamp': now_str,
                        'detail': f'Marked {feature} as stopped (zombie with stop signal)'
                    })
                    recovery_findings.append({
                        'type': 'recovery_zombie_stopped',
                        'feature': feature,
                        'detail': f'Pipeline {feature} marked as stopped (zombie with stop signal)',
                        'severity': 'info'
                    })
            except Exception as e:
                recovery_findings.append({
                    'type': 'recovery_error',
                    'feature': feature,
                    'detail': f'Failed to update zombie {feature}: {str(e)}',
                    'severity': 'warning'
                })

    elif ftype == 'orphan_lock':
        # Remove orphan lock file
        lock_file = finding.get('file', '')
        full_lock = os.path.join(root, lock_file) if lock_file else ''
        if full_lock and os.path.isfile(full_lock):
            try:
                os.remove(full_lock)
                actions_taken.append({
                    'action': 'remove_orphan_lock',
                    'timestamp': now_str,
                    'detail': f'Removed orphan lock: {os.path.basename(full_lock)}'
                })
                recovery_findings.append({
                    'type': 'recovery_lock_removed',
                    'detail': f'Removed orphan lock file: {os.path.basename(full_lock)}',
                    'severity': 'info'
                })
            except Exception as e:
                recovery_findings.append({
                    'type': 'recovery_error',
                    'detail': f'Failed to remove lock {lock_file}: {str(e)}',
                    'severity': 'warning'
                })

# Append to healing log
healing_log.extend(actions_taken)

# Trim healing log to max entries
max_entries = 500
try:
    max_entries_str = sys.argv[8] if len(sys.argv) > 8 else '500'
    max_entries = int(max_entries_str)
except: pass
if len(healing_log) > max_entries:
    healing_log = healing_log[-max_entries:]

# Write healing log
try:
    with open(healing_log_path, 'w') as f:
        json.dump(healing_log, f, indent=2)
        f.write('\n')
except Exception:
    pass

# Create War Room cards for recovery actions recommending restart
# (we do NOT restart automatically)
if actions_taken:
    try:
        sys.path.insert(0, os.path.dirname(os.path.abspath(sys.argv[0])) if os.path.dirname(sys.argv[0]) else '.')
        from didio_filelock import next_seq_id, atomic_write_json

        existing_titles = set()
        if os.path.isdir(cards_dir):
            for cf in glob.glob(os.path.join(cards_dir, '*.json')):
                try:
                    with open(cf, 'r') as fh:
                        card = json.load(fh)
                    if card.get('status') in ('incoming', 'triaging'):
                        existing_titles.add(card.get('title', ''))
                except Exception:
                    pass

        # Group actions by type
        by_action = {}
        for a in actions_taken:
            by_action.setdefault(a.get('action', 'unknown'), []).append(a)

        created_cards = []
        for action_type, acts in by_action.items():
            title = f'[AutoHeal] {action_type.replace(\"_\", \" \").title()}'
            if title in existing_titles:
                continue

            lines = [f'Auto-healing performed {len(acts)} action(s):', '']
            for a in acts:
                lines.append(f'- {a.get(\"detail\", \"\")}')
            if 'stale' in action_type or 'zombie' in action_type:
                lines.append('')
                lines.append('**Recommendation**: Review and manually restart pipeline if needed.')
                lines.append('Auto-healing does NOT restart pipelines automatically.')
            body = chr(10).join(lines)

            date_str = now.strftime('%Y%m%d')
            prefix = f'WR-{date_str}-'
            os.makedirs(cards_dir, exist_ok=True)
            card_id, filepath = next_seq_id(cards_dir, prefix)

            card = {
                'card_id': card_id, 'title': title, 'body': body,
                'source': 'agent', 'created_at': now_str,
                'updated_at': None, 'status': 'incoming', 'priority_suggestion': 'medium',
                'overlord_assessment': None, 'promoted_to': None,
                'tags': ['auto-heal', action_type], 'source_agent': 'blackhawk-heal',
                'source_feature': None
            }
            atomic_write_json(filepath, card)
            created_cards.append(card_id)

        if created_cards:
            recovery_findings.append({
                'type': 'cards_created',
                'detail': f'Created {len(created_cards)} War Room card(s): {\" \".join(created_cards)}',
                'severity': 'info',
                'cards': created_cards
            })
    except Exception as e:
        recovery_findings.append({
            'type': 'card_creation_error',
            'detail': f'Failed to create War Room cards: {str(e)}',
            'severity': 'warning'
        })

summary = {
    'actions_taken': len(actions_taken),
    'features_healed': list(set(a.get('feature', '') for a in actions_taken if a.get('feature'))),
    'locks_removed': sum(1 for a in actions_taken if a.get('action') == 'remove_orphan_lock')
}
recovery_findings.insert(0, {
    'type': 'recovery_summary',
    'detail': f'Recovery: {summary[\"actions_taken\"]} action(s) taken, {len(summary[\"features_healed\"])} feature(s) healed',
    'severity': 'info',
    'summary': summary
})

worst = 'ok'
for f in recovery_findings:
    if f.get('severity') == 'critical': worst = 'critical'; break
    elif f.get('severity') == 'warning': worst = 'warning'
print(json.dumps({'status': worst, 'findings': recovery_findings}))
" "$state_dir_py" "$root_py" "$signal_dir_py" "$healing_log_py" "$cards_dir_py" \
  "$max_recoveries" "$_HEAL_STUCK_FINDINGS" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _HEAL_RECOVERY_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _HEAL_RECOVERY_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Verify recovery
# ---------------------------------------------------------------------------
_heal_verify_recovery() {
  local root; root="$(_heal_project_root)"
  local root_py; root_py="$(_heal_native_path "$root")"

  # Save pre-recovery stuck count
  local pre_count
  pre_count="$(echo "$_HEAL_STUCK_FINDINGS" | python3 -c "
import json, sys
findings = json.load(sys.stdin)
stuck = sum(1 for f in findings if f.get('type') in ('stuck_pipeline', 'zombie_pipeline', 'orphan_lock'))
print(stuck)
" 2>/dev/null || echo "0")"

  # Re-scan for stuck items
  _heal_scan_stuck

  local post_count
  post_count="$(echo "$_HEAL_STUCK_FINDINGS" | python3 -c "
import json, sys
findings = json.load(sys.stdin)
stuck = sum(1 for f in findings if f.get('type') in ('stuck_pipeline', 'zombie_pipeline', 'orphan_lock'))
print(stuck)
" 2>/dev/null || echo "0")"

  local result
  result="$(python3 -c "
import json, sys

pre = int(sys.argv[1])
post = int(sys.argv[2])
resolved = pre - post

findings = []
if pre > 0:
    if resolved > 0:
        findings.append({
            'type': 'verify_resolved',
            'detail': f'Verification: {resolved}/{pre} stuck items resolved ({post} remaining)',
            'severity': 'info' if post == 0 else 'warning',
            'pre_count': pre,
            'post_count': post,
            'resolved': resolved
        })
    else:
        findings.append({
            'type': 'verify_unchanged',
            'detail': f'Verification: 0/{pre} stuck items resolved (recovery may have been skipped or rate-limited)',
            'severity': 'warning',
            'pre_count': pre,
            'post_count': post,
            'resolved': 0
        })
else:
    findings.append({
        'type': 'verify_clean',
        'detail': 'Verification: no stuck items detected (clean state)',
        'severity': 'info',
        'pre_count': 0,
        'post_count': 0,
        'resolved': 0
    })

worst = 'ok'
for f in findings:
    if f.get('severity') == 'critical': worst = 'critical'; break
    elif f.get('severity') == 'warning': worst = 'warning'
print(json.dumps({'status': worst, 'findings': findings}))
" "$pre_count" "$post_count" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _HEAL_VERIFY_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _HEAL_VERIFY_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Report writer
# ---------------------------------------------------------------------------
_heal_write_report() {
  local root; root="$(_heal_project_root)"
  local report_dir="$root/logs/agents"
  local report_dir_py; report_dir_py="$(_heal_native_path "$report_dir")"
  local ts; ts="$(_heal_timestamp_id)"
  local report_file="$report_dir/healing-report-${ts}.json"
  local report_file_py; report_file_py="$(_heal_native_path "$report_file")"
  local overall="$1"

  mkdir -p "$report_dir"

  python3 -c "
import json, sys, glob, os
from datetime import datetime, timezone

report_file = sys.argv[1]; report_dir = sys.argv[2]; overall = sys.argv[3]
stuck_s = sys.argv[4]; stuck_f = sys.argv[5]
health_s = sys.argv[6]; health_f = sys.argv[7]
recovery_s = sys.argv[8]; recovery_f = sys.argv[9]
verify_s = sys.argv[10]; verify_f = sys.argv[11]

now = datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')
all_f = json.loads(stuck_f) + json.loads(health_f) + json.loads(recovery_f) + json.loads(verify_f)

report = {
    'agent': 'auto-heal',
    'report_id': 'HL-' + os.path.basename(report_file).replace('healing-report-','').replace('.json',''),
    'timestamp': now,
    'scanners': {
        'stuck_pipelines': {'status': stuck_s, 'findings': json.loads(stuck_f)},
        'agent_health': {'status': health_s, 'findings': json.loads(health_f)},
        'recovery': {'status': recovery_s, 'findings': json.loads(recovery_f)},
        'verification': {'status': verify_s, 'findings': json.loads(verify_f)}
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

reports = sorted(glob.glob(os.path.join(report_dir, 'healing-report-*.json')))
while len(reports) > 50: os.remove(reports.pop(0))

print(report_file)
" "$report_file_py" "$report_dir_py" "$overall" \
  "$_HEAL_STUCK_STATUS" "$_HEAL_STUCK_FINDINGS" \
  "$_HEAL_HEALTH_STATUS" "$_HEAL_HEALTH_FINDINGS" \
  "$_HEAL_RECOVERY_STATUS" "$_HEAL_RECOVERY_FINDINGS" \
  "$_HEAL_VERIFY_STATUS" "$_HEAL_VERIFY_FINDINGS"
}

# ---------------------------------------------------------------------------
# Card creator (for scan-only mode)
# ---------------------------------------------------------------------------
_heal_create_cards() {
  local root; root="$(_heal_project_root)"
  local cards_dir="$root/logs/warroom/cards"
  local cards_dir_py; cards_dir_py="$(_heal_native_path "$cards_dir")"

  python3 -c "
import json, sys, glob, os
from didio_filelock import next_seq_id, atomic_write_json
from datetime import datetime, timezone

cards_dir = sys.argv[1]
all_findings = json.loads(sys.argv[2]) + json.loads(sys.argv[3])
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
    title = f'[AutoHeal] {ft.replace(\"_\",\" \").title()}'
    if title in existing_titles: continue
    worst_sev = 'critical' if any(f.get('severity')=='critical' for f in findings) else 'warning'
    priority = 'high' if worst_sev == 'critical' else 'medium'
    lines = [f'Auto-healing scanner detected {len(findings)} finding(s):','']
    for f in findings:
        lines.append(f'- **{f.get(\"severity\",\"?\").upper()}**: {f.get(\"detail\",\"\")}')
    body = chr(10).join(lines)

    date_str = now.strftime('%Y%m%d')
    prefix = f'WR-{date_str}-'
    os.makedirs(cards_dir, exist_ok=True)
    card_id, filepath = next_seq_id(cards_dir, prefix)

    card = {
        'card_id': card_id, 'title': title, 'body': body,
        'source': 'agent', 'created_at': now.strftime('%Y-%m-%dT%H:%M:%SZ'),
        'updated_at': None, 'status': 'incoming', 'priority_suggestion': priority,
        'overlord_assessment': None, 'promoted_to': None,
        'tags': ['auto-heal',ft], 'source_agent': 'blackhawk-heal',
        'source_feature': None
    }
    atomic_write_json(filepath, card)
    created.append(card_id)

if created: print(f'[heal] Created {len(created)} War Room card(s): {\" \".join(created)}')
else: print('[heal] No new cards created')
" "$cards_dir_py" \
  "$_HEAL_STUCK_FINDINGS" "$_HEAL_HEALTH_FINDINGS"
}

# ---------------------------------------------------------------------------
# Human-readable status report
# ---------------------------------------------------------------------------
heal_generate_status_report() {
  local root; root="$(_heal_project_root)"

  _heal_scan_stuck
  _heal_scan_health

  python3 -c "
import json, sys

stuck_f = json.loads(sys.argv[1])
health_f = json.loads(sys.argv[2])

print('=' * 60)
print('  AUTO-HEALING STATUS REPORT')
print('=' * 60)
print()

# Stuck pipelines
stuck = [f for f in stuck_f if f.get('type') in ('stuck_pipeline', 'zombie_pipeline')]
orphans = [f for f in stuck_f if f.get('type') == 'orphan_lock']

if stuck:
    print(f'STUCK PIPELINES ({len(stuck)}):')
    for f in stuck:
        print(f'  [{f.get(\"severity\",\"?\").upper()}] {f.get(\"detail\",\"\")}')
    print()

if orphans:
    print(f'ORPHAN LOCKS ({len(orphans)}):')
    for f in orphans:
        print(f'  [{f.get(\"severity\",\"?\").upper()}] {f.get(\"detail\",\"\")}')
    print()

# Agent health
for f in health_f:
    if f.get('type') == 'health_summary':
        m = f.get('metrics', {})
        print(f'AGENT HEALTH:')
        print(f'  Total: {m.get(\"total_agents\",0)}  Healthy: {m.get(\"healthy\",0)}  Warning: {m.get(\"warning\",0)}  Critical: {m.get(\"critical\",0)}  No reports: {m.get(\"no_reports\",0)}')
        ah = f.get('agent_health', {})
        for agent, info in sorted(ah.items()):
            print(f'  {agent:10} status={info.get(\"status\",\"?\")} reports={info.get(\"report_count\",0)}')
        print()

criticals = [f for f in health_f if f.get('type') == 'agent_critical_streak']
if criticals:
    print('CRITICAL STREAKS:')
    for f in criticals:
        print(f'  {f.get(\"agent\",\"?\")} -- {f.get(\"detail\",\"\")}')
    print()

if not stuck and not orphans and not criticals:
    print('  All systems healthy. No stuck pipelines or critical agents.')
    print()

print('=' * 60)
" "$_HEAL_STUCK_FINDINGS" "$_HEAL_HEALTH_FINDINGS"
}

# ---------------------------------------------------------------------------
# Main entry point
# ---------------------------------------------------------------------------
heal_scan_all() {
  local dry_run=0
  local do_heal=0
  for arg in "$@"; do
    case "$arg" in
      --dry-run|1) dry_run=1 ;;
      --heal) do_heal=1 ;;
    esac
  done

  _heal_scan_stuck
  _heal_scan_health

  local overall
  overall="$(_heal_worst_status "$_HEAL_STUCK_STATUS" "$_HEAL_HEALTH_STATUS")"

  # Attempt recovery if requested and not dry-run
  if [[ $do_heal -eq 1 && $dry_run -eq 0 ]]; then
    _heal_attempt_recovery
    _heal_verify_recovery
    overall="$(_heal_worst_status "$_HEAL_STUCK_STATUS" "$_HEAL_HEALTH_STATUS" "$_HEAL_RECOVERY_STATUS" "$_HEAL_VERIFY_STATUS")"
  fi

  local report_file
  report_file="$(_heal_write_report "$overall")"

  # Create cards for scan-only findings (unless dry-run or healing already created cards)
  if [[ $dry_run -eq 0 && $do_heal -eq 0 ]]; then
    _heal_create_cards
  fi

  local mode="Scan"
  [[ $dry_run -eq 1 ]] && mode="DRY RUN"
  [[ $do_heal -eq 1 ]] && mode="Heal"
  echo "[heal] ${mode} complete: stuck=${_HEAL_STUCK_STATUS} health=${_HEAL_HEALTH_STATUS} recovery=${_HEAL_RECOVERY_STATUS} verify=${_HEAL_VERIFY_STATUS} overall=${overall}"
  if [[ -n "${report_file:-}" ]]; then
    echo "[heal] Report: ${report_file}"
  fi
}
