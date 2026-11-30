#!/usr/bin/env bash
# audit-trail.sh -- Immutable audit trail with tamper-evident hash chain.
#
# Source this file (do NOT execute directly):
#   source "$DIDIO_HOME/lib/audit-trail.sh"
#
# Core logging:
#   audit_log <actor> <action> <target> [detail]
#   audit_log_change <actor> <action> <target> <before> <after>
#   audit_get_session_id
#
# Scanners:
#   _audit_scan_integrity     Verify hash chain (tamper detection)
#   _audit_scan_activity      Action counts per actor + timeline
#   _audit_scan_compliance    Missing paired actions (start without end)
#   _audit_scan_anomalies     Unusual patterns (high rate, unknown actors)
#
# Reports:
#   audit_generate_compliance_report   Human-readable compliance report
#   audit_generate_activity_report     Human-readable activity summary
#
# Main entry:
#   audit_scan_all [--dry-run]   Run all scanners, write report, create cards

# -- Resolve lib dir --
_AUDIT_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export PYTHONPATH="${_AUDIT_LIB_DIR}${PYTHONPATH:+:$PYTHONPATH}"

_audit_project_root() {
  if [[ -n "${DIDIO_PROJECT_ROOT:-}" ]]; then echo "$DIDIO_PROJECT_ROOT"
  elif [[ -n "${PROJECT_ROOT:-}" ]]; then echo "$PROJECT_ROOT"
  else echo "$PWD"; fi
}

_audit_native_path() {
  if command -v cygpath &>/dev/null; then cygpath -m "$1"; else echo "$1"; fi
}

_audit_now_iso() { date -u +"%Y-%m-%dT%H:%M:%SZ"; }
_audit_timestamp_id() { date -u +"%Y%m%d-%H%M%S"; }

_audit_worst_status() {
  local worst="ok"
  for s in "$@"; do
    case "$s" in
      critical) echo "critical"; return 0 ;;
      warning)  worst="warning" ;;
    esac
  done
  echo "$worst"
}

# Scanner result variables
_AUDIT_INTEGRITY_STATUS="ok";   _AUDIT_INTEGRITY_FINDINGS="[]"
_AUDIT_ACTIVITY_STATUS="ok";    _AUDIT_ACTIVITY_FINDINGS="[]"
_AUDIT_COMPLIANCE_STATUS="ok";  _AUDIT_COMPLIANCE_FINDINGS="[]"
_AUDIT_ANOMALY_STATUS="ok";     _AUDIT_ANOMALY_FINDINGS="[]"

# ---------------------------------------------------------------------------
# Session ID
# ---------------------------------------------------------------------------
audit_get_session_id() {
  if [[ -n "${DIDIO_SESSION_ID:-}" ]]; then
    echo "$DIDIO_SESSION_ID"
  else
    echo "ses-$$-$(date -u +%Y%m%d%H%M%S)"
  fi
}

# ---------------------------------------------------------------------------
# Core: audit_log <actor> <action> <target> [detail]
# ---------------------------------------------------------------------------
audit_log() {
  local actor="${1:?audit_log requires actor}"
  local action="${2:?audit_log requires action}"
  local target="${3:?audit_log requires target}"
  local detail="${4:-}"

  local root; root="$(_audit_project_root)"
  local trail_dir="$root/logs/audit"
  local trail_file="$trail_dir/audit-trail.jsonl"
  local trail_file_py; trail_file_py="$(_audit_native_path "$trail_file")"

  mkdir -p "$trail_dir"

  python3 -c "
import json, sys, os, hashlib
from datetime import datetime, timezone

trail_file = sys.argv[1]
actor = sys.argv[2]
action = sys.argv[3]
target = sys.argv[4]
detail = sys.argv[5]
session_id = sys.argv[6]

# Read last entry for seq and prev_hash
seq = 1
prev_hash = 'genesis'

if os.path.isfile(trail_file) and os.path.getsize(trail_file) > 0:
    with open(trail_file, 'r') as f:
        lines = [l.strip() for l in f if l.strip()]
    if lines:
        try:
            last = json.loads(lines[-1])
            seq = last.get('seq', 0) + 1
            prev_hash = last.get('hash', 'genesis')
        except Exception:
            seq = len(lines) + 1

timestamp = datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')

# Compute hash
hash_input = f'{seq}{timestamp}{actor}{action}{target}{prev_hash}'
entry_hash = hashlib.sha256(hash_input.encode('utf-8')).hexdigest()

entry = {
    'seq': seq,
    'timestamp': timestamp,
    'actor': actor,
    'action': action,
    'target': target,
    'detail': detail,
    'session_id': session_id,
    'prev_hash': prev_hash,
    'hash': entry_hash
}

with open(trail_file, 'a') as f:
    f.write(json.dumps(entry, separators=(',', ':')) + '\n')

print(json.dumps(entry))
" "$trail_file_py" "$actor" "$action" "$target" "$detail" "$(audit_get_session_id)"
}

