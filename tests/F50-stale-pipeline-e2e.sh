#!/usr/bin/env bash
# F50-stale-pipeline-e2e.sh -- E2E tests for Stale Pipeline Detection + Cleanup
#
# TAP-format output. Tests:
#   1. Config key: pipeline.stale_timeout_minutes exists
#   2. Heartbeat functions exist in run-pipeline.sh
#   3. Heartbeat cleanup trap in run-pipeline.sh
#   4. Status shows STALE for old running pipeline
#   5. Status shows running for fresh running pipeline
#   6. Status does NOT show STALE for completed pipeline (old timestamp)
#   7. Status does NOT show STALE for failed pipeline (old timestamp)
#   8. Cleanup dry-run lists stale without modifying
#   9. Cleanup --force transitions stale to failed
#  10. Cleanup --force does not touch non-stale pipelines
#  11. F13-tea-e2e.sh has trap EXIT
#  12. F15-pre-tool-unit.sh has trap EXIT
#  13. Syntax check: bash -n on all modified/new scripts

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

# Store DIDIO_HOME separately to avoid env-prefix ordering issues.
# In bash env-prefix, `A=x B=$A` resolves B to the NEW A, not the old one.
# So `PROJECT_ROOT=$tmp DIDIO_HOME=$PROJECT_ROOT` would set DIDIO_HOME=$tmp.
DIDIO_HOME_DIR="$PROJECT_ROOT"

PASS=0; FAIL=0; TOTAL=0
tap() {
  TOTAL=$((TOTAL + 1))
  if [[ "$1" == "ok" ]]; then
    PASS=$((PASS + 1))
    echo "ok $TOTAL - $2"
  else
    FAIL=$((FAIL + 1))
    echo "not ok $TOTAL - $2"
  fi
}

# ── Cleanup trap ──────────────────────────────────────────────────────
CLEANUP_DIRS=()
cleanup() { for d in "${CLEANUP_DIRS[@]+"${CLEANUP_DIRS[@]}"}"; do rm -rf "$d" 2>/dev/null; done; }
trap cleanup EXIT

# ── Helper: native path for python3 on MINGW ─────────────────────────
_native_path() { command -v cygpath &>/dev/null && cygpath -m "$1" || echo "$1"; }

# ── Helper: generate ISO timestamp N minutes ago ─────────────────────
minutes_ago() {
  local n="$1"
  python3 -c "
import datetime
now = datetime.datetime.now(datetime.timezone.utc)
past = now - datetime.timedelta(minutes=$n)
print(past.strftime('%Y-%m-%dT%H:%M:%SZ'))
"
}

# ── Helper: create a synthetic state file ─────────────────────────────
create_state() {
  local dir="$1" feature="$2" status="$3" minutes_old="$4"
  local ts
  ts="$(minutes_ago "$minutes_old")"
  local started_ts
  started_ts="$(minutes_ago 120)"
  local fpath="$dir/logs/agents/pipeline-${feature}.state.json"
  mkdir -p "$dir/logs/agents"

  local error_val="null"
  local exit_code_val="null"
  if [[ "$status" == "failed" ]]; then
    exit_code_val="1"
    error_val='"some_error"'
  elif [[ "$status" == "completed" ]]; then
    exit_code_val="0"
  fi

  cat > "$fpath" <<EOF
{
  "feature": "$feature",
  "started_at": "$started_ts",
  "updated_at": "$ts",
  "stage": "waves",
  "stage_detail": "wave 1 of 3",
  "status": "$status",
  "stages_completed": ["handler_gate", "architect"],
  "stages_remaining": ["waves", "techlead", "qa"],
  "current_wave": 1,
  "total_waves": 3,
  "exit_code": $exit_code_val,
  "error": $error_val,
  "paused_at": null,
  "resume_from": null
}
EOF
}

echo "1..13"
echo ""

# ======================================================================
# Test 1: Config key exists
# ======================================================================
config_val="$(python3 -c "
import json, os
p = '$(_native_path "$PROJECT_ROOT/didio.config.json")'
d = json.load(open(p))
print(d.get('pipeline', {}).get('stale_timeout_minutes', 'MISSING'))
" 2>/dev/null || echo "ERROR")"

if [[ "$config_val" == "30" ]]; then
  tap "ok" "config: pipeline.stale_timeout_minutes = 30"
else
  tap "not ok" "config: pipeline.stale_timeout_minutes (got: $config_val)"
fi

# ======================================================================
# Test 2: Heartbeat functions exist in run-pipeline.sh
# ======================================================================
if grep -q 'heartbeat_start' "$PROJECT_ROOT/bin/didio-run-pipeline.sh" && \
   grep -q 'heartbeat_stop' "$PROJECT_ROOT/bin/didio-run-pipeline.sh"; then
  tap "ok" "run-pipeline: heartbeat_start and heartbeat_stop functions exist"
