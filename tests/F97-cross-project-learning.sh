#!/usr/bin/env bash
# F97 -- Cross-Project Learning E2E Tests (12 TAP)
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

# -- Create config fixture --
cat > "$FIXTURE_DIR/didio.config.json" <<'JSON'
{
  "cross_learning": {
    "enabled": true,
    "global_store_path": "GLOBAL_STORE_PLACEHOLDER",
    "min_projects_for_patterns": 2,
    "auto_seed_on_sync": false
  },
  "mesh": {
    "enabled": true,
    "registry_path": "REGISTRY_PLACEHOLDER"
  },
  "meta_agents": {
    "blackhawk_november": {
      "enabled": true,
      "observes": ["handler", "gatekeeper"],
      "can_raise_cards": true,
      "monitoring_interval_minutes": 60
    }
  },
  "providers": { "claude": { "bin": "claude", "default": true, "enabled": true, "api_key_env": "ANTHROPIC_API_KEY" } },
  "models": {
    "architect": { "model": "opus", "fallback": "sonnet" },
    "november": { "model": "sonnet", "fallback": "haiku", "effort": "medium" }
  }
}
JSON

# -- Setup global store and registry paths in config --
GLOBAL_STORE="$FIXTURE_DIR/global-learnings"
REGISTRY_FILE="$FIXTURE_DIR/mesh-registry.json"
mkdir -p "$GLOBAL_STORE"

# Fix paths in config (use native paths for python)
GLOBAL_STORE_PY="$(_native_path "$GLOBAL_STORE")"
REGISTRY_PY="$(_native_path "$REGISTRY_FILE")"
CONFIG_PY="$(_native_path "$FIXTURE_DIR/didio.config.json")"

python3 -c "
import json, sys
with open(sys.argv[1], 'r') as f: d = json.load(f)
d['cross_learning']['global_store_path'] = sys.argv[2]
d['mesh']['registry_path'] = sys.argv[3]
with open(sys.argv[1], 'w') as f: json.dump(d, f, indent=2)
" "$CONFIG_PY" "$GLOBAL_STORE_PY" "$REGISTRY_PY"

# -- Create two project fixtures with shared learnings --
PROJECT_A="$FIXTURE_DIR/project-alpha"
PROJECT_B="$FIXTURE_DIR/project-bravo"

mkdir -p "$PROJECT_A/memory/agent-learnings"
mkdir -p "$PROJECT_B/memory/agent-learnings"

# Project Alpha learnings
cat > "$PROJECT_A/memory/agent-learnings/developer.md" <<'MD'
# Developer Learnings

## F10 Initial Setup
- Always validate JSON input before processing to avoid runtime crashes
- Use structured logging with correlation IDs for traceability
- Unique learning only in project alpha about config merging

## F11 Refactoring
- Run lint checks before committing to catch formatting issues early
MD

cat > "$PROJECT_A/memory/agent-learnings/qa.md" <<'MD'
# QA Learnings

## F10 Initial Setup
- Always validate JSON input before processing to avoid runtime crashes
- Ensure tests cover both happy path and error scenarios
MD

# Project Bravo learnings (shares "validate JSON" pattern with Alpha)
cat > "$PROJECT_B/memory/agent-learnings/developer.md" <<'MD'
# Developer Learnings

## F20 Backend API
- Always validate JSON input before processing to avoid runtime crashes
- Use connection pooling for database access to improve performance
- Unique learning only in project bravo about deployment scripts

## F21 Frontend
- Run lint checks before committing to catch formatting issues early
MD

cat > "$PROJECT_B/memory/agent-learnings/qa.md" <<'MD'
# QA Learnings

## F20 Backend API
- Always validate JSON input before processing to avoid runtime crashes
- Monitor memory usage during load tests for regression detection
MD

# -- Create current project learnings (subset of global) --
mkdir -p "$FIXTURE_DIR/memory/agent-learnings"
cat > "$FIXTURE_DIR/memory/agent-learnings/developer.md" <<'MD'
# Developer Learnings

## F01 Bootstrap
- Always validate JSON input before processing to avoid runtime crashes
MD

# -- Create mesh registry pointing to both projects --
python3 -c "
import json, sys
projects = [
    {'name': 'project-alpha', 'path': sys.argv[1]},
    {'name': 'project-bravo', 'path': sys.argv[2]}
]
with open(sys.argv[3], 'w') as f:
    json.dump({'projects': projects}, f, indent=2)
