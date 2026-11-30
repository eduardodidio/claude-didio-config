#!/usr/bin/env bash
# lib/cicd-engine.sh — CI/CD integration engine for GitHub Actions and Jenkins
#
# This library is sourced by bin/didio-cicd.sh.
# All functions degrade gracefully when their respective tools (gh, curl) are
# not available.
#
# Dependencies:
#   - python3 (for JSON manipulation)
#   - gh CLI (optional, for PR comments)
#   - curl (optional, for Jenkins triggers)
#
# Usage:
#   source "$PROJECT_ROOT/lib/cicd-engine.sh"

# Guard: only source once
[[ -n "${_CICD_ENGINE_LOADED:-}" ]] && return 0
_CICD_ENGINE_LOADED=1

# -- Resolve lib dir --
_CE_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export PYTHONPATH="${_CE_LIB_DIR}${PYTHONPATH:+:$PYTHONPATH}"

# ---------------------------------------------------------------------------
# Config
# ---------------------------------------------------------------------------

_CE_PROJECT_ROOT="${DIDIO_PROJECT_ROOT:-$PWD}"
_CE_CONFIG_FILE="$_CE_PROJECT_ROOT/didio.config.json"

# Read CI/CD config field via python3
_ce_config() {
  local field="$1" default="${2:-}"
  python3 -c "
import json, sys
try:
    with open(sys.argv[1], 'r', encoding='utf-8') as f:
        cfg = json.load(f)
    val = cfg
    for key in sys.argv[2].split('.'):
        val = val.get(key, {}) if isinstance(val, dict) else {}
    if val == {} or val is None:
        print(sys.argv[3])
    else:
        print(val if isinstance(val, str) else json.dumps(val))
except Exception:
    print(sys.argv[3])
" "$_CE_CONFIG_FILE" "$field" "$default" 2>/dev/null
}

# ---------------------------------------------------------------------------
# Status checks
# ---------------------------------------------------------------------------

# Check if CI/CD integration is enabled
cicd_is_enabled() {
  local enabled
  enabled="$(_ce_config "cicd.enabled" "false")"
  [[ "$enabled" == "true" ]]
}

# Check if GitHub Actions integration is enabled
cicd_github_enabled() {
  local enabled
  enabled="$(_ce_config "cicd.github_actions.enabled" "false")"
  [[ "$enabled" == "true" ]]
}

# Check if Jenkins integration is enabled
cicd_jenkins_enabled() {
  local enabled
  enabled="$(_ce_config "cicd.jenkins.enabled" "false")"
  [[ "$enabled" == "true" ]]
}

# ---------------------------------------------------------------------------
# Config summary
# ---------------------------------------------------------------------------

# Print CI/CD configuration status
cicd_config_summary() {
  local cicd_enabled gh_enabled jenkins_enabled
  cicd_enabled="$(_ce_config "cicd.enabled" "false")"
  gh_enabled="$(_ce_config "cicd.github_actions.enabled" "false")"
  jenkins_enabled="$(_ce_config "cicd.jenkins.enabled" "false")"

  echo "CI/CD Integration Status"
  echo "========================"
  echo ""
  echo "  Master switch:     $cicd_enabled"
  echo "  GitHub Actions:    $gh_enabled"
  echo "  Jenkins:           $jenkins_enabled"
  echo ""

  if [[ "$gh_enabled" == "true" ]]; then
    local runner trigger_on timeout post_as fail_reg
    runner="$(_ce_config "cicd.github_actions.runner" "ubuntu-latest")"
    trigger_on="$(_ce_config "cicd.github_actions.trigger_on" '["pull_request"]')"
    timeout="$(_ce_config "cicd.github_actions.timeout_minutes" "30")"
    post_as="$(_ce_config "cicd.github_actions.post_results_as" "comment")"
    fail_reg="$(_ce_config "cicd.github_actions.fail_on_regression" "true")"
    echo "  GitHub Actions Config:"
    echo "    Runner:            $runner"
    echo "    Trigger on:        $trigger_on"
    echo "    Timeout:           ${timeout}m"
    echo "    Post results as:   $post_as"
    echo "    Fail on regression: $fail_reg"
    echo ""
  fi

  if [[ "$jenkins_enabled" == "true" ]]; then
    local webhook_url job_name poll_interval
    webhook_url="$(_ce_config "cicd.jenkins.webhook_url" "(not set)")"
    job_name="$(_ce_config "cicd.jenkins.job_name" "didio-pipeline")"
    poll_interval="$(_ce_config "cicd.jenkins.poll_interval_seconds" "30")"
    echo "  Jenkins Config:"
    echo "    Webhook URL:       $webhook_url"
    echo "    Job name:          $job_name"
    echo "    Poll interval:     ${poll_interval}s"
    echo ""
  fi

  local post_pr post_slack inc_dob inc_tests
  post_pr="$(_ce_config "cicd.results.post_to_pr" "true")"
  post_slack="$(_ce_config "cicd.results.post_to_slack" "false")"
  inc_dob="$(_ce_config "cicd.results.include_dob_scores" "true")"
  inc_tests="$(_ce_config "cicd.results.include_test_summary" "true")"
  echo "  Results Config:"
  echo "    Post to PR:        $post_pr"
  echo "    Post to Slack:     $post_slack"
  echo "    Include DOB:       $inc_dob"
  echo "    Include tests:     $inc_tests"

  echo ""
  # Tool availability
  echo "  Tool Availability:"
  if command -v gh &>/dev/null; then
    echo "    gh CLI:            available"
  else
    echo "    gh CLI:            NOT FOUND (PR comments will print to stdout)"
  fi
  if command -v curl &>/dev/null; then
    echo "    curl:              available"
  else
    echo "    curl:              NOT FOUND (Jenkins integration unavailable)"
  fi
}

