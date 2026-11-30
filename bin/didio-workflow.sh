#!/usr/bin/env bash
# didio-workflow.sh -- Workflow template registry CLI.
set -euo pipefail

DIDIO_HOME="${DIDIO_HOME:-$HOME/.claude-didio-config}"

_resolve_lib() {
  local name="$1"
  if [[ -f "$PWD/$name" ]]; then echo "$PWD/$name"
  elif [[ -f "$DIDIO_HOME/$name" ]]; then echo "$DIDIO_HOME/$name"
  else echo ""; fi
}

CONFIG_LIB="$(_resolve_lib bin/didio-config-lib.sh)"
WFT_LIB="$(_resolve_lib lib/workflow-templates.sh)"

if [[ -z "$CONFIG_LIB" ]]; then echo "[workflow] config library not found" >&2; exit 2; fi
if [[ -z "$WFT_LIB" ]]; then echo "[workflow] workflow-templates library not found" >&2; exit 2; fi

# shellcheck disable=SC1090
source "$CONFIG_LIB"
# shellcheck disable=SC1090
source "$WFT_LIB"

SUBCMD="${1:-list}"
shift || true

if [[ "$SUBCMD" == "--help" || "$SUBCMD" == "-h" ]]; then
  cat <<'EOF'
USAGE:
  didio workflow <subcommand> [OPTIONS]

SUBCOMMANDS:
  list            List all available workflow templates (default)
  describe <name> Show details of a workflow template
  use <name> <FXX> Apply template to a feature
  scan            Scan workflow usage and success rates

TEMPLATES:
  feature    Full feature pipeline (Architect, Developer, TechLead, QA)
  bugfix     Fast-track: skip Architect, Developer+QA only
  refactor   TechLead-first review, no PRD required
  migration  Phased rollout with rollback checkpoints
  hotfix     Single-wave emergency pipeline
  spike      Architect-only, produces ADR, no implementation
EOF
  exit 0
fi

PROJECT_ROOT="${DIDIO_PROJECT_ROOT:-$PWD}"

if ! command -v python3 &>/dev/null; then echo "[workflow] python3 not found" >&2; exit 2; fi

case "$SUBCMD" in
  list)
    workflow_list
    ;;
  describe)
    NAME="${1:?Usage: didio workflow describe <name>}"
    workflow_describe "$NAME"
    ;;
  use)
    NAME="${1:?Usage: didio workflow use <name> <FXX>}"
    FEATURE="${2:?Usage: didio workflow use <name> <FXX>}"
    workflow_apply "$NAME" "$FEATURE"
    ;;
  scan)
    echo "=== Workflow Templates ==="
    _wft_scan_templates
    echo ""
    echo "=== Workflow Usage ==="
    _wft_scan_usage
    echo ""
    echo "=== Success Rates ==="
    _wft_scan_success_rates
    ;;
  *)
    echo "[workflow] Unknown subcommand: $SUBCMD. Try 'didio workflow --help'." >&2
    exit 1
    ;;
esac
