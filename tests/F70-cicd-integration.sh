#!/usr/bin/env bash
# tests/F70-cicd-integration.sh -- E2E tests for CI/CD Pipeline Integration (F70)
# TAP output format
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

# Create isolated test environment
TEST_DIR="$(mktemp -d)"
trap 'rm -rf "$TEST_DIR"' EXIT

# Copy necessary files
mkdir -p "$TEST_DIR/bin" "$TEST_DIR/lib" "$TEST_DIR/templates" \
         "$TEST_DIR/logs/agents" "$TEST_DIR/tasks/features/F99-test-feature" \
         "$TEST_DIR/tests"

cp "$PROJECT_ROOT/lib/cicd-engine.sh" "$TEST_DIR/lib/"
cp "$PROJECT_ROOT/bin/didio-cicd.sh" "$TEST_DIR/bin/"
cp "$PROJECT_ROOT/templates/github-workflow-base.yml" "$TEST_DIR/templates/"
cp "$PROJECT_ROOT/templates/github-workflow-feature.yml" "$TEST_DIR/templates/"
cp "$PROJECT_ROOT/templates/jenkins-pipeline.groovy" "$TEST_DIR/templates/"

# Create a test config with cicd block
cat > "$TEST_DIR/didio.config.json" <<'JEOF'
{
  "turbo": false,
  "pipeline": {
    "state_dir": "logs/agents"
  },
  "dob": {
    "enabled": false
  },
  "cicd": {
    "enabled": false,
    "github_actions": {
      "enabled": false,
      "workflow_dir": ".github/workflows",
      "trigger_on": ["pull_request"],
      "runner": "ubuntu-latest",
      "claude_model": "sonnet",
      "timeout_minutes": 30,
      "post_results_as": "comment",
      "fail_on_regression": true
    },
    "jenkins": {
      "enabled": false,
      "webhook_url": "",
      "auth_method": "token",
      "job_name": "didio-pipeline",
      "trigger_on_promote": true,
      "poll_interval_seconds": 30
    },
    "results": {
      "post_to_pr": true,
      "post_to_slack": false,
      "include_dob_scores": true,
      "include_test_summary": true
    }
  }
}
JEOF

# Create a fake pipeline state file for results tests
cat > "$TEST_DIR/logs/agents/pipeline-F99.state.json" <<'JEOF'
{
  "feature": "F99",
  "started_at": "2026-11-29T10:00:00Z",
  "updated_at": "2026-11-29T10:30:00Z",
  "stage": "",
  "stage_detail": "",
  "status": "completed",
  "stages_completed": ["handler_gate", "architect", "readiness", "tea", "waves", "techlead", "qa", "post_review"],
  "stages_remaining": [],
  "current_wave": null,
  "total_waves": 2,
  "exit_code": 0,
  "error": null,
  "paused_at": null,
  "resume_from": null
}
JEOF

# Set env
export DIDIO_PROJECT_ROOT="$TEST_DIR"
export DIDIO_HOME="$TEST_DIR"
export PYTHONPATH="$TEST_DIR/lib${PYTHONPATH:+:$PYTHONPATH}"

chmod +x "$TEST_DIR/bin/didio-cicd.sh"

PASS=0
FAIL=0
TEST_NUM=0

tap_plan() {
  echo "1..$1"
}

tap_pass() {
  TEST_NUM=$((TEST_NUM + 1))
  PASS=$((PASS + 1))
  echo "ok $TEST_NUM - $1"
}

tap_fail() {
  TEST_NUM=$((TEST_NUM + 1))
  FAIL=$((FAIL + 1))
  echo "not ok $TEST_NUM - $1"
  if [[ -n "${2:-}" ]]; then
    echo "  # $2"
  fi
}

tap_plan 15

# ---------------------------------------------------------------------------
# Test 1: cicd block exists in didio.config.json
# ---------------------------------------------------------------------------
if python3 -c "
import json, sys
with open(sys.argv[1], 'r', encoding='utf-8') as f:
    cfg = json.load(f)
