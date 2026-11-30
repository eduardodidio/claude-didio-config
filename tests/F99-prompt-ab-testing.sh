#!/usr/bin/env bash
# F99 -- Prompt A/B Testing E2E Tests (12 TAP)
set -euo pipefail

PASS=0; FAIL=0; TOTAL=0
_pass() { PASS=$((PASS+1)); TOTAL=$((TOTAL+1)); echo "  PASS: $1"; }
_fail() { FAIL=$((FAIL+1)); TOTAL=$((TOTAL+1)); echo "  FAIL: $1"; }

# --- Setup test fixture ---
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

# Create config with experiments enabled
cat > "$FIXTURE_DIR/didio.config.json" <<'JSON'
{
  "experiments": {
    "enabled": true,
    "min_runs_per_variant": 3,
    "default_trial_size": 6,
    "auto_conclude": false
  }
}
JSON

# Create variant prompt files
mkdir -p "$FIXTURE_DIR/agents/prompts"
echo "# Developer prompt - variant A (original)" > "$FIXTURE_DIR/agents/prompts/developer.md"

mkdir -p "$FIXTURE_DIR/variants"
echo "# Developer prompt - variant B (experimental)" > "$FIXTURE_DIR/variants/developer-v2.md"

mkdir -p "$FIXTURE_DIR/logs/experiments"

# Source library
source "$SCRIPT_DIR/lib/prompt-experiment.sh"

echo ""
echo "====================================="
echo "  F99 Prompt A/B Testing E2E Tests"
echo "====================================="
echo ""

# --- Test 1: Library exists ---
echo "T01: lib/prompt-experiment.sh exists"
if [[ -f "$SCRIPT_DIR/lib/prompt-experiment.sh" ]]; then
  _pass "lib/prompt-experiment.sh exists"
else
  _fail "lib/prompt-experiment.sh not found"
fi

# --- Test 2: CLI exists ---
echo "T02: bin/didio-experiment.sh exists"
if [[ -f "$SCRIPT_DIR/bin/didio-experiment.sh" ]]; then
  _pass "bin/didio-experiment.sh exists"
else
  _fail "bin/didio-experiment.sh not found"
fi

# --- Test 3: experiment_create registers experiment ---
echo "T03: experiment_create registers experiment"
VARIANT_B="$(_native_path "$FIXTURE_DIR/variants/developer-v2.md")"
CREATE_OUT="$(experiment_create developer "$VARIANT_B" 2>/dev/null)"
if echo "$CREATE_OUT" | python3 -c "
import json, sys
d = json.load(sys.stdin)
assert d.get('ok') == True, 'create not ok'
assert d.get('experiment_id', '').startswith('PEX-'), 'bad experiment_id'
" 2>/dev/null; then
  _pass "experiment_create registered experiment"
else
  _fail "experiment_create failed: $CREATE_OUT"
fi

# Extract experiment ID for later tests
EXP_ID="$(echo "$CREATE_OUT" | python3 -c "import json,sys; print(json.load(sys.stdin).get('experiment_id',''))" 2>/dev/null)"

# --- Test 4: experiment_select returns A for first run ---
echo "T04: experiment_select returns A for first run"
SELECT_OUT="$(experiment_select developer 2>/dev/null)"
if echo "$SELECT_OUT" | python3 -c "
import json, sys
d = json.load(sys.stdin)
assert d.get('variant') == 'A', f'expected A, got {d.get(\"variant\")}'
assert d.get('experiment_id') is not None, 'missing experiment_id'
" 2>/dev/null; then
  _pass "experiment_select returned A for first run"
else
  _fail "experiment_select did not return A: $SELECT_OUT"
fi

# --- Test 5: experiment_select alternates to B after recording A ---
echo "T05: experiment_select alternates to B"
# Record a run for variant A first
experiment_record developer '{"variant":"A","success":true,"duration_seconds":120,"exit_code":0}' >/dev/null 2>&1
SELECT_OUT2="$(experiment_select developer 2>/dev/null)"
if echo "$SELECT_OUT2" | python3 -c "
import json, sys
d = json.load(sys.stdin)
assert d.get('variant') == 'B', f'expected B, got {d.get(\"variant\")}'
" 2>/dev/null; then
  _pass "experiment_select alternated to B"
else
  _fail "experiment_select did not alternate to B: $SELECT_OUT2"
fi

# --- Test 6: experiment_record stores outcome ---
echo "T06: experiment_record stores outcome"
RECORD_OUT="$(experiment_record developer '{"variant":"B","success":true,"duration_seconds":95,"exit_code":0}' 2>/dev/null)"
if echo "$RECORD_OUT" | python3 -c "
import json, sys
d = json.load(sys.stdin)
assert d.get('ok') == True, 'record not ok'
assert d.get('run_count') == 2, f'expected 2 runs, got {d.get(\"run_count\")}'
" 2>/dev/null; then
  _pass "experiment_record stored outcome (2 runs)"
else
  _fail "experiment_record failed: $RECORD_OUT"
fi

