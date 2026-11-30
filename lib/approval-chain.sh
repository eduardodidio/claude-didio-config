#!/usr/bin/env bash
# approval-chain.sh -- Multi-step approval chain library.
#
# Source this file (do NOT execute directly):
#   source "$DIDIO_HOME/lib/approval-chain.sh"
#
# Functions:
#   approval_create_chain <operation> [steps_json]
#   approval_advance <chain_id> <approver> <decision>
#   approval_status <chain_id>
#   approval_timeout_check
#   approval_list [--active|--completed|--all]
#
# Scanners:
#   _approval_scan_pending    Count of pending approvals
#   _approval_scan_expired    Timed out chains
#   _approval_scan_history    Completion rate and avg time

[[ -n "${_APPROVAL_CHAIN_LOADED:-}" ]] && return 0
_APPROVAL_CHAIN_LOADED=1

# -- Resolve lib dir --
_AC_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export PYTHONPATH="${_AC_LIB_DIR}${PYTHONPATH:+:$PYTHONPATH}"

_ac_project_root() {
  if [[ -n "${DIDIO_PROJECT_ROOT:-}" ]]; then echo "$DIDIO_PROJECT_ROOT"
  elif [[ -n "${PROJECT_ROOT:-}" ]]; then echo "$PROJECT_ROOT"
  else echo "$PWD"; fi
}

_ac_native_path() {
  if command -v cygpath &>/dev/null; then cygpath -m "$1"; else echo "$1"; fi
}

_ac_now_iso() { date -u +"%Y-%m-%dT%H:%M:%SZ"; }
_ac_timestamp_id() { date -u +"%Y%m%d-%H%M%S"; }

# ---------------------------------------------------------------------------
# Pre-built chain definitions
# ---------------------------------------------------------------------------
_ac_prebuilt_chain() {
  local operation="$1"
  local root; root="$(_ac_project_root)"
  local config_file="$root/didio.config.json"
  local config_py; config_py="$(_ac_native_path "$config_file")"

  python3 -c "
import json, sys

operation = sys.argv[1]
config_path = sys.argv[2]

# Default chains
defaults = {
    'production-deploy': [
        {'role': 'techlead', 'timeout_minutes': 30},
        {'role': 'hotel', 'timeout_minutes': 30},
        {'role': 'operator', 'timeout_minutes': 60}
    ],
    'security-change': [
        {'role': 'hotel', 'timeout_minutes': 30},
        {'role': 'operator', 'timeout_minutes': 60}
    ],
    'infrastructure-change': [
        {'role': 'techlead', 'timeout_minutes': 30},
        {'role': 'operator', 'timeout_minutes': 60}
    ]
}

# Try config file first
try:
    with open(config_path, 'r') as f:
        cfg = json.load(f)
    chains = cfg.get('approval_chains', {}).get('chains', {})
    if operation in chains:
        steps = chains[operation].get('steps', [])
        if steps:
            print(json.dumps(steps))
            sys.exit(0)
except Exception:
    pass

# Fall back to defaults
if operation in defaults:
    print(json.dumps(defaults[operation]))
else:
    print('[]')
" "$operation" "$config_py" 2>/dev/null || echo "[]"
}

# ---------------------------------------------------------------------------
# Config readers
# ---------------------------------------------------------------------------
_ac_read_config() {
  local key="$1"
  local default="$2"
  local root; root="$(_ac_project_root)"
  local config_file="$root/didio.config.json"
  local config_py; config_py="$(_ac_native_path "$config_file")"

  python3 -c "
import json, sys
try:
    with open(sys.argv[1], 'r') as f: d = json.load(f)
    ac = d.get('approval_chains', {})
    print(ac.get(sys.argv[2], sys.argv[3]))
except: print(sys.argv[3])
" "$config_py" "$key" "$default" 2>/dev/null || echo "$default"
}

