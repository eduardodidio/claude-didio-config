#!/usr/bin/env bash
# F112 -- End-to-End Recovery Test
# Tests: rate-limit classification, pending queue, resume-pending, recovery metrics
# Output: TAP protocol
set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"

# ── TAP helpers ──────────────────────────────────────────────────────────────
TESTS=0
FAILURES=0

tap_ok() {
  TESTS=$((TESTS + 1))
  echo "ok $TESTS - $1"
}

tap_fail() {
  TESTS=$((TESTS + 1))
  FAILURES=$((FAILURES + 1))
  echo "not ok $TESTS - $1"
  [[ -n "${2:-}" ]] && echo "# $2"
}

# ── Path helper (MINGW / Windows compat) ─────────────────────────────────────
to_native() {
  if command -v cygpath &>/dev/null; then cygpath -m "$1"; else echo "$1"; fi
}

# ── Temp dir with cleanup ────────────────────────────────────────────────────
TMPDIR_TEST="$(mktemp -d)"
trap 'rm -rf "$TMPDIR_TEST"' EXIT

# DIDIO_HOME / PROJECT_ROOT point to the real repo (for loading libraries).
# DIDIO_PROJECT_ROOT points to the temp fixture (for config reads by libs).
export DIDIO_HOME="$PROJECT_ROOT"
export DIDIO_PROJECT_ROOT="$TMPDIR_TEST"

# Create a minimal didio.config.json in the temp fixture so libraries can
# read thresholds without touching the real config.
cat > "$TMPDIR_TEST/didio.config.json" <<'JSON'
{
  "blackhawk": {
    "confidence_threshold": 0.9,
    "proactive": {
      "enabled": true,
      "max_retries": 2,
      "safety_limits": {
        "pause_on_failure": true
      }
    }
  }
}
JSON

mkdir -p "$TMPDIR_TEST/logs/agents"

echo "# F112 -- End-to-End Recovery Test"
echo ""

# ═════════════════════════════════════════════════════════════════════════════
# T12-1: Rate-limit library loads correctly
# ═════════════════════════════════════════════════════════════════════════════
RL_LIB="$(to_native "$PROJECT_ROOT/bin/didio-rate-limit-lib.sh")"
if [[ -f "$RL_LIB" ]]; then
  # Source it in a subshell to avoid polluting the main env with set -euo
  _load_ok=true
  # shellcheck disable=SC1090
  source "$RL_LIB" 2>/dev/null || _load_ok=false

  if $_load_ok; then
    _funcs_ok=true
    for fn in didio_rl_classify_jsonl didio_rl_build_pending_json didio_rl_persist_pending; do
      if ! declare -f "$fn" &>/dev/null; then
        _funcs_ok=false
        break
      fi
    done
    if $_funcs_ok; then
      tap_ok "T12-1: Rate-limit library loads and exports expected functions"
    else
      tap_fail "T12-1: Rate-limit library loaded but missing expected functions"
    fi
  else
    tap_fail "T12-1: Rate-limit library failed to source" "source returned non-zero"
  fi
else
  tap_fail "T12-1: Rate-limit library not found at $RL_LIB"
fi

# ═════════════════════════════════════════════════════════════════════════════
# T12-2: Rate-limit classification works
# ═════════════════════════════════════════════════════════════════════════════
SYNTH_LOG="$TMPDIR_TEST/synth-ratelimit.jsonl"
cat > "$SYNTH_LOG" <<'JSONL'
{"type":"assistant","message":{"content":[{"text":"working..."}]}}
{"type":"result","is_error":true,"result":"You have hit your limit for the day. Rate limit exceeded.","api_error_status":"429"}
JSONL

if declare -f didio_rl_classify_jsonl &>/dev/null; then
  classification="$(didio_rl_classify_jsonl "$SYNTH_LOG" 2>/dev/null)" || classification="error"
  if [[ "$classification" == "rate_limit" ]]; then
    tap_ok "T12-2: Rate-limit classification detects rate_limit from synthetic log"
  else
    tap_fail "T12-2: Rate-limit classification returned '$classification', expected 'rate_limit'"
  fi
else
  tap_fail "T12-2: didio_rl_classify_jsonl not available (skipped)" "library not loaded"
fi

# ═════════════════════════════════════════════════════════════════════════════
# T12-3: Pending job persistence works
# ═════════════════════════════════════════════════════════════════════════════
PENDING_DIR="$TMPDIR_TEST/pending-test"
mkdir -p "$PENDING_DIR"

if declare -f didio_rl_build_pending_json &>/dev/null && \
   declare -f didio_rl_persist_pending &>/dev/null; then

  pending_json="$(didio_rl_build_pending_json \
    --id="F112-test-001" \
    --role="developer" \
    --feature="F112" \
    --task="T12-3" \
    --task-file="/tmp/fake-task.md" \
    --cwd="$TMPDIR_TEST" \
    --model="sonnet" \
    --state="waiting" \
    --retries="0" \
    --max-retries="3" \
    --reset-at-unix="9999999999" \
  2>/dev/null)" || pending_json=""

  if [[ -n "$pending_json" ]]; then
    didio_rl_persist_pending "$PENDING_DIR" "F112-test-001" "$pending_json" 2>/dev/null
    pending_file="$PENDING_DIR/F112-test-001.json"
    if [[ -f "$pending_file" ]]; then
      # Verify key fields exist in the JSON
      _fields_ok=true
      for field in id role feature task state retries; do
        if ! python3 -c "