# ---------------------------------------------------------------------------
# GitHub Actions workflow generation
# ---------------------------------------------------------------------------

# Generate the reusable base workflow file
# Output: .github/workflows/didio-base.yml
cicd_generate_github_reusable() {
  local workflow_dir
  workflow_dir="$(_ce_config "cicd.github_actions.workflow_dir" ".github/workflows")"
  local target_dir="$_CE_PROJECT_ROOT/$workflow_dir"
  mkdir -p "$target_dir"

  local runner timeout
  runner="$(_ce_config "cicd.github_actions.runner" "ubuntu-latest")"
  timeout="$(_ce_config "cicd.github_actions.timeout_minutes" "30")"

  local template_file="$_CE_LIB_DIR/../templates/github-workflow-base.yml"
  if [[ -f "$template_file" ]]; then
    sed -e "s/{{RUNNER}}/$runner/g" \
        -e "s/{{TIMEOUT}}/$timeout/g" \
        "$template_file" > "$target_dir/didio-base.yml"
  else
    # Inline generation if template not found
    cat > "$target_dir/didio-base.yml" <<YAMLEOF
name: didio pipeline
on:
  workflow_call:
    inputs:
      feature_id:
        required: true
        type: string
      skip_handler:
        required: false
        type: boolean
        default: true
jobs:
  pipeline:
    runs-on: $runner
    timeout-minutes: $timeout
    steps:
      - uses: actions/checkout@v4
      - name: Setup didio
        run: |
          export DIDIO_HOME="\$HOME/.claude-didio-config"
          if [ ! -d "\$DIDIO_HOME" ]; then
            git clone https://github.com/eduardodidio/claude-didio-config.git "\$DIDIO_HOME"
          fi
          export PATH="\$DIDIO_HOME/bin:\$PATH"
      - name: Run pipeline
        env:
          ANTHROPIC_API_KEY: \${{ secrets.ANTHROPIC_API_KEY }}
          DIDIO_CI: "1"
        run: |
          didio run-pipeline \${{ inputs.feature_id }} --skip-handler --skip-post-review
      - name: Post results
        if: always()
        run: |
          didio cicd results \${{ inputs.feature_id }}
YAMLEOF
  fi

  echo "$target_dir/didio-base.yml"
}

# Generate a feature-specific workflow file
# Usage: cicd_generate_github_workflow <feature_id>
cicd_generate_github_workflow() {
  local feature_id="${1:?feature_id required}"
  local workflow_dir
  workflow_dir="$(_ce_config "cicd.github_actions.workflow_dir" ".github/workflows")"
  local target_dir="$_CE_PROJECT_ROOT/$workflow_dir"
  mkdir -p "$target_dir"

  local template_file="$_CE_LIB_DIR/../templates/github-workflow-feature.yml"
  if [[ -f "$template_file" ]]; then
    sed -e "s/{{FEATURE_ID}}/$feature_id/g" \
        "$template_file" > "$target_dir/didio-${feature_id}.yml"
  else
    # Inline generation if template not found
    cat > "$target_dir/didio-${feature_id}.yml" <<YAMLEOF
name: "didio: ${feature_id}"
on:
  pull_request:
    branches: [main]
    paths:
      - 'tasks/features/${feature_id}-**'
jobs:
  pipeline:
    uses: ./.github/workflows/didio-base.yml
    with:
      feature_id: "${feature_id}"
    secrets: inherit
YAMLEOF
  fi

  echo "$target_dir/didio-${feature_id}.yml"
}

# ---------------------------------------------------------------------------
# Results formatting
# ---------------------------------------------------------------------------

