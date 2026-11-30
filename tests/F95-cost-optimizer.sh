#!/usr/bin/env bash
# F95 -- Intelligent Cost Optimizer E2E Tests (12 TAP)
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
  "cost_optimizer": {
    "enabled": true,
    "complexity_threshold_opus": 150,
    "complexity_threshold_sonnet": 50,
    "track_savings": true,
    "cost_rates": {
      "opus": 0.015,
      "sonnet": 0.003,
      "haiku": 0.00025
    }
  },
  "meta_agents": {
    "blackhawk_mike": {
      "enabled": true,
      "observes": ["handler", "gatekeeper"],
      "can_raise_cards": true,
      "monitoring_interval_minutes": 30
    }
  },
  "providers": { "claude": { "bin": "claude", "default": true, "enabled": true, "api_key_env": "ANTHROPIC_API_KEY" } },
  "models": {
    "architect": { "model": "opus", "fallback": "sonnet" },
    "mike": { "model": "sonnet", "fallback": "haiku", "effort": "medium" }
  }
}
JSON

# -- Create pipeline state fixtures --
mkdir -p "$FIXTURE_DIR/logs/agents"

# Pipeline with token counts — opus model for small task
python3 -c "
import json
state = {
    'feature': 'F88',
    'status': 'done',
    'exit_code': 0,
    'updated_at': '2026-11-30T10:00:00Z',
    'stages': {
        'architect': {'status': 'done', 'token_count': 5000, 'duration_seconds': 120, 'model': 'opus'},
        'developer': {'status': 'done', 'token_count': 20000, 'duration_seconds': 300, 'model': 'sonnet'},
        'qa': {'status': 'done', 'token_count': 8000, 'duration_seconds': 180, 'model': 'sonnet'}
    }
}
with open('$(_native_path "$FIXTURE_DIR/logs/agents/pipeline-F88.state.json")', 'w') as f:
    json.dump(state, f, indent=2)
"

python3 -c "
import json
state = {
    'feature': 'F89',
    'status': 'done',
    'exit_code': 0,
    'updated_at': '2026-11-30T11:00:00Z',
    'stages': {
        'architect': {'status': 'done', 'token_count': 3000, 'duration_seconds': 60, 'model': 'opus'},
        'developer': {'status': 'done', 'token_count': 10000, 'duration_seconds': 200, 'model': 'opus'},
        'qa': {'status': 'done', 'token_count': 4000, 'duration_seconds': 90, 'model': 'sonnet'}
    }
}
with open('$(_native_path "$FIXTURE_DIR/logs/agents/pipeline-F89.state.json")', 'w') as f:
    json.dump(state, f, indent=2)
"

# -- Create task fixtures with varying complexity --
mkdir -p "$FIXTURE_DIR/tasks/features/F88"
mkdir -p "$FIXTURE_DIR/tasks/features/F89"
mkdir -p "$FIXTURE_DIR/tasks/features/F90"

# F88: small task (< 50 lines, no complex keywords)
python3 -c "
lines = ['# Task: Simple Fix'] + ['- Fix typo in line %d' % i for i in range(20)]
with open('$(_native_path "$FIXTURE_DIR/tasks/features/F88/task-01.md")', 'w') as f:
    f.write('\n'.join(lines))
"

# F89: large/complex task (>150 lines + complex keywords)
python3 -c "
lines = ['# Task: Major Architecture Refactor']
lines += ['This involves a full architecture redesign and migration.']
lines += ['- Refactor the entire module'] * 5
lines += ['- Security audit required'] * 3
lines += ['- Step %d: implement component' % i for i in range(200)]
with open('$(_native_path "$FIXTURE_DIR/tasks/features/F89/task-01.md")', 'w') as f:
    f.write('\n'.join(lines))
"

# F90: medium task (between 50-150 lines)
python3 -c "
lines = ['# Task: Medium Feature']
lines += ['- Implement step %d' % i for i in range(80)]
with open('$(_native_path "$FIXTURE_DIR/tasks/features/F90/task-01.md")', 'w') as f:
    f.write('\n'.join(lines))
"

echo "=== F95 — Intelligent Cost Optimizer E2E Tests ==="
echo ""

# Source the library
# shellcheck disable=SC1091
source "$SCRIPT_DIR/lib/mike-cost-optimizer.sh"

# ---- Test 1: lib/mike-cost-optimizer.sh exists ----
if [[ -f "$SCRIPT_DIR/lib/mike-cost-optimizer.sh" ]]; then
  _pass "T01 lib/mike-cost-optimizer.sh exists"
