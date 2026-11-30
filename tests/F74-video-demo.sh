#!/usr/bin/env bash
# tests/F74-video-demo.sh -- E2E tests for F74 Video Demo Recorder
# TAP format, 12 tests
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
export DIDIO_PROJECT_ROOT="$PROJECT_ROOT"
DIDIO_HOME="${DIDIO_HOME:-$PROJECT_ROOT}"
export DIDIO_HOME

# TAP helpers
TESTS=12
PASS=0
FAIL=0
NUM=0

tap_plan() { echo "1..$TESTS"; }
tap_pass() { NUM=$((NUM+1)); PASS=$((PASS+1)); echo "ok $NUM - $1"; }
tap_fail() { NUM=$((NUM+1)); FAIL=$((FAIL+1)); echo "not ok $NUM - $1"; }

tap_plan

# -- Setup test temp dir --
TEST_TMP="$PROJECT_ROOT/logs/demo-sessions/_test-$$"
mkdir -p "$TEST_TMP"
cleanup() { rm -rf "$TEST_TMP" "$PROJECT_ROOT/logs/demo-sessions/_test-$$" "$PROJECT_ROOT/logs/demo-sessions/test-session-$$"; }
trap cleanup EXIT

# -----------------------------------------------------------------------
# Test 1: Source library loads without errors
# -----------------------------------------------------------------------
if bash -c "source '$DIDIO_HOME/lib/demo-recorder.sh'" 2>/dev/null; then
  tap_pass "source library loads without errors"
else
  tap_fail "source library loads without errors"
fi

# -----------------------------------------------------------------------
# Test 2: demo_init_session creates session directory and metadata
# -----------------------------------------------------------------------
SESSION_NAME="test-session-$$"
result="$(bash -c "
source '$DIDIO_HOME/lib/demo-recorder.sh'
demo_init_session '$SESSION_NAME'
" 2>&1)"

if [[ -f "$PROJECT_ROOT/logs/demo-sessions/$SESSION_NAME/metadata.json" ]]; then
  tap_pass "demo_init_session creates session directory and metadata"
else
  tap_fail "demo_init_session creates session directory and metadata"
fi

# -----------------------------------------------------------------------
# Test 3: demo_record_step captures command output and timing
# -----------------------------------------------------------------------
result="$(bash -c "
source '$DIDIO_HOME/lib/demo-recorder.sh'
_DEMO_SESSION_DIR='$PROJECT_ROOT/logs/demo-sessions/$SESSION_NAME'
_DEMO_SESSION_NAME='$SESSION_NAME'
demo_record_step 1 'Test Step' 'echo hello-world-test'
" 2>&1)"

STEP_FILE="$PROJECT_ROOT/logs/demo-sessions/$SESSION_NAME/step-01.json"
if [[ -f "$STEP_FILE" ]]; then
  step_stdout="$(python3 -c "import json; d=json.load(open('$(cygpath -m "$STEP_FILE" 2>/dev/null || echo "$STEP_FILE")')); print(d.get('stdout',''))")"
  if [[ "$step_stdout" == *"hello-world-test"* ]]; then
    tap_pass "demo_record_step captures command output and timing"
  else
    tap_fail "demo_record_step captures command output and timing -- stdout mismatch"
  fi
else
  tap_fail "demo_record_step captures command output and timing -- no step file"
fi

# -----------------------------------------------------------------------
# Test 4: demo_record_narration adds narration to step
# -----------------------------------------------------------------------
bash -c "
source '$DIDIO_HOME/lib/demo-recorder.sh'
_DEMO_SESSION_DIR='$PROJECT_ROOT/logs/demo-sessions/$SESSION_NAME'
_DEMO_SESSION_NAME='$SESSION_NAME'
demo_record_narration 1 'This is test narration text'
" 2>/dev/null

narration="$(python3 -c "import json; d=json.load(open('$(cygpath -m "$STEP_FILE" 2>/dev/null || echo "$STEP_FILE")')); print(d.get('narration',''))")"
if [[ "$narration" == "This is test narration text" ]]; then
  tap_pass "demo_record_narration adds narration to step"
else
  tap_fail "demo_record_narration adds narration to step"
fi

# -----------------------------------------------------------------------
# Test 5: demo_finish_session computes totals correctly
# -----------------------------------------------------------------------
bash -c "
source '$DIDIO_HOME/lib/demo-recorder.sh'
_DEMO_SESSION_DIR='$PROJECT_ROOT/logs/demo-sessions/$SESSION_NAME'
_DEMO_SESSION_NAME='$SESSION_NAME'
demo_record_step 2 'Second Step' 'echo step-two'
demo_finish_session
" 2>/dev/null

META_FILE="$PROJECT_ROOT/logs/demo-sessions/$SESSION_NAME/metadata.json"
META_PY="$(cygpath -m "$META_FILE" 2>/dev/null || echo "$META_FILE")"
meta_status="$(python3 -c "import json; d=json.load(open('$META_PY')); print(d.get('status',''))")"
meta_steps="$(python3 -c "import json; d=json.load(open('$META_PY')); print(d.get('steps',0))")"

if [[ "$meta_status" == "complete" ]] && [[ "$meta_steps" -ge 2 ]]; then
  tap_pass "demo_finish_session computes totals correctly"