" "$(_native_path "$PROJECT_A")" "$(_native_path "$PROJECT_B")" "$REGISTRY_PY"

# -- Create pipeline state fixtures for effectiveness correlation --
mkdir -p "$FIXTURE_DIR/logs/agents"

python3 -c "
import json, sys, os
state_dir = sys.argv[1]

# Successful feature (after learnings exist)
with open(os.path.join(state_dir, 'pipeline-F05.state.json'), 'w') as f:
    json.dump({
        'feature': 'F05', 'status': 'done', 'exit_code': 0,
        'updated_at': '2026-11-28T10:00:00Z', 'stages': {}
    }, f)

# Another successful feature
with open(os.path.join(state_dir, 'pipeline-F06.state.json'), 'w') as f:
    json.dump({
        'feature': 'F06', 'status': 'done', 'exit_code': 0,
        'updated_at': '2026-11-29T10:00:00Z', 'stages': {}
    }, f)
" "$(_native_path "$FIXTURE_DIR/logs/agents")"

# -- Seed global store with extra learnings (for gap detection) --
cat > "$GLOBAL_STORE/developer.md" <<'MD'
# Developer Global Learnings

## From project-alpha
- Always validate JSON input before processing to avoid runtime crashes
- Use structured logging with correlation IDs for traceability

## From project-bravo
- Use connection pooling for database access to improve performance
MD

cat > "$GLOBAL_STORE/qa.md" <<'MD'
# QA Global Learnings

## From project-alpha
- Ensure tests cover both happy path and error scenarios

## From project-bravo
- Monitor memory usage during load tests for regression detection
MD

# -- Source the library --
source "$SCRIPT_DIR/lib/november-learning.sh"

echo "=== F97 Cross-Project Learning Tests ==="
echo ""

# --- Test 1: lib/november-learning.sh exists ---
if [[ -f "$SCRIPT_DIR/lib/november-learning.sh" ]]; then
  _pass "1 - lib/november-learning.sh exists"
else
  _fail "1 - lib/november-learning.sh exists"
fi

# --- Test 2: bin/didio-november-learn.sh exists ---
if [[ -f "$SCRIPT_DIR/bin/didio-november-learn.sh" ]]; then
  _pass "2 - bin/didio-november-learn.sh exists"
else
  _fail "2 - bin/didio-november-learn.sh exists"
fi

# --- Test 3: _november_scan_patterns detects recurring pattern ---
_november_scan_patterns
PAT_OUT="$_NOV_PATTERNS_FINDINGS"
if echo "$PAT_OUT" | python3 -c "
import json, sys
findings = json.loads(sys.stdin.read())
patterns = [f for f in findings if f.get('type') == 'recurring_pattern']
# Should find 'validate JSON input' pattern in both projects
found = any('validate json' in p.get('pattern','').lower() for p in patterns)
sys.exit(0 if found else 1)
" 2>/dev/null; then
  _pass "3 - _november_scan_patterns detects recurring pattern"
else
  _fail "3 - _november_scan_patterns detects recurring pattern"
fi

# --- Test 4: _november_scan_patterns ignores unique patterns ---
if echo "$PAT_OUT" | python3 -c "
import json, sys
findings = json.loads(sys.stdin.read())
patterns = [f for f in findings if f.get('type') == 'recurring_pattern']
# Should NOT find patterns unique to one project
unique_found = any('config merging' in p.get('pattern','').lower() for p in patterns)
sys.exit(0 if not unique_found else 1)
" 2>/dev/null; then
  _pass "4 - _november_scan_patterns ignores unique-to-one-project patterns"
else
  _fail "4 - _november_scan_patterns ignores unique-to-one-project patterns"
fi

# --- Test 5: _november_scan_effectiveness reports correlation ---
_november_scan_effectiveness
EFF_OUT="$_NOV_EFFECTIVENESS_FINDINGS"
if echo "$EFF_OUT" | python3 -c "
import json, sys
findings = json.loads(sys.stdin.read())
has_corr = any(f.get('type') == 'effectiveness_correlation' for f in findings)
sys.exit(0 if has_corr else 1)
" 2>/dev/null; then
  _pass "5 - _november_scan_effectiveness reports correlation"
else
  _fail "5 - _november_scan_effectiveness reports correlation"
fi