# ---------------------------------------------------------------------------
# approval_create_chain <operation> [steps_json]
# ---------------------------------------------------------------------------
approval_create_chain() {
  local operation="${1:?approval_create_chain requires an operation}"
  local steps_json="${2:-}"
  local root; root="$(_ac_project_root)"
  local approvals_dir="$root/logs/approvals"
  local approvals_dir_py; approvals_dir_py="$(_ac_native_path "$approvals_dir")"

  mkdir -p "$approvals_dir"

  # If no steps_json provided, use pre-built chain
  if [[ -z "$steps_json" ]]; then
    steps_json="$(_ac_prebuilt_chain "$operation")"
  fi

  if [[ "$steps_json" == "[]" || -z "$steps_json" ]]; then
    echo "[approval] No chain definition found for operation: $operation" >&2
    return 1
  fi

  local default_timeout
  default_timeout="$(_ac_read_config "default_timeout_minutes" "60")"

  local result
  result="$(python3 -c "
import json, sys, os, glob
from datetime import datetime, timezone

operation = sys.argv[1]
steps_json = sys.argv[2]
approvals_dir = sys.argv[3]
default_timeout = int(sys.argv[4])

now = datetime.now(timezone.utc)
ts = now.strftime('%Y%m%d-%H%M%S')

# Generate chain_id
existing = glob.glob(os.path.join(approvals_dir, 'AC-*.json'))
seq = len(existing) + 1
chain_id = f'AC-{ts}-{seq:03d}'

steps_raw = json.loads(steps_json)
steps = []
for i, s in enumerate(steps_raw, 1):
    steps.append({
        'step_num': i,
        'role': s.get('role', 'unknown'),
        'status': 'pending' if i == 1 else 'waiting',
        'approver': None,
        'decided_at': None,
        'timeout_minutes': s.get('timeout_minutes', default_timeout)
    })

chain = {
    'chain_id': chain_id,
    'operation': operation,
    'steps': steps,
    'created_at': now.strftime('%Y-%m-%dT%H:%M:%SZ'),
    'status': 'active',
    'current_step': 1
}

filepath = os.path.join(approvals_dir, f'{chain_id}.json')
with open(filepath, 'w') as f:
    json.dump(chain, f, indent=2)
    f.write('\n')

print(chain_id)
" "$operation" "$steps_json" "$approvals_dir_py" "$default_timeout" 2>/dev/null)"

  echo "$result"
}

# ---------------------------------------------------------------------------
# approval_advance <chain_id> <approver> <decision>
# ---------------------------------------------------------------------------
approval_advance() {
  local chain_id="${1:?approval_advance requires a chain_id}"
  local approver="${2:?approval_advance requires an approver}"
  local decision="${3:?approval_advance requires a decision (approved|rejected)}"
  local root; root="$(_ac_project_root)"
  local approvals_dir="$root/logs/approvals"
  local approvals_dir_py; approvals_dir_py="$(_ac_native_path "$approvals_dir")"

  python3 -c "
import json, sys, os
from datetime import datetime, timezone

chain_id = sys.argv[1]
approver = sys.argv[2]
decision = sys.argv[3]
approvals_dir = sys.argv[4]

filepath = os.path.join(approvals_dir, f'{chain_id}.json')
if not os.path.isfile(filepath):
    print(f'ERROR: chain {chain_id} not found', file=sys.stderr)
    sys.exit(1)

with open(filepath, 'r') as f:
    chain = json.load(f)

if chain['status'] != 'active':
    print(f'ERROR: chain {chain_id} is {chain[\"status\"]}, not active', file=sys.stderr)
    sys.exit(1)

now = datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')
current = chain.get('current_step', 1)

# Find the current pending step
step_found = False
for step in chain['steps']:
    if step['step_num'] == current and step['status'] == 'pending':
        step['approver'] = approver
        step['decided_at'] = now
        step_found = True

        if decision == 'approved':
            step['status'] = 'approved'
            # Check if more steps remain
            if current < len(chain['steps']):
                chain['current_step'] = current + 1
                chain['steps'][current]['status'] = 'pending'
                print(f'Step {current} approved by {approver}. Next: step {current + 1} ({chain[\"steps\"][current][\"role\"]})')
            else:
                chain['status'] = 'completed'
                chain['completed_at'] = now
                print(f'Step {current} approved by {approver}. Chain COMPLETED.')
        elif decision == 'rejected':
            step['status'] = 'rejected'
            chain['status'] = 'rejected'
            chain['rejected_at'] = now
            chain['rejected_reason'] = f'Rejected by {approver} at step {current}'
            print(f'Step {current} rejected by {approver}. Chain REJECTED.')
        else:
            print(f'ERROR: invalid decision \"{decision}\". Use approved or rejected.', file=sys.stderr)
            sys.exit(1)
        break

if not step_found:
    print(f'ERROR: no pending step {current} found in chain {chain_id}', file=sys.stderr)
    sys.exit(1)

with open(filepath, 'w') as f:
    json.dump(chain, f, indent=2)
    f.write('\n')
" "$chain_id" "$approver" "$decision" "$approvals_dir_py"
}