else
  _fail "T01 lib/mike-cost-optimizer.sh exists"
fi

# ---- Test 2: bin/didio-mike-cost.sh exists ----
if [[ -f "$SCRIPT_DIR/bin/didio-mike-cost.sh" ]]; then
  _pass "T02 bin/didio-mike-cost.sh exists"
else
  _fail "T02 bin/didio-mike-cost.sh exists"
fi

# ---- Test 3: _mike_scan_usage reports per-role breakdown ----
_mike_scan_usage
usage_check="$(echo "$_MIKE_USAGE_FINDINGS" | python3 -c "
import json, sys
findings = json.load(sys.stdin)
has_breakdown = any(f.get('type') == 'usage_breakdown' for f in findings)
if has_breakdown:
    bd = [f for f in findings if f.get('type') == 'usage_breakdown'][0]
    roles = [r['role'] for r in bd.get('by_role', [])]
    print('ok' if 'architect' in roles and 'developer' in roles else 'fail')
else:
    print('fail')
" 2>/dev/null || echo "fail")"
if [[ "$usage_check" == "ok" ]]; then
  _pass "T03 _mike_scan_usage reports per-role breakdown"
else
  _fail "T03 _mike_scan_usage reports per-role breakdown"
fi

# ---- Test 4: _mike_scan_savings calculates savings correctly ----
_mike_scan_savings
savings_check="$(echo "$_MIKE_SAVINGS_FINDINGS" | python3 -c "
import json, sys
findings = json.load(sys.stdin)
has_savings = any(f.get('type') == 'savings_analysis' for f in findings)
if has_savings:
    sa = [f for f in findings if f.get('type') == 'savings_analysis'][0]
    # Actual cost should be > 0 (we have token data)
    # Savings should be >= 0
    print('ok' if sa.get('actual_cost', 0) > 0 and sa.get('savings', -1) >= 0 else 'fail')
else:
    print('fail')
" 2>/dev/null || echo "fail")"
if [[ "$savings_check" == "ok" ]]; then
  _pass "T04 _mike_scan_savings calculates savings correctly"
else
  _fail "T04 _mike_scan_savings calculates savings correctly"
fi

# ---- Test 5: _mike_scan_complexity scores small task correctly ----
_mike_scan_complexity
complexity_small="$(echo "$_MIKE_COMPLEXITY_FINDINGS" | python3 -c "
import json, sys
findings = json.load(sys.stdin)
for f in findings:
    if f.get('type') == 'complexity_scores':
        for s in f.get('scores', []):
            if s.get('feature') == 'F88':
                print(s.get('complexity', ''))
                sys.exit(0)
print('not_found')
" 2>/dev/null || echo "error")"
if [[ "$complexity_small" == "small" ]]; then
  _pass "T05 _mike_scan_complexity scores small task correctly"
else
  _fail "T05 _mike_scan_complexity scores small task correctly (got: $complexity_small)"
fi

# ---- Test 6: _mike_scan_complexity scores large task correctly ----
complexity_large="$(echo "$_MIKE_COMPLEXITY_FINDINGS" | python3 -c "
import json, sys
findings = json.load(sys.stdin)
for f in findings:
    if f.get('type') == 'complexity_scores':
        for s in f.get('scores', []):
            if s.get('feature') == 'F89':
                print(s.get('complexity', ''))
                sys.exit(0)
print('not_found')
" 2>/dev/null || echo "error")"
if [[ "$complexity_large" == "complex" ]]; then
  _pass "T06 _mike_scan_complexity scores large task correctly"
else
  _fail "T06 _mike_scan_complexity scores large task correctly (got: $complexity_large)"
fi

# ---- Test 7: _mike_scan_recommendations suggests downgrade for small task ----
_mike_scan_recommendations
rec_downgrade="$(echo "$_MIKE_RECOMMENDATIONS_FINDINGS" | python3 -c "
import json, sys
findings = json.load(sys.stdin)
for f in findings:
    if f.get('type') == 'model_recommendations':
        for r in f.get('recommendations', []):
            if r.get('feature') == 'F88' and r.get('recommended_model') == 'haiku':
                print('ok')
                sys.exit(0)
print('fail')
" 2>/dev/null || echo "fail")"
if [[ "$rec_downgrade" == "ok" ]]; then
  _pass "T07 _mike_scan_recommendations suggests downgrade for small task"
