#!/usr/bin/env bash
# didio-run-wave.sh — run all tasks of a given Wave in parallel.
#
# Usage:
#   didio-run-wave.sh <feature-id> <wave-number> [role]
#   didio-run-wave.sh --resume <feature-id>
#
# Reads tasks/features/<feature>-*/<feature>-README.md and finds the line:
#   Wave <N>: <task-id>, <task-id>, ...
# Then for each task-id spawns a didio-spawn-agent in background. Waits for
# all to finish, exits non-zero if any failed.
#
# Role defaults to 'developer' (the typical case for Waves). For Wave 0
# (setup/permissions) the orchestrator usually calls this with role=architect
# or skips and runs a single architect pass beforehand.

set -euo pipefail

# Normalize DIDIO_HOME once up front so every later bare "$DIDIO_HOME"
# reference is safe under `set -u`. Without this, running `didio run-wave`
# with DIDIO_HOME unexported (e.g. a fresh shell or CI) crashed with
# "DIDIO_HOME: unbound variable" at the post-Wave summary spawn. Supersedes
# the obsolete per-line fix in 333ae5c (that line was removed by the F01
# refactor, which reintroduced bare refs elsewhere).
DIDIO_HOME="${DIDIO_HOME:-$HOME/.claude-didio-config}"

# --resume short-circuit: delegate to resume-pending and exec away
if [[ "${1:-}" = "--resume" ]]; then
  FEATURE_TO_RESUME="${2:?--resume requires a feature id}"
  exec "${DIDIO_HOME:-$HOME/.claude-didio-config}/bin/didio-resume-pending.sh" --feature "$FEATURE_TO_RESUME"
fi

FEATURE="${1:?feature-id required (e.g. F01)}"
WAVE="${2:?wave-number required (e.g. 1)}"
ROLE="${3:-developer}"

PROJECT_ROOT="$(pwd)"

# Load config lib early so didio_find_feature_dir is available
source "${DIDIO_HOME:-$HOME/.claude-didio-config}/bin/didio-config-lib.sh"

# Load rate-limit lib for pending job persistence (F22)
# shellcheck disable=SC1090
source "${DIDIO_HOME:-$HOME/.claude-didio-config}/bin/didio-rate-limit-lib.sh"

# F30-T10 — source flags lib for raising blocked flags on wave failure
FLAGS_LIB="${DIDIO_HOME}/bin/didio-flags-lib.sh"
if [[ -f "$PROJECT_ROOT/bin/didio-flags-lib.sh" ]]; then
  FLAGS_LIB="$PROJECT_ROOT/bin/didio-flags-lib.sh"
fi
if [[ -f "$FLAGS_LIB" ]]; then
  # shellcheck disable=SC1090
  source "$FLAGS_LIB"
fi

FEATURE_DIR=$(didio_find_feature_dir "$FEATURE") || {
  echo "[didio-run-wave] feature directory not found: tasks/features/${FEATURE}-*" >&2
  exit 2
}

README="$FEATURE_DIR/${FEATURE}-README.md"
if [[ ! -f "$README" ]]; then
  echo "[didio-run-wave] feature README not found: $README" >&2
  exit 2
fi

# Extract tasks for the given wave. Expected lines in the README:
#   - **Wave 0**: F01-T01, F01-T02
#   - **Wave 1**: F01-T03, F01-T04, F01-T05
WAVE_LINE=$(grep -iE "wave[[:space:]]*${WAVE}[^0-9]" "$README" | head -n1 || true)
if [[ -z "$WAVE_LINE" ]]; then
  echo "[didio-run-wave] no tasks found for Wave $WAVE in $README" >&2
  exit 2
fi

# Pull out FXX-TYY tokens from the line
TASK_IDS=$(echo "$WAVE_LINE" | grep -oE "${FEATURE}-T[0-9]+" | sort -u)
if [[ -z "$TASK_IDS" ]]; then
  echo "[didio-run-wave] Wave $WAVE line parsed but no task ids matched pattern ${FEATURE}-TYY" >&2
  echo "[didio-run-wave] line was: $WAVE_LINE" >&2
  exit 2
