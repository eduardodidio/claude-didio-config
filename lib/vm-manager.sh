#!/usr/bin/env bash
# vm-manager.sh -- VM pool abstraction layer for remote agent execution.
#
# Source this file (do NOT execute directly):
#   source "$DIDIO_HOME/lib/vm-manager.sh"
#
# Functions:
#   vm_enabled                              Returns "true"/"false"
#   vm_list                                 List configured VMs with status
#   vm_check <vm_name>                      Check if VM is reachable
#   vm_exec <vm_name> <command>             Execute command on VM via SSH
#   vm_copy_to <vm_name> <local> <remote>   Upload file/dir to VM via scp
#   vm_copy_from <vm_name> <remote> <local> Download file/dir from VM via scp
#   vm_allocate [capability]                Pick best available VM
#   vm_pool_json                            Return raw pool JSON array
#   vm_get_host <vm_name>                   Return host for a VM name
#   vm_get_user <vm_name>                   Return user for a VM name
#   vm_get_port <vm_name>                   Return port for a VM name
#   vm_is_loopback <vm_name>               Returns 0 if host is localhost/127.*
#
# Requires: didio-config-lib.sh sourced before this file.

# ---------------------------------------------------------------------------
# Internal helpers
# ---------------------------------------------------------------------------

_vm_project_root() {
  if [[ -n "${DIDIO_PROJECT_ROOT:-}" ]]; then
    echo "$DIDIO_PROJECT_ROOT"
  elif [[ -n "${PROJECT_ROOT:-}" ]]; then
    echo "$PROJECT_ROOT"
  else
    echo "$PWD"
  fi
}

# Portable path conversion for MINGW/cygwin python3 interop.
_vm_native_path() {
  command -v cygpath &>/dev/null && cygpath -m "$1" || echo "$1"
}

# ---------------------------------------------------------------------------
# Config readers
# ---------------------------------------------------------------------------

vm_enabled() {
  local val
  val="$(didio_read_config_path 'vm.enabled' 'false' 2>/dev/null || echo "false")"
  echo "$val"
}

# Return the full pool JSON array as a string.
vm_pool_json() {
  local config
  config="$(didio_find_config)"
  [[ -z "$config" ]] && echo "[]" && return 0
  local native
  native="$(_vm_native_path "$config")"
  python3 -c "
import json
with open('$native') as f:
    c = json.load(f)
print(json.dumps(c.get('vm', {}).get('pool', [])))
" 2>/dev/null || echo "[]"
}

# Get a field for a named VM. Usage: _vm_get_field <vm_name> <field> [default]
_vm_get_field() {
  local vm_name="$1" field="$2" default="${3:-}"
  local config
  config="$(didio_find_config)"
  [[ -z "$config" ]] && echo "$default" && return 0
  local native
  native="$(_vm_native_path "$config")"
  python3 -c "
import json
with open('$native') as f:
    c = json.load(f)
pool = c.get('vm', {}).get('pool', [])
for vm in pool:
    if vm.get('name') == '$vm_name':
        v = vm.get('$field', '$default')
        print(v if v is not None else '$default')
        break
else:
    print('$default')
" 2>/dev/null || echo "$default"
}

vm_get_host() { _vm_get_field "$1" "host" ""; }
vm_get_user() {
  local user
  user="$(_vm_get_field "$1" "user" "")"
  if [[ -z "$user" ]]; then
    user="$(didio_read_config_path 'vm.default_user' 'didio' 2>/dev/null || echo "didio")"
  fi
  echo "$user"
}
vm_get_port() { _vm_get_field "$1" "port" "22"; }

# Check if a VM uses loopback transport.
vm_is_loopback() {
  local vm_name="$1"
  local host
  host="$(vm_get_host "$vm_name")"
  [[ "$host" == "localhost" || "$host" == "127.0.0.1" || "$host" == "::1" ]]
}

# ---------------------------------------------------------------------------
# Core functions
# ---------------------------------------------------------------------------

# List all configured VMs with name, host, status indicator.
# Output: one line per VM: "name host status capabilities"
vm_list() {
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
pool = c.get('vm', {}).get('pool', [])
if not pool:
    print('No VMs configured')
else:
    print(f'{'Name':<20} {'Host':<20} {'Port':<6} {'Max Agents':<12} {'Capabilities'}')
    print(f'{\"----\":<20} {\"----\":<20} {\"----\":<6} {\"----------\":<12} {\"------------\"}')
    for vm in pool:
        name = vm.get('name', '?')
        host = vm.get('host', '?')
        port = vm.get('port', 22)
        max_a = vm.get('max_agents', 1)
        caps = ', '.join(vm.get('capabilities', []))
        print(f'{name:<20} {host:<20} {port:<6} {max_a:<12} {caps}')
" 2>/dev/null
}

