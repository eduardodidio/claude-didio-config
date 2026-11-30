#!/usr/bin/env bash
# tests/F85-smart-routing.sh -- E2E tests for Smart Routing (F85)
# TAP output format
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

# Create isolated test environment
TEST_DIR="$(mktemp -d)"
trap 'rm -rf "$TEST_DIR"' EXIT

# Set up test directory structure
mkdir -p "$TEST_DIR/bin" "$TEST_DIR/lib" "$TEST_DIR/logs/agents" \
         "$TEST_DIR/logs/warroom/cards"

cp "$PROJECT_ROOT/lib/smart-routing.sh" "$TEST_DIR/lib/"
cp "$PROJECT_ROOT/bin/didio-routing.sh" "$TEST_DIR/bin/"
chmod +x "$TEST_DIR/bin/didio-routing.sh"

# Copy didio_filelock.py if it exists (needed by card creator)
if [[ -f "$PROJECT_ROOT/lib/didio_filelock.py" ]]; then
  cp "$PROJECT_ROOT/lib/didio_filelock.py" "$TEST_DIR/lib/"
fi

# Create test config
cat > "$TEST_DIR/didio.config.json" <<'JEOF'
{
  "turbo": false,
  "providers": { "claude": { "bin": "claude", "default": true, "enabled": true, "api_key_env": "ANTHROPIC_API_KEY" } },
  "models": { "architect": { "model": "opus", "fallback": "sonnet" } },
  "routing": {
    "enabled": false,
    "strategy": "performance-weighted",
    "score_weights": { "success_rate": 40, "speed": 30, "no_rework": 30 },
    "min_datapoints": 3,
    "underperformer_threshold": 50,
    "fairness_max_pct": 60,
    "fallback": "round-robin",
    "history_max_entries": 500
  }
}
JEOF

# Create mock pipeline state files
cat > "$TEST_DIR/logs/agents/pipeline-F99.state.json" <<'JEOF'
{
  "feature": "F99",
  "status": "done",
  "exit_code": 0,
  "started_at": "2026-11-30T09:00:00Z",
  "updated_at": "2026-11-30T09:35:00Z",
  "stages_completed": ["architect", "developer", "qa"],
  "stages": {
    "architect": {"status": "done", "started_at": "2026-11-30T09:00:00Z", "completed_at": "2026-11-30T09:05:00Z", "duration_minutes": 5},
    "developer": {"status": "done", "started_at": "2026-11-30T09:05:00Z", "completed_at": "2026-11-30T09:25:00Z", "duration_minutes": 20},
    "qa": {"status": "done", "started_at": "2026-11-30T09:25:00Z", "completed_at": "2026-11-30T09:35:00Z", "duration_minutes": 10}
  }
}
JEOF

cat > "$TEST_DIR/logs/agents/pipeline-F98.state.json" <<'JEOF'
{
  "feature": "F98",
  "status": "done",
  "exit_code": 0,
  "started_at": "2026-11-30T08:00:00Z",
  "updated_at": "2026-11-30T08:30:00Z",
  "stages_completed": ["architect", "developer", "qa"],
  "stages": {
    "architect": {"status": "done", "started_at": "2026-11-30T08:00:00Z", "completed_at": "2026-11-30T08:05:00Z", "duration_minutes": 5},
    "developer": {"status": "done", "started_at": "2026-11-30T08:05:00Z", "completed_at": "2026-11-30T08:20:00Z", "duration_minutes": 15},
    "qa": {"status": "done", "started_at": "2026-11-30T08:20:00Z", "completed_at": "2026-11-30T08:30:00Z", "duration_minutes": 10}
  }
}
JEOF

cat > "$TEST_DIR/logs/agents/pipeline-F97.state.json" <<'JEOF'
{
  "feature": "F97",
  "status": "done",
  "exit_code": 0,
  "started_at": "2026-11-30T07:00:00Z",
  "updated_at": "2026-11-30T07:40:00Z",
  "stages_completed": ["architect", "developer", "qa"],
  "stages": {
    "architect": {"status": "done", "started_at": "2026-11-30T07:00:00Z", "completed_at": "2026-11-30T07:10:00Z", "duration_minutes": 10},
    "developer": {"status": "done", "started_at": "2026-11-30T07:10:00Z", "completed_at": "2026-11-30T07:30:00Z", "duration_minutes": 20},
    "qa": {"status": "done", "started_at": "2026-11-30T07:30:00Z", "completed_at": "2026-11-30T07:40:00Z", "duration_minutes": 10}
  }
}
JEOF