fi

# Load config lib for parallelism and turbo settings (already sourced above)
MAX_PARALLEL=$(didio_max_parallel)

# F112-T06 — Adaptive max_parallel: auto-detect system capacity when set to 0
ADAPTIVE_PARALLEL="true"
if declare -F didio_read_config_path >/dev/null 2>&1; then
  ADAPTIVE_PARALLEL="$(didio_read_config_path pipeline.adaptive_parallel true 2>/dev/null || echo "true")"
fi

if [[ "$MAX_PARALLEL" -eq 0 && "$ADAPTIVE_PARALLEL" == "true" ]]; then
  # Detect CPU cores (portable: Linux, macOS, MINGW/Windows)
  _CORES=0
  if command -v nproc >/dev/null 2>&1; then
    _CORES=$(nproc 2>/dev/null || echo 0)
  elif command -v sysctl >/dev/null 2>&1; then
    _CORES=$(sysctl -n hw.ncpu 2>/dev/null || echo 0)
  elif [[ -n "${NUMBER_OF_PROCESSORS:-}" ]]; then
    _CORES="$NUMBER_OF_PROCESSORS"
  fi

  if [[ "$_CORES" -gt 0 ]]; then
    # Leave 1 core for OS, cap at 8 to prevent API rate-limit storms
    _AUTO_PARALLEL=$(( _CORES > 1 ? _CORES - 1 : 1 ))
    (( _AUTO_PARALLEL > 8 )) && _AUTO_PARALLEL=8
    MAX_PARALLEL=$_AUTO_PARALLEL
    echo "[didio-run-wave] adaptive parallel: cores=$_CORES -> max_parallel=$MAX_PARALLEL (cap=8)" >&2
  else
    # Fallback: conservative default
    MAX_PARALLEL=4
    echo "[didio-run-wave] adaptive parallel: cores unknown -> max_parallel=4 (fallback)" >&2
  fi
fi

MAX_PARALLEL_LABEL=$([[ "$MAX_PARALLEL" -eq 0 ]] && echo "ilimitado" || echo "$MAX_PARALLEL")

echo "[didio-run-wave] feature=$FEATURE wave=$WAVE role=$ROLE max_parallel=$MAX_PARALLEL_LABEL tasks=$(echo $TASK_IDS | tr '\n' ' ')" >&2

# Preflight (F01-T13): abort before spawning if the role's configured
# provider CLI is missing/unauthed. Scoped to $ROLE only, so Claude-only
# projects are never blocked by an unused codex config.
PROVIDERS_SH="${DIDIO_HOME:-$HOME/.claude-didio-config}/bin/didio-providers.sh"
if [[ -x "$PROVIDERS_SH" ]]; then
  if ! "$PROVIDERS_SH" validate-roles "$ROLE" >&2; then
    echo "[didio-run-wave] preflight failed: aborting Wave $WAVE without spawning" >&2
    exit 1
  fi
fi

PROGRESS_LIB="${DIDIO_HOME:-$HOME/.claude-didio-config}/bin/didio-progress-lib.sh"
if [[ -f "$PROGRESS_LIB" ]]; then
  # shellcheck disable=SC1090
  source "$PROGRESS_LIB"
  didio_feature_progress "$FEATURE" >&2 || true
fi

