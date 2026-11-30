#!/usr/bin/env bash
# bin/didio-cicd.sh — CI/CD Pipeline Integration CLI
#
# Usage:
#   didio cicd status                       Show CI/CD config and integration status
#   didio cicd generate                     Generate GitHub Actions workflow files
#   didio cicd generate --feature FXX       Generate workflow for specific feature
#   didio cicd results <FXX>                Format and display pipeline results
#   didio cicd post-results <FXX> --pr <N>  Post results as PR comment
#   didio cicd trigger <FXX>                Trigger Jenkins build for feature
#   didio cicd --help                       Full help text
#
# F70: CI/CD Pipeline Integration

set -euo pipefail

DIDIO_HOME="${DIDIO_HOME:-$HOME/.claude-didio-config}"
PROJECT_ROOT="${DIDIO_PROJECT_ROOT:-$PWD}"
export DIDIO_PROJECT_ROOT="$PROJECT_ROOT"

# ── Help ──────────────────────────────────────────────────────────────
show_help() {
  cat <<'EOF'
USAGE:
  didio cicd <subcommand> [args...]

SUBCOMMANDS:
  status                       Show CI/CD configuration and integration status
  generate                     Generate GitHub Actions base workflow + all feature workflows
  generate --feature <FXX>     Generate workflow for a specific feature only
  results <FXX>                Format and display pipeline results as markdown
  post-results <FXX> --pr <N>  Post pipeline results as a PR comment (requires gh CLI)
  trigger <FXX>                Trigger a Jenkins build for the given feature
  --help, -h                   Show this help text

CONFIGURATION:
  CI/CD settings are in didio.config.json under the "cicd" key.
  Set cicd.enabled=true to activate, then enable sub-integrations:
    cicd.github_actions.enabled=true   for GitHub Actions
    cicd.jenkins.enabled=true          for Jenkins

ENVIRONMENT:
  JENKINS_USER          Jenkins username (for trigger/poll)
  JENKINS_API_TOKEN     Jenkins API token (for trigger/poll)

EXAMPLES:
  didio cicd status
  didio cicd generate
  didio cicd generate --feature F70
  didio cicd results F70
  didio cicd post-results F70 --pr 42
  didio cicd trigger F70
EOF
}

# ── Source engine ─────────────────────────────────────────────────────
source "$DIDIO_HOME/lib/cicd-engine.sh"

# ── Parse subcommand ──────────────────────────────────────────────────
SUBCMD="${1:-}"
shift || true

case "$SUBCMD" in
  status)
    cicd_config_summary
    ;;

  generate)
    # Parse optional --feature flag
    FEATURE_ID=""
    while [[ $# -gt 0 ]]; do
      case "$1" in
        --feature)
          FEATURE_ID="${2:?--feature requires a feature ID}"
          shift 2
          ;;
        *)
          echo "didio cicd generate: unknown option '$1'" >&2
          exit 1
          ;;
      esac
    done

    if [[ -n "$FEATURE_ID" ]]; then
      # Generate base + specific feature workflow
      echo "Generating base workflow..."
      base_file=$(cicd_generate_github_reusable)
      echo "  Created: $base_file"

      echo "Generating feature workflow for $FEATURE_ID..."
      feat_file=$(cicd_generate_github_workflow "$FEATURE_ID")
      echo "  Created: $feat_file"
    else
      # Generate base workflow + all feature workflows
      echo "Generating base workflow..."
      base_file=$(cicd_generate_github_reusable)
      echo "  Created: $base_file"

      # Find all feature directories and generate workflows
      local_count=0
      if [[ -d "$PROJECT_ROOT/tasks/features" ]]; then
        for fdir in "$PROJECT_ROOT/tasks/features"/F[0-9]*; do
          [[ -d "$fdir" ]] || continue
          fid="$(basename "$fdir" | grep -oE '^F[0-9]+' || true)"
          if [[ -n "$fid" ]]; then
            feat_file=$(cicd_generate_github_workflow "$fid")
            echo "  Created: $feat_file"
            local_count=$((local_count + 1))
          fi
        done
      fi
      echo ""
      echo "Generated base workflow + $local_count feature workflows"
    fi
    ;;

  results)
    FEATURE_ID="${1:?results requires a feature ID (e.g. F70)}"
    shift || true
    cicd_format_results "$FEATURE_ID"
    ;;

  post-results)
    FEATURE_ID="${1:?post-results requires a feature ID}"
    shift || true
    PR_NUMBER=""
    while [[ $# -gt 0 ]]; do
      case "$1" in
        --pr)
          PR_NUMBER="${2:?--pr requires a PR number}"
          shift 2
          ;;
        *)
          echo "didio cicd post-results: unknown option '$1'" >&2
          exit 1
          ;;
      esac
    done

    if [[ -z "$PR_NUMBER" ]]; then
      echo "ERROR: --pr <number> is required for post-results" >&2
      exit 1
    fi

    body=$(cicd_format_results "$FEATURE_ID")
    cicd_post_pr_comment "$PR_NUMBER" "$body"
    ;;

  trigger)
    FEATURE_ID="${1:?trigger requires a feature ID}"
    shift || true

    if ! cicd_is_enabled; then
      echo "WARN: CI/CD integration is disabled (cicd.enabled=false)" >&2
    fi
    if ! cicd_jenkins_enabled; then
      echo "WARN: Jenkins integration is disabled (cicd.jenkins.enabled=false)" >&2
    fi

    cicd_trigger_jenkins "$FEATURE_ID"
    ;;

  help|--help|-h)
    show_help
    ;;

  "")
    show_help
    ;;

  *)
    echo "didio cicd: unknown subcommand '$SUBCMD'. Try 'didio cicd --help'." >&2
    exit 1
    ;;
esac
