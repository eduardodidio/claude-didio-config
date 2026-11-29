#!/usr/bin/env bash
# didio-vm.sh -- External VM resource management CLI.
#
# Usage:
#   didio vm list                Show configured VMs
#   didio vm check [vm_name]    Check VM connectivity
#   didio vm exec <vm> <cmd>    Execute command on VM
#   didio vm sync <vm>          Sync project to VM
#   didio vm status             Show VM pool summary
#   didio vm help               Show this help
#
set -euo pipefail

DIDIO_HOME="${DIDIO_HOME:-$HOME/.claude-didio-config}"
PROJECT_ROOT="${PROJECT_ROOT:-$(pwd)}"

# Source config lib
if [[ -f "$PROJECT_ROOT/bin/didio-config-lib.sh" ]]; then
  # shellcheck disable=SC1090
  source "$PROJECT_ROOT/bin/didio-config-lib.sh"
else
  # shellcheck disable=SC1090
  source "$DIDIO_HOME/bin/didio-config-lib.sh"
fi

# Source VM libraries
_vm_lib_dir="$PROJECT_ROOT/lib"
[[ ! -d "$_vm_lib_dir" ]] && _vm_lib_dir="$DIDIO_HOME/lib"

# shellcheck disable=SC1090
source "$_vm_lib_dir/vm-manager.sh"
# shellcheck disable=SC1090
source "$_vm_lib_dir/vm-executor.sh"

# ---------------------------------------------------------------------------
# Subcommands
# ---------------------------------------------------------------------------

cmd_list() {
  vm_list
}

cmd_check() {
  local vm_name="${1:-}"

  if [[ "$(vm_enabled)" != "true" ]]; then
    echo "VM management disabled (vm.enabled: false)"
    return 0
  fi

  if [[ -z "$vm_name" ]]; then
    # Check all VMs
    local config
    config="$(didio_find_config)"
    [[ -z "$config" ]] && echo "No configuration found" && return 1
    local native
    native="$(_vm_native_path "$config")"

    local names=()
    while IFS= read -r line; do
      [[ -n "$line" ]] && names+=("$line")
    done < <(python3 -c "
import json
with open('$native') as f:
    c = json.load(f)
for vm in c.get('vm', {}).get('pool', []):
    print(vm.get('name', ''))
" 2>/dev/null || true)

    if [[ ${#names[@]} -eq 0 ]]; then
      echo "No VMs configured"
      return 0
    fi

    local all_ok=0
    for name in "${names[@]}"; do
      vm_check "$name" || all_ok=1
    done
    return $all_ok
  else
    vm_check "$vm_name"
  fi
}

cmd_exec() {
  local vm_name="${1:?vm_name required}"
  shift
  if [[ $# -eq 0 ]]; then
    echo "Usage: didio vm exec <vm_name> <command>" >&2
    return 1
  fi
  vm_exec "$vm_name" "$@"
}

cmd_sync() {
  local vm_name="${1:?vm_name required}"
  local dest="${2:-}"

  if [[ "$(vm_enabled)" != "true" ]]; then
    echo "VM management disabled (vm.enabled: false)"
    return 0
  fi

  local result
  if [[ -n "$dest" ]]; then
    result="$(vm_sync_project "$vm_name" "$dest")"
  else
    result="$(vm_sync_project "$vm_name")"
  fi
  echo "Project synced to: $result"
}

cmd_status() {
  if [[ "$(vm_enabled)" != "true" ]]; then
    echo "VM management disabled (vm.enabled: false)"
    return 0
  fi

  local config
  config="$(didio_find_config)"
  [[ -z "$config" ]] && echo "No configuration found" && return 1
  local native
  native="$(_vm_native_path "$config")"

  python3 -c "
import json
with open('$native') as f:
    c = json.load(f)
vm_cfg = c.get('vm', {})
pool = vm_cfg.get('pool', [])
total = len(pool)
loopback = sum(1 for v in pool if v.get('host') in ('localhost', '127.0.0.1', '::1'))
remote = total - loopback
total_agents = sum(v.get('max_agents', 1) for v in pool)
all_caps = set()
for v in pool:
    all_caps.update(v.get('capabilities', []))

print('VM Pool Status')
print('=' * 40)
print(f'Total VMs:        {total}')
print(f'  Loopback:       {loopback}')
print(f'  Remote:         {remote}')
print(f'Total agent slots: {total_agents}')
if all_caps:
    print(f'Capabilities:     {', '.join(sorted(all_caps))}')
print(f'Default user:     {vm_cfg.get(\"default_user\", \"didio\")}')
print(f'Sync excludes:    {', '.join(vm_cfg.get(\"sync_excludes\", []))}')
" 2>/dev/null
}

cmd_help() {
  cat <<'EOF'
Usage: didio vm <subcommand> [args...]

Subcommands:
  list                 Show configured VMs
  check [vm_name]      Check VM connectivity (all VMs if name omitted)
  exec <vm> <command>  Execute a command on a VM
  sync <vm> [dest]     Sync project to a VM
  status               Show VM pool summary

Options:
  --help, -h, help     Show this help

Examples:
  didio vm list
  didio vm check localhost-loopback
  didio vm exec localhost-loopback "echo hello"
  didio vm sync localhost-loopback /tmp/my-sync
  didio vm status

Configuration:
  Set vm.enabled: true in didio.config.json to activate.
  VMs are configured in vm.pool[] with name, host, user, port,
  capabilities, and max_agents.

  When host is localhost/127.0.0.1, loopback transport is used
  (local execution instead of SSH) for testing without real VMs.
EOF
}

# ---------------------------------------------------------------------------
# Dispatch
# ---------------------------------------------------------------------------

SUBCMD="${1:-help}"
shift 2>/dev/null || true

case "$SUBCMD" in
  list)    cmd_list "$@" ;;
  check)   cmd_check "$@" ;;
  exec)    cmd_exec "$@" ;;
  sync)    cmd_sync "$@" ;;
  status)  cmd_status "$@" ;;
  help|--help|-h)  cmd_help ;;
  *)
    echo "didio vm: unknown subcommand '$SUBCMD'. Try 'didio vm help'." >&2
    exit 1
    ;;
esac