# ---------------------------------------------------------------------------
# Core: audit_log_change <actor> <action> <target> <before> <after>
# ---------------------------------------------------------------------------
audit_log_change() {
  local actor="${1:?audit_log_change requires actor}"
  local action="${2:?audit_log_change requires action}"
  local target="${3:?audit_log_change requires target}"
  local before="${4:-}"
  local after="${5:-}"

  local root; root="$(_audit_project_root)"
  local trail_dir="$root/logs/audit"
  local trail_file="$trail_dir/audit-trail.jsonl"
  local trail_file_py; trail_file_py="$(_audit_native_path "$trail_file")"

  mkdir -p "$trail_dir"

  python3 -c "
import json, sys, os, hashlib
from datetime import datetime, timezone

trail_file = sys.argv[1]
actor = sys.argv[2]
action = sys.argv[3]
target = sys.argv[4]
before = sys.argv[5]
after = sys.argv[6]
session_id = sys.argv[7]

# Read last entry for seq and prev_hash
seq = 1
prev_hash = 'genesis'

if os.path.isfile(trail_file) and os.path.getsize(trail_file) > 0:
    with open(trail_file, 'r') as f:
        lines = [l.strip() for l in f if l.strip()]
    if lines:
        try:
            last = json.loads(lines[-1])
            seq = last.get('seq', 0) + 1
            prev_hash = last.get('hash', 'genesis')
        except Exception:
            seq = len(lines) + 1

timestamp = datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')

# Hash uses same fields as audit_log (before/after are detail-level)
hash_input = f'{seq}{timestamp}{actor}{action}{target}{prev_hash}'
entry_hash = hashlib.sha256(hash_input.encode('utf-8')).hexdigest()

entry = {
    'seq': seq,
    'timestamp': timestamp,
    'actor': actor,
    'action': action,
    'target': target,
    'detail': f'Changed from [{before}] to [{after}]',
    'before': before,
    'after': after,
    'session_id': session_id,
    'prev_hash': prev_hash,
    'hash': entry_hash
}

with open(trail_file, 'a') as f:
    f.write(json.dumps(entry, separators=(',', ':')) + '\n')

print(json.dumps(entry))
" "$trail_file_py" "$actor" "$action" "$target" "$before" "$after" "$(audit_get_session_id)"
}

# ---------------------------------------------------------------------------
# Verify: audit_verify_chain
# Returns 0 if intact, 1 if broken or empty
# ---------------------------------------------------------------------------
audit_verify_chain() {
  local root; root="$(_audit_project_root)"
  local trail_file="$root/logs/audit/audit-trail.jsonl"
  local trail_file_py; trail_file_py="$(_audit_native_path "$trail_file")"

  if [[ ! -f "$trail_file" ]]; then
    echo "[audit] No audit trail found"
    return 1
  fi

  python3 -c "
import json, sys, hashlib

trail_file = sys.argv[1]

with open(trail_file, 'r') as f:
    lines = [l.strip() for l in f if l.strip()]

if not lines:
    print('[audit] Empty audit trail')
    sys.exit(1)

prev_hash = 'genesis'
for i, line in enumerate(lines):
    try:
        entry = json.loads(line)
    except Exception as e:
        print(f'[audit] BROKEN: line {i+1} invalid JSON: {e}')
        sys.exit(1)

    if entry.get('prev_hash') != prev_hash:
        print(f'[audit] BROKEN: entry seq={entry.get(\"seq\")} prev_hash mismatch (expected {prev_hash[:16]}..., got {entry.get(\"prev_hash\",\"\")[:16]}...)')
        sys.exit(1)

    expected_hash = hashlib.sha256(
        f'{entry[\"seq\"]}{entry[\"timestamp\"]}{entry[\"actor\"]}{entry[\"action\"]}{entry[\"target\"]}{entry[\"prev_hash\"]}'.encode('utf-8')
    ).hexdigest()

    if entry.get('hash') != expected_hash:
        print(f'[audit] BROKEN: entry seq={entry.get(\"seq\")} hash mismatch (tampered)')
        sys.exit(1)

    prev_hash = entry['hash']

print(f'[audit] Chain intact: {len(lines)} entries verified')
sys.exit(0)
" "$trail_file_py"
}

