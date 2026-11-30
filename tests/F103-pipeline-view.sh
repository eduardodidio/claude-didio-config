#!/usr/bin/env bash
# F103 -- Pipeline Live View E2E Tests (12 TAP)
set -euo pipefail

echo "1..12"

PASS=0; FAIL=0
ok()   { PASS=$((PASS+1)); echo "ok $1 - $2"; }
fail() { FAIL=$((FAIL+1)); echo "not ok $1 - $2"; }

# --- Setup ---
FIXTURE_DIR="$(mktemp -d)"
SERVER_PID=""
PORT=$((10000 + RANDOM % 50000))

cleanup() {
  if [ -n "$SERVER_PID" ] && kill -0 "$SERVER_PID" 2>/dev/null; then
    kill "$SERVER_PID" 2>/dev/null
    wait "$SERVER_PID" 2>/dev/null || true
  fi
  rm -rf "$FIXTURE_DIR"
}
trap cleanup EXIT

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SERVER_SCRIPT="$SCRIPT_DIR/bin/didio-board-server.py"

# --- Create fixture pipeline state files ---
mkdir -p "$FIXTURE_DIR/logs/agents"
mkdir -p "$FIXTURE_DIR/logs/warroom/cards"

# F80 - running pipeline
cat > "$FIXTURE_DIR/logs/agents/pipeline-F80.state.json" <<'EOF'
{
  "feature": "F80",
  "started_at": "2026-11-30T10:00:00Z",
  "updated_at": "2026-11-30T10:15:00Z",
  "stage": "techlead",
  "stage_detail": "TechLead reviewing architecture",
  "status": "running",
  "stages_completed": ["architect", "readiness", "tea", "waves"],
  "stages_remaining": ["techlead", "qa", "post_review"],
  "current_wave": 2,
  "total_waves": 3,
  "exit_code": null,
  "error": null,
  "paused_at": null,
  "resume_from": null,
  "stages": {
    "architect": {"started_at": "2026-11-30T10:00:00Z", "ended_at": "2026-11-30T10:03:00Z"},
    "waves": {"started_at": "2026-11-30T10:05:00Z", "ended_at": "2026-11-30T10:12:00Z"}
  }
}
EOF

# F81 - done pipeline
cat > "$FIXTURE_DIR/logs/agents/pipeline-F81.state.json" <<'EOF'
{
  "feature": "F81",
  "started_at": "2026-11-30T08:00:00Z",
  "updated_at": "2026-11-30T09:30:00Z",
  "stage": "done",
  "stage_detail": "all stages complete",
  "status": "done",
  "stages_completed": ["architect", "readiness", "tea", "waves", "techlead", "qa", "post_review"],
  "stages_remaining": [],
  "current_wave": null,
  "total_waves": 2,
  "exit_code": 0,
  "error": null,
  "paused_at": null,
  "resume_from": null
}
EOF

# F82 - failed pipeline
cat > "$FIXTURE_DIR/logs/agents/pipeline-F82.state.json" <<'EOF'
{
  "feature": "F82",
  "started_at": "2026-11-30T07:00:00Z",
  "updated_at": "2026-11-30T07:10:00Z",
  "stage": "handler_gate",
  "stage_detail": "Handler gate failed",
  "status": "failed",
  "stages_completed": [],
  "stages_remaining": ["architect", "readiness", "tea", "waves", "techlead", "qa", "post_review"],
  "current_wave": null,
  "total_waves": null,
  "exit_code": 1,
  "error": "Handler gate failed with exit 1",
  "paused_at": null,
  "resume_from": null
}
EOF

# F83 - done pipeline (older, for history sorting)
cat > "$FIXTURE_DIR/logs/agents/pipeline-F83.state.json" <<'EOF'
{
  "feature": "F83",
  "started_at": "2026-11-29T14:00:00Z",
  "updated_at": "2026-11-29T15:00:00Z",
  "stage": "done",
  "stage_detail": "all stages complete",
  "status": "done",
  "stages_completed": ["architect", "readiness", "tea", "waves", "techlead", "qa", "post_review"],
  "stages_remaining": [],
  "current_wave": null,
  "total_waves": 3,
  "exit_code": 0,
  "error": null,
  "paused_at": null,
  "resume_from": null
}
EOF

# F84 - paused pipeline
cat > "$FIXTURE_DIR/logs/agents/pipeline-F84.state.json" <<'EOF'
{
  "feature": "F84",
  "started_at": "2026-11-30T11:00:00Z",
  "updated_at": "2026-11-30T11:05:00Z",
  "stage": "waves",
  "stage_detail": "paused by operator",
  "status": "paused",
  "stages_completed": ["architect", "readiness"],
  "stages_remaining": ["tea", "waves", "techlead", "qa", "post_review"],
  "current_wave": 1,
  "total_waves": 2,
  "exit_code": null,
  "error": null,
  "paused_at": "2026-11-30T11:05:00Z",
  "resume_from": "waves"
}
EOF

# --- Test 1: bin/dashboard.html exists ---
if [ -f "$SCRIPT_DIR/bin/dashboard.html" ]; then
  ok 1 "bin/dashboard.html exists"
else
  fail 1 "bin/dashboard.html does not exist"
fi

# --- Test 2: Server starts ---
DIDIO_PROJECT_ROOT="$FIXTURE_DIR" python3 "$SERVER_SCRIPT" --port "$PORT" --no-open 2>/dev/null &
SERVER_PID=$!

READY=0
for i in $(seq 1 25); do
  if curl -s -o /dev/null -w "%{http_code}" "http://localhost:$PORT/" 2>/dev/null | grep -q "200"; then
    READY=1
    break
  fi
  sleep 0.2
done

if [ "$READY" = "1" ]; then
  ok 2 "Server starts on port $PORT"