else
  tap "not ok" "run-pipeline: heartbeat functions missing"
fi

# ======================================================================
# Test 3: Heartbeat cleanup trap in run-pipeline.sh
# ======================================================================
if grep -q "trap.*heartbeat_stop" "$PROJECT_ROOT/bin/didio-run-pipeline.sh"; then
  tap "ok" "run-pipeline: trap EXIT includes heartbeat_stop"
else
  tap "not ok" "run-pipeline: trap EXIT missing heartbeat_stop"
fi

# ======================================================================
# Test 4: Status shows STALE for old running pipeline
# ======================================================================
TMP_DIR="$(mktemp -d)"
CLEANUP_DIRS+=("$TMP_DIR")

create_state "$TMP_DIR" "F90" "running" 60

status_out="$(DIDIO_HOME="$DIDIO_HOME_DIR" PROJECT_ROOT="$TMP_DIR" bash "$PROJECT_ROOT/bin/didio-pipeline-status.sh" 2>/dev/null || true)"

if echo "$status_out" | grep -qi 'STALE'; then
  tap "ok" "pipeline-status: shows STALE for old running pipeline (60m > 30m threshold)"
else
  tap "not ok" "pipeline-status: expected STALE for 60m-old running pipeline. Got: $status_out"
fi

# ======================================================================
# Test 5: Status shows running for fresh running pipeline
# ======================================================================
TMP_DIR2="$(mktemp -d)"
CLEANUP_DIRS+=("$TMP_DIR2")

create_state "$TMP_DIR2" "F91" "running" 2

status_out2="$(DIDIO_HOME="$DIDIO_HOME_DIR" PROJECT_ROOT="$TMP_DIR2" bash "$PROJECT_ROOT/bin/didio-pipeline-status.sh" 2>/dev/null || true)"

if echo "$status_out2" | grep -qi 'STALE'; then
  tap "not ok" "pipeline-status: fresh running pipeline falsely shown as STALE"
else
  if echo "$status_out2" | grep -qi 'running'; then
    tap "ok" "pipeline-status: fresh running pipeline shown as running (not STALE)"
  else
    tap "not ok" "pipeline-status: fresh running pipeline did not show running. Got: $status_out2"
  fi
fi

# ======================================================================
# Test 6: Status does NOT show STALE for completed pipeline (old timestamp)
# ======================================================================
TMP_DIR3="$(mktemp -d)"
CLEANUP_DIRS+=("$TMP_DIR3")

create_state "$TMP_DIR3" "F92" "completed" 120

status_out3="$(DIDIO_HOME="$DIDIO_HOME_DIR" PROJECT_ROOT="$TMP_DIR3" bash "$PROJECT_ROOT/bin/didio-pipeline-status.sh" 2>/dev/null || true)"

if echo "$status_out3" | grep -qi 'STALE'; then
  tap "not ok" "pipeline-status: completed pipeline shown as STALE (should not be)"
else
  tap "ok" "pipeline-status: completed pipeline is NOT shown as STALE"
fi

# ======================================================================
# Test 7: Status does NOT show STALE for failed pipeline (old timestamp)
# ======================================================================
TMP_DIR4="$(mktemp -d)"
CLEANUP_DIRS+=("$TMP_DIR4")

create_state "$TMP_DIR4" "F93" "failed" 120

status_out4="$(DIDIO_HOME="$DIDIO_HOME_DIR" PROJECT_ROOT="$TMP_DIR4" bash "$PROJECT_ROOT/bin/didio-pipeline-status.sh" 2>/dev/null || true)"

if echo "$status_out4" | grep -qi 'STALE'; then
  tap "not ok" "pipeline-status: failed pipeline shown as STALE (should not be)"
else
  tap "ok" "pipeline-status: failed pipeline is NOT shown as STALE"
fi

# ======================================================================
# Test 8: Cleanup dry-run lists stale without modifying
# ======================================================================
TMP_DIR5="$(mktemp -d)"
CLEANUP_DIRS+=("$TMP_DIR5")

create_state "$TMP_DIR5" "F94" "running" 60

# Save original content
orig_content="$(cat "$TMP_DIR5/logs/agents/pipeline-F94.state.json")"

cleanup_out="$(DIDIO_HOME="$DIDIO_HOME_DIR" PROJECT_ROOT="$TMP_DIR5" bash "$PROJECT_ROOT/bin/didio-pipeline-cleanup.sh" 2>/dev/null || true)"
after_content="$(cat "$TMP_DIR5/logs/agents/pipeline-F94.state.json")"

if echo "$cleanup_out" | grep -q '\[dry-run\]' && [[ "$orig_content" == "$after_content" ]]; then
  tap "ok" "pipeline-cleanup: dry-run lists stale pipeline without modifying file"
else
  tap "not ok" "pipeline-cleanup: dry-run failed. Output: $cleanup_out"
fi