# F112-T04 — Wave 0 auto-parallelism: detect file overlap between tasks
_detect_file_overlap() {
  local feature_dir="$1"
  shift
  local task_ids=("$@")
  local all_files=()

  for tid in "${task_ids[@]}"; do
    local tf="$feature_dir/${tid}.md"
    [[ -f "$tf" ]] || continue
    # Extract "Key files:" section — grep lines starting with "- " after "Key files:"
    local in_section=0
    while IFS= read -r line; do
      if [[ "$line" =~ ^[#*]*[[:space:]]*Key[[:space:]]+files ]]; then
        in_section=1; continue
      fi
      if [[ $in_section -eq 1 ]]; then
        [[ "$line" =~ ^[[:space:]]*$ ]] && break  # empty line ends section
        [[ "$line" =~ ^# ]] && break  # new header ends section
        # Extract file path (after "- " or "* ")
        local fpath
        fpath=$(echo "$line" | sed -E 's/^[[:space:]]*[-*][[:space:]]*//' | sed 's/[[:space:]].*//' | sed 's/`//g')
        [[ -n "$fpath" ]] && all_files+=("$tid:$fpath")
      fi
    done < "$tf"
  done

  # Check for duplicates (same file in different tasks)
  local seen=()
  for entry in "${all_files[@]}"; do
    local tid="${entry%%:*}"
    local fp="${entry#*:}"
    for prev in "${seen[@]+"${seen[@]}"}"; do
      local prev_tid="${prev%%:*}"
      local prev_fp="${prev#*:}"
      if [[ "$fp" == "$prev_fp" && "$tid" != "$prev_tid" ]]; then
        echo "$fp"  # overlap found
        return 0
      fi
    done
    seen+=("$entry")
  done
  return 1  # no overlap
}

# F112-T04 — Wave 0 auto-parallelism: unlock unlimited parallelism when
# Wave 0 tasks touch disjoint files, making pipeline startup 2-3x faster.
WAVE0_AUTO_PARALLEL="false"
WAVE0_PARALLEL="true"
if declare -F didio_read_config_path >/dev/null 2>&1; then
  WAVE0_PARALLEL="$(didio_read_config_path pipeline.wave0_parallel true 2>/dev/null || echo "true")"
fi

if [[ "$WAVE" -eq 0 && "$WAVE0_PARALLEL" == "true" ]]; then
  # Collect task IDs into an array for overlap detection
  _W0_TIDS=()
  for _t in $TASK_IDS; do _W0_TIDS+=("$_t"); done

  _OVERLAP_FILE=""
  _OVERLAP_FILE=$(_detect_file_overlap "$FEATURE_DIR" "${_W0_TIDS[@]}" 2>/dev/null) || true

  if [[ -z "$_OVERLAP_FILE" ]]; then
    WAVE0_AUTO_PARALLEL="true"
    ORIG_MAX_PARALLEL="$MAX_PARALLEL"
    MAX_PARALLEL=0
    echo "[didio-run-wave] Wave 0 auto-parallelism: no file overlap detected, setting max_parallel=unlimited (was $ORIG_MAX_PARALLEL)" >&2
  else
    echo "[didio-run-wave] Wave 0 auto-parallelism: file overlap detected ($_OVERLAP_FILE), keeping max_parallel=$MAX_PARALLEL_LABEL" >&2
  fi
fi

# F112-T04 — timing: capture start time for wave elapsed measurement
_WAVE_START_SECONDS=$SECONDS

SPAWNED=()        # TID:PID pairs — tasks that were actually spawned
FAILED=()         # TID:rc pairs — real (non-rate-limit) failures
RATE_LIMITED=0
RESET_AT_FROM_CHILD=""
RESET_AT_FROM_CHILD_ISO=""
SEMAPHORE_TOTAL_WAITS=0   # F112-T05 — cumulative semaphore wait cycles

for TID in $TASK_IDS; do
  # F23 — removed deferred-spawn path (was gated on RATE_LIMITED==1 here).
  # RATE_LIMITED=1 can never be set during the spawn-loop because
  # RATE_LIMITED is only set by the wait-loop that runs AFTER spawn.
  # See F22 retrospective + ADR-0014. Rate-limit handling now lives
  # entirely inside didio-spawn-agent via --on-rate-limit=schedule
  # plus `didio resume-pending`.

  TASK_FILE="$FEATURE_DIR/${TID}.md"
  if [[ ! -f "$TASK_FILE" ]]; then
    echo "[didio-run-wave] task file missing, skipping: $TASK_FILE" >&2
    FAILED+=("$TID:missing")
    continue
  fi

  # F112-T02 — Wave Context Extractor: for wave > 0, produce focused context
  WAVE_EXTRA_CONTEXT=""
  WAVE_CTX_EXTRACTOR="${DIDIO_HOME}/lib/wave-context-extractor.sh"
  [[ ! -x "$WAVE_CTX_EXTRACTOR" ]] && WAVE_CTX_EXTRACTOR="${PROJECT_ROOT}/lib/wave-context-extractor.sh"
  if [[ "$WAVE" -gt 0 && -x "$WAVE_CTX_EXTRACTOR" ]]; then
    WAVE_CTX_OUT="$FEATURE_DIR/${TID}-wave-${WAVE}-context.md"
    PRIOR_SUMMARY="$FEATURE_DIR/${FEATURE}-wave-$(( WAVE - 1 ))-summary.md"
    PRIOR_ARG=""
    [[ -f "$PRIOR_SUMMARY" ]] && PRIOR_ARG="$PRIOR_SUMMARY"
    if bash "$WAVE_CTX_EXTRACTOR" --output "$WAVE_CTX_OUT" "$TASK_FILE" "$WAVE" $PRIOR_ARG 2>&2; then
      WAVE_EXTRA_CONTEXT=" Focused wave context: $WAVE_CTX_OUT"
    fi
  fi

  # F112-T05 — Exponential backoff semaphore (replaces sleep 1 spinlock)
  if [[ "$MAX_PARALLEL" -gt 0 ]]; then
    _backoff=0.1
    _max_backoff="${DIDIO_SEMAPHORE_MAX_BACKOFF:-5}"
    _waits=0
    while [[ $(jobs -rp | wc -l) -ge $MAX_PARALLEL ]]; do
      # Add jitter: random 0-50% of current backoff
      _jitter=$(python3 -c "import random; print(round(random.random() * $_backoff * 0.5, 3))" 2>/dev/null || echo "0")
      _sleep_time=$(python3 -c "print(round($_backoff + $_jitter, 3))" 2>/dev/null || echo "$_backoff")
      sleep "$_sleep_time"
      # Double backoff, cap at max
      _backoff=$(python3 -c "print(min($_backoff * 2, $_max_backoff))" 2>/dev/null || echo "$_max_backoff")
      _waits=$((_waits + 1))
    done
    # Reset backoff when slot opens
    if [[ $_waits -gt 0 ]]; then
      echo "[didio-run-wave] semaphore: waited $_waits cycles for slot (task=$TID)" >&2
      SEMAPHORE_TOTAL_WAITS=$((SEMAPHORE_TOTAL_WAITS + _waits))
    fi
  fi

  (
    "${DIDIO_HOME:-$HOME/.claude-didio-config}/bin/didio-spawn-agent.sh" "$ROLE" "$FEATURE" "$TASK_FILE" \
      "This task is part of Wave $WAVE. Other tasks in this Wave run concurrently — do not touch their files.${WAVE_EXTRA_CONTEXT}"
  ) &
  SPAWNED+=("$TID:$!")
done

# F112-T05 — log cumulative semaphore waits
if [[ $SEMAPHORE_TOTAL_WAITS -gt 0 ]]; then
  echo "[didio-run-wave] semaphore: total_waits=$SEMAPHORE_TOTAL_WAITS" >&2
fi

# Wait for all spawned children; classify exit=2 as rate-limit, others as real failures
for entry in "${SPAWNED[@]+"${SPAWNED[@]}"}"; do
  TID="${entry%%:*}"
  PID="${entry##*:}"
  set +e
  wait "$PID"
  rc=$?
  set -e
  if [[ $rc -eq 0 ]]; then
    :
  elif [[ $rc -eq 2 ]]; then
    RATE_LIMITED=1
    # Lift reset_at from the most recent pending file written by the rate-limited child.
    # Prefer reset_at_unix (epoch int) so we can pass both ISO and unix forms downstream.
    latest=$(ls -t "$PROJECT_ROOT/logs/agents/_pending/${FEATURE}-"*.json 2>/dev/null | head -n1 || true)
    if [[ -n "$latest" ]]; then
      RESET_AT_FROM_CHILD=$(python3 -c \
        "import json,sys; d=json.load(open(sys.argv[1])); print(d.get('reset_at_unix') or '')" \
        "$latest" 2>/dev/null || true)
      RESET_AT_FROM_CHILD_ISO=$(python3 -c \
        "from datetime import datetime,timezone; import json,sys; d=json.load(open(sys.argv[1])); \
         u=d.get('reset_at_unix'); print(datetime.fromtimestamp(int(u),tz=timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ') if u else d.get('reset_at',''))" \
        "$latest" 2>/dev/null || true)
    fi
  else
    FAILED+=("$TID:$rc")
  fi
done

# F112-T04 — timing: log elapsed seconds for the wave spawn+wait cycle
_WAVE_ELAPSED=$(( SECONDS - _WAVE_START_SECONDS ))
echo "[didio-run-wave] wave0_auto_parallel=$WAVE0_AUTO_PARALLEL wave0_elapsed_seconds=$_WAVE_ELAPSED" >&2

if (( RATE_LIMITED == 1 )); then
  [[ ${#FAILED[@]} -gt 0 ]] && echo "[didio-run-wave] Wave $WAVE also had real failures: ${FAILED[*]}" >&2
  echo "[didio-run-wave] Wave $WAVE rate-limited during execution. Resume with: didio run-wave --resume $FEATURE" >&2
  exit 2
fi

if [[ ${#FAILED[@]} -gt 0 ]]; then
  echo "[didio-run-wave] Wave $WAVE failed: ${FAILED[*]}" >&2
  # F30-T10 — raise a blocked flag for the feature when a wave fails
  if declare -F didio_flag_raise >/dev/null 2>&1; then
    for fail_entry in "${FAILED[@]}"; do
      _FAIL_TID="${fail_entry%%:*}"
      didio_flag_raise "$FEATURE" "blocked" "$_FAIL_TID" "Wave $WAVE task $_FAIL_TID failed (rc=${fail_entry##*:})" >/dev/null 2>&1 || true
    done
  fi
  exit 1
fi

echo "[didio-run-wave] Wave $WAVE completed: $(echo $TASK_IDS | wc -w | tr -d ' ') tasks" >&2

# F30-T10 — resolve any blocked flags for this feature when wave succeeds
if declare -F didio_flag_resolve >/dev/null 2>&1; then
  didio_flag_resolve "$FEATURE" "blocked" >/dev/null 2>&1 || true
fi

# Post-Wave summary (F12) — opt-in via sharding.wave_summary, default true.
# Failure to write the summary is non-blocking — Wave N+1 simply lacks
# carry-forward. Log a warning and continue.
WAVE_SUMMARY_ENABLED="$(didio_read_config_path sharding.wave_summary true 2>/dev/null || echo "true")"
if [[ "$WAVE_SUMMARY_ENABLED" == "true" ]]; then
  SUMMARY_OUT="$FEATURE_DIR/${FEATURE}-wave-${WAVE}-summary.md"
  # Use the feature README as the "task file" pointer — TechLead in
  # wave-summary mode reads README + task files of the wave + git diff,
  # not this file's body. Path just needs to exist + be readable.
  if [[ -x "$DIDIO_HOME/bin/didio-spawn-agent.sh" ]]; then
    echo "[didio-run-wave] post-Wave summary: spawning techlead for Wave $WAVE" >&2
    set +e
    "$DIDIO_HOME/bin/didio-spawn-agent.sh" techlead "$FEATURE" "$README" \
      "MODE=wave-summary FEATURE=$FEATURE WAVE=$WAVE"
    SUMMARY_EXIT=$?
    set -e
    if [[ $SUMMARY_EXIT -ne 0 ]]; then
      echo "[didio-run-wave] WARN: wave-summary spawn exited $SUMMARY_EXIT (non-blocking)" >&2
    elif [[ ! -f "$SUMMARY_OUT" ]]; then
      echo "[didio-run-wave] WARN: techlead returned 0 but summary file absent: $SUMMARY_OUT" >&2
    else
      echo "[didio-run-wave] wave-summary written: $SUMMARY_OUT" >&2
    fi
  else
    echo "[didio-run-wave] WARN: spawn-agent.sh not found, skipping wave-summary" >&2
  fi
fi

if declare -f didio_feature_progress >/dev/null 2>&1; then
  didio_feature_progress "$FEATURE" >&2 || true
fi
