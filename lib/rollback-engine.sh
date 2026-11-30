#!/usr/bin/env bash
# rollback-engine.sh -- Safe rollback engine library.
#
# Source this file (do NOT execute directly):
#   source "$DIDIO_HOME/lib/rollback-engine.sh"
#
# Core functions:
#   rollback_create_savepoint <FXX>   Create git savepoint tag
#   rollback_preview <FXX>            Show diff from savepoint to HEAD
#   rollback_execute <FXX> --confirm  Revert to savepoint (safe, via git revert)
#   rollback_list                     List all savepoint tags as JSON
#   rollback_verify <FXX>             Run feature tests after rollback
#   rollback_cleanup [--older-than-days N]  Remove old savepoint tags
#
# Scanners:
#   _rollback_scan_savepoints   Inventory of savepoints (count, oldest, newest)
#   _rollback_scan_stale        Savepoints older than N days
#   _rollback_scan_candidates   Failed features eligible for rollback

[[ -n "${_ROLLBACK_ENGINE_LOADED:-}" ]] && return 0
_ROLLBACK_ENGINE_LOADED=1

# -- Resolve lib dir --
_RB_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export PYTHONPATH="${_RB_LIB_DIR}${PYTHONPATH:+:$PYTHONPATH}"

_rb_project_root() {
  if [[ -n "${DIDIO_PROJECT_ROOT:-}" ]]; then echo "$DIDIO_PROJECT_ROOT"
  elif [[ -n "${PROJECT_ROOT:-}" ]]; then echo "$PROJECT_ROOT"
  else echo "$PWD"; fi
}

_rb_native_path() {
  if command -v cygpath &>/dev/null; then cygpath -m "$1"; else echo "$1"; fi
}

_rb_now_iso() { date -u +"%Y-%m-%dT%H:%M:%SZ"; }
_rb_timestamp_id() { date -u +"%Y%m%d-%H%M%S"; }

# Scanner result variables
_RB_SAVEPOINTS_STATUS="ok";   _RB_SAVEPOINTS_FINDINGS="[]"
_RB_STALE_STATUS="ok";        _RB_STALE_FINDINGS="[]"
_RB_CANDIDATES_STATUS="ok";   _RB_CANDIDATES_FINDINGS="[]"

# ---------------------------------------------------------------------------
# Config reader
# ---------------------------------------------------------------------------
_rb_read_config() {
  local key="$1"
  local default="$2"
  local root; root="$(_rb_project_root)"
  local config="$root/didio.config.json"
  local config_py; config_py="$(_rb_native_path "$config")"

  if [[ ! -f "$config" ]]; then
    echo "$default"
    return 0
  fi

  python3 -c "
import json, sys
try:
    with open(sys.argv[1], 'r') as f:
        d = json.load(f)
    rb = d.get('rollback', {})
    keys = sys.argv[2].split('.')
    val = rb
    for k in keys:
        val = val.get(k, None) if isinstance(val, dict) else None
        if val is None: break
    if val is None:
        print(sys.argv[3])
    elif isinstance(val, bool):
        print(str(val).lower())
    else:
        print(val)
except Exception:
    print(sys.argv[3])
" "$config_py" "$key" "$default" 2>/dev/null || echo "$default"
}

# ---------------------------------------------------------------------------
# Core: Create savepoint
# ---------------------------------------------------------------------------
rollback_create_savepoint() {
  local feature="${1:?rollback_create_savepoint requires a feature ID (e.g. F98)}"
  local root; root="$(_rb_project_root)"
  local ts; ts="$(_rb_timestamp_id)"
  local tag="didio-savepoint-${feature}-${ts}"

  cd "$root" || { echo "ERROR: cannot cd to $root" >&2; return 1; }

  # Verify we're in a git repo
  if ! git rev-parse --git-dir &>/dev/null; then
    echo "ERROR: not a git repository" >&2
    return 1
  fi

  git tag "$tag" HEAD 2>/dev/null || {
    echo "ERROR: failed to create tag $tag" >&2
    return 1
  }

  echo "$tag"
}