# ======================================================================
# Test 9: Cleanup --force transitions stale to failed
# ======================================================================
TMP_DIR6="$(mktemp -d)"
CLEANUP_DIRS+=("$TMP_DIR6")

create_state "$TMP_DIR6" "F95" "running" 60

force_out="$(DIDIO_HOME="$DIDIO_HOME_DIR" PROJECT_ROOT="$TMP_DIR6" bash "$PROJECT_ROOT/bin/didio-pipeline-cleanup.sh" --force 2>/dev/null || true)"

native_f95="$(_native_path "$TMP_DIR6/logs/agents/pipeline-F95.state.json")"
new_status="$(python3 -c "import json; d=json.load(open('$native_f95')); print(d.get('status',''))" 2>/dev/null || echo "")"
new_error="$(python3 -c "import json; d=json.load(open('$native_f95')); print(d.get('error',''))" 2>/dev/null || echo "")"

if [[ "$new_status" == "failed" && "$new_error" == "stale_timeout" ]]; then
  tap "ok" "pipeline-cleanup --force: stale pipeline transitioned to failed/stale_timeout"
else
  tap "not ok" "pipeline-cleanup --force: expected status=failed,error=stale_timeout. Got: status=$new_status,error=$new_error"
fi

# ======================================================================
# Test 10: Cleanup --force does not touch non-stale pipelines
# ======================================================================
TMP_DIR7="$(mktemp -d)"
CLEANUP_DIRS+=("$TMP_DIR7")

# Fresh running pipeline (2m old, well within 30m threshold)
create_state "$TMP_DIR7" "F96" "running" 2
# Completed pipeline with old timestamp
create_state "$TMP_DIR7" "F97" "completed" 120

DIDIO_HOME="$DIDIO_HOME_DIR" PROJECT_ROOT="$TMP_DIR7" bash "$PROJECT_ROOT/bin/didio-pipeline-cleanup.sh" --force >/dev/null 2>&1 || true

native_f96="$(_native_path "$TMP_DIR7/logs/agents/pipeline-F96.state.json")"
native_f97="$(_native_path "$TMP_DIR7/logs/agents/pipeline-F97.state.json")"
f96_status="$(python3 -c "import json; d=json.load(open('$native_f96')); print(d.get('status',''))" 2>/dev/null || echo "")"
f97_status="$(python3 -c "import json; d=json.load(open('$native_f97')); print(d.get('status',''))" 2>/dev/null || echo "")"

if [[ "$f96_status" == "running" && "$f97_status" == "completed" ]]; then
  tap "ok" "pipeline-cleanup --force: non-stale pipelines are untouched"
else
  tap "not ok" "pipeline-cleanup --force: non-stale modified. F96=$f96_status (want running), F97=$f97_status (want completed)"
fi

# ======================================================================
# Test 11: F13-tea-e2e.sh has trap EXIT
# ======================================================================
if grep -q 'trap.*EXIT' "$PROJECT_ROOT/tests/F13-tea-e2e.sh"; then
  tap "ok" "F13-tea-e2e.sh: has trap EXIT cleanup"
else
  tap "not ok" "F13-tea-e2e.sh: missing trap EXIT"
fi

# ======================================================================
# Test 12: F15-pre-tool-unit.sh has trap EXIT
# ======================================================================
if grep -q 'trap.*EXIT' "$PROJECT_ROOT/tests/F15-pre-tool-unit.sh"; then
  tap "ok" "F15-pre-tool-unit.sh: has trap EXIT cleanup"
else
  tap "not ok" "F15-pre-tool-unit.sh: missing trap EXIT"
fi

# ======================================================================
# Test 13: Syntax check on all modified/new scripts
# ======================================================================
all_syntax_ok=1
for script in \
  "$PROJECT_ROOT/bin/didio-run-pipeline.sh" \
  "$PROJECT_ROOT/bin/didio-pipeline-status.sh" \
  "$PROJECT_ROOT/bin/didio-pipeline-cleanup.sh" \
  "$PROJECT_ROOT/bin/didio" \
  "$PROJECT_ROOT/tests/F13-tea-e2e.sh" \
  "$PROJECT_ROOT/tests/F15-pre-tool-unit.sh" \
  "$PROJECT_ROOT/tests/F50-stale-pipeline-e2e.sh"; do
  if ! bash -n "$script" 2>/dev/null; then
    echo "# syntax error in: $script" >&2
    all_syntax_ok=0
  fi
done

if [[ "$all_syntax_ok" -eq 1 ]]; then
  tap "ok" "bash -n: all modified/new scripts pass syntax check"
else
  tap "not ok" "bash -n: one or more scripts have syntax errors"
fi

# ======================================================================
# Summary
# ======================================================================
echo ""
echo "TAP: $PASS/$TOTAL passed, $FAIL failed"

if [[ $FAIL -gt 0 ]]; then
  exit 1
fi
exit 0
