#!/usr/bin/env bash
# bin/didio-demo-record.sh -- CLI entry point for demo recording (F74)
#
# Usage:
#   didio-demo-record.sh run <script>              Run a demo script and record session
#   didio-demo-record.sh replay <session>           Generate HTML from existing session
#   didio-demo-record.sh list                       List recorded sessions
#
# Options:
#   --output <dir>     Output directory for generated files
#   --speed <1-5>      Typing speed for HTML replay (default: 2)

set -euo pipefail

PROJECT_ROOT="${DIDIO_PROJECT_ROOT:-$PWD}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DIDIO_HOME="${DIDIO_HOME:-$(cd "$SCRIPT_DIR/.." && pwd)}"

export DIDIO_PROJECT_ROOT="$PROJECT_ROOT"

source "$DIDIO_HOME/lib/demo-recorder.sh"

SUBCMD="${1:-help}"
[[ $# -gt 0 ]] && shift

# Parse global options
OUTPUT_DIR=""
SPEED=2
ARGS=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    --output)  OUTPUT_DIR="${2:-}"; shift 2 ;;
    --speed)   SPEED="${2:-2}"; shift 2 ;;
    *)         ARGS+=("$1"); shift ;;
  esac
done
set -- "${ARGS[@]+${ARGS[@]}}"

case "$SUBCMD" in
  run)
    SCRIPT="${1:-}"
    if [[ -z "$SCRIPT" ]]; then
      echo "Usage: didio demo record <script>" >&2
      echo "" >&2
      echo "Available demo scripts:" >&2
      local_scripts_dir="$PROJECT_ROOT/docs/demo-scripts"
      if [[ -d "$local_scripts_dir" ]]; then
        for s in "$local_scripts_dir"/*.sh; do
          [[ -f "$s" ]] && echo "  $(basename "$s")" >&2
        done
      fi
      fw_scripts_dir="$DIDIO_HOME/docs/demo-scripts"
      if [[ -d "$fw_scripts_dir" ]] && [[ "$fw_scripts_dir" != "$local_scripts_dir" ]]; then
        for s in "$fw_scripts_dir"/*.sh; do
          [[ -f "$s" ]] && echo "  $(basename "$s") (framework)" >&2
        done
      fi
      exit 1
    fi

    # Resolve script path
    if [[ -f "$SCRIPT" ]]; then
      SCRIPT_PATH="$SCRIPT"
    elif [[ -f "$PROJECT_ROOT/docs/demo-scripts/$SCRIPT" ]]; then
      SCRIPT_PATH="$PROJECT_ROOT/docs/demo-scripts/$SCRIPT"
    elif [[ -f "$PROJECT_ROOT/docs/demo-scripts/${SCRIPT}.sh" ]]; then
      SCRIPT_PATH="$PROJECT_ROOT/docs/demo-scripts/${SCRIPT}.sh"
    elif [[ -f "$DIDIO_HOME/docs/demo-scripts/$SCRIPT" ]]; then
      SCRIPT_PATH="$DIDIO_HOME/docs/demo-scripts/$SCRIPT"
    elif [[ -f "$DIDIO_HOME/docs/demo-scripts/${SCRIPT}.sh" ]]; then
      SCRIPT_PATH="$DIDIO_HOME/docs/demo-scripts/${SCRIPT}.sh"
    else
      echo "ERROR: Demo script not found: $SCRIPT" >&2
      exit 1
    fi

    echo "[demo-record] Running script: $SCRIPT_PATH"
    bash "$SCRIPT_PATH"
    ;;

  replay)
    SESSION="${1:-}"
    if [[ -z "$SESSION" ]]; then
      echo "Usage: didio demo replay <session-name>" >&2
      echo "" >&2
      echo "Available sessions:" >&2
      demo_list_sessions
      exit 1
    fi

    SESSION_DIR="$PROJECT_ROOT/logs/demo-sessions/$SESSION"
    if [[ ! -d "$SESSION_DIR" ]]; then
      echo "ERROR: Session not found: $SESSION" >&2
      echo "Available sessions:" >&2
      demo_list_sessions
      exit 1
    fi

    # Set session state for generators
    _DEMO_SESSION_DIR="$SESSION_DIR"
    _DEMO_SESSION_NAME="$SESSION"

    OUT="${OUTPUT_DIR:-$SESSION_DIR}"
    echo "[demo-record] Generating HTML replay for session: $SESSION"
    demo_generate_markdown "$OUT"
    local_html; local_html="$(demo_generate_html "$OUT" "$SPEED")"
    echo "[demo-record] HTML replay generated: $local_html"
    ;;

  list)
    demo_list_sessions
    ;;

  help|--help|-h)
    cat <<EOF
didio demo record/replay/list -- Video demo recorder (F74)

Usage:
  didio demo record <script>     Run a demo script and record session
  didio demo replay <session>    Generate HTML replay from existing session
  didio demo list                List recorded demo sessions

Options:
  --output <dir>     Output directory for generated files
  --speed <1-5>      Typing speed for HTML replay (default: 2)

Demo Scripts:
  full-walkthrough.sh   Complete 12-step framework walkthrough
  quick-demo.sh         Quick 5-step highlights demo

Examples:
  didio demo record full-walkthrough.sh
  didio demo record quick-demo
  didio demo replay full-walkthrough-20261130-120000
  didio demo list
EOF
    ;;

  *)
    echo "didio-demo-record: unknown subcommand '$SUBCMD'. Try 'didio-demo-record.sh help'." >&2
    exit 1
    ;;
esac
