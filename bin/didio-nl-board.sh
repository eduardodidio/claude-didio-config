#!/usr/bin/env bash
# didio-nl-board.sh -- Natural Language Board CLI.
set -euo pipefail

DIDIO_HOME="${DIDIO_HOME:-$HOME/.claude-didio-config}"

_resolve_lib() {
  local name="$1"
  if [[ -f "$PWD/$name" ]]; then echo "$PWD/$name"
  elif [[ -f "$DIDIO_HOME/$name" ]]; then echo "$DIDIO_HOME/$name"
  else echo ""; fi
}

CONFIG_LIB="$(_resolve_lib bin/didio-config-lib.sh)"
NL_LIB="$(_resolve_lib lib/nl-board.sh)"

if [[ -z "$CONFIG_LIB" ]]; then echo "[nl-board] config library not found" >&2; exit 2; fi
if [[ -z "$NL_LIB" ]]; then echo "[nl-board] nl-board library not found" >&2; exit 2; fi

# shellcheck disable=SC1090
source "$CONFIG_LIB"
# shellcheck disable=SC1090
source "$NL_LIB"

SUBCMD="${1:-scan}"
shift || true

if [[ "$SUBCMD" == "--help" || "$SUBCMD" == "-h" ]]; then
  cat <<'EOF'
USAGE:
  didio say <natural language text>  Parse and execute NL command
  didio nl <subcommand> [OPTIONS]

SUBCOMMANDS:
  say <text>     Parse and execute natural language board command
  scan           Run all NL board scanners (default)
  patterns       Show pattern library
  history        Show interaction history

OPTIONS:
  --dry-run      Parse only, do not execute (for 'say')

EXAMPLES:
  didio say "create a card about fixing the login bug"
  didio say "promote WR-20261130-001"
  didio say "what's in the war room?"
  didio say "board status"
  didio nl scan
  didio nl patterns
EOF
  exit 0
fi

PROJECT_ROOT="${DIDIO_PROJECT_ROOT:-$PWD}"
CONFIG_FILE="$PROJECT_ROOT/didio.config.json"

if [[ ! -f "$CONFIG_FILE" ]]; then echo "[nl-board] didio.config.json not found" >&2; exit 2; fi

nlb_enabled="$(python3 -c "
import json, sys
try:
    with open(sys.argv[1], 'r') as f: d = json.load(f)
    print(str(d.get('nl_board',{}).get('enabled',False)).lower())
except: print('false')
" "$CONFIG_FILE" 2>/dev/null || echo "false")"

if [[ "$nlb_enabled" != "true" ]]; then echo "[nl-board] NL Board is disabled (set nl_board.enabled=true)" >&2; exit 2; fi
if ! command -v python3 &>/dev/null; then echo "[nl-board] python3 not found" >&2; exit 2; fi

DRY_RUN=0
for arg in "$@"; do
  case "$arg" in
    --dry-run) DRY_RUN=1 ;;
  esac
done

# Strip --dry-run from positional args
_clean_args=()
for arg in "$@"; do
  [[ "$arg" != "--dry-run" ]] && _clean_args+=("$arg")
done
set -- "${_clean_args[@]+${_clean_args[@]}}"

case "$SUBCMD" in
  say)
    text="${*}"
    if [[ -z "$text" ]]; then
      echo "[nl-board] No text provided. Usage: didio say <natural language text>" >&2
      exit 1
    fi

    intent_json="$(nlb_parse_intent "$text")"
    action="$(echo "$intent_json" | python3 -c "import json,sys; print(json.load(sys.stdin).get('action','unknown'))")"
    confidence="$(echo "$intent_json" | python3 -c "import json,sys; print(json.load(sys.stdin).get('confidence',0))")"

    echo "[nl-board] Parsed: action=$action confidence=$confidence"

    if [[ $DRY_RUN -eq 1 ]]; then
      echo "[nl-board] DRY RUN - intent:"
      echo "$intent_json" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin),indent=2))"
    else
      if [[ "$action" == "unknown" ]]; then
        echo "[nl-board] Could not understand input. Try: 'create a card about ...', 'promote WR-XXX', 'show war room', etc." >&2
        nlb_log_interaction "$text" "$intent_json" "unrecognized"
        exit 1
      fi

      result="$(nlb_execute_intent "$intent_json")"
      message="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin).get('message',''))")"
      echo "[nl-board] $message"

      nlb_log_interaction "$text" "$intent_json" "$message"
    fi
    ;;
  scan)
    nlb_scan_all
    ;;
  patterns)
    nlb_show_patterns
    ;;
  history)
    nlb_show_history "${1:-20}"
    ;;
  *)
    echo "[nl-board] Unknown subcommand: $SUBCMD. Try 'didio nl --help'." >&2
    exit 1
    ;;
esac
