#!/usr/bin/env bash
# didio-approval-chain.sh -- Multi-step approval chain CLI.
set -euo pipefail

DIDIO_HOME="${DIDIO_HOME:-$HOME/.claude-didio-config}"

_resolve_lib() {
  local name="$1"
  if [[ -f "$PWD/$name" ]]; then echo "$PWD/$name"
  elif [[ -f "$DIDIO_HOME/$name" ]]; then echo "$DIDIO_HOME/$name"
  else echo ""; fi
}

CONFIG_LIB="$(_resolve_lib bin/didio-config-lib.sh)"
APPROVAL_LIB="$(_resolve_lib lib/approval-chain.sh)"

if [[ -z "$CONFIG_LIB" ]]; then echo "[approval] config library not found" >&2; exit 2; fi
if [[ -z "$APPROVAL_LIB" ]]; then echo "[approval] approval-chain library not found" >&2; exit 2; fi

# shellcheck disable=SC1090
source "$CONFIG_LIB"
# shellcheck disable=SC1090
source "$APPROVAL_LIB"

SUBCMD="${1:-list}"
shift || true

if [[ "$SUBCMD" == "--help" || "$SUBCMD" == "-h" ]]; then
  cat <<'EOF'
USAGE:
  didio approval <subcommand> [OPTIONS]

SUBCOMMANDS:
  create <op>     Create approval chain for operation
  status [id]     Show chain progress
  approve <id>    Approve current step
  reject <id>     Reject current step [reason]
  list            List all chains
  scan            Run approval scanners

OPERATIONS (pre-built):
  production-deploy       techlead -> hotel -> operator
  security-change         hotel -> operator
  infrastructure-change   techlead -> operator
EOF
  exit 0
fi

PROJECT_ROOT="${DIDIO_PROJECT_ROOT:-$PWD}"

case "$SUBCMD" in
  create)
    operation="${1:?Usage: didio approval create <operation>}"
    shift
    steps_json="${1:-}"
    if [[ -n "$steps_json" ]]; then
      chain_id="$(approval_create_chain "$operation" "$steps_json")"
    else
      chain_id="$(approval_create_chain "$operation")"
    fi
    echo "[approval] Created chain: $chain_id"
    ;;
  status)
    chain_id="${1:-}"
    if [[ -z "$chain_id" ]]; then
      approval_list --active
    else
      approval_status "$chain_id"
    fi
    ;;
  approve)
    chain_id="${1:?Usage: didio approval approve <chain_id>}"
    approver="${2:-operator}"
    approval_advance "$chain_id" "$approver" "approved"
    ;;
  reject)
    chain_id="${1:?Usage: didio approval reject <chain_id> [reason]}"
    shift
    approver="${1:-operator}"
    approval_advance "$chain_id" "$approver" "rejected"
    ;;
  list)
    filter="${1:---all}"
    approval_list "$filter"
    ;;
  scan)
    echo "=== Approval Chain Scan ==="
    echo ""
    echo "--- Pending ---"
    _approval_scan_pending
    echo ""
    echo "--- Expired ---"
    _approval_scan_expired
    echo ""
    echo "--- History ---"
    _approval_scan_history
    echo ""
    echo "--- Timeout Check ---"
    approval_timeout_check
    ;;
  *)
    echo "[approval] Unknown subcommand: $SUBCMD. Try 'didio approval --help'." >&2
    exit 1
    ;;
esac