# ---------------------------------------------------------------------------
# approval_status <chain_id>
# ---------------------------------------------------------------------------
approval_status() {
  local chain_id="${1:?approval_status requires a chain_id}"
  local root; root="$(_ac_project_root)"
  local approvals_dir="$root/logs/approvals"
  local approvals_dir_py; approvals_dir_py="$(_ac_native_path "$approvals_dir")"

  python3 -c "
import json, sys, os

chain_id = sys.argv[1]
approvals_dir = sys.argv[2]

filepath = os.path.join(approvals_dir, f'{chain_id}.json')
if not os.path.isfile(filepath):
    print(f'ERROR: chain {chain_id} not found', file=sys.stderr)
    sys.exit(1)

with open(filepath, 'r') as f:
    chain = json.load(f)

print(json.dumps(chain, indent=2))
" "$chain_id" "$approvals_dir_py"
}

# ---------------------------------------------------------------------------
# approval_timeout_check
# ---------------------------------------------------------------------------
approval_timeout_check() {
  local root; root="$(_ac_project_root)"
  local approvals_dir="$root/logs/approvals"
  local approvals_dir_py; approvals_dir_py="$(_ac_native_path "$approvals_dir")"
  local cards_dir="$root/logs/warroom/cards"
  local cards_dir_py; cards_dir_py="$(_ac_native_path "$cards_dir")"
  local escalation
  escalation="$(_ac_read_config "escalation_on_timeout" "true")"

  mkdir -p "$cards_dir"

  python3 -c "
import json, sys, os, glob
from datetime import datetime, timezone, timedelta

approvals_dir = sys.argv[1]
cards_dir = sys.argv[2]
escalation = sys.argv[3].lower() == 'true'

if not os.path.isdir(approvals_dir):
    print('[approval] No approvals directory found')
    sys.exit(0)

now = datetime.now(timezone.utc)
expired_count = 0

for chain_file in sorted(glob.glob(os.path.join(approvals_dir, 'AC-*.json'))):
    try:
        with open(chain_file, 'r') as f:
            chain = json.load(f)
    except Exception:
        continue

    if chain.get('status') != 'active':
        continue

    current = chain.get('current_step', 1)
    for step in chain['steps']:
        if step['step_num'] != current or step['status'] != 'pending':
            continue

        # Check timeout from chain created_at or previous step decided_at
        created = chain.get('created_at', '')
        try:
            start_time = datetime.fromisoformat(created.replace('Z', '+00:00'))
        except Exception:
            continue

        # If not step 1, use previous step's decided_at
        if current > 1:
            prev_step = chain['steps'][current - 2]
            prev_decided = prev_step.get('decided_at', '')
            if prev_decided:
                try:
                    start_time = datetime.fromisoformat(prev_decided.replace('Z', '+00:00'))
                except Exception:
                    pass

        timeout_min = step.get('timeout_minutes', 60)
        deadline = start_time + timedelta(minutes=timeout_min)

        if now > deadline:
            step['status'] = 'expired'
            step['decided_at'] = now.strftime('%Y-%m-%dT%H:%M:%SZ')
            chain['status'] = 'expired'
            chain['expired_at'] = now.strftime('%Y-%m-%dT%H:%M:%SZ')

            with open(chain_file, 'w') as f:
                json.dump(chain, f, indent=2)
                f.write('\n')

            expired_count += 1

            # Create War Room card if escalation enabled
            if escalation and os.path.isdir(cards_dir):
                chain_id = chain.get('chain_id', os.path.basename(chain_file))
                operation = chain.get('operation', 'unknown')
                role = step.get('role', 'unknown')

                date_str = now.strftime('%Y%m%d')
                prefix = f'WR-{date_str}-'
                existing = sorted(glob.glob(os.path.join(cards_dir, f'{prefix}*.json')))
                seq = len(existing) + 1
                card_id = f'{prefix}{seq:03d}'
                card_file = os.path.join(cards_dir, f'{card_id}.json')

                card = {
                    'card_id': card_id,
                    'title': f'[Approval] Timeout: {operation} (step {current}, role: {role})',
                    'body': f'Approval chain {chain_id} for operation \"{operation}\" expired at step {current} (role: {role}). Timeout was {timeout_min} minutes.',
                    'source': 'agent',
                    'created_at': now.strftime('%Y-%m-%dT%H:%M:%SZ'),
                    'updated_at': None,
                    'status': 'incoming',
                    'priority_suggestion': 'high',
                    'overlord_assessment': None,
                    'promoted_to': None,
                    'tags': ['approval', 'timeout', operation],
                    'source_agent': 'approval-chain',
                    'source_feature': None
                }
                with open(card_file, 'w') as f:
                    json.dump(card, f, indent=2)
                    f.write('\n')
                print(f'[approval] Created War Room card {card_id} for expired chain {chain_id}')

if expired_count > 0:
    print(f'[approval] {expired_count} chain(s) expired')
else:
    print('[approval] No expired chains found')
" "$approvals_dir_py" "$cards_dir_py" "$escalation"
}