assert 'cicd' in cfg, 'cicd key missing'
assert 'github_actions' in cfg['cicd'], 'github_actions missing'
assert 'jenkins' in cfg['cicd'], 'jenkins missing'
assert 'results' in cfg['cicd'], 'results missing'
" "$PROJECT_ROOT/didio.config.json" 2>/dev/null; then
  tap_pass "Config: cicd block exists in didio.config.json"
else
  tap_fail "Config: cicd block exists in didio.config.json"
fi

# ---------------------------------------------------------------------------
# Test 2: CLI dispatch entry exists in bin/didio
# ---------------------------------------------------------------------------
if grep -q 'cicd)' "$PROJECT_ROOT/bin/didio" 2>/dev/null; then
  tap_pass "CLI dispatch: didio cicd entry exists in bin/didio"
else
  tap_fail "CLI dispatch: didio cicd entry exists in bin/didio"
fi

# ---------------------------------------------------------------------------
# Test 3: Engine lib exists and sources
# ---------------------------------------------------------------------------
if [[ -f "$PROJECT_ROOT/lib/cicd-engine.sh" ]]; then
  # Test sourcing in a subshell
  if (
    export DIDIO_PROJECT_ROOT="$TEST_DIR"
    # Reset guard so we can source again
    unset _CICD_ENGINE_LOADED
    source "$PROJECT_ROOT/lib/cicd-engine.sh"
    type cicd_is_enabled &>/dev/null
  ); then
    tap_pass "Engine lib: lib/cicd-engine.sh exists and sources correctly"
  else
    tap_fail "Engine lib: lib/cicd-engine.sh sources but functions missing"
  fi
else
  tap_fail "Engine lib: lib/cicd-engine.sh does not exist"
fi

# ---------------------------------------------------------------------------
# Test 4: CLI script exists
# ---------------------------------------------------------------------------
if [[ -f "$PROJECT_ROOT/bin/didio-cicd.sh" ]]; then
  tap_pass "CLI script: bin/didio-cicd.sh exists"
else
  tap_fail "CLI script: bin/didio-cicd.sh does not exist"
fi

# ---------------------------------------------------------------------------
# Test 5: Template github-workflow-base.yml exists
# ---------------------------------------------------------------------------
if [[ -f "$PROJECT_ROOT/templates/github-workflow-base.yml" ]]; then
  tap_pass "Templates: github-workflow-base.yml exists"
else
  tap_fail "Templates: github-workflow-base.yml does not exist"
fi

# ---------------------------------------------------------------------------
# Test 6: Template github-workflow-feature.yml exists
# ---------------------------------------------------------------------------
if [[ -f "$PROJECT_ROOT/templates/github-workflow-feature.yml" ]]; then
  tap_pass "Templates: github-workflow-feature.yml exists"
else
  tap_fail "Templates: github-workflow-feature.yml does not exist"
fi

# ---------------------------------------------------------------------------
# Test 7: Template jenkins-pipeline.groovy exists
# ---------------------------------------------------------------------------
if [[ -f "$PROJECT_ROOT/templates/jenkins-pipeline.groovy" ]]; then
  tap_pass "Templates: jenkins-pipeline.groovy exists"
else
  tap_fail "Templates: jenkins-pipeline.groovy does not exist"
fi

# ---------------------------------------------------------------------------
# Test 8: Status when disabled shows disabled message
# ---------------------------------------------------------------------------
STATUS_OUT=$(
  unset _CICD_ENGINE_LOADED
  source "$TEST_DIR/lib/cicd-engine.sh"
  cicd_config_summary 2>&1
)
if echo "$STATUS_OUT" | grep -q "false" && echo "$STATUS_OUT" | grep -q "CI/CD Integration Status"; then
  tap_pass "Status: shows disabled message when cicd.enabled=false"
else
  tap_fail "Status: shows disabled message when cicd.enabled=false" "$STATUS_OUT"
fi

# ---------------------------------------------------------------------------
# Test 9: Generate produces valid YAML workflow file
# ---------------------------------------------------------------------------
GEN_DIR="$TEST_DIR/.github/workflows"
rm -rf "$GEN_DIR"
(
  unset _CICD_ENGINE_LOADED
  source "$TEST_DIR/lib/cicd-engine.sh"
  cicd_generate_github_reusable >/dev/null 2>&1
)
if [[ -f "$GEN_DIR/didio-base.yml" ]]; then
  # Check it has valid YAML-ish content (name: key)
  if grep -q "name:" "$GEN_DIR/didio-base.yml"; then
    tap_pass "Generate: produces valid YAML base workflow file"
  else
    tap_fail "Generate: base workflow file missing name: key"
  fi
