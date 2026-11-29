#!/usr/bin/env bash
# lib/scheduler-engine.sh — Core scheduling logic for Black Hawk Proactive Scheduler
#
# This library is sourced by bin/didio-blackhawk-proactive.sh (F75).
# It provides: scheduler state management, item scanning, classification,
# approval flow, and action dispatching.
#
# Dependencies:
#   - python3 (for JSON manipulation)
#   - lib/didio_filelock.py (for atomic writes)
#   - DIDIO_PROJECT_ROOT or PROJECT_ROOT must be set before sourcing
#
# Usage:
#   source "$PROJECT_ROOT/lib/scheduler-engine.sh"

# Guard: only source once
[[ -n "${_SCHEDULER_ENGINE_LOADED:-}" ]] && return 0
_SCHEDULER_ENGINE_LOADED=1

# -- Resolve lib dir for didio_filelock --
_SE_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export PYTHONPATH="${_SE_LIB_DIR}${PYTHONPATH:+:$PYTHONPATH}"

# ---------------------------------------------------------------------------
# Config
# ---------------------------------------------------------------------------

_SE_PROJECT_ROOT="${DIDIO_PROJECT_ROOT:-${PROJECT_ROOT:-$PWD}}"
SCHEDULER_STATE_FILE="$_SE_PROJECT_ROOT/logs/agents/scheduler-state.json"
_SE_SIGNALS_DIR="$_SE_PROJECT_ROOT/logs/agents/signals"
_SE_AGENTS_DIR="$_SE_PROJECT_ROOT/logs/agents"
_SE_CARDS_DIR="$_SE_PROJECT_ROOT/logs/warroom/cards"
_SE_FEATURES_DIR="$_SE_PROJECT_ROOT/tasks/features"

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

_se_now_iso() {
  date -u +"%Y-%m-%dT%H:%M:%SZ"
}

_se_ensure_dirs() {
  mkdir -p "$_SE_AGENTS_DIR" 2>/dev/null || true
  mkdir -p "$_SE_SIGNALS_DIR" 2>/dev/null || true
  mkdir -p "$_SE_CARDS_DIR" 2>/dev/null || true
}

# Convert POSIX path to native (for python3 on MINGW/Cygwin)
_se_native_path() {
  if command -v cygpath &>/dev/null; then
    cygpath -m "$1"
  else
    echo "$1"
  fi
}

# ---------------------------------------------------------------------------
# State File Management
# ---------------------------------------------------------------------------

# Read and return current state JSON. Returns empty JSON if not found.
scheduler_read_state() {
  if [[ -f "$SCHEDULER_STATE_FILE" ]]; then
    cat "$SCHEDULER_STATE_FILE"
  else
    echo '{}'
  fi
}

# Write state JSON atomically using didio_filelock
scheduler_write_state() {
  local json_data="$1"
  _se_ensure_dirs

  local _native_state _native_lib
  _native_state="$(_se_native_path "$SCHEDULER_STATE_FILE")"
  _native_lib="$(_se_native_path "$_SE_LIB_DIR")"

  python3 -c "
import sys, json
sys.path.insert(0, sys.argv[2])
from didio_filelock import atomic_write_json

data = json.loads(sys.argv[1])
atomic_write_json(sys.argv[3], data)
" "$json_data" "$_native_lib" "$_native_state"
}

# Update a single item in the queue by item_id.
# Usage: scheduler_update_item <item_id> <field> <value>
scheduler_update_item() {
  local item_id="$1"
  local field="$2"
  local value="$3"

  if [[ ! -f "$SCHEDULER_STATE_FILE" ]]; then
    echo "[scheduler-engine] WARN: state file does not exist" >&2
    return 1
  fi

  local _native_state _native_lib
  _native_state="$(_se_native_path "$SCHEDULER_STATE_FILE")"
  _native_lib="$(_se_native_path "$_SE_LIB_DIR")"

  python3 -c "
import sys, json
sys.path.insert(0, sys.argv[4])
from didio_filelock import locked_json_update

item_id = sys.argv[1]
field = sys.argv[2]
raw_value = sys.argv[3]

# Detect value type
if raw_value in ('true', 'false'):
    value = raw_value == 'true'
elif raw_value.isdigit():
    value = int(raw_value)
else:
    try:
        value = float(raw_value)
    except ValueError:
        value = raw_value

def update(d):
    queue = d.get('queue', [])
    for item in queue:
        if item.get('item_id') == item_id:
            item[field] = value
            break

locked_json_update(sys.argv[5], update)
" "$item_id" "$field" "$value" "$_native_lib" "$_native_state"
}