else
  tap_fail "demo_finish_session computes totals correctly -- status=$meta_status steps=$meta_steps"
fi

# -----------------------------------------------------------------------
# Test 6: demo_generate_markdown creates valid markdown with all steps
# -----------------------------------------------------------------------
md_file="$(bash -c "
source '$DIDIO_HOME/lib/demo-recorder.sh'
_DEMO_SESSION_DIR='$PROJECT_ROOT/logs/demo-sessions/$SESSION_NAME'
_DEMO_SESSION_NAME='$SESSION_NAME'
demo_generate_markdown
" 2>/dev/null)"

WALK_MD="$PROJECT_ROOT/logs/demo-sessions/$SESSION_NAME/walkthrough.md"
if [[ -f "$WALK_MD" ]]; then
  if grep -q "Step 1" "$WALK_MD" && grep -q "Step 2" "$WALK_MD"; then
    tap_pass "demo_generate_markdown creates valid markdown with all steps"
  else
    tap_fail "demo_generate_markdown creates valid markdown with all steps -- missing steps"
  fi
else
  tap_fail "demo_generate_markdown creates valid markdown with all steps -- no file"
fi

# -----------------------------------------------------------------------
# Test 7: demo_generate_html creates self-contained HTML
# -----------------------------------------------------------------------
html_file="$(bash -c "
source '$DIDIO_HOME/lib/demo-recorder.sh'
_DEMO_SESSION_DIR='$PROJECT_ROOT/logs/demo-sessions/$SESSION_NAME'
_DEMO_SESSION_NAME='$SESSION_NAME'
demo_generate_html
" 2>/dev/null)"

WALK_HTML="$PROJECT_ROOT/logs/demo-sessions/$SESSION_NAME/walkthrough.html"
if [[ -f "$WALK_HTML" ]]; then
  tap_pass "demo_generate_html creates self-contained HTML"
else
  tap_fail "demo_generate_html creates self-contained HTML"
fi

# -----------------------------------------------------------------------
# Test 8: HTML contains play/pause controls and step navigation
# -----------------------------------------------------------------------
if [[ -f "$WALK_HTML" ]]; then
  has_play="$(grep -c 'btn-play' "$WALK_HTML" || true)"
  has_prev="$(grep -c 'btn-prev' "$WALK_HTML" || true)"
  has_next="$(grep -c 'btn-next' "$WALK_HTML" || true)"
  has_sidebar="$(grep -c 'step-list' "$WALK_HTML" || true)"
  if [[ "$has_play" -gt 0 ]] && [[ "$has_prev" -gt 0 ]] && [[ "$has_next" -gt 0 ]] && [[ "$has_sidebar" -gt 0 ]]; then
    tap_pass "HTML contains play/pause controls and step navigation"
  else
    tap_fail "HTML contains play/pause controls and step navigation"
  fi
else
  tap_fail "HTML contains play/pause controls and step navigation -- no HTML file"
fi

# -----------------------------------------------------------------------
# Test 9: demo_list_sessions shows sessions
# -----------------------------------------------------------------------
list_output="$(bash -c "
source '$DIDIO_HOME/lib/demo-recorder.sh'
demo_list_sessions
" 2>/dev/null)"

if [[ "$list_output" == *"$SESSION_NAME"* ]]; then
  tap_pass "demo_list_sessions shows sessions"
else
  tap_fail "demo_list_sessions shows sessions"
fi

# -----------------------------------------------------------------------
# Test 10: Session scanner reports stats
# -----------------------------------------------------------------------
scan_output="$(bash -c "
source '$DIDIO_HOME/lib/demo-recorder.sh'
_demo_scan_sessions
" 2>/dev/null)"

if [[ "$scan_output" == *"session_stats"* ]] || [[ "$scan_output" == *"total_sessions"* ]]; then
  tap_pass "session scanner reports stats"
else
  tap_fail "session scanner reports stats -- output: $scan_output"
fi

# -----------------------------------------------------------------------
# Test 11: CLI help responds correctly
# -----------------------------------------------------------------------
help_output="$(bash "$DIDIO_HOME/bin/didio-demo-record.sh" help 2>&1)"
if [[ "$help_output" == *"record"* ]] && [[ "$help_output" == *"replay"* ]] && [[ "$help_output" == *"list"* ]]; then
  tap_pass "CLI help responds correctly"
else
  tap_fail "CLI help responds correctly"
fi

# -----------------------------------------------------------------------
# Test 12: Config has demo entries
# -----------------------------------------------------------------------
CONFIG_PY="$(cygpath -m "$PROJECT_ROOT/didio.config.json" 2>/dev/null || echo "$PROJECT_ROOT/didio.config.json")"
demo_config="$(python3 -c "
import json
with open('$CONFIG_PY') as f: d = json.load(f)
dc = d.get('demo', {})
print('sessions_dir' in dc and 'default_speed' in dc and 'typing_speed_ms' in dc)
")"

if [[ "$demo_config" == "True" ]]; then
  tap_pass "config has demo entries"
else
  tap_fail "config has demo entries"
fi

# -- Cleanup test session --
rm -rf "$PROJECT_ROOT/logs/demo-sessions/$SESSION_NAME"

# -- Summary --
echo ""
echo "# F74 Video Demo: $PASS/$TESTS passed, $FAIL failed"
[[ $FAIL -eq 0 ]] && exit 0 || exit 1