# ---------------------------------------------------------------------------
# Core: Preview rollback
# ---------------------------------------------------------------------------
rollback_preview() {
  local feature="${1:?rollback_preview requires a feature ID (e.g. F98)}"
  local root; root="$(_rb_project_root)"

  cd "$root" || { echo "ERROR: cannot cd to $root" >&2; return 1; }

  if ! git rev-parse --git-dir &>/dev/null; then
    echo "ERROR: not a git repository" >&2
    return 1
  fi

  # Find the most recent savepoint for this feature
  local tag
  tag="$(git tag -l "didio-savepoint-${feature}-*" --sort=-version:refname 2>/dev/null | head -1)"

  if [[ -z "$tag" ]]; then
    echo "ERROR: no savepoint found for feature $feature" >&2
    return 1
  fi

  echo "Savepoint: $tag"
  echo "Current HEAD: $(git rev-parse --short HEAD)"
  echo "Savepoint commit: $(git rev-parse --short "$tag")"
  echo ""

  local commits_ahead
  commits_ahead="$(git rev-list "${tag}..HEAD" --count 2>/dev/null || echo 0)"
  echo "Commits to revert: $commits_ahead"
  echo ""

  if [[ "$commits_ahead" -eq 0 ]]; then
    echo "HEAD is at savepoint — nothing to revert."
    return 0
  fi

  echo "--- Commits since savepoint ---"
  git log --oneline "${tag}..HEAD" 2>/dev/null
  echo ""
  echo "--- Diff summary ---"
  git diff --stat "$tag" HEAD 2>/dev/null
}

# ---------------------------------------------------------------------------
# Core: Execute rollback (requires --confirm)
# ---------------------------------------------------------------------------
rollback_execute() {
  local feature="${1:?rollback_execute requires a feature ID (e.g. F98)}"
  shift || true

  # Check for --confirm flag
  local confirmed=0
  for arg in "$@"; do
    [[ "$arg" == "--confirm" ]] && confirmed=1
  done

  # Also check require_confirmation config
  local require_confirm
  require_confirm="$(_rb_read_config "require_confirmation" "true")"

  if [[ "$require_confirm" == "true" && "$confirmed" -ne 1 ]]; then
    echo "ERROR: rollback requires --confirm flag for safety." >&2
    echo "Usage: rollback_execute <FXX> --confirm" >&2
    echo "" >&2
    echo "This will revert all commits between the savepoint and HEAD." >&2
    echo "Use 'rollback_preview <FXX>' first to see what will be reverted." >&2
    return 1
  fi

  local root; root="$(_rb_project_root)"
  cd "$root" || { echo "ERROR: cannot cd to $root" >&2; return 1; }

  if ! git rev-parse --git-dir &>/dev/null; then
    echo "ERROR: not a git repository" >&2
    return 1
  fi

  # Find the most recent savepoint for this feature
  local tag
  tag="$(git tag -l "didio-savepoint-${feature}-*" --sort=-version:refname 2>/dev/null | head -1)"

  if [[ -z "$tag" ]]; then
    echo "ERROR: no savepoint found for feature $feature" >&2
    return 1
  fi

  local commits_ahead
  commits_ahead="$(git rev-list "${tag}..HEAD" --count 2>/dev/null || echo 0)"

  if [[ "$commits_ahead" -eq 0 ]]; then
    echo "HEAD is at savepoint $tag — nothing to revert."
    return 0
  fi

  echo "Reverting $commits_ahead commit(s) back to savepoint $tag..."

  # Use git revert (safe — creates new commit, no history destruction)
  # Revert commits in reverse order (newest first)
  if git revert --no-edit HEAD~"${commits_ahead}"..HEAD 2>/dev/null; then
    echo "Rollback complete. Reverted to state at $tag."
    echo "New revert commit(s) created (safe — original history preserved)."
  else
    # If revert fails (conflicts), abort
    git revert --abort 2>/dev/null || true
    echo "ERROR: rollback failed due to conflicts. Original state preserved." >&2
    return 1
  fi
}

# ---------------------------------------------------------------------------
# Core: Verify after rollback
# ---------------------------------------------------------------------------
rollback_verify() {
  local feature="${1:?rollback_verify requires a feature ID (e.g. F98)}"
  local root; root="$(_rb_project_root)"
  local test_file="$root/tests/${feature}-*.sh"

  # Find matching test files
  local tests
  tests="$(ls $test_file 2>/dev/null || true)"

  if [[ -z "$tests" ]]; then
    echo "No test files found for $feature — verification skipped."
    echo '{"ok":true,"skipped":true,"reason":"no tests found"}'
    return 0
  fi

  local pass=0 fail=0
  for t in $tests; do
    echo "Running: $t"
    if bash "$t" 2>/dev/null; then
      pass=$((pass + 1))
    else
      fail=$((fail + 1))
    fi
  done

  if [[ $fail -eq 0 ]]; then
    echo '{"ok":true,"tests_passed":'"$pass"',"tests_failed":0}'
  else
    echo '{"ok":false,"tests_passed":'"$pass"',"tests_failed":'"$fail"'}'
    return 1
  fi
}