# Format pipeline results as markdown
# Usage: cicd_format_results <feature_id>
# Reads logs/agents/pipeline-<FXX>.state.json
cicd_format_results() {
  local feature_id="${1:?feature_id required}"
  local state_dir
  state_dir="$(_ce_config "pipeline.state_dir" "logs/agents")"
  local state_file="$_CE_PROJECT_ROOT/$state_dir/pipeline-${feature_id}.state.json"

  if [[ ! -f "$state_file" ]]; then
    echo "ERROR: Pipeline state file not found: $state_file" >&2
    return 1
  fi

  local include_dob include_tests
  include_dob="$(_ce_config "cicd.results.include_dob_scores" "true")"
  include_tests="$(_ce_config "cicd.results.include_test_summary" "true")"

  python3 -c "
import json, sys, os

state_file = sys.argv[1]
feature_id = sys.argv[2]
include_dob = sys.argv[3] == 'true'
include_tests = sys.argv[4] == 'true'
project_root = sys.argv[5]

with open(state_file) as f:
    state = json.load(f)

status = state.get('status', 'unknown')
status_icon = {
    'completed': 'PASS',
    'failed': 'FAIL',
    'escalated': 'ESCALATED',
    'paused': 'PAUSED',
    'cancelled': 'CANCELLED',
    'running': 'RUNNING'
}.get(status, 'UNKNOWN')

lines = []
lines.append(f'## didio Pipeline Results: {feature_id}')
lines.append('')
lines.append(f'**Status:** {status_icon}')
lines.append(f'**Feature:** {feature_id}')
lines.append(f'**Started:** {state.get(\"started_at\", \"N/A\")}')
lines.append(f'**Updated:** {state.get(\"updated_at\", \"N/A\")}')

exit_code = state.get('exit_code')
if exit_code is not None:
    lines.append(f'**Exit code:** {exit_code}')

error = state.get('error')
if error:
    lines.append(f'**Error:** {error}')

lines.append('')
lines.append('### Stages')
lines.append('')
lines.append('| Stage | Status |')
lines.append('|-------|--------|')

completed = state.get('stages_completed', [])
remaining = state.get('stages_remaining', [])
current = state.get('stage', '')

all_stages = ['handler_gate', 'architect', 'readiness', 'tea', 'waves', 'techlead', 'qa', 'post_review']
for s in all_stages:
    if s in completed:
        lines.append(f'| {s} | Done |')
    elif s == current:
        lines.append(f'| {s} | {status_icon} |')
    elif s in remaining:
        lines.append(f'| {s} | Pending |')
    else:
        lines.append(f'| {s} | Skipped |')

# DOB scores
if include_dob:
    dob_dir = os.path.join(project_root, 'logs', 'dob-results')
    if os.path.isdir(dob_dir):
        # Find the latest summary for this feature
        for entry in sorted(os.listdir(dob_dir), reverse=True):
            summary_file = os.path.join(dob_dir, entry, 'summary.json')
            if os.path.exists(summary_file):
                try:
                    with open(summary_file) as sf:
                        summary = json.load(sf)
                    lines.append('')
                    lines.append('### DOB Scores')
                    lines.append('')
                    overall = summary.get('overall_score', 'N/A')
                    lines.append(f'**Overall:** {overall}')
                    dims = summary.get('dimensions', {})
                    if dims:
                        lines.append('')
                        lines.append('| Dimension | Score |')
                        lines.append('|-----------|-------|')
                        for dim, score in dims.items():
                            lines.append(f'| {dim} | {score} |')
                except Exception:
                    pass
                break

# Test summary
if include_tests:
    test_dir = os.path.join(project_root, 'tests')
    if os.path.isdir(test_dir):
        test_files = [f for f in os.listdir(test_dir) if f.startswith(feature_id)]
        if test_files:
            lines.append('')
            lines.append('### Test Files')
            lines.append('')
            for tf in sorted(test_files):
                lines.append(f'- {tf}')

lines.append('')
lines.append('---')
lines.append('*Generated by didio CI/CD integration*')

print('\n'.join(lines))
" "$state_file" "$feature_id" "$include_dob" "$include_tests" "$_CE_PROJECT_ROOT"
}

# ---------------------------------------------------------------------------
# PR comments
# ---------------------------------------------------------------------------

# Post results as a PR comment via gh CLI
# Usage: cicd_post_pr_comment <pr_number> <body>
cicd_post_pr_comment() {
  local pr_number="${1:?pr_number required}"
  local body="${2:?body required}"

  if ! command -v gh &>/dev/null; then
    echo "WARN: gh CLI not found. Printing results to stdout instead." >&2
    echo ""
    echo "$body"
    return 0
  fi

  gh pr comment "$pr_number" --body "$body"
  echo "Posted results to PR #${pr_number}"
}

# ---------------------------------------------------------------------------
# Jenkins integration
# ---------------------------------------------------------------------------

