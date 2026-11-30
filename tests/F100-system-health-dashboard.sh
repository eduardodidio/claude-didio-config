#!/usr/bin/env bash
# F100 -- System Health Dashboard (Oscar Oversight) E2E Tests (12 TAP)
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

# --- Setup fixture dirs ---
mkdir -p "$FIXTURE_DIR/logs/agents"
mkdir -p "$FIXTURE_DIR/logs/audit"

# Create a fixture config with various subsystems enabled/disabled
cat > "$FIXTURE_DIR/didio.config.json" <<'JEOF'
{
  "turbo": false,
  "max_parallel": 0,
  "providers": {"claude": {"bin": "claude", "default": true, "enabled": true}},
  "models": {"architect": {"model": "sonnet", "fallback": "haiku"}},
  "health": {
    "enabled": true,
    "warning_threshold": 70,
    "critical_threshold": 40,
    "subsystem_weights": {
      "pipelines": 25,
      "agents": 20,
      "integrations": 15,
      "subsystems": 20,
      "config": 20
    }
  },
  "meta_agents": {
    "handler": {"enabled": true, "auto_governance": true},
    "gatekeeper": {"enabled": true, "review_mode": "post-decision"},
    "blackhawk_alpha": {"enabled": true, "observes": ["handler"], "can_raise_cards": true},
    "blackhawk_oscar": {"enabled": true, "observes": ["handler"], "can_raise_cards": true}
  },
  "integrations": {
    "slack": {"enabled": false, "webhook_url": "", "bot_token": ""},
    "jira": {"enabled": true, "base_url": "https://jira.example.com", "project_key": "TEST"},
    "confluence": {"enabled": false, "base_url": "", "space_key": ""},
    "teams": {"enabled": true, "webhook_url": "", "bot_token": ""}
  },
  "sla": {"enabled": true, "targets_minutes": {"architect": 10, "developer": 30}},
  "telemetry": {"enabled": false},
  "auto_healing": {"enabled": true, "max_auto_recoveries_per_hour": 5},
  "predictive_scheduler": {"enabled": false},
  "audit": {"enabled": true, "trail_file": "logs/audit/audit-trail.jsonl"},
  "plugins": {"enabled": false},
  "rollback": {"enabled": false},
  "experiments": {"enabled": false},
  "session_guard": {"enabled": true},
  "blackhawk": {"enabled": true, "proactive": {"enabled": false}}
}
JEOF

# Create a sample pipeline state file (done/ok)
cat > "$FIXTURE_DIR/logs/agents/pipeline-F99.state.json" <<'JEOF'
{
  "feature": "F99",
  "status": "done",
  "exit_code": 0,
  "updated_at": "2026-11-30T10:00:00Z",
  "stages": {"architect": {"status": "done"}, "developer": {"status": "done"}}
}
JEOF

# Create a failed pipeline state file
cat > "$FIXTURE_DIR/logs/agents/pipeline-F98.state.json" <<'JEOF'
{
  "feature": "F98",
  "status": "failed",
  "exit_code": 1,
  "updated_at": "2026-11-30T09:00:00Z"
}
JEOF

# Source the oscar library
source "$SCRIPT_DIR/lib/oscar-health.sh"

echo "=== F100 System Health Dashboard Tests ==="

# --- Test 1: lib/oscar-health.sh exists ---
if [[ -f "$SCRIPT_DIR/lib/oscar-health.sh" ]]; then
  _pass "T01 lib/oscar-health.sh exists"
else
  _fail "T01 lib/oscar-health.sh exists"
fi

# --- Test 2: bin/didio-health.sh exists ---
if [[ -f "$SCRIPT_DIR/bin/didio-health.sh" ]]; then
  _pass "T02 bin/didio-health.sh exists"
else
  _fail "T02 bin/didio-health.sh exists"
fi

# --- Test 3: oscar_collect_health runs without error ---
if oscar_collect_health 2>/dev/null; then
  _pass "T03 oscar_collect_health runs without error"
else
  _fail "T03 oscar_collect_health runs without error"
fi

# --- Test 4: oscar_compute_score returns valid JSON with score field ---
SCORE_JSON="$(oscar_compute_score 2>/dev/null)"
if echo "$SCORE_JSON" | python3 -c "import json,sys; d=json.load(sys.stdin); assert 'score' in d; assert 'grade' in d; assert 'subsystems' in d" 2>/dev/null; then
  _pass "T04 oscar_compute_score returns valid JSON with score field"
else
  _fail "T04 oscar_compute_score returns valid JSON with score field (got: $SCORE_JSON)"
fi

