#!/usr/bin/env bash
# didio-pipeline-cleanup.sh -- Detect and clean up stale pipeline states
#
# Usage:
#   didio pipeline-cleanup              Dry-run: list stale pipelines
#   didio pipeline-cleanup --force      Transition stale pipelines to failed
#   didio pipeline-cleanup --help       Show this help
#
set -euo pipefail

DIDIO_HOME="${DIDIO_HOME:-$HOME/.claude-didio-config}"

# Source config lib (project-local first, then global)
PROJECT_ROOT="${PROJECT_ROOT:-$(pwd)}"
if [[ -f "$PROJECT_ROOT/bin/didio-config-lib.sh" ]]; then
  # shellcheck disable=SC1090
  source "$PROJECT_ROOT/bin/didio-config-lib.sh"
else
  # shellcheck disable=SC1090
  source "$DIDIO_HOME/bin/didio-config-lib.sh"
fi

STATE_DIR="$PROJECT_ROOT/logs/agents"
STALE_TIMEOUT="$(didio_read_config_path 'pipeline.stale_timeout_minutes' '30')"

# ── Help ──────────────────────────────────────────────────────────────
if [[ "${1:-}" == "--help" || "${1:-}" == "-h" ]]; then
  cat <<'EOF'
Usage:
  didio pipeline-cleanup              List stale pipelines (dry-run)
  didio pipeline-cleanup --force      Transition stale pipelines to failed
  didio pipeline-cleanup --help       Show this help

A pipeline is considered stale when:
  - status is "running"
  - updated_at is older than pipeline.stale_timeout_minutes (default: 30)

Dry-run (default) lists stale pipelines without modifying them.
--force sets each stale pipeline's status to "failed" with error "stale_timeout".
EOF
  exit 0
fi

# ── Parse flags ───────────────────────────────────────────────────────
FORCE=0
for arg in "$@"; do
  case "$arg" in
    --force) FORCE=1 ;;
    *)
      echo "didio-pipeline-cleanup: unknown flag: $arg" >&2
      echo "Try: didio pipeline-cleanup --help" >&2
      exit 1
      ;;
  esac
done

# ── Helper: check if a state file is stale ────────────────────────────
is_stale() {
  local state_file="$1"
  python3 - "$state_file" "$STALE_TIMEOUT" <<'PY'
import datetime, json, sys, os, re
fpath = sys.argv[1]
threshold = int(sys.argv[2])
if not os.path.exists(fpath) and fpath.startswith('/'):
    m = re.match(r'^/([a-zA-Z])/(.*)', fpath)
    if m: fpath = m.group(1).upper() + ':/' + m.group(2)
try:
    with open(fpath) as f:
        state = json.load(f)
except Exception:
    sys.exit(1)
if state.get('status') != 'running':
    sys.exit(1)
updated = state.get('updated_at', '')
if not updated:
    sys.exit(1)
now = datetime.datetime.now(datetime.timezone.utc)
upd = datetime.datetime.fromisoformat(updated.replace('Z', '+00:00'))
age_minutes = (now - upd).total_seconds() / 60
sys.exit(0 if age_minutes > threshold else 1)
PY
}

# Get age of updated_at in minutes.
get_age_minutes() {
  local state_file="$1"
  python3 - "$state_file" <<'PY' 2>/dev/null || echo "?"
import datetime, json, sys, os, re
fpath = sys.argv[1]
if not os.path.exists(fpath) and fpath.startswith('/'):
    m = re.match(r'^/([a-zA-Z])/(.*)', fpath)
    if m: fpath = m.group(1).upper() + ':/' + m.group(2)
try:
    with open(fpath) as f:
        state = json.load(f)
    updated = state.get('updated_at', '')
    now = datetime.datetime.now(datetime.timezone.utc)
    upd = datetime.datetime.fromisoformat(updated.replace('Z', '+00:00'))
    print(int((now - upd).total_seconds() / 60))
except Exception:
    print('?')
PY
}

# Force-cleanup a stale state file: set status=failed, error=stale_timeout
cleanup_state() {
  local state_file="$1"
  python3 - "$state_file" <<'PY'
import json, datetime, sys, os, re
fpath = sys.argv[1]
if not os.path.exists(fpath) and fpath.startswith('/'):
    m = re.match(r'^/([a-zA-Z])/(.*)', fpath)
    if m: fpath = m.group(1).upper() + ':/' + m.group(2)
with open(fpath) as f:
    d = json.load(f)
d['status'] = 'failed'
d['error'] = 'stale_timeout'
d['exit_code'] = 1
d['updated_at'] = datetime.datetime.now(datetime.timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')
with open(fpath, 'w') as f:
    json.dump(d, f, indent=2)
    f.write('\n')
PY
}

# ── Main ──────────────────────────────────────────────────────────────

# Find all pipeline state files
state_files=()
if [[ -d "$STATE_DIR" ]]; then
  while IFS= read -r f; do
    [[ -n "$f" ]] && state_files+=("$f")
  done < <(find "$STATE_DIR" -maxdepth 1 -name "pipeline-*.state.json" 2>/dev/null | sort)
fi

if [[ ${#state_files[@]} -eq 0 ]]; then
  echo "No pipeline state files found"
  exit 0
fi

stale_count=0

for state_file in "${state_files[@]}"; do
  if ! is_stale "$state_file"; then
    continue
  fi

  # Extract feature id from filename: pipeline-FXX.state.json -> FXX
  local_basename="$(basename "$state_file")"
  feature="${local_basename#pipeline-}"
  feature="${feature%.state.json}"

  age="$(get_age_minutes "$state_file")"

  if [[ "$FORCE" -eq 1 ]]; then
    cleanup_state "$state_file"
    echo "[cleanup] $feature: running -> failed (stale_timeout, was running for ${age}m)"
  else
    echo "[dry-run] STALE: $feature (running for ${age}m, threshold ${STALE_TIMEOUT}m)"
  fi

  stale_count=$((stale_count + 1))
done

if [[ $stale_count -eq 0 ]]; then
  echo "No stale pipelines found"
else
  if [[ "$FORCE" -eq 1 ]]; then
    echo "Cleaned up $stale_count stale pipeline(s)"
  else
    echo "Found $stale_count stale pipeline(s) (use --force to clean up)"
  fi
fi
