#!/usr/bin/env bash
# autonomy-gate.sh — Validate system readiness for autonomous operation
# Usage: autonomy-gate.sh [--verbose]
# Exit: 0=PASS, 1=FAIL, 2=ERROR
set -euo pipefail

VERBOSE=0
for _arg in "$@"; do
  [[ "$_arg" == "--verbose" ]] && VERBOSE=1
done

PROJECT_ROOT="${PROJECT_ROOT:-$(pwd)}"
PASS_COUNT=0
TOTAL_CHECKS=3

_log_verbose() {
  [[ "$VERBOSE" -eq 1 ]] && echo "  [verbose] $*"
  return 0
}

_pad_dots() {
  local label="$1" width=50
  local len=${#label}
  local dots=$(( width - len ))
  [[ $dots -lt 3 ]] && dots=3
  printf '%*s' "$dots" '' | tr ' ' '.'
}

# ---------- Check 1: Test infrastructure (>= 10 test files) ----------
check1_label="Check 1: Test infrastructure"
test_file_count=0
if [[ -d "$PROJECT_ROOT/tests" ]]; then
  test_file_count=$(find "$PROJECT_ROOT/tests" -maxdepth 1 -name 'F*-*.sh' -type f 2>/dev/null | wc -l | tr -d ' ')
fi
_log_verbose "Found $test_file_count test files in tests/"

if [[ "$test_file_count" -ge 10 ]]; then
  check1_status="PASS ($test_file_count test files)"
  PASS_COUNT=$((PASS_COUNT + 1))
else
  check1_status="FAIL (only $test_file_count test files, need >= 10)"
fi

dots1=$(_pad_dots "$check1_label")
echo "[autonomy-gate] $check1_label $dots1 $check1_status"

# ---------- Check 2: Recovery machinery present ----------
check2_label="Check 2: Recovery machinery"
recovery_found=0
recovery_detail=""

if [[ -f "$PROJECT_ROOT/tests/F112-recovery-e2e.sh" ]]; then
  recovery_found=1
  recovery_detail="recovery test present"
  _log_verbose "Found tests/F112-recovery-e2e.sh"
elif [[ -f "$PROJECT_ROOT/lib/didio-rate-limit-lib.sh" ]]; then
  recovery_found=1
  recovery_detail="rate-limit-lib present"
  _log_verbose "Found lib/didio-rate-limit-lib.sh"
else
  # Check for any recovery-related library
  if ls "$PROJECT_ROOT/lib/"*rate-limit* "$PROJECT_ROOT/lib/"*recovery* "$PROJECT_ROOT/lib/"*retry* 2>/dev/null | head -1 > /dev/null 2>&1; then
    recovery_found=1
    recovery_detail="recovery libraries found"
    _log_verbose "Found recovery-related libraries in lib/"
  fi
fi

if [[ "$recovery_found" -eq 1 ]]; then
  check2_status="PASS ($recovery_detail)"
  PASS_COUNT=$((PASS_COUNT + 1))
else
  check2_status="FAIL (no recovery machinery found)"
  _log_verbose "Checked: tests/F112-recovery-e2e.sh, lib/didio-rate-limit-lib.sh, lib/*rate-limit*, lib/*recovery*, lib/*retry*"
fi

dots2=$(_pad_dots "$check2_label")
echo "[autonomy-gate] $check2_label $dots2 $check2_status"

# ---------- Check 3: Dry-run scheduler cycle completed ----------
check3_label="Check 3: Dry-run scheduler cycle"
cycle_found=0
cycle_detail=""

# Method A: Check scheduler-state.json for cycle_count >= 1
_sched_state="$PROJECT_ROOT/logs/agents/scheduler-state.json"
if [[ -f "$_sched_state" ]]; then
  _log_verbose "Found scheduler-state.json"
  cycle_count=$(python3 -c "
import json, sys
try:
    with open(sys.argv[1]) as f:
        s = json.load(f)
    print(s.get('cycle_count', 0))
except Exception:
    print(0)
" "$_sched_state" 2>/dev/null || echo "0")
  _log_verbose "cycle_count=$cycle_count"
  if [[ "$cycle_count" -ge 1 ]]; then
    cycle_found=1
    cycle_detail="$cycle_count scheduler cycles completed"
  fi
fi

# Method B: Check proactive scheduler logs for DRY_RUN entries
if [[ "$cycle_found" -eq 0 ]]; then
  _sched_log="$PROJECT_ROOT/logs/agents/proactive-scheduler.log"
  if [[ -f "$_sched_log" ]]; then
    dry_run_count=$(grep -c '\[DRY_RUN\]' "$_sched_log" 2>/dev/null || echo "0")
    _log_verbose "Found $dry_run_count DRY_RUN entries in scheduler log"
    if [[ "$dry_run_count" -ge 1 ]]; then
      cycle_found=1
      cycle_detail="$dry_run_count dry-run entries in scheduler log"
    fi
  fi
fi

# Method C: Check for any scheduler log evidence
if [[ "$cycle_found" -eq 0 ]]; then
  if ls "$PROJECT_ROOT/logs/agents/"*scheduler* 2>/dev/null | head -1 > /dev/null 2>&1; then
    for _f in "$PROJECT_ROOT/logs/agents/"*scheduler*; do
      if [[ -s "$_f" ]]; then
        _log_verbose "Found non-empty scheduler file: $_f"
        # Check if it has any cycle evidence
        if grep -qiE 'cycle|scan|batch|advance' "$_f" 2>/dev/null; then
          cycle_found=1
          cycle_detail="scheduler activity in $(basename "$_f")"
          break
        fi
      fi
    done
  fi
fi

if [[ "$cycle_found" -eq 1 ]]; then
  check3_status="PASS ($cycle_detail)"
  PASS_COUNT=$((PASS_COUNT + 1))
else
  check3_status="FAIL (no scheduler cycles found)"
  _log_verbose "Checked: $PROJECT_ROOT/logs/agents/scheduler-state.json, proactive-scheduler.log"
fi

dots3=$(_pad_dots "$check3_label")
echo "[autonomy-gate] $check3_label $dots3 $check3_status"

# ---------- Verdict ----------
if [[ "$PASS_COUNT" -eq "$TOTAL_CHECKS" ]]; then
  echo "[autonomy-gate] VERDICT: PASS ($PASS_COUNT/$TOTAL_CHECKS checks passed)"
  exit 0
else
  echo "[autonomy-gate] VERDICT: FAIL ($PASS_COUNT/$TOTAL_CHECKS checks passed, need $TOTAL_CHECKS/$TOTAL_CHECKS)"
  exit 1
fi