import json, sys
d = json.load(open(sys.argv[1]))
assert '$field' in d, 'missing $field'
" "$(to_native "$pending_file")" 2>/dev/null; then
          _fields_ok=false
          break
        fi
      done
      if $_fields_ok; then
        tap_ok "T12-3: Pending job persistence writes valid JSON with expected fields"
      else
        tap_fail "T12-3: Pending JSON file missing expected fields"
      fi
    else
      tap_fail "T12-3: Pending JSON file not created at $pending_file"
    fi
  else
    tap_fail "T12-3: didio_rl_build_pending_json returned empty output"
  fi
else
  tap_fail "T12-3: build/persist functions not available (skipped)" "library not loaded"
fi

# ═════════════════════════════════════════════════════════════════════════════
# T12-4: Resume-pending script exists and is valid
# ═════════════════════════════════════════════════════════════════════════════
RESUME_SCRIPT="$(to_native "$PROJECT_ROOT/bin/didio-resume-pending.sh")"
if [[ -f "$RESUME_SCRIPT" ]]; then
  if bash -n "$RESUME_SCRIPT" 2>/dev/null; then
    tap_ok "T12-4: Resume-pending script exists and passes syntax check"
  else
    tap_fail "T12-4: Resume-pending script has syntax errors" "bash -n failed"
  fi
else
  tap_fail "T12-4: Resume-pending script not found at $RESUME_SCRIPT"
fi

# ═════════════════════════════════════════════════════════════════════════════
# T12-5: Recovery config defaults present
# ═════════════════════════════════════════════════════════════════════════════
# Check the REAL project config (not the test fixture)
REAL_CONFIG="$(to_native "$PROJECT_ROOT/didio.config.json")"
if [[ -f "$REAL_CONFIG" ]]; then
  config_check="$(python3 -c "
import json, sys
with open(sys.argv[1]) as f:
    d = json.load(f)
bh = d.get('blackhawk', {})
pro = bh.get('proactive', {})
sl = pro.get('safety_limits', {})

checks = []
checks.append(('max_retries' in pro, 'blackhawk.proactive.max_retries'))
checks.append((sl.get('pause_on_failure') is True, 'blackhawk.proactive.safety_limits.pause_on_failure'))

failed = [name for ok, name in checks if not ok]
if failed:
    print('FAIL:' + ','.join(failed))
else:
    print('OK')
" "$REAL_CONFIG" 2>/dev/null)" || config_check="FAIL:python-error"

  if [[ "$config_check" == "OK" ]]; then
    tap_ok "T12-5: Recovery config defaults present (max_retries, pause_on_failure)"
  else
    tap_fail "T12-5: Recovery config missing fields" "${config_check#FAIL:}"
  fi
else
  tap_fail "T12-5: didio.config.json not found"
fi

# ═════════════════════════════════════════════════════════════════════════════
# T12-6: Approval chain router handles recovery scenario
# ═════════════════════════════════════════════════════════════════════════════
ACR_LIB="$(to_native "$PROJECT_ROOT/lib/approval-chain-router.sh")"
if [[ -f "$ACR_LIB" ]]; then
  # Reset the loaded flag so we can re-source in this shell
  unset _APPROVAL_CHAIN_ROUTER_LOADED 2>/dev/null || true
  # shellcheck disable=SC1090
  source "$ACR_LIB" 2>/dev/null

  if declare -f approval_chain_route &>/dev/null; then
    # High confidence (0.95 >= 0.9 threshold) -> auto_approved
    high_result="$(approval_chain_route "recovery-retry" "0.95" 2>/dev/null)" || high_result=""
    # Low confidence (0.5 < 0.8 medium threshold) -> escalated
    low_result="$(approval_chain_route "recovery-retry" "0.5" 2>/dev/null)" || low_result=""

    if [[ "$high_result" == "auto_approved" && "$low_result" == "escalated" ]]; then
      tap_ok "T12-6: Approval chain routes recovery-retry correctly (high=auto_approved, low=escalated)"
    else
      tap_fail "T12-6: Approval chain routing unexpected" "high='$high_result' (want auto_approved), low='$low_result' (want escalated)"
    fi
  else
    tap_fail "T12-6: approval_chain_route function not found after sourcing"
  fi
else
  tap_fail "T12-6: approval-chain-router.sh not found at $ACR_LIB"
fi

# ── TAP summary ──────────────────────────────────────────────────────────────
echo ""
echo "1..$TESTS"
echo "TAP: $((TESTS - FAILURES))/$TESTS passed"
if [[ $FAILURES -eq 0 ]]; then
  echo "# PASS: all F112 recovery tests passed"
fi
exit $FAILURES
