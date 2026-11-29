#!/usr/bin/env bash
# didio-approve.sh — Approve pending scheduler items
#
# Usage:
#   didio approve <FXX>           Approve a specific item
#   didio approve --all-plans     Approve all pending-approval items
#   didio approve --all           Approve all pending items
#   didio approve --help          Show this help
#
# Exit codes:
#   0 = success
#   1 = error

set -euo pipefail

DIDIO_HOME="${DIDIO_HOME:-$HOME/.claude-didio-config}"
PROJECT_ROOT="${DIDIO_PROJECT_ROOT:-$(pwd)}"
export DIDIO_PROJECT_ROOT="$PROJECT_ROOT"

# Source scheduler engine
if [[ -f "$PROJECT_ROOT/lib/scheduler-engine.sh" ]]; then
  # shellcheck disable=SC1090
  source "$PROJECT_ROOT/lib/scheduler-engine.sh"
elif [[ -f "$DIDIO_HOME/lib/scheduler-engine.sh" ]]; then
  # shellcheck disable=SC1090
  source "$DIDIO_HOME/lib/scheduler-engine.sh"
else
  echo "[didio-approve] ERROR: lib/scheduler-engine.sh not found" >&2
  exit 1
fi

show_help() {
  cat <<'EOF'
USAGE:
  didio approve <FXX>           Approve a specific item
  didio approve --all-plans     Approve all pending-approval items
  didio approve --all           Approve all pending items
  didio approve --help          Show this help

EXAMPLES:
  didio approve F75
  didio approve --all-plans
EOF
}

# Parse args
case "${1:-}" in
  --all-plans)
    count="$(scheduler_approve_all_plans)"
    echo "Approved $count plans."
    ;;
  --all)
    count="$(scheduler_approve_all)"
    echo "Approved $count items."
    ;;
  --help|-h)
    show_help
    ;;
  "")
    echo "Usage: didio approve <FXX> | --all-plans | --all" >&2
    exit 1
    ;;
  *)
    scheduler_approve_item "$1"
    echo "Approved: $1"
    ;;
esac