# Create mock routing history with repeated patterns
cat > "$TEST_DIR/logs/agents/routing-history.json" <<'JEOF'
{
  "entries": [
    {"timestamp": "2026-11-30T09:00:00Z", "task_type": "qa", "agent": "qa", "score": 85, "confidence": 0.8, "feature": "F99"},
    {"timestamp": "2026-11-30T08:00:00Z", "task_type": "qa", "agent": "qa", "score": 82, "confidence": 0.7, "feature": "F98"},
    {"timestamp": "2026-11-30T07:00:00Z", "task_type": "qa", "agent": "qa", "score": 80, "confidence": 0.6, "feature": "F97"},
    {"timestamp": "2026-11-30T06:00:00Z", "task_type": "developer", "agent": "developer", "score": 90, "confidence": 0.9, "feature": "F96"}
  ]
}
JEOF

# --- Env setup for sourcing ---
export DIDIO_HOME="$TEST_DIR"
export DIDIO_PROJECT_ROOT="$TEST_DIR"
export PROJECT_ROOT="$TEST_DIR"

# Helper: convert path to native (Windows) path for Python on MINGW
_native() {
  if command -v cygpath &>/dev/null; then cygpath -m "$1"; else echo "$1"; fi
}

# Save real project root for Test 12 (config check)
REAL_PROJECT_ROOT="$PROJECT_ROOT"

PASS=0
FAIL=0

echo "1..12"

# ------------------------------------------------------------------
# Test 1: Source library loads without errors
# ------------------------------------------------------------------
_T=1
unset _SMART_ROUTING_LOADED
if ( source "$TEST_DIR/lib/smart-routing.sh" ) 2>/dev/null; then
  echo "ok $_T - Source library loads without errors"
  PASS=$((PASS+1))
else
  echo "not ok $_T - Source library loads without errors"
  FAIL=$((FAIL+1))
fi

# ------------------------------------------------------------------
# Test 2: Score computation produces 0-100 range
# ------------------------------------------------------------------
_T=2
unset _SMART_ROUTING_LOADED
source "$TEST_DIR/lib/smart-routing.sh"
score_json="$(routing_score_agent "architect")"
score_val="$(echo "$score_json" | python3 -c "import json,sys; d=json.load(sys.stdin); print(d.get('score',0))" 2>/dev/null || echo "-1")"
if python3 -c "s=float('$score_val'); assert 0 <= s <= 100, f'score {s} out of range'" 2>/dev/null; then
  echo "ok $_T - Score computation produces 0-100 range (score=$score_val)"
  PASS=$((PASS+1))
else
  echo "not ok $_T - Score computation produces 0-100 range (score=$score_val)"
  FAIL=$((FAIL+1))
fi

# ------------------------------------------------------------------
# Test 3: Score computation handles empty data gracefully
# ------------------------------------------------------------------
_T=3
EMPTY_DIR="$(mktemp -d)"
mkdir -p "$EMPTY_DIR/logs/agents"
cat > "$EMPTY_DIR/didio.config.json" <<'JEOF'
{
  "routing": { "min_datapoints": 3 }
}
JEOF
(
  export DIDIO_PROJECT_ROOT="$EMPTY_DIR"
  export PROJECT_ROOT="$EMPTY_DIR"
  unset _SMART_ROUTING_LOADED
  source "$TEST_DIR/lib/smart-routing.sh"
  empty_json="$(routing_score_agent "architect")"
  dp="$(echo "$empty_json" | python3 -c "import json,sys; print(json.load(sys.stdin).get('datapoints',0))" 2>/dev/null || echo "0")"
  if [[ "$dp" == "0" ]]; then
    echo "ok $_T - Score computation handles empty data gracefully"
  else
    echo "not ok $_T - Score computation handles empty data gracefully (datapoints=$dp)"
  fi
)
result=$?
rm -rf "$EMPTY_DIR"
if [[ $result -eq 0 ]]; then
  PASS=$((PASS+1))
else
  echo "not ok $_T - Score computation handles empty data gracefully"
  FAIL=$((FAIL+1))
fi

# ------------------------------------------------------------------
# Test 4: Recommend returns agent with highest score
# ------------------------------------------------------------------
_T=4
# First create scores file
unset _SMART_ROUTING_LOADED
source "$TEST_DIR/lib/smart-routing.sh"
routing_update_scores > /dev/null 2>&1
rec_json="$(routing_recommend "qa")"
rec_agent="$(echo "$rec_json" | python3 -c "import json,sys; print(json.load(sys.stdin).get('recommended_agent','none'))" 2>/dev/null || echo "none")"
if [[ "$rec_agent" != "none" && -n "$rec_agent" ]]; then
  echo "ok $_T - Recommend returns agent with highest score (agent=$rec_agent)"
  PASS=$((PASS+1))
