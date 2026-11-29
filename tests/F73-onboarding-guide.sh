#!/usr/bin/env bash
# tests/F73-onboarding-guide.sh -- E2E tests for Onboarding Guide (F73)
# TAP output format
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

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

tap_plan 12

# ---------------------------------------------------------------------------
# Test 1: Onboarding README exists
# ---------------------------------------------------------------------------
if [[ -f "$PROJECT_ROOT/docs/onboarding/README.md" ]]; then
  tap_pass "docs/onboarding/README.md exists"
else
  tap_fail "docs/onboarding/README.md exists"
fi

# ---------------------------------------------------------------------------
# Test 2: Quick reference exists
# ---------------------------------------------------------------------------
if [[ -f "$PROJECT_ROOT/docs/onboarding/quick-reference.md" ]]; then
  tap_pass "docs/onboarding/quick-reference.md exists"
else
  tap_fail "docs/onboarding/quick-reference.md exists"
fi

# ---------------------------------------------------------------------------
# Test 3: Example config exists
# ---------------------------------------------------------------------------
if [[ -f "$PROJECT_ROOT/docs/onboarding/example-didio-config.json" ]]; then
  tap_pass "docs/onboarding/example-didio-config.json exists"
else
  tap_fail "docs/onboarding/example-didio-config.json exists"
fi

# ---------------------------------------------------------------------------
# Test 4: Example config is valid JSON
# ---------------------------------------------------------------------------
_native_path() { command -v cygpath &>/dev/null && cygpath -m "$1" || echo "$1"; }
_NATIVE_ROOT="$(_native_path "$PROJECT_ROOT")"
if CFG_PATH="$_NATIVE_ROOT/docs/onboarding/example-didio-config.json" python3 -c "import json, os; json.load(open(os.environ['CFG_PATH']))" 2>/dev/null; then
  tap_pass "example-didio-config.json is valid JSON"
else
  tap_fail "example-didio-config.json is valid JSON"
fi

# ---------------------------------------------------------------------------
# Test 5: Example config has required keys (models, providers)
# ---------------------------------------------------------------------------
key_check="$(CFG_PATH="$_NATIVE_ROOT/docs/onboarding/example-didio-config.json" python3 -c "
import json, os
with open(os.environ['CFG_PATH']) as f:
    cfg = json.load(f)
required = ['models', 'providers', 'pipeline', 'meta_agents', 'negotiation']
missing = [k for k in required if k not in cfg]
print('OK' if not missing else f'MISSING: {missing}')
" 2>&1)"
if [[ "$key_check" == "OK" ]]; then
  tap_pass "example config has required keys (models, providers, pipeline, meta_agents, negotiation)"
else
  tap_fail "example config has required keys" "$key_check"
fi

# ---------------------------------------------------------------------------
# Test 6: Architecture diagram exists
# ---------------------------------------------------------------------------
if [[ -f "$PROJECT_ROOT/docs/diagrams/F73-architecture.mmd" ]]; then
  tap_pass "docs/diagrams/F73-architecture.mmd exists"
else
  tap_fail "docs/diagrams/F73-architecture.mmd exists"
fi

# ---------------------------------------------------------------------------
# Test 7: Journey diagram exists
# ---------------------------------------------------------------------------
if [[ -f "$PROJECT_ROOT/docs/diagrams/F73-journey.mmd" ]]; then
  tap_pass "docs/diagrams/F73-journey.mmd exists"
else
  tap_fail "docs/diagrams/F73-journey.mmd exists"
fi

# ---------------------------------------------------------------------------
# Test 8: Diagrams contain valid Mermaid syntax (basic check: graph keyword)
# ---------------------------------------------------------------------------
arch_has_graph=$(grep -c "^graph\|^%%{" "$PROJECT_ROOT/docs/diagrams/F73-architecture.mmd" 2>/dev/null || echo 0)
journey_has_graph=$(grep -c "^graph\|^%%{" "$PROJECT_ROOT/docs/diagrams/F73-journey.mmd" 2>/dev/null || echo 0)
if [[ "$arch_has_graph" -gt 0 ]] && [[ "$journey_has_graph" -gt 0 ]]; then
  tap_pass "Mermaid diagrams contain valid graph declarations"
else
  tap_fail "Mermaid diagrams contain valid graph declarations" "arch=$arch_has_graph journey=$journey_has_graph"
fi

# ---------------------------------------------------------------------------
# Test 9: Key didio subcommands mentioned in quick-reference exist in bin/didio
# ---------------------------------------------------------------------------
# Extract subcommand names from quick-reference table rows (first column after backtick-didio)
commands_to_check=(
  "run-pipeline"
  "spawn-agent"
  "run-wave"
  "pipeline-status"
  "pipeline-pause"
  "pipeline-resume"
  "board"
  "warroom"
  "blackhawk"
  "squad"
  "bravo"
  "charlie"
  "delta"
  "echo"
  "handler"
  "gatekeeper"
  "dob-run"
  "dob-score"
  "dob-regression"
  "learnings-export"
  "learnings-import"
  "machine-scan"
  "demo"
  "version"
  "help"
)

missing_cmds=()
for cmd in "${commands_to_check[@]}"; do
  if ! grep -q "$cmd" "$PROJECT_ROOT/bin/didio" 2>/dev/null; then
    missing_cmds+=("$cmd")
  fi
done

if [[ ${#missing_cmds[@]} -eq 0 ]]; then
  tap_pass "All key subcommands in quick-reference exist in bin/didio (${#commands_to_check[@]} checked)"
else
  tap_fail "All key subcommands in quick-reference exist in bin/didio" "missing: ${missing_cmds[*]}"
fi

# ---------------------------------------------------------------------------
# Test 10: Onboarding guide covers all required sections
# ---------------------------------------------------------------------------
sections_to_check=(
  "Prerequisites"
  "Quick Start"
  "Configuration Guide"
  "First Feature Pipeline"
  "Board System"
  "Agent Hierarchy"
  "Customization"
  "Troubleshooting"
)

missing_sections=()
for section in "${sections_to_check[@]}"; do
  if ! grep -qi "$section" "$PROJECT_ROOT/docs/onboarding/README.md" 2>/dev/null; then
    missing_sections+=("$section")
  fi
done

if [[ ${#missing_sections[@]} -eq 0 ]]; then
  tap_pass "Onboarding guide covers all 8 required sections"
else
  tap_fail "Onboarding guide covers all 8 required sections" "missing: ${missing_sections[*]}"
fi

# ---------------------------------------------------------------------------
# Test 11: Feature README exists with done status
# ---------------------------------------------------------------------------
if [[ -f "$PROJECT_ROOT/tasks/features/F73-onboarding-guide/F73-README.md" ]]; then
  if grep -q "done" "$PROJECT_ROOT/tasks/features/F73-onboarding-guide/F73-README.md"; then
    tap_pass "F73-README.md exists with done status"
  else
    tap_fail "F73-README.md exists with done status" "file exists but status is not done"
  fi
else
  tap_fail "F73-README.md exists with done status" "file not found"
fi

# ---------------------------------------------------------------------------
# Test 12: README.md references F73
# ---------------------------------------------------------------------------
if grep -q "F73" "$PROJECT_ROOT/README.md" 2>/dev/null; then
  tap_pass "Project README.md references F73"
else
  tap_fail "Project README.md references F73"
fi

# ---------------------------------------------------------------------------
# Summary
# ---------------------------------------------------------------------------
echo ""
echo "# $PASS passed, $FAIL failed out of $TEST_NUM tests"
if [[ $FAIL -gt 0 ]]; then
  exit 1
fi
