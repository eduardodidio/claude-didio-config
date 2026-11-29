#!/usr/bin/env bash
# echo-communications.sh -- Black Hawk Echo communications scanner library.
#
# Source this file (do NOT execute directly):
#   source "$DIDIO_HOME/lib/echo-communications.sh"
#
# Scanners:
#   _echo_scan_delivery       Feature delivery reports (completed pipelines)
#   _echo_scan_sprint         Sprint summary (velocity in time window)
#   _echo_scan_learnings      Learnings digest (recent entries across roles)
#   _echo_scan_stale_cards    War Room cards stuck in incoming/triaging
#
# Main entry:
#   echo_scan_all [--dry-run]   Run all scanners, write report, create cards

# -- Resolve lib dir for didio_filelock --
_ECHO_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export PYTHONPATH="${_ECHO_LIB_DIR}${PYTHONPATH:+:$PYTHONPATH}"

_echo_project_root() {
  if [[ -n "${DIDIO_PROJECT_ROOT:-}" ]]; then echo "$DIDIO_PROJECT_ROOT"
  elif [[ -n "${PROJECT_ROOT:-}" ]]; then echo "$PROJECT_ROOT"
  else echo "$PWD"; fi
}

_echo_native_path() {
  if command -v cygpath &>/dev/null; then cygpath -m "$1"; else echo "$1"; fi
}

# Scanner result variables
_ECHO_DELIVERY_STATUS="ok";     _ECHO_DELIVERY_FINDINGS="[]"
_ECHO_SPRINT_STATUS="ok";       _ECHO_SPRINT_FINDINGS="[]"
_ECHO_LEARNINGS_STATUS="ok";    _ECHO_LEARNINGS_FINDINGS="[]"
_ECHO_STALE_CARDS_STATUS="ok";  _ECHO_STALE_CARDS_FINDINGS="[]"

_echo_now_iso() { date -u +"%Y-%m-%dT%H:%M:%SZ"; }
_echo_timestamp_id() { date -u +"%Y%m%d-%H%M%S"; }

