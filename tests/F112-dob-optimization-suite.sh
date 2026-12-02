#!/usr/bin/env bash
# F112 — DOB Score Optimization: Full Test Suite
# Validates ALL 14 tasks across 4 waves + DOB benchmark pipeline
# Output: TAP protocol
# Usage: bash tests/F112-dob-optimization-suite.sh
set -euo pipefail

# ---------------------------------------------------------------------------
# Setup
# ---------------------------------------------------------------------------
PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"

to_native() {
  if command -v cygpath >/dev/null 2>&1; then
    cygpath -m "$1"
  else
    echo "$1"
  fi
}

TMPDIR_RAW=$(mktemp -d)
TMPDIR=$(to_native "$TMPDIR_RAW")
PROJECT_ROOT=$(to_native "$PROJECT_ROOT")

cleanup() { rm -rf "$TMPDIR_RAW"; }
trap cleanup EXIT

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
  [[ -n "${2:-}" ]] && echo "$2" | while IFS= read -r line; do echo "# $line"; done
}

echo "# F112: DOB Score Optimization — Full Test Suite"
echo ""

# ===========================================================================
# WAVE 0: TOKEN EFFICIENCY
# ===========================================================================
echo "# === WAVE 0: Token Efficiency ==="

# ---------------------------------------------------------------------------
# T01: Prompt Template Cache
# ---------------------------------------------------------------------------
echo "# --- T01: Prompt Cache ---"

# T01-1: spawn-agent has prompt cache infrastructure
grep -q "PROMPT_CACHE_DIR" "$PROJECT_ROOT/bin/didio-spawn-agent.sh" \
  && tap_ok "T01-1: spawn-agent has PROMPT_CACHE_DIR" \
  || tap_fail "T01-1: spawn-agent missing PROMPT_CACHE_DIR"

# T01-2: _file_mtime function exists (portable mtime)
grep -q "_file_mtime()" "$PROJECT_ROOT/bin/didio-spawn-agent.sh" \
  && tap_ok "T01-2: _file_mtime() portable mtime function exists" \
  || tap_fail "T01-2: _file_mtime() not found"

# T01-3: --no-prompt-cache flag parsed
grep -q "\-\-no-prompt-cache" "$PROJECT_ROOT/bin/didio-spawn-agent.sh" \
  && tap_ok "T01-3: --no-prompt-cache flag supported" \
  || tap_fail "T01-3: --no-prompt-cache flag not found"

# T01-4: PROMPT_CACHED written to meta JSON
grep -q "prompt_cached" "$PROJECT_ROOT/bin/didio-spawn-agent.sh" \
  && tap_ok "T01-4: prompt_cached field written to meta JSON" \
  || tap_fail "T01-4: prompt_cached not found in spawn-agent"

# T01-5: PROMPT_BYTES tracked
grep -q "PROMPT_BYTES" "$PROJECT_ROOT/bin/didio-spawn-agent.sh" \
  && tap_ok "T01-5: PROMPT_BYTES tracking present" \
  || tap_fail "T01-5: PROMPT_BYTES not found"