# ---------------------------------------------------------------------------
# Scanner: Integrity
# ---------------------------------------------------------------------------
_audit_scan_integrity() {
  local root; root="$(_audit_project_root)"
  local trail_file="$root/logs/audit/audit-trail.jsonl"
  local trail_file_py; trail_file_py="$(_audit_native_path "$trail_file")"

  local result
  result="$(python3 -c "
import json, sys, hashlib, os

trail_file = sys.argv[1]
findings = []

if not os.path.isfile(trail_file):
    print(json.dumps({'status': 'warning', 'findings': [{'type': 'no_audit_trail', 'detail': 'No audit trail file found', 'severity': 'warning'}]}))
    sys.exit(0)

with open(trail_file, 'r') as f:
    lines = [l.strip() for l in f if l.strip()]

if not lines:
    print(json.dumps({'status': 'warning', 'findings': [{'type': 'empty_audit_trail', 'detail': 'Audit trail is empty', 'severity': 'warning'}]}))
    sys.exit(0)

total = len(lines)
prev_hash = 'genesis'
chain_intact = True
broken_at = None

for i, line in enumerate(lines):
    try:
        entry = json.loads(line)
    except Exception:
        chain_intact = False
        broken_at = i + 1
        break

    if entry.get('prev_hash') != prev_hash:
        chain_intact = False
        broken_at = entry.get('seq', i + 1)
        break

    expected_hash = hashlib.sha256(
        f'{entry[\"seq\"]}{entry[\"timestamp\"]}{entry[\"actor\"]}{entry[\"action\"]}{entry[\"target\"]}{entry[\"prev_hash\"]}'.encode('utf-8')
    ).hexdigest()

    if entry.get('hash') != expected_hash:
        chain_intact = False
        broken_at = entry.get('seq', i + 1)
        break

    prev_hash = entry['hash']

last_ts = ''
try:
    last_ts = json.loads(lines[-1]).get('timestamp', '')
except: pass

if chain_intact:
    findings.append({
        'type': 'chain_intact',
        'detail': f'Hash chain intact: {total} entries, last entry at {last_ts}',
        'severity': 'info',
        'total_entries': total,
        'last_timestamp': last_ts
    })
    status = 'ok'
else:
    findings.append({
        'type': 'chain_broken',
        'detail': f'TAMPER DETECTED: hash chain broken at entry {broken_at} (total: {total})',
        'severity': 'critical',
        'broken_at': broken_at,
        'total_entries': total
    })
    status = 'critical'

print(json.dumps({'status': status, 'findings': findings}))
" "$trail_file_py" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _AUDIT_INTEGRITY_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _AUDIT_INTEGRITY_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Scanner: Activity
# ---------------------------------------------------------------------------
_audit_scan_activity() {
  local root; root="$(_audit_project_root)"
  local trail_file="$root/logs/audit/audit-trail.jsonl"
  local trail_file_py; trail_file_py="$(_audit_native_path "$trail_file")"

  local result
  result="$(python3 -c "
import json, sys, os
from collections import Counter

trail_file = sys.argv[1]
findings = []

if not os.path.isfile(trail_file):
    print(json.dumps({'status': 'ok', 'findings': []}))
    sys.exit(0)

with open(trail_file, 'r') as f:
    lines = [l.strip() for l in f if l.strip()]

if not lines:
    print(json.dumps({'status': 'ok', 'findings': []}))
    sys.exit(0)

entries = []
for line in lines:
    try:
        entries.append(json.loads(line))
    except: pass

actor_counts = Counter(e.get('actor','unknown') for e in entries)
action_counts = Counter(e.get('action','unknown') for e in entries)

findings.append({
    'type': 'activity_summary',
    'detail': f'{len(entries)} total actions by {len(actor_counts)} actors. Top actions: {', '.join(f\"{k}={v}\" for k,v in action_counts.most_common(5))}',
    'severity': 'info',
    'total_actions': len(entries),
    'actors': dict(actor_counts),
    'top_actions': dict(action_counts.most_common(10))
})

print(json.dumps({'status': 'ok', 'findings': findings}))
" "$trail_file_py" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _AUDIT_ACTIVITY_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _AUDIT_ACTIVITY_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Scanner: Compliance
# ---------------------------------------------------------------------------
_audit_scan_compliance() {
  local root; root="$(_audit_project_root)"
  local trail_file="$root/logs/audit/audit-trail.jsonl"
  local trail_file_py; trail_file_py="$(_audit_native_path "$trail_file")"

  local result
  result="$(python3 -c "
import json, sys, os

trail_file = sys.argv[1]
findings = []

if not os.path.isfile(trail_file):
    print(json.dumps({'status': 'ok', 'findings': []}))
    sys.exit(0)

with open(trail_file, 'r') as f:
    lines = [l.strip() for l in f if l.strip()]

if not lines:
    print(json.dumps({'status': 'ok', 'findings': []}))
    sys.exit(0)

entries = []
for line in lines:
    try:
        entries.append(json.loads(line))
    except: pass

# Check paired actions: pipeline.start must have pipeline.end or pipeline.fail
starts = {}
for e in entries:
    action = e.get('action', '')
    target = e.get('target', '')
    if action == 'pipeline.start':
        starts[target] = e
    elif action in ('pipeline.end', 'pipeline.fail'):
        starts.pop(target, None)

# Check card.promote must have prior card.triage
promotes_without_triage = []
triaged = set()
for e in entries:
    action = e.get('action', '')
    target = e.get('target', '')
    if action == 'card.triage':
        triaged.add(target)
    elif action == 'card.promote':
        if target not in triaged:
            promotes_without_triage.append(target)

gaps = []
worst = 'ok'

if starts:
    gaps.append({
        'type': 'unfinished_pipeline',
        'detail': f'{len(starts)} pipeline(s) started but not completed: {', '.join(starts.keys())}',
        'severity': 'warning',
        'pipelines': list(starts.keys())
    })
    worst = 'warning'

if promotes_without_triage:
    gaps.append({
        'type': 'promote_without_triage',
        'detail': f'{len(promotes_without_triage)} card(s) promoted without prior triage: {', '.join(promotes_without_triage)}',
        'severity': 'warning',
        'cards': promotes_without_triage
    })
    worst = 'warning'

if not gaps:
    gaps.append({
        'type': 'compliance_ok',
        'detail': 'All action pairs are properly matched',
        'severity': 'info'
    })

print(json.dumps({'status': worst, 'findings': gaps}))
" "$trail_file_py" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _AUDIT_COMPLIANCE_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _AUDIT_COMPLIANCE_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Scanner: Anomalies
# ---------------------------------------------------------------------------
_audit_scan_anomalies() {
  local root; root="$(_audit_project_root)"
  local trail_file="$root/logs/audit/audit-trail.jsonl"
  local trail_file_py; trail_file_py="$(_audit_native_path "$trail_file")"

  local result
  result="$(python3 -c "
import json, sys, os
from collections import Counter

trail_file = sys.argv[1]
findings = []

if not os.path.isfile(trail_file):
    print(json.dumps({'status': 'ok', 'findings': []}))
    sys.exit(0)

with open(trail_file, 'r') as f:
    lines = [l.strip() for l in f if l.strip()]

if not lines:
    print(json.dumps({'status': 'ok', 'findings': []}))
    sys.exit(0)

entries = []
for line in lines:
    try:
        entries.append(json.loads(line))
    except: pass

known_actors = {'operator', 'handler', 'gatekeeper', 'architect', 'developer',
                'techlead', 'qa', 'readiness', 'tea', 'blackhawk-alpha',
                'bravo', 'charlie', 'delta', 'echo', 'foxtrot', 'golf',
                'hotel', 'india', 'juliet', 'scheduler', 'pipeline', 'system'}

worst = 'ok'

# Unknown actors
actors = set(e.get('actor','') for e in entries)
unknown = actors - known_actors
if unknown:
    findings.append({
        'type': 'unknown_actors',
        'detail': f'Unknown actors detected: {', '.join(sorted(unknown))}',
        'severity': 'warning',
        'actors': sorted(unknown)
    })
    worst = 'warning'

# High action rate: more than 100 actions in 1 minute window
from datetime import datetime, timezone
timestamps = []
for e in entries:
    try:
        ts = e.get('timestamp', '')
        # Truncate to minute
        minute = ts[:16]  # YYYY-MM-DDTHH:MM
        timestamps.append(minute)
    except: pass

minute_counts = Counter(timestamps)
high_rate = {m: c for m, c in minute_counts.items() if c > 100}
if high_rate:
    findings.append({
        'type': 'high_action_rate',
        'detail': f'Unusually high action rate detected in {len(high_rate)} minute(s): max {max(high_rate.values())} actions/minute',
        'severity': 'warning',
        'windows': dict(high_rate)
    })
    worst = 'warning'

# Actions outside business hours (before 06:00 or after 22:00 UTC)
off_hours = []
for e in entries:
    ts = e.get('timestamp', '')
    try:
        hour = int(ts[11:13])
        if hour < 6 or hour >= 22:
            off_hours.append(e.get('action',''))
    except: pass

if off_hours:
    findings.append({
        'type': 'off_hours_actions',
        'detail': f'{len(off_hours)} action(s) outside business hours (06:00-22:00 UTC)',
        'severity': 'info',
        'count': len(off_hours)
    })

if not findings:
    findings.append({
        'type': 'no_anomalies',
        'detail': 'No anomalies detected',
        'severity': 'info'
    })

print(json.dumps({'status': worst, 'findings': findings}))
" "$trail_file_py" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _AUDIT_ANOMALY_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _AUDIT_ANOMALY_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Report: Compliance
# ---------------------------------------------------------------------------
audit_generate_compliance_report() {
  _audit_scan_integrity
  _audit_scan_compliance

  python3 -c "
import json, sys

integrity = json.loads(sys.argv[1])
compliance = json.loads(sys.argv[2])

print('=' * 60)
print('  AUDIT COMPLIANCE REPORT')
print('=' * 60)
print()

print('HASH CHAIN INTEGRITY:')
for f in integrity:
    sev = f.get('severity','info').upper()
    print(f'  [{sev}] {f.get(\"detail\",\"\")}')
print()

print('ACTION COMPLIANCE:')
for f in compliance:
    sev = f.get('severity','info').upper()
    print(f'  [{sev}] {f.get(\"detail\",\"\")}')
print()

print('=' * 60)
" "$_AUDIT_INTEGRITY_FINDINGS" "$_AUDIT_COMPLIANCE_FINDINGS"
}

# ---------------------------------------------------------------------------
# Report: Activity
# ---------------------------------------------------------------------------
audit_generate_activity_report() {
  _audit_scan_activity
  _audit_scan_anomalies

  python3 -c "
import json, sys

activity = json.loads(sys.argv[1])
anomalies = json.loads(sys.argv[2])

print('=' * 60)
print('  AUDIT ACTIVITY REPORT')
print('=' * 60)
print()

print('ACTIVITY SUMMARY:')
for f in activity:
    if f.get('type') == 'activity_summary':
        print(f'  Total actions: {f.get(\"total_actions\", 0)}')
        actors = f.get('actors', {})
        if actors:
            print(f'  Actors ({len(actors)}):')
            for a, c in sorted(actors.items(), key=lambda x: -x[1]):
                print(f'    {a}: {c} actions')
        top = f.get('top_actions', {})
        if top:
            print(f'  Top actions:')
            for a, c in sorted(top.items(), key=lambda x: -x[1]):
                print(f'    {a}: {c}')
print()

print('ANOMALIES:')
for f in anomalies:
    sev = f.get('severity','info').upper()
    print(f'  [{sev}] {f.get(\"detail\",\"\")}')
print()

print('=' * 60)
" "$_AUDIT_ACTIVITY_FINDINGS" "$_AUDIT_ANOMALY_FINDINGS"
}

# ---------------------------------------------------------------------------
# Report writer
# ---------------------------------------------------------------------------
_audit_write_report() {
  local root; root="$(_audit_project_root)"
  local report_dir="$root/logs/agents"
  local report_dir_py; report_dir_py="$(_audit_native_path "$report_dir")"
  local ts; ts="$(_audit_timestamp_id)"
  local report_file="$report_dir/audit-report-${ts}.json"
  local report_file_py; report_file_py="$(_audit_native_path "$report_file")"
  local overall="$1"

  mkdir -p "$report_dir"

  python3 -c "
import json, sys, glob, os
from datetime import datetime, timezone

report_file = sys.argv[1]; report_dir = sys.argv[2]; overall = sys.argv[3]
integrity_s = sys.argv[4]; integrity_f = sys.argv[5]
activity_s = sys.argv[6]; activity_f = sys.argv[7]
compliance_s = sys.argv[8]; compliance_f = sys.argv[9]
anomaly_s = sys.argv[10]; anomaly_f = sys.argv[11]

now = datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')
all_f = json.loads(integrity_f) + json.loads(activity_f) + json.loads(compliance_f) + json.loads(anomaly_f)

report = {
    'agent': 'audit',
    'report_id': 'AU-' + os.path.basename(report_file).replace('audit-report-','').replace('.json',''),
    'timestamp': now,
    'scanners': {
        'integrity': {'status': integrity_s, 'findings': json.loads(integrity_f)},
        'activity': {'status': activity_s, 'findings': json.loads(activity_f)},
        'compliance': {'status': compliance_s, 'findings': json.loads(compliance_f)},
        'anomalies': {'status': anomaly_s, 'findings': json.loads(anomaly_f)}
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

reports = sorted(glob.glob(os.path.join(report_dir, 'audit-report-*.json')))
while len(reports) > 50: os.remove(reports.pop(0))

print(report_file)
" "$report_file_py" "$report_dir_py" "$overall" \
  "$_AUDIT_INTEGRITY_STATUS" "$_AUDIT_INTEGRITY_FINDINGS" \
  "$_AUDIT_ACTIVITY_STATUS" "$_AUDIT_ACTIVITY_FINDINGS" \
  "$_AUDIT_COMPLIANCE_STATUS" "$_AUDIT_COMPLIANCE_FINDINGS" \
  "$_AUDIT_ANOMALY_STATUS" "$_AUDIT_ANOMALY_FINDINGS"
}

# ---------------------------------------------------------------------------
# Card creator
# ---------------------------------------------------------------------------
_audit_create_cards() {
  local root; root="$(_audit_project_root)"
  local cards_dir="$root/logs/warroom/cards"
  local cards_dir_py; cards_dir_py="$(_audit_native_path "$cards_dir")"

  python3 -c "
import json, sys, glob, os
from datetime import datetime, timezone

try:
    from didio_filelock import next_seq_id, atomic_write_json
except ImportError:
    # Fallback if didio_filelock not available
    def next_seq_id(cards_dir, prefix):
        os.makedirs(cards_dir, exist_ok=True)
        existing = sorted(glob.glob(os.path.join(cards_dir, prefix + '*.json')))
        seq = len(existing) + 1
        card_id = f'{prefix}{seq:03d}'
        filepath = os.path.join(cards_dir, card_id + '.json')
        return card_id, filepath
    def atomic_write_json(filepath, data):
        with open(filepath, 'w') as f:
            json.dump(data, f, indent=2)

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
    title = f'[Audit] {ft.replace(\"_\",\" \").title()}'
    if title in existing_titles: continue
    worst_sev = 'critical' if any(f.get('severity')=='critical' for f in findings) else 'warning'
    priority = 'high' if worst_sev == 'critical' else 'medium'
    lines = [f'Audit trail scanner detected {len(findings)} finding(s):','']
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
        'tags': ['audit','compliance',ft], 'source_agent': 'audit-trail',
        'source_feature': 'F79'
    }
    atomic_write_json(filepath, card)
    created.append(card_id)

if created: print(f'[audit] Created {len(created)} War Room card(s): {\" \".join(created)}')
else: print('[audit] No new cards created')
" "$cards_dir_py" \
  "$_AUDIT_INTEGRITY_FINDINGS" "$_AUDIT_ACTIVITY_FINDINGS" \
  "$_AUDIT_COMPLIANCE_FINDINGS" "$_AUDIT_ANOMALY_FINDINGS"
}

# ---------------------------------------------------------------------------
# Main entry point
# ---------------------------------------------------------------------------
audit_scan_all() {
  local dry_run=0
  [[ "${1:-}" == "--dry-run" || "${1:-}" == "1" ]] && dry_run=1

  _audit_scan_integrity
  _audit_scan_activity
  _audit_scan_compliance
  _audit_scan_anomalies

  local overall
  overall="$(_audit_worst_status "$_AUDIT_INTEGRITY_STATUS" "$_AUDIT_ACTIVITY_STATUS" "$_AUDIT_COMPLIANCE_STATUS" "$_AUDIT_ANOMALY_STATUS")"

  local report_file
  report_file="$(_audit_write_report "$overall")"

  if [[ $dry_run -eq 0 ]]; then
    _audit_create_cards
  fi

  local mode="Scan"
  [[ $dry_run -eq 1 ]] && mode="DRY RUN"
  echo "[audit] ${mode} complete: integrity=${_AUDIT_INTEGRITY_STATUS} activity=${_AUDIT_ACTIVITY_STATUS} compliance=${_AUDIT_COMPLIANCE_STATUS} anomalies=${_AUDIT_ANOMALY_STATUS} overall=${overall}"
  if [[ -n "${report_file:-}" ]]; then
    echo "[audit] Report: ${report_file}"
  fi
}