# --- Test 5: Score is between 0-100 ---
SCORE_VAL="$(echo "$SCORE_JSON" | python3 -c "import json,sys; print(json.load(sys.stdin)['score'])" 2>/dev/null)"
if [[ -n "$SCORE_VAL" ]] && python3 -c "s=int('$SCORE_VAL'); assert 0 <= s <= 100" 2>/dev/null; then
  _pass "T05 Score is between 0-100 (got: $SCORE_VAL)"
else
  _fail "T05 Score is between 0-100 (got: $SCORE_VAL)"
fi

# --- Test 6: oscar_generate_report writes JSON file ---
REPORT_FILE="$(oscar_generate_report 2>/dev/null)"
if [[ -f "$REPORT_FILE" ]] && python3 -c "import json; json.load(open('$(_native_path "$REPORT_FILE")'))" 2>/dev/null; then
  _pass "T06 oscar_generate_report writes JSON file"
else
  _fail "T06 oscar_generate_report writes JSON file (got: $REPORT_FILE)"
fi

# --- Test 7: oscar_generate_text produces terminal output ---
TEXT_OUT="$(oscar_generate_text 2>/dev/null)"
if echo "$TEXT_OUT" | grep -qi "SYSTEM HEALTH DASHBOARD" && echo "$TEXT_OUT" | grep -qi "Score"; then
  _pass "T07 oscar_generate_text produces terminal output"
else
  _fail "T07 oscar_generate_text produces terminal output"
fi

# --- Test 8: _oscar_scan_pipelines checks pipeline state ---
_oscar_scan_pipelines
if echo "$_OSCAR_PIPELINES_FINDINGS" | python3 -c "
import json, sys
findings = json.load(sys.stdin)
assert len(findings) > 0
# Should have pipeline_summary
types = [f.get('type','') for f in findings]
assert 'pipeline_summary' in types
# Should detect the failed pipeline
assert any('failed' in f.get('type','') or 'failed' in f.get('detail','').lower() for f in findings)
" 2>/dev/null; then
  _pass "T08 _oscar_scan_pipelines checks pipeline state"
else
  _fail "T08 _oscar_scan_pipelines checks pipeline state"
fi

# --- Test 9: _oscar_scan_agents checks agent configs ---
_oscar_scan_agents
if echo "$_OSCAR_AGENTS_FINDINGS" | python3 -c "
import json, sys
findings = json.load(sys.stdin)
assert len(findings) > 0
types = [f.get('type','') for f in findings]
assert 'agent_summary' in types
# Should report enabled agents
m = [f for f in findings if f.get('type') == 'agent_summary'][0].get('metrics',{})
assert m.get('enabled', 0) >= 3
" 2>/dev/null; then
  _pass "T09 _oscar_scan_agents checks agent configs"
else
  _fail "T09 _oscar_scan_agents checks agent configs"
fi

# --- Test 10: _oscar_scan_integrations checks connector configs ---
_oscar_scan_integrations
if echo "$_OSCAR_INTEGRATIONS_FINDINGS" | python3 -c "
import json, sys
findings = json.load(sys.stdin)
assert len(findings) > 0
types = [f.get('type','') for f in findings]
assert 'integration_summary' in types
# jira is enabled with valid config, teams enabled but missing fields
connectors = {f.get('connector','') for f in findings if f.get('connector')}
assert 'jira' in connectors
assert 'teams' in connectors
" 2>/dev/null; then
  _pass "T10 _oscar_scan_integrations checks connector configs"
else
  _fail "T10 _oscar_scan_integrations checks connector configs"
fi

# --- Test 11: _oscar_scan_subsystems checks subsystem health ---
_oscar_scan_subsystems
if echo "$_OSCAR_SUBSYSTEMS_FINDINGS" | python3 -c "
import json, sys
findings = json.load(sys.stdin)
assert len(findings) > 0
types = [f.get('type','') for f in findings]
assert 'subsystem_summary' in types
# Should have entries for various subsystems
subsystems = {f.get('subsystem','') for f in findings if f.get('subsystem')}
assert 'sla' in subsystems or 'audit' in subsystems or 'auto_healing' in subsystems
" 2>/dev/null; then
  _pass "T11 _oscar_scan_subsystems checks subsystem health"
else
  _fail "T11 _oscar_scan_subsystems checks subsystem health"
fi

# --- Test 12: Config validation accepts health key ---
source "$SCRIPT_DIR/lib/validate-config.sh"
if validate_config "$FIXTURE_DIR/didio.config.json" 2>/dev/null; then
  _pass "T12 Config validation accepts health key"
else
  _fail "T12 Config validation accepts health key"
fi

echo ""
echo "TAP: $PASS/$TOTAL passed, $FAIL failed"
[[ $FAIL -eq 0 ]] && exit 0 || exit 1