else
  tap_fail "Generate: did not produce .github/workflows/didio-base.yml"
fi

# ---------------------------------------------------------------------------
# Test 10: Generate --feature produces feature-specific workflow
# ---------------------------------------------------------------------------
(
  unset _CICD_ENGINE_LOADED
  source "$TEST_DIR/lib/cicd-engine.sh"
  cicd_generate_github_workflow "F99" >/dev/null 2>&1
)
if [[ -f "$GEN_DIR/didio-F99.yml" ]]; then
  if grep -q "F99" "$GEN_DIR/didio-F99.yml"; then
    tap_pass "Generate --feature: produces feature-specific workflow with correct ID"
  else
    tap_fail "Generate --feature: workflow file does not contain feature ID"
  fi
else
  tap_fail "Generate --feature: did not produce didio-F99.yml"
fi

# ---------------------------------------------------------------------------
# Test 11: Results format produces markdown
# ---------------------------------------------------------------------------
RESULTS_OUT=$(
  unset _CICD_ENGINE_LOADED
  source "$TEST_DIR/lib/cicd-engine.sh"
  cicd_format_results "F99" 2>&1
)
if echo "$RESULTS_OUT" | grep -q "## didio Pipeline Results: F99"; then
  tap_pass "Results format: formats pipeline state as markdown"
else
  tap_fail "Results format: formats pipeline state as markdown" "$RESULTS_OUT"
fi

# ---------------------------------------------------------------------------
# Test 12: Results format includes feature ID, status, stages
# ---------------------------------------------------------------------------
if echo "$RESULTS_OUT" | grep -q "PASS" && \
   echo "$RESULTS_OUT" | grep -q "F99" && \
   echo "$RESULTS_OUT" | grep -q "Stage"; then
  tap_pass "Results format: includes feature ID, status, stages"
else
  tap_fail "Results format: includes feature ID, status, stages"
fi

# ---------------------------------------------------------------------------
# Test 13: Config summary displays correctly
# ---------------------------------------------------------------------------
SUMMARY_OUT=$(
  unset _CICD_ENGINE_LOADED
  source "$TEST_DIR/lib/cicd-engine.sh"
  cicd_config_summary 2>&1
)
if echo "$SUMMARY_OUT" | grep -q "Master switch" && \
   echo "$SUMMARY_OUT" | grep -q "GitHub Actions" && \
   echo "$SUMMARY_OUT" | grep -q "Jenkins"; then
  tap_pass "Config summary: displays all integration sections"
else
  tap_fail "Config summary: displays all integration sections"
fi

# ---------------------------------------------------------------------------
# Test 14: Help text in bin/didio mentions cicd
# ---------------------------------------------------------------------------
if grep -q "cicd" "$PROJECT_ROOT/bin/didio" 2>/dev/null; then
  tap_pass "Help text: bin/didio help mentions cicd"
else
  tap_fail "Help text: bin/didio help mentions cicd"
fi

# ---------------------------------------------------------------------------
# Test 15: Regression check runs (DOB disabled = skip gracefully)
# ---------------------------------------------------------------------------
REG_OUT=$(
  unset _CICD_ENGINE_LOADED
  source "$TEST_DIR/lib/cicd-engine.sh"
  cicd_check_regression "F99" 2>&1
)
REG_EXIT=$?
if [[ $REG_EXIT -eq 0 ]] && echo "$REG_OUT" | grep -qi "disabled\|skipping"; then
  tap_pass "Regression check: skips gracefully when DOB disabled"
else
  tap_fail "Regression check: skips gracefully when DOB disabled" "exit=$REG_EXIT output=$REG_OUT"
fi

# ---------------------------------------------------------------------------
# Summary
# ---------------------------------------------------------------------------
echo ""
echo "# Tests: $TEST_NUM | Pass: $PASS | Fail: $FAIL"

if [[ $FAIL -gt 0 ]]; then
  exit 1
fi
exit 0
