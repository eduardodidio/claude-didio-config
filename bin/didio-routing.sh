#!/usr/bin/env bash
# bin/didio-routing.sh -- CLI for F85 Smart Routing
# Usage: didio routing <subcommand> [args...]
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DIDIO_HOME="${DIDIO_HOME:-$(cd "$SCRIPT_DIR/.." && pwd)}"
export DIDIO_PROJECT_ROOT="${DIDIO_PROJECT_ROOT:-$(pwd)}"

# Source the library
unset _SMART_ROUTING_LOADED
source "$DIDIO_HOME/lib/smart-routing.sh"

SUBCMD="${1:-scan}"
shift || true

DRY_RUN=0
JSON_OUT=0
REMAINING_ARGS=()

for arg in "$@"; do
  case "$arg" in
    --dry-run)  DRY_RUN=1 ;;
    --json)     JSON_OUT=1 ;;
    *)          REMAINING_ARGS+=("$arg") ;;
  esac
done

case "$SUBCMD" in
  scan)
    if [[ $DRY_RUN -eq 1 ]]; then
      routing_scan_all --dry-run
    else
      routing_scan_all
    fi
    ;;
  scores)
    routing_generate_scoreboard
    ;;
  recommend)
    TASK_TYPE="${REMAINING_ARGS[0]:-pipeline}"
    result="$(routing_recommend "$TASK_TYPE")"
    if [[ $JSON_OUT -eq 1 ]]; then
      echo "$result"
    else
      echo "$result" | python3 -c "
import json, sys
r = json.load(sys.stdin)
print(f'Recommended agent: {r.get(\"recommended_agent\", \"?\")}')
print(f'Score: {r.get(\"score\", \"?\")}')
print(f'Confidence: {r.get(\"confidence\", \"?\")}')
print(f'Reasoning: {r.get(\"reasoning\", \"?\")}')
print(f'Fallback used: {r.get(\"fallback_used\", False)}')
" 2>/dev/null || echo "$result"
    fi
    ;;
  history)
    routing_history
    ;;
  update)
    routing_update_scores
    if [[ $JSON_OUT -eq 1 ]]; then
      ROOT="$(_routing_project_root)"
      SCORES="$ROOT/logs/agents/routing-scores.json"
      [[ -f "$SCORES" ]] && cat "$SCORES"
    fi
    ;;
  help|--help|-h)
    echo "Usage: didio routing <subcommand> [args...]"
    echo ""
    echo "Smart Routing -- AI task routing by agent performance (F85)"
    echo ""
    echo "Subcommands:"
    echo "  scan        Run routing scanners (default)"
    echo "  scores      Show agent performance scoreboard"
    echo "  recommend   Get routing recommendation for task type"
    echo "  history     Show routing decision history"
    echo "  update      Recompute performance scores from pipeline data"
    echo ""
    echo "Options:"
    echo "  --dry-run   Preview without creating War Room cards"
    echo "  --json      Output in JSON format (where applicable)"
    echo ""
    echo "Examples:"
    echo "  didio routing update          # Recompute scores from pipeline data"
    echo "  didio routing scores          # Show scoreboard"
    echo "  didio routing recommend qa    # Get recommendation for QA tasks"
    echo "  didio routing scan --dry-run  # Run scanners without side effects"
    ;;
  *)
    echo "didio routing: unknown subcommand '$SUBCMD'. Try 'didio routing help'." >&2
    exit 1
    ;;
esac