_echo_worst_status() {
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
# Thresholds
# ---------------------------------------------------------------------------
_ECHO_SPRINT_WINDOW_DAYS=14
_ECHO_STALE_CARD_DAYS=7
_ECHO_LEARNINGS_WINDOW_DAYS=14

# ---------------------------------------------------------------------------
# Scanner: Feature Delivery Report
# ---------------------------------------------------------------------------
_echo_scan_delivery() {
  local root; root="$(_echo_project_root)"
  local root_py; root_py="$(_echo_native_path "$root")"
  local state_dir="$root/logs/agents"
  local state_dir_py; state_dir_py="$(_echo_native_path "$state_dir")"

  local result
  result="$(python3 -c "
import json, glob, sys, os
from datetime import datetime, timezone

state_dir = sys.argv[1]
root = sys.argv[2]
findings = []
now = datetime.now(timezone.utc)

# Scan pipeline state files for completed features
for f in sorted(glob.glob(os.path.join(state_dir, 'pipeline-*.state.json'))):
    try:
        with open(f, 'r') as fh:
            d = json.load(fh)
    except Exception:
        continue

    feature = d.get('feature', os.path.basename(f))
    status = d.get('status', '')
    exit_code = d.get('exit_code')
    updated_at = d.get('updated_at', '')
    stages = d.get('stages', {})

    if status == 'done' and (exit_code is None or exit_code == 0):
        # Gather delivery info
        brief = d.get('brief', '')
        stage_summary = []
        for stage_name, stage_data in stages.items():
            if isinstance(stage_data, dict):
                s_status = stage_data.get('status', 'unknown')
                stage_summary.append(f'{stage_name}={s_status}')

        detail = f'Feature {feature} delivered'
        if updated_at:
            detail += f' at {updated_at}'
        if stage_summary:
            detail += f' | stages: {', '.join(stage_summary)}'

        findings.append({
            'type': 'delivered_feature',
            'feature': feature,
            'detail': detail,
            'severity': 'info',
            'file': os.path.relpath(f, root)
        })

    elif status == 'failed' or (exit_code is not None and exit_code != 0 and exit_code != 2):
        findings.append({
            'type': 'failed_feature',
            'feature': feature,
            'detail': f'Feature {feature} failed (exit_code={exit_code})',
            'severity': 'warning',
            'file': os.path.relpath(f, root)
        })

    elif exit_code == 2:
        findings.append({
            'type': 'escalated_feature',
            'feature': feature,
            'detail': f'Feature {feature} escalated to operator',
            'severity': 'warning',
            'file': os.path.relpath(f, root)
        })

worst = 'ok'
for f in findings:
    if f.get('severity') == 'critical': worst = 'critical'; break
    elif f.get('severity') == 'warning': worst = 'warning'
print(json.dumps({'status': worst, 'findings': findings}))
" "$state_dir_py" "$root_py" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _ECHO_DELIVERY_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _ECHO_DELIVERY_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Scanner: Sprint Summary
# ---------------------------------------------------------------------------
_echo_scan_sprint() {
  local root; root="$(_echo_project_root)"
  local root_py; root_py="$(_echo_native_path "$root")"
  local state_dir="$root/logs/agents"
  local state_dir_py; state_dir_py="$(_echo_native_path "$state_dir")"

  local result
  result="$(python3 -c "
import json, glob, sys, os
from datetime import datetime, timezone, timedelta

state_dir = sys.argv[1]
root = sys.argv[2]
window_days = int(sys.argv[3])

findings = []
now = datetime.now(timezone.utc)
window_start = now - timedelta(days=window_days)

delivered = 0
failed = 0
escalated = 0
total_features = 0

for f in sorted(glob.glob(os.path.join(state_dir, 'pipeline-*.state.json'))):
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

    total_features += 1
    status = d.get('status', '')
    exit_code = d.get('exit_code')

    if status == 'done' and (exit_code is None or exit_code == 0):
        delivered += 1
    elif exit_code == 2:
        escalated += 1
    elif exit_code is not None and exit_code != 0:
        failed += 1

success_rate = (delivered / total_features * 100) if total_features > 0 else 0
velocity = delivered / (window_days / 7) if window_days > 0 else 0

findings.append({
    'type': 'sprint_summary',
    'detail': f'Sprint ({window_days}d): {delivered} delivered, {failed} failed, {escalated} escalated out of {total_features} total. Velocity: {velocity:.1f}/week. Success rate: {success_rate:.0f}%',
    'severity': 'info',
    'metrics': {
        'delivered': delivered,
        'failed': failed,
        'escalated': escalated,
        'total': total_features,
        'velocity_per_week': round(velocity, 1),
        'success_rate_pct': round(success_rate, 1),
        'window_days': window_days
    }
})

# Warn if success rate is low
if total_features > 0 and success_rate < 50:
    findings.append({
        'type': 'low_success_rate',
        'detail': f'Sprint success rate {success_rate:.0f}% is below 50% threshold',
        'severity': 'warning'
    })

worst = 'ok'
for f in findings:
    if f.get('severity') == 'critical': worst = 'critical'; break
    elif f.get('severity') == 'warning': worst = 'warning'
print(json.dumps({'status': worst, 'findings': findings}))
" "$state_dir_py" "$root_py" "$_ECHO_SPRINT_WINDOW_DAYS" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _ECHO_SPRINT_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _ECHO_SPRINT_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Scanner: Learnings Digest
# ---------------------------------------------------------------------------
_echo_scan_learnings() {
  local root; root="$(_echo_project_root)"
  local root_py; root_py="$(_echo_native_path "$root")"
  local learnings_dir="$root/memory/agent-learnings"
  local learnings_dir_py; learnings_dir_py="$(_echo_native_path "$learnings_dir")"

  local result
  result="$(python3 -c "
import json, sys, os, re, glob
from datetime import datetime, timezone, timedelta

learnings_dir = sys.argv[1]
root = sys.argv[2]
window_days = int(sys.argv[3])

findings = []
now = datetime.now(timezone.utc)

if not os.path.isdir(learnings_dir):
    print(json.dumps({'status': 'ok', 'findings': []}))
    sys.exit(0)

roles_with_learnings = []
total_entries = 0
recent_entries = []

for md_file in sorted(glob.glob(os.path.join(learnings_dir, '*.md'))):
    role = os.path.splitext(os.path.basename(md_file))[0]
    try:
        with open(md_file, 'r', errors='replace') as f:
            content = f.read()
    except Exception:
        continue

    # Count feature-headed sections (## FXX or ## F<digits>)
    sections = re.findall(r'^## (F\d+.*?)$', content, re.MULTILINE)
    if sections:
        roles_with_learnings.append(role)
        total_entries += len(sections)

        # Extract the most recent features (by number)
        for s in sections:
            match = re.match(r'F(\d+)', s)
            if match:
                recent_entries.append({
                    'role': role,
                    'section': s.strip(),
                    'feature_num': int(match.group(1))
                })

# Sort by feature number descending and take top entries
recent_entries.sort(key=lambda x: x['feature_num'], reverse=True)
top_recent = recent_entries[:10]

if roles_with_learnings:
    digest_lines = [f'{role}: {sum(1 for e in recent_entries if e[\"role\"]==role)} entries' for role in roles_with_learnings]
    findings.append({
        'type': 'learnings_digest',
        'detail': f'{total_entries} total learnings across {len(roles_with_learnings)} roles: {', '.join(digest_lines)}',
        'severity': 'info',
        'roles': roles_with_learnings,
        'total_entries': total_entries,
        'recent': [{'role': e['role'], 'section': e['section']} for e in top_recent]
    })

if not roles_with_learnings:
    findings.append({
        'type': 'no_learnings',
        'detail': 'No agent learnings found in memory/agent-learnings/',
        'severity': 'warning'
    })

worst = 'ok'
for f in findings:
    if f.get('severity') == 'critical': worst = 'critical'; break
    elif f.get('severity') == 'warning': worst = 'warning'
print(json.dumps({'status': worst, 'findings': findings}))
" "$learnings_dir_py" "$root_py" "$_ECHO_LEARNINGS_WINDOW_DAYS" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _ECHO_LEARNINGS_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _ECHO_LEARNINGS_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Scanner: Stale Cards
# ---------------------------------------------------------------------------
_echo_scan_stale_cards() {
  local root; root="$(_echo_project_root)"
  local root_py; root_py="$(_echo_native_path "$root")"
  local cards_dir="$root/logs/warroom/cards"
  local cards_dir_py; cards_dir_py="$(_echo_native_path "$cards_dir")"

  # Read stale threshold from config
  local config_file="$root/didio.config.json"
  local config_py; config_py="$(_echo_native_path "$config_file")"
  local stale_days
  stale_days="$(python3 -c "
import json, sys
try:
    with open(sys.argv[1], 'r') as f: d = json.load(f)
    print(d.get('meta_agents',{}).get('blackhawk_echo',{}).get('stale_card_days', 7))
except: print(7)
" "$config_py" 2>/dev/null || echo "7")"

  local result
  result="$(python3 -c "
import json, glob, sys, os
from datetime import datetime, timezone, timedelta

cards_dir = sys.argv[1]
root = sys.argv[2]
stale_days = int(sys.argv[3])

findings = []
now = datetime.now(timezone.utc)
stale_threshold = now - timedelta(days=stale_days)

if not os.path.isdir(cards_dir):
    print(json.dumps({'status': 'ok', 'findings': []}))
    sys.exit(0)

stale_count = 0
for card_file in sorted(glob.glob(os.path.join(cards_dir, '*.json'))):
    try:
        with open(card_file, 'r') as f:
            card = json.load(f)
    except Exception:
        continue

    status = card.get('status', '')
    if status not in ('incoming', 'triaging'):
        continue

    created_at = card.get('created_at', '')
    try:
        created = datetime.fromisoformat(created_at.replace('Z', '+00:00'))
    except Exception:
        continue

    if created < stale_threshold:
        card_id = card.get('card_id', os.path.basename(card_file))
        title = card.get('title', 'Untitled')
        days_old = (now - created).days
        findings.append({
            'type': 'stale_card',
            'detail': f'Card {card_id} \"{title}\" stuck in {status} for {days_old} days (threshold: {stale_days}d)',
            'severity': 'warning',
            'card_id': card_id,
            'days_old': days_old,
            'file': os.path.relpath(card_file, root)
        })
        stale_count += 1

if stale_count > 0:
    findings.insert(0, {
        'type': 'stale_cards_summary',
        'detail': f'{stale_count} card(s) stuck in incoming/triaging for >{stale_days} days',
        'severity': 'warning',
        'count': stale_count
    })

worst = 'ok'
for f in findings:
    if f.get('severity') == 'critical': worst = 'critical'; break
    elif f.get('severity') == 'warning': worst = 'warning'
print(json.dumps({'status': worst, 'findings': findings}))
" "$cards_dir_py" "$root_py" "$stale_days" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _ECHO_STALE_CARDS_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _ECHO_STALE_CARDS_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Report writer
# ---------------------------------------------------------------------------
_echo_write_report() {
  local root; root="$(_echo_project_root)"
  local report_dir="$root/logs/agents"
  local report_dir_py; report_dir_py="$(_echo_native_path "$report_dir")"
  local ts; ts="$(_echo_timestamp_id)"
  local report_file="$report_dir/echo-report-${ts}.json"
  local report_file_py; report_file_py="$(_echo_native_path "$report_file")"
  local overall="$1"

  mkdir -p "$report_dir"

  python3 -c "
import json, sys, glob, os
from datetime import datetime, timezone

report_file = sys.argv[1]; report_dir = sys.argv[2]; overall = sys.argv[3]
delivery_s = sys.argv[4]; delivery_f = sys.argv[5]
sprint_s = sys.argv[6]; sprint_f = sys.argv[7]
learnings_s = sys.argv[8]; learnings_f = sys.argv[9]
stale_s = sys.argv[10]; stale_f = sys.argv[11]

now = datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')
all_f = json.loads(delivery_f) + json.loads(sprint_f) + json.loads(learnings_f) + json.loads(stale_f)

report = {
    'agent': 'echo',
    'report_id': 'EC-' + os.path.basename(report_file).replace('echo-report-','').replace('.json',''),
    'timestamp': now,
    'scanners': {
        'delivery_report': {'status': delivery_s, 'findings': json.loads(delivery_f)},
        'sprint_summary': {'status': sprint_s, 'findings': json.loads(sprint_f)},
        'learnings_digest': {'status': learnings_s, 'findings': json.loads(learnings_f)},
        'stale_cards': {'status': stale_s, 'findings': json.loads(stale_f)}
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

reports = sorted(glob.glob(os.path.join(report_dir, 'echo-report-*.json')))
while len(reports) > 50: os.remove(reports.pop(0))

print(report_file)
" "$report_file_py" "$report_dir_py" "$overall" \
  "$_ECHO_DELIVERY_STATUS" "$_ECHO_DELIVERY_FINDINGS" \
  "$_ECHO_SPRINT_STATUS" "$_ECHO_SPRINT_FINDINGS" \
  "$_ECHO_LEARNINGS_STATUS" "$_ECHO_LEARNINGS_FINDINGS" \
  "$_ECHO_STALE_CARDS_STATUS" "$_ECHO_STALE_CARDS_FINDINGS"
}

# ---------------------------------------------------------------------------
# Card creator
# ---------------------------------------------------------------------------
_echo_create_cards() {
  local root; root="$(_echo_project_root)"
  local cards_dir="$root/logs/warroom/cards"
  local cards_dir_py; cards_dir_py="$(_echo_native_path "$cards_dir")"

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
    title = f'[Echo] {ft.replace(\"_\",\" \").title()}'
    if title in existing_titles: continue
    worst_sev = 'critical' if any(f.get('severity')=='critical' for f in findings) else 'warning'
    priority = 'high' if worst_sev == 'critical' else 'medium'
    lines = [f'Echo communications scanner detected {len(findings)} finding(s):','']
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
        'tags': ['echo','communications',ft], 'source_agent': 'blackhawk-echo',
        'source_feature': None
    }
    atomic_write_json(filepath, card)
    created.append(card_id)

if created: print(f'[echo] Created {len(created)} War Room card(s): {\" \".join(created)}')
else: print('[echo] No new cards created')
" "$cards_dir_py" \
  "$_ECHO_DELIVERY_FINDINGS" "$_ECHO_SPRINT_FINDINGS" \
  "$_ECHO_LEARNINGS_FINDINGS" "$_ECHO_STALE_CARDS_FINDINGS"
}

# ---------------------------------------------------------------------------
# Human-readable report generator
# ---------------------------------------------------------------------------
echo_generate_report() {
  local root; root="$(_echo_project_root)"
  local root_py; root_py="$(_echo_native_path "$root")"

  # Run delivery scanner to get data
  _echo_scan_delivery

  python3 -c "
import json, sys

findings = json.loads(sys.argv[1])

print('=' * 60)
print('  FEATURE DELIVERY REPORT')
print('=' * 60)
print()

delivered = [f for f in findings if f.get('type') == 'delivered_feature']
failed = [f for f in findings if f.get('type') == 'failed_feature']
escalated = [f for f in findings if f.get('type') == 'escalated_feature']

if delivered:
    print(f'DELIVERED ({len(delivered)}):')
    for f in delivered:
        print(f'  [OK] {f.get(\"feature\",\"?\")} - {f.get(\"detail\",\"\")}')
    print()

if failed:
    print(f'FAILED ({len(failed)}):')
    for f in failed:
        print(f'  [FAIL] {f.get(\"feature\",\"?\")} - {f.get(\"detail\",\"\")}')
    print()

if escalated:
    print(f'ESCALATED ({len(escalated)}):')
    for f in escalated:
        print(f'  [ESC] {f.get(\"feature\",\"?\")} - {f.get(\"detail\",\"\")}')
    print()

if not delivered and not failed and not escalated:
    print('  No pipeline state files found.')
    print()

print('=' * 60)
" "$_ECHO_DELIVERY_FINDINGS"
}

# ---------------------------------------------------------------------------
# Learnings digest generator
# ---------------------------------------------------------------------------
echo_generate_digest() {
  local root; root="$(_echo_project_root)"

  # Run learnings scanner to get data
  _echo_scan_learnings

  python3 -c "
import json, sys

findings = json.loads(sys.argv[1])

print('=' * 60)
print('  LEARNINGS DIGEST')
print('=' * 60)
print()

for f in findings:
    if f.get('type') == 'learnings_digest':
        print(f'Total entries: {f.get(\"total_entries\", 0)}')
        print(f'Roles: {\", \".join(f.get(\"roles\", []))}')
        print()
        recent = f.get('recent', [])
        if recent:
            print('Most recent learnings:')
            for entry in recent:
                print(f'  [{entry.get(\"role\",\"?\")}] {entry.get(\"section\",\"\")}')
            print()
    elif f.get('type') == 'no_learnings':
        print('  No agent learnings found.')
        print()

print('=' * 60)
" "$_ECHO_LEARNINGS_FINDINGS"
}

# ---------------------------------------------------------------------------
# Main entry point
# ---------------------------------------------------------------------------
echo_scan_all() {
  local dry_run=0
  [[ "${1:-}" == "--dry-run" || "${1:-}" == "1" ]] && dry_run=1

  _echo_scan_delivery
  _echo_scan_sprint
  _echo_scan_learnings
  _echo_scan_stale_cards

  local overall
  overall="$(_echo_worst_status "$_ECHO_DELIVERY_STATUS" "$_ECHO_SPRINT_STATUS" "$_ECHO_LEARNINGS_STATUS" "$_ECHO_STALE_CARDS_STATUS")"

  local report_file
  report_file="$(_echo_write_report "$overall")"

  if [[ $dry_run -eq 0 ]]; then
    _echo_create_cards
  fi

  local mode="Scan"
  [[ $dry_run -eq 1 ]] && mode="DRY RUN"
  echo "[echo] ${mode} complete: delivery=${_ECHO_DELIVERY_STATUS} sprint=${_ECHO_SPRINT_STATUS} learnings=${_ECHO_LEARNINGS_STATUS} stale_cards=${_ECHO_STALE_CARDS_STATUS} overall=${overall}"
  if [[ -n "${report_file:-}" ]]; then
    echo "[echo] Report: ${report_file}"
  fi
}