# Add an item to the queue.
# Usage: scheduler_add_item <item_id> <title> <state>
scheduler_add_item() {
  local item_id="$1"
  local title="${2:-}"
  local state="${3:-backlog}"
  local now
  now="$(_se_now_iso)"

  _se_ensure_dirs

  if [[ ! -f "$SCHEDULER_STATE_FILE" ]]; then
    # Create initial state file
    scheduler_write_state "$(python3 -c "
import json, sys
state = {
    'status': 'stopped',
    'pid': None,
    'started_at': None,
    'last_scan': None,
    'current_interval': 60,
    'cycle_count': 0,
    'queue': [{
        'item_id': sys.argv[1],
        'title': sys.argv[2],
        'state': sys.argv[3],
        'retries': 0,
        'created_at': sys.argv[4],
        'updated_at': sys.argv[4]
    }],
    'pending_approvals': [],
    'stats': {
        'total_planned': 0,
        'total_created': 0,
        'total_completed': 0,
        'total_failed': 0,
        'total_retried': 0
    }
}
print(json.dumps(state))
" "$item_id" "$title" "$state" "$now")"
    return 0
  fi

  local _native_state _native_lib
  _native_state="$(_se_native_path "$SCHEDULER_STATE_FILE")"
  _native_lib="$(_se_native_path "$_SE_LIB_DIR")"

  python3 -c "
import sys, json
sys.path.insert(0, sys.argv[5])
from didio_filelock import locked_json_update

item_id = sys.argv[1]
title = sys.argv[2]
state = sys.argv[3]
now = sys.argv[4]

def update(d):
    queue = d.setdefault('queue', [])
    # Check for duplicate
    for item in queue:
        if item.get('item_id') == item_id:
            return  # already exists
    queue.append({
        'item_id': item_id,
        'title': title,
        'state': state,
        'retries': 0,
        'created_at': now,
        'updated_at': now
    })

locked_json_update(sys.argv[6], update)
" "$item_id" "$title" "$state" "$now" "$_native_lib" "$_native_state"
}

# Remove an item from the queue by item_id.
scheduler_remove_item() {
  local item_id="$1"

  if [[ ! -f "$SCHEDULER_STATE_FILE" ]]; then
    return 0
  fi

  local _native_state _native_lib
  _native_state="$(_se_native_path "$SCHEDULER_STATE_FILE")"
  _native_lib="$(_se_native_path "$_SE_LIB_DIR")"

  python3 -c "
import sys, json
sys.path.insert(0, sys.argv[2])
from didio_filelock import locked_json_update

item_id = sys.argv[1]

def update(d):
    queue = d.get('queue', [])
    d['queue'] = [i for i in queue if i.get('item_id') != item_id]
    # Also remove from pending_approvals
    pa = d.get('pending_approvals', [])
    d['pending_approvals'] = [p for p in pa if p != item_id]

locked_json_update(sys.argv[3], update)
" "$item_id" "$_native_lib" "$_native_state"
}

# ---------------------------------------------------------------------------
# Scan Functions
# ---------------------------------------------------------------------------

# Scan War Room promoted cards + feature stubs without plans.
# Returns JSON array of scannable items.
scheduler_scan_backlog() {
  local _native_cards _native_features
  _native_cards="$(_se_native_path "$_SE_CARDS_DIR")"
  _native_features="$(_se_native_path "$_SE_FEATURES_DIR")"

  python3 -c "
import json, os, glob, sys

cards_dir = sys.argv[1]
features_dir = sys.argv[2]
items = []

# 1. Scan promoted War Room cards that could become features
pattern = os.path.join(cards_dir, 'WR-*.json')
for fpath in sorted(glob.glob(pattern)):
    try:
        with open(fpath, 'r', encoding='utf-8') as f:
            card = json.load(f)
        if card.get('status') == 'promoted' and card.get('promoted_to'):
            feature_id = card['promoted_to']
            items.append({
                'item_id': feature_id,
                'title': card.get('title', ''),
                'source': 'warroom',
                'card_id': card.get('card_id', '')
            })
    except (json.JSONDecodeError, IOError):
        continue

# 2. Scan feature directories without README plans
if os.path.isdir(features_dir):
    for d in sorted(os.listdir(features_dir)):
        if not d.startswith('F'):
            continue
        fid = d.split('-')[0] if '-' in d else d
        readme = os.path.join(features_dir, d, fid + '-README.md')
        if os.path.isdir(os.path.join(features_dir, d)):
            # Already a known feature stub
            has_plan = os.path.isfile(readme)
            if not has_plan:
                items.append({
                    'item_id': fid,
                    'title': d.replace(fid + '-', '').replace('-', ' '),
                    'source': 'feature_stub',
                    'has_plan': False
                })

print(json.dumps(items))
" "$_native_cards" "$_native_features"
}