else
  fail 2 "Server did not start within 5s"
  echo "# Bailing out early - server not reachable"
  exit 1
fi

# --- Test 3: GET /api/pipelines/detail/F80 returns valid JSON ---
DETAIL_BODY=$(curl -s "http://localhost:$PORT/api/pipelines/detail/F80")
DETAIL_CHECK=$(echo "$DETAIL_BODY" | python3 -c "import json,sys; d=json.load(sys.stdin); print(d.get('feature',''))" 2>/dev/null)
if [ "$DETAIL_CHECK" = "F80" ]; then
  ok 3 "GET /api/pipelines/detail/F80 returns valid JSON with feature=F80"
else
  fail 3 "GET /api/pipelines/detail/F80 unexpected: $DETAIL_CHECK"
fi

# --- Test 4: Detail includes stages object with enriched durations ---
STAGES_CHECK=$(echo "$DETAIL_BODY" | python3 -c "
import json,sys
d=json.load(sys.stdin)
stages = d.get('stages',{})
arch = stages.get('architect',{})
# Should have duration_seconds computed from start/end
print('has_stages' if len(stages) > 0 else 'no_stages')
print('has_duration' if arch.get('duration_seconds') is not None else 'no_duration')
" 2>/dev/null)
if echo "$STAGES_CHECK" | grep -q "has_stages" && echo "$STAGES_CHECK" | grep -q "has_duration"; then
  ok 4 "Detail includes stages object with enriched durations"
else
  fail 4 "Detail stages check: $STAGES_CHECK"
fi

# --- Test 5: GET /api/pipelines/detail/FXXX returns 404 ---
NOT_FOUND_CODE=$(curl -s -o /dev/null -w "%{http_code}" "http://localhost:$PORT/api/pipelines/detail/FXXX")
if [ "$NOT_FOUND_CODE" = "404" ]; then
  ok 5 "GET /api/pipelines/detail/FXXX returns 404"
else
  fail 5 "Expected 404, got $NOT_FOUND_CODE"
fi

# --- Test 6: GET /api/pipelines/history returns array ---
HIST_BODY=$(curl -s "http://localhost:$PORT/api/pipelines/history")
HIST_CHECK=$(echo "$HIST_BODY" | python3 -c "
import json,sys
d=json.load(sys.stdin)
h = d.get('history',[])
print(len(h), type(h).__name__)
" 2>/dev/null)
if echo "$HIST_CHECK" | grep -q "list"; then
  ok 6 "GET /api/pipelines/history returns array"
else
  fail 6 "History check: $HIST_CHECK"
fi

# --- Test 7: History sorted by updated_at descending ---
HIST_SORTED=$(echo "$HIST_BODY" | python3 -c "
import json,sys
d=json.load(sys.stdin)
h = d.get('history',[])
dates = [p.get('updated_at','') for p in h]
print('sorted' if dates == sorted(dates, reverse=True) else 'unsorted')
" 2>/dev/null)
if [ "$HIST_SORTED" = "sorted" ]; then
  ok 7 "History is sorted by updated_at descending"
else
  fail 7 "History not sorted: $HIST_SORTED"
fi

# --- Test 8: History max 20 entries ---
HIST_COUNT=$(echo "$HIST_BODY" | python3 -c "
import json,sys
d=json.load(sys.stdin)
print(len(d.get('history',[])))
" 2>/dev/null)
# We have 2 done pipelines, should return 2 (<=20)
if [ "$HIST_COUNT" -le 20 ] 2>/dev/null; then
  ok 8 "History max 20 entries (got $HIST_COUNT)"
else
  fail 8 "History count unexpected: $HIST_COUNT"
fi

# --- Tests 9-11: Dashboard HTML content checks ---
DASH_FILE="$FIXTURE_DIR/dashboard_response.html"
curl -s "http://localhost:$PORT/" -o "$DASH_FILE"

# --- Test 9: Dashboard HTML contains data-view='pipeline' section ---
if grep -q 'data-view="pipeline"' "$DASH_FILE"; then
  ok 9 "Dashboard HTML contains data-view=pipeline section"
else
  fail 9 "data-view=pipeline not found in dashboard HTML"
fi

# --- Test 10: Pipeline view has summary counters ---
if grep -q 'pipeline-counters' "$DASH_FILE" && grep -q 'pl-running' "$DASH_FILE"; then
  ok 10 "Pipeline view has summary counters"
else
  fail 10 "Pipeline counters not found in HTML"
fi

# --- Test 11: Pipeline view has stage progress elements ---
if grep -q 'stage-progress' "$DASH_FILE" && grep -q 'stage-segment' "$DASH_FILE"; then
  ok 11 "Pipeline view has stage progress elements (CSS)"
else
  fail 11 "Stage progress elements not found in HTML"
fi

# --- Test 12: All existing board APIs still work (regression) ---
WR_CODE=$(curl -s -o /dev/null -w "%{http_code}" "http://localhost:$PORT/api/warroom")
PL_CODE=$(curl -s -o /dev/null -w "%{http_code}" "http://localhost:$PORT/api/pipelines")
FT_CODE=$(curl -s -o /dev/null -w "%{http_code}" "http://localhost:$PORT/api/features")
if [ "$WR_CODE" = "200" ] && [ "$PL_CODE" = "200" ] && [ "$FT_CODE" = "200" ]; then
  ok 12 "Existing board APIs still return 200 (warroom, pipelines, features)"
else
  fail 12 "Regression: warroom=$WR_CODE pipelines=$PL_CODE features=$FT_CODE"
fi

# --- Summary ---
echo ""
echo "=== F103 Pipeline View: $PASS/$((PASS+FAIL)) passed ==="
if [ "$FAIL" -gt 0 ]; then exit 1; fi
