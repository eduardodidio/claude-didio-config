#!/usr/bin/env bash
# didio-pool.sh -- Remote Agent Pool fleet management CLI.
set -euo pipefail

DIDIO_HOME="${DIDIO_HOME:-$HOME/.claude-didio-config}"

_resolve_lib() {
  local name="$1"
  if [[ -f "$PWD/$name" ]]; then echo "$PWD/$name"
  elif [[ -f "$DIDIO_HOME/$name" ]]; then echo "$DIDIO_HOME/$name"
  else echo ""; fi
}

CONFIG_LIB="$(_resolve_lib bin/didio-config-lib.sh)"
POOL_LIB="$(_resolve_lib lib/agent-pool.sh)"

if [[ -z "$CONFIG_LIB" ]]; then echo "[pool] config library not found" >&2; exit 2; fi
if [[ -z "$POOL_LIB" ]]; then echo "[pool] agent-pool library not found" >&2; exit 2; fi

# shellcheck disable=SC1090
source "$CONFIG_LIB"
# shellcheck disable=SC1090
source "$POOL_LIB"

SUBCMD="${1:-scan}"
shift || true

if [[ "$SUBCMD" == "--help" || "$SUBCMD" == "-h" ]]; then
  cat <<'EOF'
USAGE:
  didio pool <subcommand> [OPTIONS]

SUBCOMMANDS:
  scan       Run all 4 pool scanners and produce JSON report (default)
  status     Show VM pool status (VMs, capacity, health)
  capacity   Show capacity report with scaling recommendations
  allocate   Allocate a VM using least-loaded algorithm

OPTIONS:
  --once         Scan once and exit (default)
  --dry-run      Scan and report but do NOT create War Room cards
  --json         Output JSON instead of human-readable text

SCANNERS:
  1. Capacity    Total/used/available agent slots across VMs
  2. Health      Per-VM reachability and failure tracking
  3. Balance     Agent distribution imbalance detection
  4. Scale       Auto-scaling up/down recommendations
EOF
  exit 0
fi

PROJECT_ROOT="${DIDIO_PROJECT_ROOT:-$PWD}"
CONFIG_FILE="$PROJECT_ROOT/didio.config.json"

if [[ ! -f "$CONFIG_FILE" ]]; then echo "[pool] didio.config.json not found" >&2; exit 2; fi
if ! command -v python3 &>/dev/null; then echo "[pool] python3 not found" >&2; exit 2; fi

DRY_RUN=0; JSON_OUT=0
for arg in "$@"; do
  case "$arg" in
    --dry-run) DRY_RUN=1 ;; --json) JSON_OUT=1 ;; --once) ;;
  esac
done

case "$SUBCMD" in
  scan)
    if [[ $DRY_RUN -eq 1 ]]; then pool_scan_all --dry-run
    else pool_scan_all; fi
    ;;
  status)
    pool_generate_status
    ;;
  capacity)
    pool_generate_capacity_report
    ;;
  allocate)
    CAP="${1:-}"
    # Skip flags
    [[ "$CAP" == --* ]] && CAP=""
    vm="$(pool_allocate_balanced "$CAP")"
    if [[ -n "$vm" ]]; then
      if [[ $JSON_OUT -eq 1 ]]; then
        echo "{\"allocated_vm\": \"$vm\"}"
      else
        echo "$vm"
      fi
    else
      echo "[pool] No VM available" >&2
      exit 1
    fi
    ;;
  *)
    echo "[pool] Unknown subcommand: $SUBCMD. Try 'didio pool --help'." >&2
    exit 1
    ;;
esac
