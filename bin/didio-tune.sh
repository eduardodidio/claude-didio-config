#!/usr/bin/env bash
# didio-tune.sh -- Self-Tuning Agents CLI.
set -euo pipefail

DIDIO_HOME="${DIDIO_HOME:-$HOME/.claude-didio-config}"

_resolve_lib() {
  local name="$1"
  if [[ -f "$PWD/$name" ]]; then echo "$PWD/$name"
  elif [[ -f "$DIDIO_HOME/$name" ]]; then echo "$DIDIO_HOME/$name"
  else echo ""; fi
}

CONFIG_LIB="$(_resolve_lib bin/didio-config-lib.sh)"
TUNE_LIB="$(_resolve_lib lib/self-tuning.sh)"

if [[ -z "$CONFIG_LIB" ]]; then echo "[tuning] config library not found" >&2; exit 2; fi
if [[ -z "$TUNE_LIB" ]]; then echo "[tuning] self-tuning library not found" >&2; exit 2; fi

# shellcheck disable=SC1090
source "$CONFIG_LIB"
# shellcheck disable=SC1090
source "$TUNE_LIB"

SUBCMD="${1:-scan}"
shift || true

if [[ "$SUBCMD" == "--help" || "$SUBCMD" == "-h" ]]; then
  cat <<'EOF'
USAGE:
  didio tune <subcommand> [OPTIONS]

SUBCOMMANDS:
  scan              Run all 4 tuning scanners and produce JSON report (default)
  suggest <role>    Generate prompt adjustment suggestions for a role
  apply <id>        Mark a suggestion as applied
  reject <id>       Mark a suggestion as rejected
  history [role]    Show suggestion history, optionally filtered by role
  analyze <role>    Analyze pipeline outcomes for a role

OPTIONS:
  --dry-run      Scan and report but do NOT create War Room cards
  --json         Output as JSON (for suggest/analyze/apply/reject)

SCANNERS:
  1. Outcomes         Per-role performance analysis (declining detection)
  2. Suggestions      Pending suggestions status
  3. Effectiveness    Before/after comparison for applied suggestions
  4. Prompts          Prompt staleness check
EOF
  exit 0
fi

PROJECT_ROOT="${DIDIO_PROJECT_ROOT:-$PWD}"
CONFIG_FILE="$PROJECT_ROOT/didio.config.json"

if [[ ! -f "$CONFIG_FILE" ]]; then echo "[tuning] didio.config.json not found" >&2; exit 2; fi
if ! command -v python3 &>/dev/null; then echo "[tuning] python3 not found" >&2; exit 2; fi

DRY_RUN=0; JSON_OUT=0
for arg in "$@"; do
  case "$arg" in
    --dry-run) DRY_RUN=1 ;; --json) JSON_OUT=1 ;;
  esac
done

# Strip flags from positional args
_args=()
for arg in "$@"; do
  case "$arg" in
    --dry-run|--json) ;; *) _args+=("$arg") ;;
  esac
done

case "$SUBCMD" in
  scan)
    if [[ $DRY_RUN -eq 1 ]]; then tune_scan_all --dry-run
    else tune_scan_all; fi
    ;;
  suggest)
    ROLE="${_args[0]:-}"
    if [[ -z "$ROLE" ]]; then echo "[tuning] Usage: didio tune suggest <role>" >&2; exit 1; fi
    tune_suggest "$ROLE"
    ;;
  apply)
    SID="${_args[0]:-}"
    if [[ -z "$SID" ]]; then echo "[tuning] Usage: didio tune apply <suggestion_id>" >&2; exit 1; fi
    tune_apply "$SID"
    ;;
  reject)
    SID="${_args[0]:-}"
    if [[ -z "$SID" ]]; then echo "[tuning] Usage: didio tune reject <suggestion_id>" >&2; exit 1; fi
    REASON="${_args[1]:-}"
    tune_reject "$SID" "$REASON"
    ;;
  history)
    ROLE="${_args[0]:-}"
    tune_history "$ROLE"
    ;;
  analyze)
    ROLE="${_args[0]:-}"
    if [[ -z "$ROLE" ]]; then echo "[tuning] Usage: didio tune analyze <role>" >&2; exit 1; fi
    tune_analyze_outcomes "$ROLE"
    ;;
  *)
    echo "[tuning] Unknown subcommand: $SUBCMD. Try 'didio tune --help'." >&2
    exit 1
    ;;
esac