# ---------------------------------------------------------------------------
# approval_list [--active|--completed|--all]
# ---------------------------------------------------------------------------
approval_list() {
  local filter="${1:---all}"
  local root; root="$(_ac_project_root)"
  local approvals_dir="$root/logs/approvals"
  local approvals_dir_py; approvals_dir_py="$(_ac_native_path "$approvals_dir")"

  python3 -c "
import json, sys, os, glob

approvals_dir = sys.argv[1]
filter_mode = sys.argv[2]

if not os.path.isdir(approvals_dir):
    print('[approval] No approvals directory found')
    sys.exit(0)

chains = []
for chain_file in sorted(glob.glob(os.path.join(approvals_dir, 'AC-*.json'))):
    try:
        with open(chain_file, 'r') as f:
            chain = json.load(f)
        chains.append(chain)
    except Exception:
        continue

if filter_mode == '--active':
    chains = [c for c in chains if c.get('status') == 'active']
elif filter_mode == '--completed':
    chains = [c for c in chains if c.get('status') in ('completed', 'rejected', 'expired')]

if not chains:
    print('[approval] No chains found')
    sys.exit(0)

for c in chains:
    chain_id = c.get('chain_id', '?')
    op = c.get('operation', '?')
    status = c.get('status', '?')
    steps = c.get('steps', [])
    total = len(steps)
    approved = sum(1 for s in steps if s.get('status') == 'approved')
    current = c.get('current_step', 1)
    print(f'{chain_id}  {op:25s}  {status:10s}  step {approved}/{total}')

print(f'[approval] Total: {len(chains)} chain(s)')
" "$approvals_dir_py" "$filter"
}