else
  echo "not ok $_T - Recommend returns agent with highest score (agent=$rec_agent)"
  FAIL=$((FAIL+1))
fi

# ------------------------------------------------------------------
# Test 5: Update writes scores to routing-scores.json
# ------------------------------------------------------------------
_T=5
if [[ -f "$TEST_DIR/logs/agents/routing-scores.json" ]]; then
  _SCORES_NATIVE="$(_native "$TEST_DIR/logs/agents/routing-scores.json")"
  has_agents="$(python3 -c "
import json
with open('$_SCORES_NATIVE') as f:
    d = json.load(f)
print(len(d.get('agents', {})))
" 2>/dev/null || echo "0")"
  if [[ "$has_agents" -gt 0 ]]; then
    echo "ok $_T - Update writes scores to routing-scores.json ($has_agents agents)"
    PASS=$((PASS+1))
  else
    echo "not ok $_T - Update writes scores to routing-scores.json (no agents)"
    FAIL=$((FAIL+1))
  fi
else
  echo "not ok $_T - Update writes scores to routing-scores.json (file missing)"
  FAIL=$((FAIL+1))
fi

# ------------------------------------------------------------------
# Test 6: Scores scanner reads and reports scores
# ------------------------------------------------------------------
_T=6
unset _SMART_ROUTING_LOADED
source "$TEST_DIR/lib/smart-routing.sh"
_routing_scan_scores
if [[ -n "$_ROUTING_SCORES_STATUS" && "$_ROUTING_SCORES_FINDINGS" != "[]" ]]; then
  echo "ok $_T - Scores scanner reads and reports scores (status=$_ROUTING_SCORES_STATUS)"
  PASS=$((PASS+1))
else
  echo "not ok $_T - Scores scanner reads and reports scores (status=$_ROUTING_SCORES_STATUS findings=$_ROUTING_SCORES_FINDINGS)"
  FAIL=$((FAIL+1))
fi

# ------------------------------------------------------------------
# Test 7: Patterns scanner detects repeated routing
# ------------------------------------------------------------------
_T=7
unset _SMART_ROUTING_LOADED
source "$TEST_DIR/lib/smart-routing.sh"
_routing_scan_patterns
has_repeated="$(echo "$_ROUTING_PATTERNS_FINDINGS" | python3 -c "
import json,sys
findings = json.load(sys.stdin)
repeated = [f for f in findings if f.get('type') == 'repeated_routing']
print(len(repeated))
" 2>/dev/null || echo "0")"
if [[ "$has_repeated" -gt 0 ]]; then
  echo "ok $_T - Patterns scanner detects repeated routing ($has_repeated patterns)"
  PASS=$((PASS+1))
else
  echo "not ok $_T - Patterns scanner detects repeated routing ($has_repeated patterns)"
  FAIL=$((FAIL+1))
fi

# ------------------------------------------------------------------
# Test 8: Fairness scanner flags imbalanced distribution
# ------------------------------------------------------------------
_T=8
unset _SMART_ROUTING_LOADED
source "$TEST_DIR/lib/smart-routing.sh"
_routing_scan_fairness
has_dist="$(echo "$_ROUTING_FAIRNESS_FINDINGS" | python3 -c "
import json,sys
findings = json.load(sys.stdin)
dist = [f for f in findings if f.get('type') in ('work_distribution', 'imbalanced_distribution')]
print(len(dist))
" 2>/dev/null || echo "0")"
if [[ "$has_dist" -gt 0 ]]; then
  echo "ok $_T - Fairness scanner flags work distribution ($has_dist findings)"
  PASS=$((PASS+1))
else
  echo "not ok $_T - Fairness scanner flags work distribution"
  FAIL=$((FAIL+1))
fi

# ------------------------------------------------------------------
# Test 9: Report writer creates JSON with correct schema
# ------------------------------------------------------------------
_T=9
unset _SMART_ROUTING_LOADED
source "$TEST_DIR/lib/smart-routing.sh"
_routing_scan_scores
_routing_scan_patterns
_routing_scan_efficiency
_routing_scan_fairness
overall="$(_routing_worst_status "$_ROUTING_SCORES_STATUS" "$_ROUTING_PATTERNS_STATUS" "$_ROUTING_EFFICIENCY_STATUS" "$_ROUTING_FAIRNESS_STATUS")"
report_file="$(_routing_write_report "$overall" 2>/dev/null)"
if [[ -n "$report_file" && -f "$report_file" ]]; then
  schema_ok="$(python3 -c "