# Scan pipeline state files for status changes.
# Returns JSON array of pipeline statuses.
scheduler_scan_pipelines() {
  local _native_agents
  _native_agents="$(_se_native_path "$_SE_AGENTS_DIR")"

  python3 -c "
import json, os, glob, sys

agents_dir = sys.argv[1]
pattern = os.path.join(agents_dir, 'pipeline-*.state.json')
pipelines = []

for fpath in sorted(glob.glob(pattern)):
    try:
        with open(fpath, 'r', encoding='utf-8') as f:
            data = json.load(f)
        pipelines.append({
            'item_id': data.get('feature', os.path.basename(fpath).replace('pipeline-', '').replace('.state.json', '')),
            'status': data.get('status', 'unknown'),
            'stage': data.get('current_stage', ''),
            'error': data.get('error', ''),
            'file': fpath
        })
    except (json.JSONDecodeError, IOError):
        continue

print(json.dumps(pipelines))
" "$_native_agents"
}

# Check pending-approval items for newly approved ones.
# Returns JSON array of approved item IDs.
scheduler_scan_approvals() {
  if [[ ! -f "$SCHEDULER_STATE_FILE" ]]; then
    echo "[]"
    return 0
  fi

  local _native_state
  _native_state="$(_se_native_path "$SCHEDULER_STATE_FILE")"

  python3 -c "
import json, sys

with open(sys.argv[1], 'r', encoding='utf-8') as f:
    state = json.load(f)

pending = state.get('pending_approvals', [])
queue = state.get('queue', [])

approved = []
for item in queue:
    if item.get('state') == 'approved':
        approved.append(item.get('item_id'))

print(json.dumps(approved))
" "$_native_state"
}

# ---------------------------------------------------------------------------
# Action Functions
# ---------------------------------------------------------------------------

# Spawn architect for one item (simulation in V0 -- checks for existing plan files)
scheduler_plan_item() {
  local item_id="$1"
  local now
  now="$(_se_now_iso)"

  # In V0, check if plan already exists
  local feature_dir
  feature_dir="$(find "$_SE_FEATURES_DIR" -maxdepth 1 -type d -name "${item_id}-*" 2>/dev/null | head -n1)"

  if [[ -n "$feature_dir" ]] && [[ -f "$feature_dir/${item_id}-README.md" ]]; then
    # Plan exists -- mark as plan-ready
    scheduler_update_item "$item_id" "state" "plan-ready"
    scheduler_update_item "$item_id" "updated_at" "$now"
    echo "plan-ready"
  else
    # Mark as planning (in real mode, would spawn architect here)
    scheduler_update_item "$item_id" "state" "planning"
    scheduler_update_item "$item_id" "updated_at" "$now"
    echo "planning"
  fi
}

# Spawn run-pipeline for one item (simulation in V0)
scheduler_create_pipeline() {
  local item_id="$1"
  local now
  now="$(_se_now_iso)"

  # In V0, check if pipeline state already exists
  local state_file="$_SE_AGENTS_DIR/pipeline-${item_id}.state.json"

  if [[ -f "$state_file" ]]; then
    # Pipeline already exists -- mark as in-progress
    scheduler_update_item "$item_id" "state" "in-progress"
    scheduler_update_item "$item_id" "updated_at" "$now"
    echo "in-progress"
  else
    # Mark as creating (in real mode, would invoke didio run-pipeline)
    scheduler_update_item "$item_id" "state" "creating"
    scheduler_update_item "$item_id" "updated_at" "$now"
    echo "creating"
  fi
}

# Check if in-progress item advanced by reading pipeline state
scheduler_check_progress() {
  local item_id="$1"
  local now
  now="$(_se_now_iso)"

  local state_file="$_SE_AGENTS_DIR/pipeline-${item_id}.state.json"

  if [[ ! -f "$state_file" ]]; then
    echo "unknown"
    return 0
  fi

  local pipeline_status _native_sf
  _native_sf="$(_se_native_path "$state_file")"
  pipeline_status="$(python3 -c "
import json, sys
with open(sys.argv[1], 'r', encoding='utf-8') as f:
    d = json.load(f)
print(d.get('status', 'unknown'))
" "$_native_sf" 2>/dev/null || echo "unknown")"

  case "$pipeline_status" in
    done|completed)
      scheduler_update_item "$item_id" "state" "done"
      scheduler_update_item "$item_id" "updated_at" "$now"
      echo "done"
      ;;
    failed|error)
      scheduler_update_item "$item_id" "state" "failed"
      scheduler_update_item "$item_id" "updated_at" "$now"
      echo "failed"
      ;;
    running|planned)
      echo "in-progress"
      ;;
    *)
      echo "$pipeline_status"
      ;;
  esac
}