# ---------------------------------------------------------------------------
# Core: List savepoints
# ---------------------------------------------------------------------------
rollback_list() {
  local root; root="$(_rb_project_root)"
  local root_py; root_py="$(_rb_native_path "$root")"

  cd "$root" || { echo "[]"; return 0; }

  if ! git rev-parse --git-dir &>/dev/null; then
    echo "[]"
    return 0
  fi

  python3 -c "
import subprocess, json, re, sys

result = subprocess.run(
    ['git', 'tag', '-l', 'didio-savepoint-*', '--sort=-version:refname'],
    capture_output=True, text=True, cwd=sys.argv[1]
)
tags = [t.strip() for t in result.stdout.strip().split('\n') if t.strip()]

savepoints = []
for tag in tags:
    m = re.match(r'didio-savepoint-(F\d+)-(\d{8}-\d{6})', tag)
    if not m:
        continue
    feature = m.group(1)
    ts_raw = m.group(2)
    created_at = f'{ts_raw[:4]}-{ts_raw[4:6]}-{ts_raw[6:8]}T{ts_raw[9:11]}:{ts_raw[11:13]}:{ts_raw[13:15]}Z'

    # Count commits ahead
    count_result = subprocess.run(
        ['git', 'rev-list', f'{tag}..HEAD', '--count'],
        capture_output=True, text=True, cwd=sys.argv[1]
    )
    commits_ahead = int(count_result.stdout.strip()) if count_result.returncode == 0 else 0

    savepoints.append({
        'tag': tag,
        'feature': feature,
        'created_at': created_at,
        'commits_ahead': commits_ahead
    })

print(json.dumps(savepoints, indent=2))
" "$root_py" 2>/dev/null || echo "[]"
}

# ---------------------------------------------------------------------------
# Core: Cleanup old savepoints
# ---------------------------------------------------------------------------
rollback_cleanup() {
  local root; root="$(_rb_project_root)"
  local older_than_days
  older_than_days="$(_rb_read_config "stale_days" "30")"

  # Parse --older-than-days N
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --older-than-days) older_than_days="${2:-30}"; shift 2 ;;
      *) shift ;;
    esac
  done

  cd "$root" || { echo "ERROR: cannot cd to $root" >&2; return 1; }

  if ! git rev-parse --git-dir &>/dev/null; then
    echo "ERROR: not a git repository" >&2
    return 1
  fi

  local root_py; root_py="$(_rb_native_path "$root")"
  python3 -c "
import subprocess, re, sys
from datetime import datetime, timezone, timedelta

older_than_days = int(sys.argv[2])
now = datetime.now(timezone.utc)
threshold = now - timedelta(days=older_than_days)

result = subprocess.run(
    ['git', 'tag', '-l', 'didio-savepoint-*'],
    capture_output=True, text=True, cwd=sys.argv[1]
)
tags = [t.strip() for t in result.stdout.strip().split('\n') if t.strip()]

removed = 0
for tag in tags:
    m = re.match(r'didio-savepoint-(F\d+)-(\d{8}-\d{6})', tag)
    if not m:
        continue
    ts_raw = m.group(2)
    try:
        created = datetime(
            int(ts_raw[:4]), int(ts_raw[4:6]), int(ts_raw[6:8]),
            int(ts_raw[9:11]), int(ts_raw[11:13]), int(ts_raw[13:15]),
            tzinfo=timezone.utc
        )
    except Exception:
        continue

    if created < threshold:
        subprocess.run(
            ['git', 'tag', '-d', tag],
            capture_output=True, text=True, cwd=sys.argv[1]
        )
        removed += 1

print(f'Removed {removed} stale savepoint(s) older than {older_than_days} days.')
" "$root_py" "$older_than_days" 2>/dev/null || echo "No savepoints to clean."
}

