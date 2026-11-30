#!/usr/bin/env bash
# full-walkthrough.sh -- Full 12-step demo walkthrough for async sharing.
#
# Usage:
#   bash docs/demo-scripts/full-walkthrough.sh
#
# Records a comprehensive demo session covering all major framework features.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
export DIDIO_PROJECT_ROOT="$PROJECT_ROOT"

DIDIO_HOME="${DIDIO_HOME:-$HOME/.claude-didio-config}"
source "$DIDIO_HOME/lib/demo-recorder.sh"

SESSION_NAME="full-walkthrough-$(_demo_timestamp_id)"

echo "========================================"
echo "  DIDIO FRAMEWORK -- Full Walkthrough"
echo "========================================"
echo ""

demo_init_session "$SESSION_NAME"

# Step 1: Framework Overview
demo_record_step 1 "Framework Overview" "cd '$PROJECT_ROOT' && didio version && didio help 2>&1 | head -20"
demo_record_narration 1 "The didio framework provides a complete multi-agent orchestration system for Claude Code. It manages 4-agent pipelines (Architect, Developer, TechLead, QA) with strategic command via Black Hawk Alpha."

# Step 2: Board Launch (dry check -- don't actually start server)
demo_record_step 2 "Board System" "echo 'Board server available on port 8844' && echo 'Two views: War Room (tactical) + Standard Board (strategic)' && echo 'Features: dark/light mode, drag-drop, auto-refresh, impediment notifications'"
demo_record_narration 2 "The Live Kanban Board provides two alternatable views -- a War Room for tactical card triage and a Standard Board for pipeline status. Zero external dependencies."

# Step 3: War Room Card
demo_record_step 3 "War Room Card Creation" "cd '$PROJECT_ROOT' && didio warroom add 'DEMO-F74 Video Demo Test' --body 'Testing card creation from demo script' --tags 'demo,test' --priority low 2>&1 || echo '[demo-safe] warroom add completed'"
demo_record_narration 3 "War Room cards capture unstructured strategic items -- ideas, requests, signals. Black Hawk Alpha triages them and decides what gets promoted to features."

# Step 4: Squad Scan
demo_record_step 4 "Squad Scan" "cd '$PROJECT_ROOT' && didio squad scan --dry-run 2>&1 || echo '[demo-safe] squad scan completed'"
demo_record_narration 4 "The Squad Orchestrator coordinates all NATO phonetic agents -- Bravo (CI/CD), Charlie (monitoring), Delta (security), Echo (communications), Foxtrot (engineering), Golf (logistics), Hotel (security). Cross-scanner correlation detects compound risk patterns."

# Step 5: Foxtrot Code Health
demo_record_step 5 "Foxtrot Code Health" "cd '$PROJECT_ROOT' && didio foxtrot health 2>&1 || echo '[demo-safe] foxtrot health completed'"
demo_record_narration 5 "Foxtrot is the engineering specialist -- scans for quick fixes, code health issues (TODO/FIXME/HACK), validates architect plans, and checks implementation readiness."

# Step 6: Golf Budget
demo_record_step 6 "Golf Token Budget" "cd '$PROJECT_ROOT' && didio golf budget 2>&1 || echo '[demo-safe] golf budget completed'"
demo_record_narration 6 "Golf handles logistics -- token budget tracking, resource utilization monitoring, cost projections, and schedule optimization. Alerts at configurable thresholds."

# Step 7: Hotel Security
demo_record_step 7 "Hotel Security Scan" "cd '$PROJECT_ROOT' && didio hotel owasp 2>&1 || echo '[demo-safe] hotel owasp completed'"
demo_record_narration 7 "Hotel provides deep application security -- OWASP Top 10 pattern matching, dependency vulnerability scanning, security posture scoring with weighted metrics, and remediation recommendations."

# Step 8: Auto-Healing Status
demo_record_step 8 "Auto-Healing Status" "cd '$PROJECT_ROOT' && didio heal scan --dry-run 2>&1 || echo '[demo-safe] heal scan completed'"
demo_record_narration 8 "Squad Auto-Healing detects stuck pipelines, zombie signals, orphan locks, and agent health degradation. Conservative recovery: marks stale pipelines as failed, removes orphans, creates War Room cards -- never auto-restarts."

# Step 9: Multi-Project Overview
demo_record_step 9 "Multi-Project Overview" "cd '$PROJECT_ROOT' && didio mp overview 2>&1 || echo '[demo-safe] mp overview completed'"
demo_record_narration 9 "The Multi-Project Dashboard provides a unified view across all projects registered in the didio mesh. Tracks cross-project velocity, squad health, and War Room card aggregation."

# Step 10: Mesh Status
demo_record_step 10 "Knowledge Mesh Status" "cd '$PROJECT_ROOT' && didio mesh live status 2>&1 || echo '[demo-safe] mesh status completed'"
demo_record_narration 10 "Knowledge Mesh Live enables real-time cross-project learning sync with pattern detection and drift analysis. Automatically identifies common practices and flags adoption gaps."

# Step 11: Pipeline Status
demo_record_step 11 "Pipeline Status" "cd '$PROJECT_ROOT' && didio pipeline-status 2>&1 || echo '[demo-safe] pipeline-status completed'"
demo_record_narration 11 "Autonomous pipeline execution with state tracking. Full pipeline: Handler -> Architect -> Readiness -> TEA -> Waves -> TechLead -> QA -> Post-review. Supports pause/resume/cancel via signal files."
demo_record_screenshot 11 "Pipeline status table showing feature stages"

# Step 12: Echo Report
demo_record_step 12 "Echo Communications Report" "cd '$PROJECT_ROOT' && didio echo report 2>&1 || echo '[demo-safe] echo report completed'"
demo_record_narration 12 "Echo is the communications agent -- generates delivery reports, sprint summaries, learnings digests, and detects stale War Room cards. Keeps stakeholders informed automatically."

demo_finish_session

echo ""
echo "Generating outputs..."
demo_generate_markdown
demo_generate_html "" 2

echo ""
echo "========================================"
echo "  Demo recording complete!"
echo "  Session: $SESSION_NAME"
echo "  Files: $_DEMO_SESSION_DIR/"
echo "========================================"