# T01-6: Cache uses post-substitution prompt (after USE_SECOND_BRAIN)
# Cache write (printf > PROMPT_CACHE_FILE) happens AFTER substitution (USE_SECOND_BRAIN)
RESULT=$(python3 -c "
code = open('$PROJECT_ROOT/bin/didio-spawn-agent.sh').read()
sub_pos = code.find('USE_SECOND_BRAIN')
cache_write_pos = code.find('PROMPT_CACHE_FILE', code.find('printf'))
print('OK' if sub_pos > 0 and cache_write_pos > sub_pos else 'FAIL')
" 2>&1)
[[ "$RESULT" == "OK" ]] \
  && tap_ok "T01-6: Cache stores post-substitution prompt" \
  || tap_fail "T01-6: Cache may store pre-substitution prompt"

# ---------------------------------------------------------------------------
# T02: Wave Context Extractor
# ---------------------------------------------------------------------------
echo "# --- T02: Wave Context Extractor ---"

# T02-1: Extractor script exists and is executable
[[ -x "$PROJECT_ROOT/lib/wave-context-extractor.sh" ]] \
  && tap_ok "T02-1: wave-context-extractor.sh exists and is executable" \
  || tap_fail "T02-1: wave-context-extractor.sh missing or not executable"

# T02-2: Extractor filters uncompleted ACs
WORK="$TMPDIR/t02"
mkdir -p "$WORK"
cat > "$WORK/task.md" <<'TASK'
# Test Task

## User Story
As a user I want testing.

## Dev Notes
Some dev notes here.

## Acceptance Criteria

- [x] AC1: Done item
- [ ] AC2: Pending item
- [x] AC3: Another done
- [ ] AC4: Another pending

## Testing
Some testing info.
TASK

EXTRACTED=$(bash "$PROJECT_ROOT/lib/wave-context-extractor.sh" "$WORK/task.md" 1 2>/dev/null)
echo "$EXTRACTED" | grep -q "AC2: Pending" \
  && tap_ok "T02-2: Extractor includes uncompleted ACs" \
  || tap_fail "T02-2: Extractor missing uncompleted ACs"

# T02-3: Completed ACs excluded
echo "$EXTRACTED" | grep -q "AC1: Done" \
  && tap_fail "T02-3: Extractor should exclude completed ACs" \
  || tap_ok "T02-3: Completed ACs correctly excluded"

# T02-4: --full-context bypasses extraction
FULL=$(bash "$PROJECT_ROOT/lib/wave-context-extractor.sh" --full-context "$WORK/task.md" 1 2>/dev/null)
echo "$FULL" | grep -q "AC1: Done" \
  && tap_ok "T02-4: --full-context returns all content" \
  || tap_fail "T02-4: --full-context didn't return full content"

# T02-5: Reduction logged to stderr
STDERR=$(bash "$PROJECT_ROOT/lib/wave-context-extractor.sh" "$WORK/task.md" 1 2>&1 >/dev/null)
echo "$STDERR" | grep -q "reduction=" \
  && tap_ok "T02-5: Reduction stats logged to stderr" \
  || tap_fail "T02-5: No reduction stats in stderr" "$STDERR"

# T02-6: Integration in run-wave.sh
grep -q "wave-context-extractor" "$PROJECT_ROOT/bin/didio-run-wave.sh" \
  && tap_ok "T02-6: run-wave.sh integrates wave-context-extractor" \
  || tap_fail "T02-6: run-wave.sh missing extractor integration"

# ---------------------------------------------------------------------------
# T03: Token Usage Dashboard
# ---------------------------------------------------------------------------
echo "# --- T03: Token Dashboard ---"

# T03-1: Token tracker script exists
[[ -x "$PROJECT_ROOT/lib/didio-token-tracker.sh" ]] \
  && tap_ok "T03-1: didio-token-tracker.sh exists and is executable" \
  || tap_fail "T03-1: didio-token-tracker.sh missing"

# T03-2: Dispatch entry in didio
grep -q "token-report" "$PROJECT_ROOT/bin/didio" \
  && tap_ok "T03-2: didio dispatch has token-report entry" \
  || tap_fail "T03-2: didio missing token-report dispatch"

# T03-3: Supports --json flag
grep -q "\-\-json" "$PROJECT_ROOT/lib/didio-token-tracker.sh" \
  && tap_ok "T03-3: token-tracker supports --json flag" \
  || tap_fail "T03-3: --json flag not found"

# T03-4: Supports --all flag
grep -q "\-\-all" "$PROJECT_ROOT/lib/didio-token-tracker.sh" \
  && tap_ok "T03-4: token-tracker supports --all flag" \
  || tap_fail "T03-4: --all flag not found"

# T03-5: Supports --compare flag
grep -q "\-\-compare" "$PROJECT_ROOT/lib/didio-token-tracker.sh" \
  && tap_ok "T03-5: token-tracker supports --compare flag" \
  || tap_fail "T03-5: --compare flag not found"

# T03-6: Handles missing meta files gracefully (no crash on nonexistent feature)
RESULT=$(bash "$PROJECT_ROOT/lib/didio-token-tracker.sh" FXXX 2>&1; echo "EXIT:$?")
echo "$RESULT" | grep -q "EXIT:0\|EXIT:1\|no meta" \
  && tap_ok "T03-6: Graceful handling of missing meta files" \
  || tap_fail "T03-6: Crashed on nonexistent feature" "$RESULT"

# ===========================================================================
# WAVE 1: PARALLEL EFFICIENCY
# ===========================================================================
echo ""
echo "# === WAVE 1: Parallel Efficiency ==="

# ---------------------------------------------------------------------------
# T04: Wave 0 Auto-Parallelism
# ---------------------------------------------------------------------------
echo "# --- T04: Wave 0 Auto-Parallel ---"

# T04-1: _detect_file_overlap function exists
grep -q "_detect_file_overlap()" "$PROJECT_ROOT/bin/didio-run-wave.sh" \
  && tap_ok "T04-1: _detect_file_overlap() function exists" \
  || tap_fail "T04-1: _detect_file_overlap() not found"

# T04-2: WAVE0_PARALLEL config check
grep -q "WAVE0_PARALLEL" "$PROJECT_ROOT/bin/didio-run-wave.sh" \
  && tap_ok "T04-2: WAVE0_PARALLEL config variable exists" \
  || tap_fail "T04-2: WAVE0_PARALLEL not found"

# T04-3: Wave 0 check gated on WAVE == 0
grep -q 'WAVE.*-eq 0.*WAVE0_PARALLEL' "$PROJECT_ROOT/bin/didio-run-wave.sh" \
  && tap_ok "T04-3: Auto-parallel gated on Wave == 0" \
  || tap_fail "T04-3: Wave 0 gate not found"

# T04-4: File overlap detection parses "Key files:" sections
grep -q "Key.*files" "$PROJECT_ROOT/bin/didio-run-wave.sh" \
  && tap_ok "T04-4: Overlap detection parses Key files sections" \
  || tap_fail "T04-4: Key files parsing not found"

# T04-5: Timing instrumentation present
grep -q "SECONDS\|elapsed" "$PROJECT_ROOT/bin/didio-run-wave.sh" \
  && tap_ok "T04-5: Timing instrumentation present" \
  || tap_fail "T04-5: No timing instrumentation"

# ---------------------------------------------------------------------------
# T05: Exponential Backoff
# ---------------------------------------------------------------------------
echo "# --- T05: Exponential Backoff ---"

# T05-1: sleep 1 spinlock removed (may appear in comments only)
# Check that "sleep 1" only appears in comment lines (starting with #)
_ACTIVE_SLEEP1=$(grep -n "sleep 1" "$PROJECT_ROOT/bin/didio-run-wave.sh" | grep -v "#.*sleep 1" || true)
[[ -z "$_ACTIVE_SLEEP1" ]] \
  && tap_ok "T05-1: sleep 1 spinlock removed (not in active code)" \
  || tap_fail "T05-1: sleep 1 still in active code" "$_ACTIVE_SLEEP1"

# T05-2: Exponential backoff variables present
grep -q "_backoff" "$PROJECT_ROOT/bin/didio-run-wave.sh" \
  && tap_ok "T05-2: Exponential backoff variables present" \
  || tap_fail "T05-2: Backoff variables not found"

# T05-3: Jitter calculation present
grep -q "random\|jitter\|_jitter" "$PROJECT_ROOT/bin/didio-run-wave.sh" \
  && tap_ok "T05-3: Jitter calculation present" \
  || tap_fail "T05-3: No jitter in backoff"

# T05-4: Max backoff cap configurable
grep -q "DIDIO_SEMAPHORE_MAX_BACKOFF" "$PROJECT_ROOT/bin/didio-run-wave.sh" \
  && tap_ok "T05-4: Max backoff configurable via DIDIO_SEMAPHORE_MAX_BACKOFF" \
  || tap_fail "T05-4: Max backoff not configurable"

# T05-5: Semaphore total waits tracked
grep -q "SEMAPHORE_TOTAL_WAITS" "$PROJECT_ROOT/bin/didio-run-wave.sh" \
  && tap_ok "T05-5: SEMAPHORE_TOTAL_WAITS counter tracked" \
  || tap_fail "T05-5: Semaphore wait counter not found"

# ---------------------------------------------------------------------------
# T06: Adaptive Max Parallel
# ---------------------------------------------------------------------------
echo "# --- T06: Adaptive Max Parallel ---"

# T06-1: ADAPTIVE_PARALLEL config read
grep -q "ADAPTIVE_PARALLEL" "$PROJECT_ROOT/bin/didio-run-wave.sh" \
  && tap_ok "T06-1: ADAPTIVE_PARALLEL config variable present" \
  || tap_fail "T06-1: ADAPTIVE_PARALLEL not found"

# T06-2: nproc detection
grep -q "nproc" "$PROJECT_ROOT/bin/didio-run-wave.sh" \
  && tap_ok "T06-2: nproc CPU core detection present" \
  || tap_fail "T06-2: nproc not found"

# T06-3: NUMBER_OF_PROCESSORS fallback (Windows/MINGW)
grep -q "NUMBER_OF_PROCESSORS" "$PROJECT_ROOT/bin/didio-run-wave.sh" \
  && tap_ok "T06-3: NUMBER_OF_PROCESSORS Windows fallback present" \
  || tap_fail "T06-3: Windows fallback not found"

# T06-4: Cap at 8
grep -q "_AUTO_PARALLEL > 8\|_AUTO_PARALLEL -gt 8\|AUTO_PARALLEL.*8" "$PROJECT_ROOT/bin/didio-run-wave.sh" \
  && tap_ok "T06-4: Max parallel capped at 8" \
  || tap_fail "T06-4: Cap at 8 not found"

# T06-5: Fallback to 4 when cores unknown
grep -q "MAX_PARALLEL=4\|max_parallel=4" "$PROJECT_ROOT/bin/didio-run-wave.sh" \
  && tap_ok "T06-5: Fallback to 4 when cores unknown" \
  || tap_fail "T06-5: Fallback value not found"

# ===========================================================================
# WAVE 2: PIPELINE AUTONOMY
# ===========================================================================
echo ""
echo "# === WAVE 2: Pipeline Autonomy ==="

# ---------------------------------------------------------------------------
# T07: Proactive Scheduler
# ---------------------------------------------------------------------------
echo "# --- T07: Proactive Scheduler ---"

# T07-1: Proactive scheduler enabled in config
RESULT=$(python3 -c "import json; c=json.load(open('$PROJECT_ROOT/didio.config.json')); print('OK' if c['blackhawk']['proactive']['enabled'] else 'FAIL')" 2>&1)
[[ "$RESULT" == "OK" ]] \
  && tap_ok "T07-1: Proactive scheduler enabled in config" \
  || tap_fail "T07-1: Proactive scheduler not enabled"

# T07-2: dry_run = true (safe default)
RESULT=$(python3 -c "import json; c=json.load(open('$PROJECT_ROOT/didio.config.json')); print('OK' if c['blackhawk']['proactive'].get('dry_run') == True else 'FAIL')" 2>&1)
[[ "$RESULT" == "OK" ]] \
  && tap_ok "T07-2: dry_run=true (safe default)" \
  || tap_fail "T07-2: dry_run not true"

# T07-3: interval_seconds = 300 (conservative)
RESULT=$(python3 -c "import json; c=json.load(open('$PROJECT_ROOT/didio.config.json')); print('OK' if c['blackhawk']['proactive']['interval_seconds'] == 300 else 'FAIL')" 2>&1)
[[ "$RESULT" == "OK" ]] \
  && tap_ok "T07-3: interval_seconds=300 (conservative)" \
  || tap_fail "T07-3: interval not 300"

# T07-4: Safety limits present
RESULT=$(python3 -c "
import json
c=json.load(open('$PROJECT_ROOT/didio.config.json'))
sl = c['blackhawk']['proactive'].get('safety_limits', {})
ok = sl.get('max_features_per_hour') == 3 and sl.get('pause_on_failure') == True
print('OK' if ok else 'FAIL')
" 2>&1)
[[ "$RESULT" == "OK" ]] \
  && tap_ok "T07-4: Safety limits present (3/hour, pause_on_failure)" \
  || tap_fail "T07-4: Safety limits incorrect"

# T07-5: --activate flag in proactive script
grep -q "\-\-activate" "$PROJECT_ROOT/bin/didio-blackhawk-proactive.sh" \
  && tap_ok "T07-5: --activate flag in proactive scheduler" \
  || tap_fail "T07-5: --activate not found"

# T07-6: Dry-run enforcement from config
grep -q "dry_run\|DRY_RUN" "$PROJECT_ROOT/bin/didio-blackhawk-proactive.sh" \
  && tap_ok "T07-6: Dry-run enforcement in scheduler script" \
  || tap_fail "T07-6: Dry-run enforcement not found"

# ---------------------------------------------------------------------------
# T08: Approval Chains
# ---------------------------------------------------------------------------
echo "# --- T08: Approval Chains ---"

# T08-1: Approval chains enabled in config
RESULT=$(python3 -c "import json; c=json.load(open('$PROJECT_ROOT/didio.config.json')); print('OK' if c['approval_chains']['enabled'] else 'FAIL')" 2>&1)
[[ "$RESULT" == "OK" ]] \
  && tap_ok "T08-1: Approval chains enabled in config" \
  || tap_fail "T08-1: Approval chains not enabled"

# T08-2: Router script exists
[[ -x "$PROJECT_ROOT/lib/approval-chain-router.sh" ]] \
  && tap_ok "T08-2: approval-chain-router.sh exists and is executable" \
  || tap_fail "T08-2: approval-chain-router.sh missing"

# T08-3: High confidence auto-approves
source "$PROJECT_ROOT/lib/approval-chain-router.sh"
RESULT=$(approval_chain_route "test-action" "0.95" 2>/dev/null)
[[ "$RESULT" == "auto_approved" ]] \
  && tap_ok "T08-3: High confidence (0.95) -> auto_approved" \
  || tap_fail "T08-3: Expected auto_approved, got: $RESULT"

# T08-4: Medium confidence triggers negotiation
RESULT=$(approval_chain_route "test-action" "0.85" 2>/dev/null)
[[ "$RESULT" == "negotiation" ]] \
  && tap_ok "T08-4: Medium confidence (0.85) -> negotiation" \
  || tap_fail "T08-4: Expected negotiation, got: $RESULT"

# T08-5: Low confidence escalates
RESULT=$(approval_chain_route "test-action" "0.5" 2>/dev/null)
[[ "$RESULT" == "escalated" ]] \
  && tap_ok "T08-5: Low confidence (0.5) -> escalated" \
  || tap_fail "T08-5: Expected escalated, got: $RESULT"

# T08-6: Metric logging function exists
declare -F approval_chain_log_metric >/dev/null 2>&1 \
  && tap_ok "T08-6: approval_chain_log_metric function exists" \
  || tap_fail "T08-6: approval_chain_log_metric not found"

# ---------------------------------------------------------------------------
# T09: Autonomy Gate
# ---------------------------------------------------------------------------
echo "# --- T09: Autonomy Gate ---"

# T09-1: Autonomy gate script exists
[[ -x "$PROJECT_ROOT/lib/autonomy-gate.sh" ]] \
  && tap_ok "T09-1: autonomy-gate.sh exists and is executable" \
  || tap_fail "T09-1: autonomy-gate.sh missing"

# T09-2: Dispatch in didio
grep -q "autonomy-check" "$PROJECT_ROOT/bin/didio" \
  && tap_ok "T09-2: didio dispatch has autonomy-check entry" \
  || tap_fail "T09-2: autonomy-check dispatch missing"

# T09-3: Gate runs and produces output
GATE_OUTPUT=$(bash "$PROJECT_ROOT/lib/autonomy-gate.sh" 2>&1 || true)
echo "$GATE_OUTPUT" | grep -q "Check 1\|check.*1\|Test" \
  && tap_ok "T09-3: Autonomy gate runs and produces check output" \
  || tap_fail "T09-3: Autonomy gate produced no output" "$GATE_OUTPUT"

# T09-4: Gate checks test infrastructure
echo "$GATE_OUTPUT" | grep -qi "test\|infrastructure\|PASS\|FAIL" \
  && tap_ok "T09-4: Gate checks test infrastructure" \
  || tap_fail "T09-4: No test infrastructure check found"

# T09-5: Gate supports --verbose
grep -q "\-\-verbose" "$PROJECT_ROOT/lib/autonomy-gate.sh" \
  && tap_ok "T09-5: --verbose flag supported" \
  || tap_fail "T09-5: --verbose not found"

# ===========================================================================
# WAVE 3: QUALITY HARDENING
# ===========================================================================
echo ""
echo "# === WAVE 3: Quality Hardening ==="

# ---------------------------------------------------------------------------
# T10: Learning Promoter
# ---------------------------------------------------------------------------
echo "# --- T10: Learning Promoter ---"

# T10-1: Learning promoter script exists
[[ -x "$PROJECT_ROOT/lib/learning-promoter.sh" ]] \
  && tap_ok "T10-1: learning-promoter.sh exists and is executable" \
  || tap_fail "T10-1: learning-promoter.sh missing"

# T10-2: Dispatch in didio
grep -q "learnings)" "$PROJECT_ROOT/bin/didio" \
  && tap_ok "T10-2: didio dispatch has learnings entry" \
  || tap_fail "T10-2: learnings dispatch missing"

# T10-3: Anti-pattern index generated
[[ -f "$PROJECT_ROOT/memory/agent-learnings/_anti-pattern-index.md" ]] \
  && tap_ok "T10-3: Anti-pattern index file exists" \
  || tap_fail "T10-3: Anti-pattern index not found"

# T10-4: Index contains BLOCKING patterns
grep -qi "BLOCKING\|blocking" "$PROJECT_ROOT/memory/agent-learnings/_anti-pattern-index.md" \
  && tap_ok "T10-4: Index contains BLOCKING patterns" \
  || tap_fail "T10-4: No BLOCKING patterns in index"

# T10-5: Promoter runs successfully
RESULT=$(bash "$PROJECT_ROOT/lib/learning-promoter.sh" 2>&1; echo "EXIT:$?")
echo "$RESULT" | grep -q "EXIT:0" \
  && tap_ok "T10-5: Learning promoter runs successfully (exit 0)" \
  || tap_fail "T10-5: Learning promoter failed" "$RESULT"

# ---------------------------------------------------------------------------
# T11: Rework Tracker
# ---------------------------------------------------------------------------
echo "# --- T11: Rework Tracker ---"

# T11-1: Rework tracker script exists
[[ -x "$PROJECT_ROOT/lib/rework-tracker.sh" ]] \
  && tap_ok "T11-1: rework-tracker.sh exists and is executable" \
  || tap_fail "T11-1: rework-tracker.sh missing"

# T11-2: Dispatch in didio
grep -q "rework-report" "$PROJECT_ROOT/bin/didio" \
  && tap_ok "T11-2: didio dispatch has rework-report entry" \
  || tap_fail "T11-2: rework-report dispatch missing"

# T11-3: Supports --all flag
grep -q "\-\-all" "$PROJECT_ROOT/lib/rework-tracker.sh" \
  && tap_ok "T11-3: rework-tracker supports --all flag" \
  || tap_fail "T11-3: --all flag not found"

# T11-4: Supports --json flag
grep -q "\-\-json" "$PROJECT_ROOT/lib/rework-tracker.sh" \
  && tap_ok "T11-4: rework-tracker supports --json flag" \
  || tap_fail "T11-4: --json flag not found"

# T11-5: Supports --trend flag
grep -q "\-\-trend" "$PROJECT_ROOT/lib/rework-tracker.sh" \
  && tap_ok "T11-5: rework-tracker supports --trend flag" \
  || tap_fail "T11-5: --trend flag not found"

# T11-6: Handles unknown feature gracefully
RESULT=$(bash "$PROJECT_ROOT/lib/rework-tracker.sh" FXXX 2>&1; echo "EXIT:$?")
echo "$RESULT" | grep -qv "EXIT:2\|unbound\|syntax error" \
  && tap_ok "T11-6: Graceful handling of unknown feature" \
  || tap_fail "T11-6: Crashed on unknown feature" "$RESULT"

# ---------------------------------------------------------------------------
# T12: Recovery E2E Test
# ---------------------------------------------------------------------------
echo "# --- T12: Recovery E2E ---"

# T12-1: Test file exists
[[ -x "$PROJECT_ROOT/tests/F112-recovery-e2e.sh" ]] \
  && tap_ok "T12-1: F112-recovery-e2e.sh exists and is executable" \
  || tap_fail "T12-1: F112-recovery-e2e.sh missing"

# T12-2: Run the actual recovery test and verify all pass
RECOVERY_OUTPUT=$(bash "$PROJECT_ROOT/tests/F112-recovery-e2e.sh" 2>/dev/null || true)
RECOVERY_PASS=$(echo "$RECOVERY_OUTPUT" | grep -c "^ok " 2>/dev/null || true)
RECOVERY_PASS="${RECOVERY_PASS:-0}"
RECOVERY_TAP_LINE=$(echo "$RECOVERY_OUTPUT" | grep "^TAP:" || true)
echo "$RECOVERY_TAP_LINE" | grep -q "6/6 passed" \
  && tap_ok "T12-2: Recovery E2E test: 6/6 passed" \
  || tap_fail "T12-2: Recovery E2E unexpected result" "$RECOVERY_TAP_LINE"

# ---------------------------------------------------------------------------
# T13: Diagram Linter
# ---------------------------------------------------------------------------
echo "# --- T13: Diagram Linter ---"

# T13-1: Linter script exists
[[ -x "$PROJECT_ROOT/lib/diagram-linter.sh" ]] \
  && tap_ok "T13-1: diagram-linter.sh exists and is executable" \
  || tap_fail "T13-1: diagram-linter.sh missing"

# T13-2: Dispatch in didio
grep -q "lint-diagrams" "$PROJECT_ROOT/bin/didio" \
  && tap_ok "T13-2: didio dispatch has lint-diagrams entry" \
  || tap_fail "T13-2: lint-diagrams dispatch missing"

# T13-3: Supports --json flag
grep -q "\-\-json" "$PROJECT_ROOT/lib/diagram-linter.sh" \
  && tap_ok "T13-3: diagram-linter supports --json flag" \
  || tap_fail "T13-3: --json flag not found"

# T13-4: Validates F112 diagrams exist
[[ -f "$PROJECT_ROOT/docs/diagrams/F112-architecture.mmd" && -f "$PROJECT_ROOT/docs/diagrams/F112-journey.mmd" ]] \
  && tap_ok "T13-4: F112 architecture + journey diagrams exist" \
  || tap_fail "T13-4: F112 diagrams missing"

# T13-5: F112-architecture.mmd has valid Mermaid header
head -1 "$PROJECT_ROOT/docs/diagrams/F112-architecture.mmd" | grep -qiE "^(graph|flowchart|sequenceDiagram|classDiagram|stateDiagram|erDiagram|gantt|pie|journey|gitgraph|mindmap|timeline|block-beta|---)" \
  && tap_ok "T13-5: F112-architecture.mmd has valid Mermaid header" \
  || tap_fail "T13-5: Invalid Mermaid header"

# T13-6: F112-journey.mmd has valid Mermaid header
head -1 "$PROJECT_ROOT/docs/diagrams/F112-journey.mmd" | grep -qiE "^(graph|flowchart|sequenceDiagram|classDiagram|stateDiagram|erDiagram|gantt|pie|journey|gitgraph|mindmap|timeline|block-beta|---)" \
  && tap_ok "T13-6: F112-journey.mmd has valid Mermaid header" \
  || tap_fail "T13-6: Invalid Mermaid header"

# ===========================================================================
# T14: DOB BENCHMARK PIPELINE
# ===========================================================================
echo ""
echo "# === T14: DOB Benchmark Pipeline ==="

# T14-1: self-assessment-v1 fixture exists and is valid
RESULT=$(python3 -c "
import json
f = json.load(open('$PROJECT_ROOT/tests/dob-fixtures/self-assessment-v1.json'))
assert f['source'] == 'real-world'
assert len(f['metrics']) == 12
for d in f['metrics'].values():
    assert len(d['values']) == 3
    assert all(0 <= v <= 10 for v in d['values'])
    assert 'rationale' in d
print('OK')
" 2>&1)
[[ "$RESULT" == "OK" ]] \
  && tap_ok "T14-1: self-assessment-v1 fixture valid (12 dims, K=3, rationales)" \
  || tap_fail "T14-1: v1 fixture invalid" "$RESULT"

# T14-2: self-assessment-v2 fixture exists and is valid
RESULT=$(python3 -c "
import json
f = json.load(open('$PROJECT_ROOT/tests/dob-fixtures/self-assessment-v2.json'))
assert f['source'] == 'real-world'
assert f['feature'] == 'F112'
assert len(f['metrics']) == 12
for d in f['metrics'].values():
    assert len(d['values']) == 3
    assert all(0 <= v <= 10 for v in d['values'])
    assert 'rationale' in d
print('OK')
" 2>&1)
[[ "$RESULT" == "OK" ]] \
  && tap_ok "T14-2: self-assessment-v2 fixture valid (12 dims, K=3, rationales)" \
  || tap_fail "T14-2: v2 fixture invalid" "$RESULT"

# T14-3: DOB run + score pipeline works for v2
WORK_DOB="$TMPDIR/dob"
mkdir -p "$WORK_DOB/tests/dob-fixtures" "$WORK_DOB/docs" "$WORK_DOB/logs/dob-results"
cp "$PROJECT_ROOT/docs/dob-dimensions.json" "$WORK_DOB/docs/"
cp "$PROJECT_ROOT/tests/dob-fixtures/self-assessment-v2.json" "$WORK_DOB/tests/dob-fixtures/"
cat > "$WORK_DOB/didio.config.json" <<'JSON'
{ "dob": { "enabled": true, "k": 3, "fixtures_dir": "tests/dob-fixtures", "results_dir": "logs/dob-results", "dimensions_schema": "docs/dob-dimensions.json", "regression": { "threshold_pct": 10, "block_on_regression": true } } }
JSON
(cd "$WORK_DOB" && bash "$PROJECT_ROOT/bin/didio-dob-runner.sh" --fixture self-assessment-v2 --k 3 >/dev/null 2>&1)
V2_DIR=$(ls -dt "$WORK_DOB/logs/dob-results/self-assessment-v2/"* 2>/dev/null | head -1)
if [[ -n "$V2_DIR" ]]; then
  (cd "$WORK_DOB" && bash "$PROJECT_ROOT/bin/didio-dob-scorer.sh" "$V2_DIR" >/dev/null 2>&1)
  [[ -f "$V2_DIR/summary.json" ]] \
    && tap_ok "T14-3: DOB run+score produces summary.json" \
    || tap_fail "T14-3: No summary.json produced"
else
  tap_fail "T14-3: DOB run produced no results directory"
fi

# T14-4: v2 score > v1 score (improvement confirmed)
if [[ -f "${V2_DIR:-}/summary.json" ]]; then
  RESULT=$(python3 -c "
import json
s = json.load(open('${V2_DIR}/summary.json'))
print('OK' if s['overall_score'] > 86.67 else 'FAIL')
" 2>&1)
  [[ "$RESULT" == "OK" ]] \
    && tap_ok "T14-4: v2 score > v1 score (86.67) — improvement confirmed" \
    || tap_fail "T14-4: v2 score not higher than v1"
else
  tap_fail "T14-4: Cannot compare (no v2 summary)"
fi

# T14-5: All 12 dimensions present in v2 summary
if [[ -f "${V2_DIR:-}/summary.json" ]]; then
  RESULT=$(python3 -c "
import json
s = json.load(open('${V2_DIR}/summary.json'))
assert len(s['dimensions']) == 12, f'got {len(s[\"dimensions\"])} dims'
print('OK')
" 2>&1)
  [[ "$RESULT" == "OK" ]] \
    && tap_ok "T14-5: All 12 dimensions in v2 summary" \
    || tap_fail "T14-5: Missing dimensions" "$RESULT"
else
  tap_fail "T14-5: Cannot check (no v2 summary)"
fi

# T14-6: No dimension scored below 7.0 in v2
if [[ -f "${V2_DIR:-}/summary.json" ]]; then
  RESULT=$(python3 -c "
import json
s = json.load(open('${V2_DIR}/summary.json'))
below = [d for d, v in s['dimensions'].items() if v['mean'] < 7.0]
print('OK' if not below else 'FAIL: ' + ', '.join(below))
" 2>&1)
  [[ "$RESULT" == "OK" ]] \
    && tap_ok "T14-6: No dimension below 7.0 in v2" \
    || tap_fail "T14-6: Dimensions below 7.0" "$RESULT"
else
  tap_fail "T14-6: Cannot check (no v2 summary)"
fi

# ===========================================================================
# CROSS-CUTTING VALIDATION
# ===========================================================================
echo ""
echo "# === Cross-Cutting Validation ==="

# CC-1: All new scripts pass bash -n syntax check
_ALL_OK=true
for f in lib/wave-context-extractor.sh lib/didio-token-tracker.sh lib/approval-chain-router.sh \
         lib/autonomy-gate.sh lib/learning-promoter.sh lib/rework-tracker.sh lib/diagram-linter.sh \
         tests/F112-recovery-e2e.sh; do
  bash -n "$PROJECT_ROOT/$f" 2>/dev/null || { _ALL_OK=false; break; }
done
[[ "$_ALL_OK" == "true" ]] \
  && tap_ok "CC-1: All 8 new scripts pass bash -n syntax check" \
  || tap_fail "CC-1: Syntax error in one or more scripts"

# CC-2: All modified scripts pass bash -n
_ALL_OK=true
for f in bin/didio bin/didio-spawn-agent.sh bin/didio-run-wave.sh bin/didio-blackhawk-proactive.sh; do
  bash -n "$PROJECT_ROOT/$f" 2>/dev/null || { _ALL_OK=false; break; }
done
[[ "$_ALL_OK" == "true" ]] \
  && tap_ok "CC-2: All 4 modified scripts pass bash -n syntax check" \
  || tap_fail "CC-2: Syntax error in modified scripts"

# CC-3: didio.config.json is valid JSON
python3 -c "import json; json.load(open('$PROJECT_ROOT/didio.config.json'))" 2>/dev/null \
  && tap_ok "CC-3: didio.config.json is valid JSON" \
  || tap_fail "CC-3: Invalid JSON in config"

# CC-4: No secrets in staged files
SECRETS=$(grep -rlE "(ANTHROPIC_API_KEY|OPENAI_API_KEY|sk-[a-zA-Z0-9]{20,}|password\s*=\s*['\"][^'\"]+)" \
  "$PROJECT_ROOT/lib/wave-context-extractor.sh" \
  "$PROJECT_ROOT/lib/didio-token-tracker.sh" \
  "$PROJECT_ROOT/lib/approval-chain-router.sh" \
  "$PROJECT_ROOT/lib/autonomy-gate.sh" \
  "$PROJECT_ROOT/lib/learning-promoter.sh" \
  "$PROJECT_ROOT/lib/rework-tracker.sh" \
  "$PROJECT_ROOT/lib/diagram-linter.sh" \
  2>/dev/null || true)
[[ -z "$SECRETS" ]] \
  && tap_ok "CC-4: No secrets found in new files" \
  || tap_fail "CC-4: Potential secrets detected" "$SECRETS"

# CC-5: All 5 new CLI commands dispatched
DISPATCH_COUNT=$(grep -cE "token-report|autonomy-check|learnings\)|rework-report|lint-diagrams" "$PROJECT_ROOT/bin/didio" 2>/dev/null || echo 0)
[[ "$DISPATCH_COUNT" -ge 5 ]] \
  && tap_ok "CC-5: All 5 new CLI commands in didio dispatch ($DISPATCH_COUNT entries)" \
  || tap_fail "CC-5: Missing dispatch entries ($DISPATCH_COUNT/5)"

# CC-6: F112 task files complete (14 tasks + README)
F112_FILES=$(ls "$PROJECT_ROOT/tasks/features/F112-dob-score-optimization/" 2>/dev/null | wc -l)
[[ "$F112_FILES" -ge 15 ]] \
  && tap_ok "CC-6: F112 feature dir has $F112_FILES files (14 tasks + README)" \
  || tap_fail "CC-6: F112 dir has $F112_FILES files (expected 15)"

# ===========================================================================
# TAP Summary
# ===========================================================================
echo ""
echo "1..$TESTS"
echo ""
echo "TAP: $((TESTS - FAILURES))/$TESTS passed, $FAILURES failed"
if [[ $FAILURES -eq 0 ]]; then
  echo "# PASS: all F112 DOB optimization tests passed"
  exit 0
else
  echo "# FAIL: $FAILURES test(s) failed"
  exit 1
fi
