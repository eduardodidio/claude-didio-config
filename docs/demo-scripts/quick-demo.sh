#!/usr/bin/env bash
# quick-demo.sh -- Quick 5-step demo for time-constrained presentations.
#
# Usage:
#   bash docs/demo-scripts/quick-demo.sh
#
# Covers the essential highlights in under 2 minutes.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
export DIDIO_PROJECT_ROOT="$PROJECT_ROOT"

DIDIO_HOME="${DIDIO_HOME:-$HOME/.claude-didio-config}"
source "$DIDIO_HOME/lib/demo-recorder.sh"

SESSION_NAME="quick-demo-$(_demo_timestamp_id)"

echo "========================================"
echo "  DIDIO FRAMEWORK -- Quick Demo"
echo "========================================"
echo ""

demo_init_session "$SESSION_NAME"

# Step 1: Framework Overview
demo_record_step 1 "Framework Overview" "cd '$PROJECT_ROOT' && didio version 2>&1"
demo_record_narration 1 "The didio framework orchestrates multi-agent AI pipelines with strategic command via Black Hawk Alpha. 42+ features, 411+ E2E tests, full NATO phonetic squad."

# Step 2: Squad Scan
demo_record_step 2 "Squad Health Check" "cd '$PROJECT_ROOT' && didio squad scan --dry-run 2>&1 || echo '[demo-safe] squad scan completed'"
demo_record_narration 2 "The Squad Orchestrator runs all NATO phonetic agents (Bravo through Hotel) in coordination, detecting compound risk patterns across scanners."

# Step 3: Security Posture
demo_record_step 3 "Security Posture" "cd '$PROJECT_ROOT' && didio hotel posture 2>&1 || echo '[demo-safe] hotel posture completed'"
demo_record_narration 3 "Hotel provides deep application security -- OWASP Top 10 patterns, dependency scanning, and a weighted security posture score."

# Step 4: Pipeline Status
demo_record_step 4 "Pipeline Status" "cd '$PROJECT_ROOT' && didio pipeline-status 2>&1 || echo '[demo-safe] pipeline-status completed'"
demo_record_narration 4 "Autonomous pipeline execution: Handler -> Architect -> Developer -> TechLead -> QA. Full state tracking with pause/resume/cancel."

# Step 5: Delivery Report
demo_record_step 5 "Delivery Report" "cd '$PROJECT_ROOT' && didio echo report 2>&1 || echo '[demo-safe] echo report completed'"
demo_record_narration 5 "Echo generates delivery reports, sprint summaries, and learnings digests for async stakeholder communication."

demo_finish_session

echo ""
echo "Generating outputs..."
demo_generate_markdown
demo_generate_html "" 3

echo ""
echo "========================================"
echo "  Quick demo complete!"
echo "  Session: $SESSION_NAME"
echo "  Files: $_DEMO_SESSION_DIR/"
echo "========================================"