# --- Test 7: experiment_report generates comparison ---
echo "T07: experiment_report generates comparison"
# Record more runs to have enough data
experiment_record developer '{"variant":"A","success":true,"duration_seconds":110,"exit_code":0}' >/dev/null 2>&1
experiment_record developer '{"variant":"B","success":false,"duration_seconds":200,"exit_code":1}' >/dev/null 2>&1
experiment_record developer '{"variant":"A","success":true,"duration_seconds":100,"exit_code":0}' >/dev/null 2>&1
experiment_record developer '{"variant":"B","success":true,"duration_seconds":90,"exit_code":0}' >/dev/null 2>&1

REPORT_OUT="$(experiment_report "$EXP_ID" 2>/dev/null)"
if echo "$REPORT_OUT" | python3 -c "
import json, sys
d = json.load(sys.stdin)
assert 'variant_a' in d, 'missing variant_a'
assert 'variant_b' in d, 'missing variant_b'
assert 'success_rate' in d.get('variant_a', {}), 'missing success_rate in A'
assert 'success_rate' in d.get('variant_b', {}), 'missing success_rate in B'
assert d.get('variant_a', {}).get('count') == 3, f'expected 3 A runs, got {d.get(\"variant_a\",{}).get(\"count\")}'
assert d.get('variant_b', {}).get('count') == 3, f'expected 3 B runs, got {d.get(\"variant_b\",{}).get(\"count\")}'
assert d.get('recommendation') is not None, 'no recommendation despite min_runs met'
assert d.get('min_runs_met') == True, 'min_runs_met should be True'
" 2>/dev/null; then
  _pass "experiment_report generated comparison with success rates"
else
  _fail "experiment_report incorrect: $REPORT_OUT"
fi

# --- Test 8: experiment_conclude marks winner ---
echo "T08: experiment_conclude marks winner"
CONCLUDE_OUT="$(experiment_conclude "$EXP_ID" "A" 2>/dev/null)"
if echo "$CONCLUDE_OUT" | python3 -c "
import json, sys
d = json.load(sys.stdin)
assert d.get('ok') == True, 'conclude not ok'
assert d.get('winner') == 'A', f'expected winner A, got {d.get(\"winner\")}'
assert d.get('status') == 'concluded', 'status not concluded'
" 2>/dev/null; then
  _pass "experiment_conclude marked winner A"
else
  _fail "experiment_conclude failed: $CONCLUDE_OUT"
fi

# --- Test 9: experiment_list shows experiments ---
echo "T09: experiment_list shows experiments"
LIST_OUT="$(experiment_list 2>/dev/null)"
if echo "$LIST_OUT" | python3 -c "
import json, sys
items = json.load(sys.stdin)
assert isinstance(items, list), 'not a list'
assert len(items) >= 1, 'no experiments found'
found = any(e.get('id', '').startswith('PEX-') for e in items)
assert found, 'no PEX- experiment found'
concluded = any(e.get('status') == 'concluded' for e in items)
assert concluded, 'no concluded experiment found'
" 2>/dev/null; then
  _pass "experiment_list shows experiments"
else
  _fail "experiment_list incorrect: $LIST_OUT"
fi

# --- Test 10: _pex_scan_active reports active count ---
echo "T10: _pex_scan_active reports active"
# Create a second active experiment for scanning
experiment_create qa "$VARIANT_B" >/dev/null 2>&1
_pex_scan_active
if echo "$_PEX_ACTIVE_FINDINGS" | python3 -c "
import json, sys
findings = json.load(sys.stdin)
active = [f for f in findings if f.get('type') == 'active_experiment']
# Should have at least the qa experiment (developer is concluded)
sys.exit(0 if len(active) >= 1 else 1)
" 2>/dev/null; then
  _pass "_pex_scan_active reports active experiments"
else
  _fail "_pex_scan_active incorrect"
fi

# --- Test 11: _pex_scan_results reports concluded ---
echo "T11: _pex_scan_results reports concluded"
_pex_scan_results
if echo "$_PEX_RESULTS_FINDINGS" | python3 -c "
import json, sys
findings = json.load(sys.stdin)
concluded = [f for f in findings if f.get('type') == 'concluded_experiment']
sys.exit(0 if len(concluded) >= 1 else 1)
" 2>/dev/null; then
  _pass "_pex_scan_results reports concluded experiments"
else
  _fail "_pex_scan_results incorrect"
fi

# --- Test 12: Config validation accepts experiments key ---
echo "T12: Config validation accepts experiments key"
# Write a minimal config with experiments key
VALID_DIR="$(mktemp -d)"
trap 'rm -rf "$FIXTURE_DIR" "$VALID_DIR"' EXIT
cat > "$VALID_DIR/didio.config.json" <<'JSON'
{
  "providers": { "claude": { "bin": "claude", "default": true, "enabled": true, "api_key_env": "ANTHROPIC_API_KEY" } },
  "models": { "architect": { "model": "opus", "fallback": "sonnet" } },
  "experiments": {
    "enabled": false,
    "min_runs_per_variant": 3,
    "default_trial_size": 6,
    "auto_conclude": false
  }
}
JSON

source "$SCRIPT_DIR/lib/validate-config.sh"
if validate_config "$VALID_DIR/didio.config.json" 2>/dev/null; then
  _pass "Config validation accepts experiments key without warnings"
else
  _fail "Config validation rejects experiments key"
fi

echo ""
echo "====================================="
echo "TAP: $PASS/$TOTAL passed, $FAIL failed"
echo "====================================="

[[ $FAIL -eq 0 ]] && exit 0 || exit 1