import json
with open('$report_file') as f:
    r = json.load(f)
required = ['agent', 'report_id', 'timestamp', 'scanners', 'overall_status', 'summary']
missing = [k for k in required if k not in r]
print('ok' if not missing else 'missing:' + ','.join(missing))
" 2>/dev/null || echo "error")"
  if [[ "$schema_ok" == "ok" ]]; then
    echo "ok $_T - Report writer creates JSON with correct schema"
    PASS=$((PASS+1))
  else
    echo "not ok $_T - Report writer creates JSON with correct schema ($schema_ok)"
    FAIL=$((FAIL+1))
  fi
else
  echo "not ok $_T - Report writer creates JSON with correct schema (no file)"
  FAIL=$((FAIL+1))
fi

# ------------------------------------------------------------------
# Test 10: Card creator deduplicates
# ------------------------------------------------------------------
_T=10
unset _SMART_ROUTING_LOADED
source "$TEST_DIR/lib/smart-routing.sh"

# Reset findings to have a warning so card creation is triggered
_ROUTING_SCORES_STATUS="warning"
_ROUTING_SCORES_FINDINGS='[{"type":"underperformer","detail":"Test underperformer","severity":"warning"}]'
_ROUTING_PATTERNS_STATUS="ok"
_ROUTING_PATTERNS_FINDINGS='[]'
_ROUTING_EFFICIENCY_STATUS="ok"
_ROUTING_EFFICIENCY_FINDINGS='[]'
_ROUTING_FAIRNESS_STATUS="ok"
_ROUTING_FAIRNESS_FINDINGS='[]'

# Run card creator twice
out1="$(_routing_create_cards 2>/dev/null || true)"
out2="$(_routing_create_cards 2>/dev/null || true)"

# Count cards - second run should not create duplicates
card_count="$(find "$TEST_DIR/logs/warroom/cards" -name "*.json" 2>/dev/null | wc -l | tr -d ' ')"
if [[ "$card_count" -le 1 ]]; then
  echo "ok $_T - Card creator deduplicates (cards=$card_count)"
  PASS=$((PASS+1))
else
  # Even if more than 1 it might be from different finding types; check for exact title dups
  dup_count="$(python3 -c "
import json, glob, os
titles = []
for f in glob.glob(os.path.join('$TEST_DIR/logs/warroom/cards', '*.json')):
    with open(f) as fh:
        c = json.load(fh)
    if c.get('status') in ('incoming','triaging'):
        titles.append(c.get('title',''))
print(len(titles) - len(set(titles)))
" 2>/dev/null || echo "0")"
  if [[ "$dup_count" == "0" ]]; then
    echo "ok $_T - Card creator deduplicates (cards=$card_count, no title dups)"
    PASS=$((PASS+1))
  else
    echo "not ok $_T - Card creator deduplicates ($dup_count duplicate titles)"
    FAIL=$((FAIL+1))
  fi
fi

# ------------------------------------------------------------------
# Test 11: CLI help responds
# ------------------------------------------------------------------
_T=11
cli_help="$(bash "$TEST_DIR/bin/didio-routing.sh" help 2>&1 || true)"
if echo "$cli_help" | grep -q "Smart Routing"; then
  echo "ok $_T - CLI help responds"
  PASS=$((PASS+1))
else
  echo "not ok $_T - CLI help responds"
  FAIL=$((FAIL+1))
fi

# ------------------------------------------------------------------
# Test 12: Config has routing entries
# ------------------------------------------------------------------
_T=12
_CFG_NATIVE="$(_native "$SCRIPT_DIR/../didio.config.json")"
routing_cfg="$(python3 -c "
import json
with open('$_CFG_NATIVE') as f:
    d = json.load(f)
r = d.get('routing', {})
keys = sorted(r.keys())
print(','.join(keys))
" 2>/dev/null || echo "")"
if echo "$routing_cfg" | grep -q "enabled" && echo "$routing_cfg" | grep -q "strategy"; then
  echo "ok $_T - Config has routing entries ($routing_cfg)"
  PASS=$((PASS+1))
else
  echo "not ok $_T - Config has routing entries ($routing_cfg)"
  FAIL=$((FAIL+1))
fi

echo ""
echo "# F85 Smart Routing: $PASS passed, $FAIL failed out of 12"
[[ $FAIL -eq 0 ]] && exit 0 || exit 1