# Retry a failed item (increment retry count)
scheduler_retry_item() {
  local item_id="$1"
  local max_retries="${2:-2}"
  local now
  now="$(_se_now_iso)"

  if [[ ! -f "$SCHEDULER_STATE_FILE" ]]; then
    return 1
  fi

  local current_retries _native_state
  _native_state="$(_se_native_path "$SCHEDULER_STATE_FILE")"
  current_retries="$(python3 -c "
import json, sys
with open(sys.argv[1], 'r', encoding='utf-8') as f:
    state = json.load(f)
for item in state.get('queue', []):
    if item.get('item_id') == sys.argv[2]:
        print(item.get('retries', 0))
        break
else:
    print(-1)
" "$_native_state" "$item_id" 2>/dev/null || echo "-1")"

  if [[ "$current_retries" -ge "$max_retries" ]]; then
    echo "max_retries_exceeded"
    return 1
  fi

  local new_retries=$((current_retries + 1))
  scheduler_update_item "$item_id" "retries" "$new_retries"
  scheduler_update_item "$item_id" "state" "backlog"
  scheduler_update_item "$item_id" "updated_at" "$now"
  echo "retried:$new_retries"
}

# ---------------------------------------------------------------------------
# Classify
# ---------------------------------------------------------------------------

# Return JSON with items grouped by state
scheduler_classify_all() {
  if [[ ! -f "$SCHEDULER_STATE_FILE" ]]; then
    echo '{"backlog":[],"planning":[],"plan-ready":[],"pending-approval":[],"approved":[],"creating":[],"in-progress":[],"review":[],"done":[],"failed":[]}'
    return 0
  fi

  local _native_state
  _native_state="$(_se_native_path "$SCHEDULER_STATE_FILE")"

  python3 -c "
import json, sys

with open(sys.argv[1], 'r', encoding='utf-8') as f:
    state = json.load(f)

groups = {
    'backlog': [], 'planning': [], 'plan-ready': [],
    'pending-approval': [], 'approved': [], 'creating': [],
    'in-progress': [], 'review': [], 'done': [], 'failed': []
}

for item in state.get('queue', []):
    s = item.get('state', 'backlog')
    if s in groups:
        groups[s].append(item)
    else:
        groups.setdefault(s, []).append(item)

print(json.dumps(groups))
" "$_native_state"
}

# ---------------------------------------------------------------------------
# Approval
# ---------------------------------------------------------------------------

# Mark an item as approved (from pending-approval to approved)
scheduler_approve_item() {
  local item_id="$1"
  local now
  now="$(_se_now_iso)"

  if [[ ! -f "$SCHEDULER_STATE_FILE" ]]; then
    echo "[scheduler-engine] WARN: state file does not exist" >&2
    return 1
  fi

  local _native_state _native_lib
  _native_state="$(_se_native_path "$SCHEDULER_STATE_FILE")"
  _native_lib="$(_se_native_path "$_SE_LIB_DIR")"

  python3 -c "
import sys, json
sys.path.insert(0, sys.argv[3])
from didio_filelock import locked_json_update

item_id = sys.argv[1]
now = sys.argv[2]

def update(d):
    for item in d.get('queue', []):
        if item.get('item_id') == item_id:
            if item.get('state') in ('pending-approval', 'plan-ready'):
                item['state'] = 'approved'
                item['approved_at'] = now
                item['updated_at'] = now
            break
    # Remove from pending_approvals list
    pa = d.get('pending_approvals', [])
    d['pending_approvals'] = [p for p in pa if p != item_id]

locked_json_update(sys.argv[4], update)
" "$item_id" "$now" "$_native_lib" "$_native_state"

  echo "[scheduler-engine] Item $item_id approved" >&2
}

# Approve all pending-approval items
scheduler_approve_all_plans() {
  if [[ ! -f "$SCHEDULER_STATE_FILE" ]]; then
    echo "0"
    return 0
  fi

  local now
  now="$(_se_now_iso)"

  local _native_state _native_lib
  _native_state="$(_se_native_path "$SCHEDULER_STATE_FILE")"
  _native_lib="$(_se_native_path "$_SE_LIB_DIR")"

  python3 -c "
import sys, json
sys.path.insert(0, sys.argv[2])
from didio_filelock import locked_json_update

now = sys.argv[1]
count = [0]

def update(d):
    for item in d.get('queue', []):
        if item.get('state') in ('pending-approval', 'plan-ready'):
            item['state'] = 'approved'
            item['approved_at'] = now
            item['updated_at'] = now
            count[0] += 1
    d['pending_approvals'] = []

locked_json_update(sys.argv[3], update)
print(count[0])
" "$now" "$_native_lib" "$_native_state"
}

# Approve ALL items regardless of state (backlog/planning excluded)
scheduler_approve_all() {
  scheduler_approve_all_plans
}