# --- Test 6: _november_scan_gaps finds missing learnings ---
_november_scan_gaps
GAPS_OUT="$_NOV_GAPS_FINDINGS"
if echo "$GAPS_OUT" | python3 -c "
import json, sys
findings = json.loads(sys.stdin.read())
gaps = [f for f in findings if f.get('type') == 'learning_gap']
# Should find learnings in global store not in current project
# e.g., 'connection pooling' or 'memory usage'
sys.exit(0 if len(gaps) > 0 else 1)
" 2>/dev/null; then
  _pass "6 - _november_scan_gaps finds missing learnings"
else
  _fail "6 - _november_scan_gaps finds missing learnings"
fi

# --- Test 7: _november_scan_seed generates seed data ---
_november_scan_seed
SEED_OUT="$_NOV_SEED_FINDINGS"
if echo "$SEED_OUT" | python3 -c "
import json, sys
findings = json.loads(sys.stdin.read())
has_seed = any(f.get('type') == 'seed_available' for f in findings)
sys.exit(0 if has_seed else 1)
" 2>/dev/null; then
  _pass "7 - _november_scan_seed generates seed data"
else
  _fail "7 - _november_scan_seed generates seed data"
fi

# --- Test 8: november_export writes to global store ---
# Create a fresh global store for export test
EXPORT_STORE="$FIXTURE_DIR/export-store"
mkdir -p "$EXPORT_STORE"

# Temporarily override the global store path
python3 -c "
import json, sys
with open(sys.argv[1], 'r') as f: d = json.load(f)
d['cross_learning']['global_store_path'] = sys.argv[2]
with open(sys.argv[1], 'w') as f: json.dump(d, f, indent=2)
" "$CONFIG_PY" "$(_native_path "$EXPORT_STORE")"

# Reload library to pick up new config
_NOVEMBER_LEARNING_LOADED=""
source "$SCRIPT_DIR/lib/november-learning.sh"

EXPORT_OUT="$(november_export 2>&1)"
if [[ -f "$EXPORT_STORE/developer.md" ]] && echo "$EXPORT_OUT" | grep -q "Exported"; then
  _pass "8 - november_export writes to global store"
else
  _fail "8 - november_export writes to global store"
fi

# --- Test 9: november_seed copies to target project ---
TARGET_PROJECT="$FIXTURE_DIR/target-project"
mkdir -p "$TARGET_PROJECT"

# Restore global store path for seed test
python3 -c "
import json, sys
with open(sys.argv[1], 'r') as f: d = json.load(f)
d['cross_learning']['global_store_path'] = sys.argv[2]
with open(sys.argv[1], 'w') as f: json.dump(d, f, indent=2)
" "$CONFIG_PY" "$GLOBAL_STORE_PY"
_NOVEMBER_LEARNING_LOADED=""
source "$SCRIPT_DIR/lib/november-learning.sh"

SEED_CMD_OUT="$(november_seed "$TARGET_PROJECT" 2>&1)"
if [[ -d "$TARGET_PROJECT/memory/agent-learnings" ]] && echo "$SEED_CMD_OUT" | grep -q "Seeded"; then
  _pass "9 - november_seed copies to target project"
else
  _fail "9 - november_seed copies to target project"
fi

# --- Test 10: november_patterns prints human-readable output ---
PAT_CMD_OUT="$(november_patterns 2>&1)"
if echo "$PAT_CMD_OUT" | grep -q "CROSS-PROJECT LEARNING PATTERNS"; then
  _pass "10 - november_patterns prints human-readable output"
else
  _fail "10 - november_patterns prints human-readable output"
fi

# --- Test 11: november_scan_all produces report JSON ---
SCAN_OUT="$(november_scan_all --dry-run 2>&1)"
if echo "$SCAN_OUT" | grep -q "\[november\].*complete" && ls "$FIXTURE_DIR/logs/agents"/november-report-*.json 1>/dev/null 2>&1; then
  _pass "11 - november_scan_all produces report JSON"
else
  _fail "11 - november_scan_all produces report JSON"
fi

# --- Test 12: Config validation accepts cross_learning key ---
VALIDATE_OUT="$(source "$SCRIPT_DIR/lib/validate-config.sh" && validate_config "$FIXTURE_DIR/didio.config.json" 2>&1)"
VALIDATE_RC=$?
if [[ $VALIDATE_RC -eq 0 ]] && ! echo "$VALIDATE_OUT" | grep -q 'unknown top-level key "cross_learning"'; then
  _pass "12 - Config validation accepts cross_learning key"
else
  _fail "12 - Config validation accepts cross_learning key"
fi

echo ""
echo "=== Results: $PASS/$TOTAL passed, $FAIL failed ==="
[[ $FAIL -eq 0 ]] && exit 0 || exit 1