# ---------------------------------------------------------------------------
# Scanner: Pending approvals
# ---------------------------------------------------------------------------
_approval_scan_pending() {
  local root; root="$(_ac_project_root)"
  local approvals_dir="$root/logs/approvals"
  local approvals_dir_py; approvals_dir_py="$(_ac_native_path "$approvals_dir")"

  python3 -c "
import json, sys, os, glob

approvals_dir = sys.argv[1]
if not os.path.isdir(approvals_dir):
    print(json.dumps({'pending_count': 0, 'chains': []}))
    sys.exit(0)

pending = []
for chain_file in sorted(glob.glob(os.path.join(approvals_dir, 'AC-*.json'))):
    try:
        with open(chain_file, 'r') as f:
            chain = json.load(f)
    except Exception:
        continue
    if chain.get('status') == 'active':
        current = chain.get('current_step', 1)
        for step in chain.get('steps', []):
            if step.get('step_num') == current and step.get('status') == 'pending':
                pending.append({
                    'chain_id': chain.get('chain_id'),
                    'operation': chain.get('operation'),
                    'step_num': current,
                    'role': step.get('role')
                })

print(json.dumps({'pending_count': len(pending), 'chains': pending}))
" "$approvals_dir_py" 2>/dev/null || echo '{"pending_count":0,"chains":[]}'
}

# ---------------------------------------------------------------------------
# Scanner: Expired chains
# ---------------------------------------------------------------------------
_approval_scan_expired() {
  local root; root="$(_ac_project_root)"
  local approvals_dir="$root/logs/approvals"
  local approvals_dir_py; approvals_dir_py="$(_ac_native_path "$approvals_dir")"

  python3 -c "
import json, sys, os, glob

approvals_dir = sys.argv[1]
if not os.path.isdir(approvals_dir):
    print(json.dumps({'expired_count': 0, 'chains': []}))
    sys.exit(0)

expired = []
for chain_file in sorted(glob.glob(os.path.join(approvals_dir, 'AC-*.json'))):
    try:
        with open(chain_file, 'r') as f:
            chain = json.load(f)
    except Exception:
        continue
    if chain.get('status') == 'expired':
        expired.append({
            'chain_id': chain.get('chain_id'),
            'operation': chain.get('operation'),
            'expired_at': chain.get('expired_at')
        })

print(json.dumps({'expired_count': len(expired), 'chains': expired}))
" "$approvals_dir_py" 2>/dev/null || echo '{"expired_count":0,"chains":[]}'
}

# ---------------------------------------------------------------------------
# Scanner: History (completion rate and avg time)
# ---------------------------------------------------------------------------
_approval_scan_history() {
  local root; root="$(_ac_project_root)"
  local approvals_dir="$root/logs/approvals"
  local approvals_dir_py; approvals_dir_py="$(_ac_native_path "$approvals_dir")"

  python3 -c "
import json, sys, os, glob
from datetime import datetime, timezone

approvals_dir = sys.argv[1]
if not os.path.isdir(approvals_dir):
    print(json.dumps({'total': 0, 'completed': 0, 'rejected': 0, 'expired': 0, 'active': 0, 'completion_rate_pct': 0, 'avg_completion_minutes': 0}))
    sys.exit(0)

total = 0; completed = 0; rejected = 0; expired = 0; active = 0
completion_times = []

for chain_file in sorted(glob.glob(os.path.join(approvals_dir, 'AC-*.json'))):
    try:
        with open(chain_file, 'r') as f:
            chain = json.load(f)
    except Exception:
        continue
    total += 1
    status = chain.get('status', '')
    if status == 'completed':
        completed += 1
        try:
            created = datetime.fromisoformat(chain['created_at'].replace('Z', '+00:00'))
            done = datetime.fromisoformat(chain['completed_at'].replace('Z', '+00:00'))
            completion_times.append((done - created).total_seconds() / 60)
        except Exception:
            pass
    elif status == 'rejected': rejected += 1
    elif status == 'expired': expired += 1
    elif status == 'active': active += 1

rate = (completed / total * 100) if total > 0 else 0
avg_time = (sum(completion_times) / len(completion_times)) if completion_times else 0

print(json.dumps({
    'total': total, 'completed': completed, 'rejected': rejected,
    'expired': expired, 'active': active,
    'completion_rate_pct': round(rate, 1),
    'avg_completion_minutes': round(avg_time, 1)
}))
" "$approvals_dir_py" 2>/dev/null || echo '{"total":0,"completed":0,"rejected":0,"expired":0,"active":0,"completion_rate_pct":0,"avg_completion_minutes":0}'
}
