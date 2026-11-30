#!/usr/bin/env bash
# didio-rbac.sh -- RBAC (Role-Based Access Control) CLI for didio framework.
set -euo pipefail

DIDIO_HOME="${DIDIO_HOME:-$HOME/.claude-didio-config}"

_resolve_lib() {
  local name="$1"
  if [[ -f "$PWD/$name" ]]; then echo "$PWD/$name"
  elif [[ -f "$DIDIO_HOME/$name" ]]; then echo "$DIDIO_HOME/$name"
  else echo ""; fi
}

RBAC_LIB="$(_resolve_lib lib/rbac.sh)"

if [[ -z "$RBAC_LIB" ]]; then echo "[rbac] RBAC library not found" >&2; exit 2; fi

# shellcheck disable=SC1090
source "$RBAC_LIB"

SUBCMD="${1:-scan}"
shift || true

if [[ "$SUBCMD" == "--help" || "$SUBCMD" == "-h" || "$SUBCMD" == "help" ]]; then
  cat <<'EOF'
USAGE:
  didio rbac <subcommand> [OPTIONS]

SUBCOMMANDS:
  scan               Run all 4 RBAC scanners and produce JSON report (default)
  assign <user> <role>  Assign a role to a user
  check <user> <action> Check if user has permission for action
  list               List user-role assignments
  roles              List available roles with their permissions
  matrix             Show full permission matrix

OPTIONS:
  --dry-run      Scan and report but do NOT create War Room cards
  --json         Output raw JSON where applicable
EOF
  exit 0
fi

PROJECT_ROOT="${DIDIO_PROJECT_ROOT:-$PWD}"

if ! command -v python3 &>/dev/null; then echo "[rbac] python3 not found" >&2; exit 2; fi

DRY_RUN=0; JSON_OUT=0
remaining_args=()
for arg in "$@"; do
  case "$arg" in
    --dry-run) DRY_RUN=1 ;;
    --json) JSON_OUT=1 ;;
    *) remaining_args+=("$arg") ;;
  esac
done
set -- "${remaining_args[@]+${remaining_args[@]}}"

case "$SUBCMD" in
  scan)
    if [[ $DRY_RUN -eq 1 ]]; then rbac_scan_all --dry-run
    else rbac_scan_all; fi
    ;;
  assign)
    user="${1:?Usage: didio rbac assign <user> <role>}"
    role="${2:?Usage: didio rbac assign <user> <role>}"
    rbac_assign "$user" "$role"
    ;;
  check)
    user="${1:?Usage: didio rbac check <user> <action>}"
    action="${2:?Usage: didio rbac check <user> <action>}"
    if rbac_check "$user" "$action"; then
      echo "[rbac] ALLOWED: $user can perform $action"
    else
      echo "[rbac] DENIED: $user cannot perform $action"
      exit 1
    fi
    ;;
  list)
    rbac_list_users
    ;;
  roles)
    rbac_list_roles
    ;;
  matrix)
    rbac_generate_matrix_report
    ;;
  *)
    echo "[rbac] Unknown subcommand: $SUBCMD. Try 'didio rbac help'." >&2
    exit 1
    ;;
esac