# Trigger a Jenkins build for a feature
# Usage: cicd_trigger_jenkins <feature_id>
cicd_trigger_jenkins() {
  local feature_id="${1:?feature_id required}"

  if ! command -v curl &>/dev/null; then
    echo "ERROR: curl not found. Cannot trigger Jenkins build." >&2
    return 1
  fi

  local webhook_url job_name auth_method
  webhook_url="$(_ce_config "cicd.jenkins.webhook_url" "")"
  job_name="$(_ce_config "cicd.jenkins.job_name" "didio-pipeline")"
  auth_method="$(_ce_config "cicd.jenkins.auth_method" "token")"

  if [[ -z "$webhook_url" ]]; then
    echo "ERROR: cicd.jenkins.webhook_url not configured" >&2
    return 1
  fi

  local trigger_url="${webhook_url}/job/${job_name}/buildWithParameters"

  local auth_header=""
  if [[ "$auth_method" == "token" ]]; then
    local token="${JENKINS_API_TOKEN:-}"
    local user="${JENKINS_USER:-}"
    if [[ -n "$token" && -n "$user" ]]; then
      auth_header="-u ${user}:${token}"
    else
      echo "WARN: JENKINS_USER and/or JENKINS_API_TOKEN not set" >&2
    fi
  fi

  echo "Triggering Jenkins build: $job_name (feature: $feature_id)" >&2

  local http_code
  # shellcheck disable=SC2086
  http_code=$(curl -s -o /dev/null -w '%{http_code}' \
    $auth_header \
    -X POST \
    --data-urlencode "FEATURE_ID=$feature_id" \
    "$trigger_url" 2>/dev/null || echo "000")

  if [[ "$http_code" -ge 200 && "$http_code" -lt 300 ]]; then
    echo "Jenkins build triggered successfully (HTTP $http_code)"
    return 0
  else
    echo "ERROR: Jenkins trigger failed (HTTP $http_code)" >&2
    return 1
  fi
}

# Poll Jenkins build status
# Usage: cicd_poll_jenkins <build_url>
cicd_poll_jenkins() {
  local build_url="${1:?build_url required}"

  if ! command -v curl &>/dev/null; then
    echo "ERROR: curl not found. Cannot poll Jenkins." >&2
    return 1
  fi

  local poll_interval
  poll_interval="$(_ce_config "cicd.jenkins.poll_interval_seconds" "30")"

  local auth_header=""
  local token="${JENKINS_API_TOKEN:-}"
  local user="${JENKINS_USER:-}"
  if [[ -n "$token" && -n "$user" ]]; then
    auth_header="-u ${user}:${token}"
  fi

  local api_url="${build_url}/api/json"
  local max_polls=60
  local poll_count=0

  while [[ $poll_count -lt $max_polls ]]; do
    # shellcheck disable=SC2086
    local response
    response=$(curl -s $auth_header "$api_url" 2>/dev/null || echo "{}")

    local building result
    building=$(echo "$response" | python3 -c "import json,sys; print(json.load(sys.stdin).get('building', True))" 2>/dev/null || echo "true")
    result=$(echo "$response" | python3 -c "import json,sys; print(json.load(sys.stdin).get('result', 'null'))" 2>/dev/null || echo "null")

    if [[ "$building" == "False" || "$building" == "false" ]]; then
      echo "Jenkins build finished: $result"
      if [[ "$result" == "SUCCESS" ]]; then
        return 0
      else
        return 1
      fi
    fi

    echo "Jenkins build still running (poll $((poll_count + 1))/$max_polls)..." >&2
    sleep "$poll_interval"
    poll_count=$((poll_count + 1))
  done

  echo "ERROR: Jenkins build polling timed out after $max_polls polls" >&2
  return 1
}

# ---------------------------------------------------------------------------
# DOB regression check
# ---------------------------------------------------------------------------

# Run DOB regression check if enabled in config
# Usage: cicd_check_regression <feature_id>
cicd_check_regression() {
  local feature_id="${1:?feature_id required}"

  local fail_on_regression
  fail_on_regression="$(_ce_config "cicd.github_actions.fail_on_regression" "true")"

  local dob_enabled
  dob_enabled="$(_ce_config "dob.enabled" "false")"

  if [[ "$dob_enabled" != "true" ]]; then
    echo "DOB benchmark disabled in config, skipping regression check"
    return 0
  fi

  local didio_home="${DIDIO_HOME:-$HOME/.claude-didio-config}"
  if [[ ! -f "$didio_home/bin/didio-dob-regression.sh" ]]; then
    echo "WARN: didio-dob-regression.sh not found, skipping regression check" >&2
    return 0
  fi

  set +e
  "$didio_home/bin/didio-dob-regression.sh" 2>&1
  local reg_exit=$?
  set -e

  if [[ $reg_exit -ne 0 && "$fail_on_regression" == "true" ]]; then
    echo "ERROR: DOB regression detected (exit=$reg_exit)" >&2
    return 1
  fi

  return 0
}
