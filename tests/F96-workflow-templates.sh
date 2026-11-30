#!/usr/bin/env bash
# F96 -- Workflow Templates E2E Tests (12 TAP)
set -euo pipefail

PASS=0; FAIL=0; TOTAL=0
_pass() { PASS=$((PASS+1)); TOTAL=$((TOTAL+1)); echo "  PASS: $1"; }
_fail() { FAIL=$((FAIL+1)); TOTAL=$((TOTAL+1)); echo "  FAIL: $1"; }

FIXTURE_DIR="$(mktemp -d)"
trap 'rm -rf "$FIXTURE_DIR"' EXIT

export DIDIO_PROJECT_ROOT="$FIXTURE_DIR"
export PROJECT_ROOT="$FIXTURE_DIR"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export DIDIO_HOME="$SCRIPT_DIR"
export PYTHONPATH="${SCRIPT_DIR}/lib${PYTHONPATH:+:$PYTHONPATH}"

_native_path() {
  if command -v cygpath &>/dev/null; then cygpath -m "$1"; else echo "$1"; fi
}

# Create minimal config
cat > "$FIXTURE_DIR/didio.config.json" <<'JSON'
{
  "workflows": {
    "enabled": true,
    "custom_templates_dir": "",
    "default_workflow": "feature"
  },
  "providers": { "claude": { "bin": "claude", "default": true, "enabled": true, "api_key_env": "ANTHROPIC_API_KEY" } },
  "models": { "architect": { "model": "opus", "fallback": "sonnet" } }
}
JSON

# Copy workflow templates to fixture
mkdir -p "$FIXTURE_DIR/agents/workflows"
cp "$SCRIPT_DIR/agents/workflows/"*-workflow.md "$FIXTURE_DIR/agents/workflows/"

# Create needed dirs
mkdir -p "$FIXTURE_DIR/logs/agents"
mkdir -p "$FIXTURE_DIR/tasks/features"

# Source the library
# shellcheck disable=SC1091
source "$SCRIPT_DIR/lib/workflow-templates.sh"

echo "=== F96 Workflow Templates E2E Tests ==="

# --- Test 1: lib/workflow-templates.sh exists ---
if [[ -f "$SCRIPT_DIR/lib/workflow-templates.sh" ]]; then
  _pass "T01 lib/workflow-templates.sh exists"
else
  _fail "T01 lib/workflow-templates.sh exists"
fi

# --- Test 2: bin/didio-workflow.sh exists ---
if [[ -f "$SCRIPT_DIR/bin/didio-workflow.sh" ]]; then
  _pass "T02 bin/didio-workflow.sh exists"
else
  _fail "T02 bin/didio-workflow.sh exists"
fi

# --- Test 3: All 5 template files exist ---
ALL_EXIST=1
for tmpl in bugfix refactor migration hotfix spike; do
  if [[ ! -f "$SCRIPT_DIR/agents/workflows/${tmpl}-workflow.md" ]]; then
    ALL_EXIST=0
    break
  fi
done
if [[ $ALL_EXIST -eq 1 ]]; then
  _pass "T03 All 5 new template files exist"
else
  _fail "T03 All 5 new template files exist"
fi

# --- Test 4: workflow_list returns 6 templates ---
LIST_OUT="$(workflow_list 2>/dev/null || echo "[]")"
COUNT="$(echo "$LIST_OUT" | python3 -c "import json,sys; print(len(json.load(sys.stdin)))" 2>/dev/null || echo "0")"
if [[ "$COUNT" -eq 6 ]]; then
  _pass "T04 workflow_list returns 6 templates (5 new + feature)"
else
  _fail "T04 workflow_list returns 6 templates (got $COUNT)"
fi

# --- Test 5: workflow_describe shows correct stages for bugfix ---
DESC_OUT="$(workflow_describe bugfix 2>/dev/null || echo "")"
if echo "$DESC_OUT" | grep -q "developer" && echo "$DESC_OUT" | grep -q "qa"; then
  _pass "T05 workflow_describe shows correct stages for bugfix"
else
  _fail "T05 workflow_describe shows correct stages for bugfix"
fi

# --- Test 6: workflow_describe shows correct stages for spike ---
DESC_OUT="$(workflow_describe spike 2>/dev/null || echo "")"
if echo "$DESC_OUT" | grep -q "architect"; then
  _pass "T06 workflow_describe shows correct stages for spike"
else
  _fail "T06 workflow_describe shows correct stages for spike"
fi

# --- Test 7: workflow_apply creates task manifest ---
APPLY_OUT="$(workflow_apply bugfix F99 2>/dev/null || echo "")"
if [[ -f "$FIXTURE_DIR/tasks/features/F99/F99-README.md" ]]; then
  _pass "T07 workflow_apply creates task manifest"
else
  _fail "T07 workflow_apply creates task manifest"
fi

# --- Test 8: workflow_validate passes for valid template ---
VAL_OUT="$(workflow_validate feature 2>/dev/null || echo "ERROR")"
if echo "$VAL_OUT" | grep -qi "valid"; then
  _pass "T08 workflow_validate passes for valid template"
else
  _fail "T08 workflow_validate passes for valid template"
fi

# --- Test 9: _wft_scan_templates reports correct count ---
SCAN_OUT="$(_wft_scan_templates 2>/dev/null || echo "{}")"
SCAN_TOTAL="$(echo "$SCAN_OUT" | python3 -c "import json,sys; print(json.load(sys.stdin).get('total',0))" 2>/dev/null || echo "0")"
if [[ "$SCAN_TOTAL" -eq 6 ]]; then
  _pass "T09 _wft_scan_templates reports 6 templates"
else
  _fail "T09 _wft_scan_templates reports correct count (got $SCAN_TOTAL)"
fi

# --- Test 10: hotfix template has single wave ---
HOTFIX_CONTENT="$(cat "$SCRIPT_DIR/agents/workflows/hotfix-workflow.md" 2>/dev/null || echo "")"
if echo "$HOTFIX_CONTENT" | grep -qi "single.wave\|single wave"; then
  _pass "T10 hotfix template has single wave"
else
  _fail "T10 hotfix template has single wave"
fi

# --- Test 11: migration template mentions rollback ---
MIGRATION_CONTENT="$(cat "$SCRIPT_DIR/agents/workflows/migration-workflow.md" 2>/dev/null || echo "")"
if echo "$MIGRATION_CONTENT" | grep -qi "rollback"; then
  _pass "T11 migration template mentions rollback"
else
  _fail "T11 migration template mentions rollback"
fi

# --- Test 12: Config validation accepts workflows key ---
VAL_RESULT="$(cd "$FIXTURE_DIR" && source "$SCRIPT_DIR/lib/validate-config.sh" && validate_config "$FIXTURE_DIR/didio.config.json" 2>&1 || echo "VALIDATION_ERROR")"
if echo "$VAL_RESULT" | grep -q "VALIDATION_ERROR"; then
  _fail "T12 Config validation accepts workflows key"
elif echo "$VAL_RESULT" | grep -q 'unknown top-level key "workflows"'; then
  _fail "T12 Config validation accepts workflows key (workflows flagged as unknown)"
else
  _pass "T12 Config validation accepts workflows key"
fi

echo ""
echo "=== RESULTS: $PASS/$TOTAL passed, $FAIL failed ==="
[[ $FAIL -eq 0 ]] && exit 0 || exit 1