# ---------------------------------------------------------------------------
# Scanner: Savepoints inventory
# ---------------------------------------------------------------------------
_rollback_scan_savepoints() {
  local root; root="$(_rb_project_root)"
  local root_py; root_py="$(_rb_native_path "$root")"

  cd "$root" 2>/dev/null || { _RB_SAVEPOINTS_STATUS="ok"; _RB_SAVEPOINTS_FINDINGS="[]"; return 0; }

  if ! git rev-parse --git-dir &>/dev/null; then
    _RB_SAVEPOINTS_STATUS="ok"
    _RB_SAVEPOINTS_FINDINGS="[]"
    return 0
  fi

  local result
  result="$(python3 -c "
import subprocess, json, re, sys
from datetime import datetime, timezone

result = subprocess.run(
    ['git', 'tag', '-l', 'didio-savepoint-*', '--sort=-version:refname'],
    capture_output=True, text=True, cwd=sys.argv[1]
)
tags = [t.strip() for t in result.stdout.strip().split('\n') if t.strip()]

findings = []
count = len(tags)
oldest = None
newest = None

for tag in tags:
    m = re.match(r'didio-savepoint-(F\d+)-(\d{8}-\d{6})', tag)
    if not m:
        continue
    ts_raw = m.group(2)
    try:
        created = datetime(
            int(ts_raw[:4]), int(ts_raw[4:6]), int(ts_raw[6:8]),
            int(ts_raw[9:11]), int(ts_raw[11:13]), int(ts_raw[13:15]),
            tzinfo=timezone.utc
        )
        if oldest is None or created < oldest:
            oldest = created
        if newest is None or created > newest:
            newest = created
    except Exception:
        pass

findings.append({
    'type': 'savepoints_inventory',
    'detail': f'{count} savepoint(s) found',
    'severity': 'info',
    'count': count,
    'oldest': oldest.strftime('%Y-%m-%dT%H:%M:%SZ') if oldest else None,
    'newest': newest.strftime('%Y-%m-%dT%H:%M:%SZ') if newest else None
})

max_savepoints = 50
try:
    import os
    config_path = os.path.join(sys.argv[1], 'didio.config.json')
    if os.path.isfile(config_path):
        with open(config_path) as f:
            d = json.load(f)
        max_savepoints = d.get('rollback', {}).get('max_savepoints', 50)
except Exception:
    pass

if count > max_savepoints:
    findings.append({
        'type': 'savepoints_over_limit',
        'detail': f'{count} savepoints exceed max_savepoints={max_savepoints}',
        'severity': 'warning',
        'count': count,
        'max': max_savepoints
    })

worst = 'ok'
for f in findings:
    if f.get('severity') == 'warning': worst = 'warning'
    if f.get('severity') == 'critical': worst = 'critical'; break
print(json.dumps({'status': worst, 'findings': findings}))
" "$root_py" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _RB_SAVEPOINTS_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _RB_SAVEPOINTS_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Scanner: Stale savepoints
# ---------------------------------------------------------------------------
_rollback_scan_stale() {
  local root; root="$(_rb_project_root)"
  local root_py; root_py="$(_rb_native_path "$root")"
  local stale_days
  stale_days="$(_rb_read_config "stale_days" "30")"

  cd "$root" 2>/dev/null || { _RB_STALE_STATUS="ok"; _RB_STALE_FINDINGS="[]"; return 0; }

  if ! git rev-parse --git-dir &>/dev/null; then
    _RB_STALE_STATUS="ok"
    _RB_STALE_FINDINGS="[]"
    return 0
  fi

  local result
  result="$(python3 -c "
import subprocess, json, re, sys
from datetime import datetime, timezone, timedelta

stale_days = int(sys.argv[2])
now = datetime.now(timezone.utc)
threshold = now - timedelta(days=stale_days)

result = subprocess.run(
    ['git', 'tag', '-l', 'didio-savepoint-*'],
    capture_output=True, text=True, cwd=sys.argv[1]
)
tags = [t.strip() for t in result.stdout.strip().split('\n') if t.strip()]

findings = []
stale_count = 0
for tag in tags:
    m = re.match(r'didio-savepoint-(F\d+)-(\d{8}-\d{6})', tag)
    if not m:
        continue
    feature = m.group(1)
    ts_raw = m.group(2)
    try:
        created = datetime(
            int(ts_raw[:4]), int(ts_raw[4:6]), int(ts_raw[6:8]),
            int(ts_raw[9:11]), int(ts_raw[11:13]), int(ts_raw[13:15]),
            tzinfo=timezone.utc
        )
    except Exception:
        continue

    if created < threshold:
        days_old = (now - created).days
        findings.append({
            'type': 'stale_savepoint',
            'detail': f'Savepoint {tag} is {days_old} days old (threshold: {stale_days}d)',
            'severity': 'warning',
            'tag': tag,
            'feature': feature,
            'days_old': days_old
        })
        stale_count += 1

if stale_count > 0:
    findings.insert(0, {
        'type': 'stale_savepoints_summary',
        'detail': f'{stale_count} savepoint(s) older than {stale_days} days',
        'severity': 'warning',
        'count': stale_count
    })

worst = 'ok'
for f in findings:
    if f.get('severity') == 'warning': worst = 'warning'
    if f.get('severity') == 'critical': worst = 'critical'; break
print(json.dumps({'status': worst, 'findings': findings}))
" "$root_py" "$stale_days" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _RB_STALE_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _RB_STALE_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Scanner: Candidates (failed features eligible for rollback)
# ---------------------------------------------------------------------------
_rollback_scan_candidates() {
  local root; root="$(_rb_project_root)"
  local root_py; root_py="$(_rb_native_path "$root")"
  local state_dir="$root/logs/agents"
  local state_dir_py; state_dir_py="$(_rb_native_path "$state_dir")"

  cd "$root" 2>/dev/null || { _RB_CANDIDATES_STATUS="ok"; _RB_CANDIDATES_FINDINGS="[]"; return 0; }

  local result
  result="$(python3 -c "
import subprocess, json, glob, re, sys, os

state_dir = sys.argv[1]
root = sys.argv[2]

findings = []

# Check which features have savepoints
in_git = True
try:
    sp_result = subprocess.run(
        ['git', 'tag', '-l', 'didio-savepoint-*'],
        capture_output=True, text=True, cwd=root
    )
    savepoint_features = set()
    for tag in sp_result.stdout.strip().split('\n'):
        m = re.match(r'didio-savepoint-(F\d+)-', tag.strip())
        if m:
            savepoint_features.add(m.group(1))
except Exception:
    in_git = False
    savepoint_features = set()

# Scan pipeline state files for failed features
for f in sorted(glob.glob(os.path.join(state_dir, 'pipeline-*.state.json'))):
    try:
        with open(f, 'r') as fh:
            d = json.load(fh)
    except Exception:
        continue

    feature = d.get('feature', '')
    status = d.get('status', '')
    exit_code = d.get('exit_code')

    # Only failed features are candidates
    if status != 'failed' and (exit_code is None or exit_code == 0):
        continue

    has_savepoint = feature in savepoint_features
    findings.append({
        'type': 'rollback_candidate',
        'feature': feature,
        'detail': f'Feature {feature} failed (exit_code={exit_code}), savepoint={\"yes\" if has_savepoint else \"no\"}',
        'severity': 'warning' if has_savepoint else 'info',
        'has_savepoint': has_savepoint,
        'file': os.path.relpath(f, root)
    })

worst = 'ok'
for f in findings:
    if f.get('severity') == 'warning': worst = 'warning'
    if f.get('severity') == 'critical': worst = 'critical'; break
print(json.dumps({'status': worst, 'findings': findings}))
" "$state_dir_py" "$root_py" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _RB_CANDIDATES_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _RB_CANDIDATES_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Scan all + report
# ---------------------------------------------------------------------------
rollback_scan_all() {
  _rollback_scan_savepoints
  _rollback_scan_stale
  _rollback_scan_candidates

  local worst="ok"
  for s in "$_RB_SAVEPOINTS_STATUS" "$_RB_STALE_STATUS" "$_RB_CANDIDATES_STATUS"; do
    case "$s" in
      critical) worst="critical"; break ;;
      warning)  worst="warning" ;;
    esac
  done

  python3 -c "
import json, sys
from datetime import datetime, timezone

now = datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')
sp_f = json.loads(sys.argv[1])
st_f = json.loads(sys.argv[2])
ca_f = json.loads(sys.argv[3])
overall = sys.argv[4]

all_f = sp_f + st_f + ca_f
report = {
    'agent': 'rollback-engine',
    'timestamp': now,
    'scanners': {
        'savepoints': {'status': sys.argv[5], 'findings': sp_f},
        'stale': {'status': sys.argv[6], 'findings': st_f},
        'candidates': {'status': sys.argv[7], 'findings': ca_f}
    },
    'overall_status': overall,
    'summary': {
        'total_findings': len(all_f),
        'warnings': sum(1 for f in all_f if f.get('severity') == 'warning'),
        'critical': sum(1 for f in all_f if f.get('severity') == 'critical')
    }
}
print(json.dumps(report, indent=2))
" "$_RB_SAVEPOINTS_FINDINGS" "$_RB_STALE_FINDINGS" "$_RB_CANDIDATES_FINDINGS" \
  "$worst" "$_RB_SAVEPOINTS_STATUS" "$_RB_STALE_STATUS" "$_RB_CANDIDATES_STATUS"
}