# Check if a VM is reachable. Returns 0 if reachable, 1 otherwise.
vm_check() {
  local vm_name="${1:?vm_name required}"

  if [[ "$(vm_enabled)" != "true" ]]; then
    echo "VM management disabled"
    return 1
  fi

  local host
  host="$(vm_get_host "$vm_name")"
  if [[ -z "$host" ]]; then
    echo "VM '$vm_name' not found in pool"
    return 1
  fi

  # Loopback: always reachable
  if vm_is_loopback "$vm_name"; then
    echo "VM '$vm_name' ($host): reachable (loopback)"
    return 0
  fi

  # Real VM: SSH ping
  local user port
  user="$(vm_get_user "$vm_name")"
  port="$(vm_get_port "$vm_name")"

  if ssh -o ConnectTimeout=5 -o BatchMode=yes -p "$port" "${user}@${host}" "echo ok" >/dev/null 2>&1; then
    echo "VM '$vm_name' ($host): reachable"
    return 0
  else
    echo "VM '$vm_name' ($host): unreachable"
    return 1
  fi
}

# Execute a command on a VM. Prints stdout. Returns the command's exit code.
vm_exec() {
  local vm_name="${1:?vm_name required}"
  shift
  local cmd="$*"

  if [[ "$(vm_enabled)" != "true" ]]; then
    echo "[vm_exec] VM management disabled" >&2
    return 1
  fi

  local host
  host="$(vm_get_host "$vm_name")"
  if [[ -z "$host" ]]; then
    echo "[vm_exec] VM '$vm_name' not found in pool" >&2
    return 1
  fi

  # Loopback: execute locally
  if vm_is_loopback "$vm_name"; then
    eval "$cmd"
    return $?
  fi

  # Remote: SSH
  local user port
  user="$(vm_get_user "$vm_name")"
  port="$(vm_get_port "$vm_name")"
  ssh -o ConnectTimeout=10 -o BatchMode=yes -p "$port" "${user}@${host}" "$cmd"
  return $?
}

# Copy a local file/dir to a VM.
vm_copy_to() {
  local vm_name="${1:?vm_name required}"
  local local_path="${2:?local_path required}"
  local remote_path="${3:?remote_path required}"

  if [[ "$(vm_enabled)" != "true" ]]; then
    echo "[vm_copy_to] VM management disabled" >&2
    return 1
  fi

  local host
  host="$(vm_get_host "$vm_name")"
  if [[ -z "$host" ]]; then
    echo "[vm_copy_to] VM '$vm_name' not found in pool" >&2
    return 1
  fi

  # Loopback: local copy
  if vm_is_loopback "$vm_name"; then
    mkdir -p "$(dirname "$remote_path")"
    if [[ -d "$local_path" ]]; then
      cp -r "$local_path" "$remote_path"
    else
      cp "$local_path" "$remote_path"
    fi
    return $?
  fi

  # Remote: scp
  local user port
  user="$(vm_get_user "$vm_name")"
  port="$(vm_get_port "$vm_name")"
  if [[ -d "$local_path" ]]; then
    scp -r -P "$port" "$local_path" "${user}@${host}:${remote_path}"
  else
    scp -P "$port" "$local_path" "${user}@${host}:${remote_path}"
  fi
  return $?
}

# Copy a file/dir from a VM to local.
vm_copy_from() {
  local vm_name="${1:?vm_name required}"
  local remote_path="${2:?remote_path required}"
  local local_path="${3:?local_path required}"

  if [[ "$(vm_enabled)" != "true" ]]; then
    echo "[vm_copy_from] VM management disabled" >&2
    return 1
  fi

  local host
  host="$(vm_get_host "$vm_name")"
  if [[ -z "$host" ]]; then
    echo "[vm_copy_from] VM '$vm_name' not found in pool" >&2
    return 1
  fi

  # Loopback: local copy
  if vm_is_loopback "$vm_name"; then
    mkdir -p "$(dirname "$local_path")"
    if [[ -d "$remote_path" ]]; then
      cp -r "$remote_path" "$local_path"
    else
      cp "$remote_path" "$local_path"
    fi
    return $?
  fi

  # Remote: scp
  local user port
  user="$(vm_get_user "$vm_name")"
  port="$(vm_get_port "$vm_name")"
  mkdir -p "$(dirname "$local_path")"
  if [[ -d "$remote_path" ]]; then
    scp -r -P "$port" "${user}@${host}:${remote_path}" "$local_path"
  else
    scp -P "$port" "${user}@${host}:${remote_path}" "$local_path"
  fi
  return $?
}

# Allocate a VM from the pool. Optionally filter by capability.
# Prints the VM name. Returns 1 if none available.
vm_allocate() {
  local capability="${1:-}"

  if [[ "$(vm_enabled)" != "true" ]]; then
    echo ""
    return 1
  fi

  local config
  config="$(didio_find_config)"
  [[ -z "$config" ]] && return 1
  local native
  native="$(_vm_native_path "$config")"

  local vm_name
  vm_name="$(python3 -c "
import json
with open('$native') as f:
    c = json.load(f)
pool = c.get('vm', {}).get('pool', [])
cap_filter = '$capability'
for vm in pool:
    if cap_filter and cap_filter not in vm.get('capabilities', []):
        continue
    print(vm['name'])
    break
" 2>/dev/null || true)"

  if [[ -z "$vm_name" ]]; then
    echo ""
    return 1
  fi
  echo "$vm_name"
  return 0
}
