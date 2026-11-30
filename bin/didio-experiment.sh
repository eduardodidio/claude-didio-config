#!/usr/bin/env bash
# didio-experiment.sh -- Prompt A/B Testing CLI.
set -euo pipefail

DIDIO_HOME="${DIDIO_HOME:-$HOME/.claude-didio-config}"

_resolve_lib() {
  local name="$1"
  if [[ -f "$PWD/$name" ]]; then echo "$PWD/$name"
  elif [[ -f "$DIDIO_HOME/$name" ]]; then echo "$DIDIO_HOME/$name"
  else echo ""; fi
}

CONFIG_LIB="$(_resolve_lib bin/didio-config-lib.sh)"
PEX_LIB="$(_resolve_lib lib/prompt-experiment.sh)"

if [[ -z "$CONFIG_LIB" ]]; then echo "[experiment] config library not found" >&2; exit 2; fi
if [[ -z "$PEX_LIB" ]]; then echo "[experiment] prompt-experiment library not found" >&2; exit 2; fi

# shellcheck disable=SC1090
source "$CONFIG_LIB"
# shellcheck disable=SC1090
source "$PEX_LIB"

SUBCMD="${1:-status}"
shift || true

if [[ "$SUBCMD" == "--help" || "$SUBCMD" == "-h" ]]; then
  cat <<'EOF'
USAGE:
  didio experiment <subcommand> [OPTIONS]

SUBCOMMANDS:
  create <role> <variant>  Start A/B test for role with variant B prompt
  status                   Show active experiments summary (default)
  report <id>              Show comparison report for experiment
  conclude <id> [winner]   Pick winner and close experiment
  list                     List all experiments
  scan                     Run experiment scanners

OPTIONS:
  --dry-run      Scan and report but do NOT create War Room cards
EOF
  exit 0
fi

PROJECT_ROOT="${DIDIO_PROJECT_ROOT:-$PWD}"
CONFIG_FILE="$PROJECT_ROOT/didio.config.json"

if [[ ! -f "$CONFIG_FILE" ]]; then echo "[experiment] didio.config.json not found" >&2; exit 2; fi
if ! command -v python3 &>/dev/null; then echo "[experiment] python3 not found" >&2; exit 2; fi

DRY_RUN=0
for arg in "$@"; do
  case "$arg" in
    --dry-run) DRY_RUN=1 ;;
  esac
done

# Strip flags from positional args
_args=()
for arg in "$@"; do
  case "$arg" in
    --dry-run) ;; *) _args+=("$arg") ;;
  esac
done

case "$SUBCMD" in
  create)
    ROLE="${_args[0]:-}"
    VARIANT="${_args[1]:-}"
    if [[ -z "$ROLE" || -z "$VARIANT" ]]; then
      echo "[experiment] Usage: didio experiment create <role> <variant_b_path>" >&2; exit 1
    fi
    experiment_create "$ROLE" "$VARIANT"
    ;;
  status)
    experiment_status
    ;;
  report)
    EID="${_args[0]:-}"
    if [[ -z "$EID" ]]; then echo "[experiment] Usage: didio experiment report <experiment_id>" >&2; exit 1; fi
    experiment_report "$EID"
    ;;
  conclude)
    EID="${_args[0]:-}"
    if [[ -z "$EID" ]]; then echo "[experiment] Usage: didio experiment conclude <experiment_id> [winner]" >&2; exit 1; fi
    WINNER="${_args[1]:-}"
    experiment_conclude "$EID" "$WINNER"
    ;;
  list)
    experiment_list
    ;;
  scan)
    if [[ $DRY_RUN -eq 1 ]]; then pex_scan_all --dry-run
    else pex_scan_all; fi
    ;;
  *)
    echo "[experiment] Unknown subcommand: $SUBCMD. Try 'didio experiment --help'." >&2
    exit 1
    ;;
esac