else
  _fail "T07 _mike_scan_recommendations suggests downgrade for small task"
fi

# ---- Test 8: _mike_scan_recommendations keeps opus for complex task ----
rec_keep="$(echo "$_MIKE_RECOMMENDATIONS_FINDINGS" | python3 -c "
import json, sys
findings = json.load(sys.stdin)
for f in findings:
    if f.get('type') == 'model_recommendations':
        # F89 is complex, opus->opus should NOT appear as a downgrade rec
        for r in f.get('recommendations', []):
            if r.get('feature') == 'F89' and r.get('current_model') == 'opus' and r.get('recommended_model') != 'opus':
                # Found a rec to downgrade opus for complex task -- that's wrong
                print('fail')
                sys.exit(0)
print('ok')
" 2>/dev/null || echo "fail")"
if [[ "$rec_keep" == "ok" ]]; then
  _pass "T08 _mike_scan_recommendations keeps opus for complex task"
else
  _fail "T08 _mike_scan_recommendations keeps opus for complex task"
fi

# ---- Test 9: mike_scan_all produces report JSON ----
mike_output="$(mike_scan_all --dry-run 2>&1)"
report_file="$(echo "$mike_output" | grep -oP '(?<=Report: ).*' || true)"
if [[ -n "$report_file" && -f "$report_file" ]]; then
  report_valid="$(python3 -c "
import json, sys
try:
    with open(sys.argv[1], 'r') as f:
        d = json.load(f)
    has_scanners = 'scanners' in d and 'usage' in d['scanners']
    print('ok' if has_scanners and d.get('agent') == 'mike' else 'fail')
except: print('fail')
" "$report_file" 2>/dev/null || echo "fail")"
  if [[ "$report_valid" == "ok" ]]; then
    _pass "T09 mike_scan_all produces report JSON"
  else
    _fail "T09 mike_scan_all produces report JSON (invalid structure)"
  fi
else
  _fail "T09 mike_scan_all produces report JSON (no report file)"
fi

# ---- Test 10: mike_generate_report produces text output ----
report_text="$(mike_generate_report 2>&1)"
if echo "$report_text" | grep -q "COST OPTIMIZATION REPORT"; then
  _pass "T10 mike_generate_report produces text output"
else
  _fail "T10 mike_generate_report produces text output"
fi

# ---- Test 11: Config validation accepts cost_optimizer key ----
# Source validate-config.sh and check that cost_optimizer is in known keys
validate_check="$(grep -c 'cost_optimizer' "$SCRIPT_DIR/lib/validate-config.sh" 2>/dev/null || echo "0")"
if [[ "$validate_check" -ge 1 ]]; then
  _pass "T11 Config validation accepts cost_optimizer key"
else
  _fail "T11 Config validation accepts cost_optimizer key"
fi

# ---- Test 12: Cost rates from config are used correctly ----
# Create config with custom rates and verify they are read
cat > "$FIXTURE_DIR/didio.config.json" <<'JSON'
{
  "cost_optimizer": {
    "enabled": true,
    "complexity_threshold_opus": 100,
    "complexity_threshold_sonnet": 30,
    "cost_rates": {
      "opus": 0.02,
      "sonnet": 0.005,
      "haiku": 0.0005
    }
  },
  "providers": { "claude": { "bin": "claude", "default": true, "enabled": true, "api_key_env": "ANTHROPIC_API_KEY" } },
  "models": { "architect": { "model": "opus", "fallback": "sonnet" } }
}
JSON

# Reset loaded state to re-read config
unset _MIKE_OPUS_RATE _MIKE_SONNET_RATE _MIKE_HAIKU_RATE _MIKE_THRESHOLD_OPUS _MIKE_THRESHOLD_SONNET 2>/dev/null || true
_mike_read_config
if [[ "$_MIKE_OPUS_RATE" == "0.02" && "$_MIKE_SONNET_RATE" == "0.005" && "$_MIKE_HAIKU_RATE" == "0.0005" ]]; then
  _pass "T12 Cost rates from config are used correctly"
else
  _fail "T12 Cost rates from config are used correctly (opus=$_MIKE_OPUS_RATE sonnet=$_MIKE_SONNET_RATE haiku=$_MIKE_HAIKU_RATE)"
fi

echo ""
echo "=== Results: $PASS passed, $FAIL failed, $TOTAL total ==="
[[ $FAIL -eq 0 ]] && exit 0 || exit 1
