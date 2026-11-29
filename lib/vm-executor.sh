#!/usr/bin/env bash
# vm-executor.sh -- Pipeline execution on remote VMs.
#
# Source this file (do NOT execute directly):
#   source "$DIDIO_HOME/lib/vm-executor.sh"
#
# Functions:
#   vm_run_agent <vm_name> <role> <feature_id> <task_file>  Spawn agent on VM
#   vm_sync_project <vm_name> [dest_dir]                    Sync project to VM
#   vm_collect_results <vm_name> <feature_id> [src_dir]     Pull logs back
#   vm_run_wave <vm_name> <feature_id> <wave_num>           Run wave remotely
#
# Requires: lib/vm-manager.sh sourced before this file.

# ---------------------------------------------------------------------------
# Constants
# ---------------------------------------------------------------------------

_VM_SYNC_DEFAULT_DEST="/tmp/didio-vm-sync"

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

_vm_executor_project_root() {
  if [[ -n "${DIDIO_PROJECT_ROOT:-}" ]]; then
    echo "$DIDIO_PROJECT_ROOT"
  elif [[ -n "${PROJECT_ROOT:-}" ]]; then
    echo "$PROJECT_ROOT"
  else
    echo "$PWD"
  fi
}

# Build rsync exclude args from config.
_vm_sync_excludes() {
  local config
  config="$(didio_find_config)"
  [[ -z "$config" ]] && return 0
  local native
  native="$(_vm_native_path "$config")"
  python3 -c "
import json
with open('$native') as f:
    c = json.load(f)
excludes = c.get('vm', {}).get('sync_excludes', ['.git', 'node_modules', 'logs/'])
for e in excludes:
    print('--exclude=' + e)
" 2>/dev/null || true
}

# ---------------------------------------------------------------------------
# Core functions
# ---------------------------------------------------------------------------

# Sync the project directory to a VM.
# For loopback VMs, copies to a local temp dir.
# Returns the destination path on stdout.
vm_sync_project() {
  local vm_name="${1:?vm_name required}"
  local dest_dir="${2:-$_VM_SYNC_DEFAULT_DEST}"

  if [[ "$(vm_enabled)" != "true" ]]; then
    echo "[vm_sync_project] VM management disabled" >&2
    return 1
  fi

  local project_root
  project_root="$(_vm_executor_project_root)"

  # Loopback: use cp/rsync locally
  if vm_is_loopback "$vm_name"; then
    mkdir -p "$dest_dir"
    # Use rsync if available, fallback to cp
    if command -v rsync &>/dev/null; then
      local excludes=()
      while IFS= read -r line; do
        [[ -n "$line" ]] && excludes+=("$line")
      done < <(_vm_sync_excludes)
      rsync -a "${excludes[@]}" "$project_root/" "$dest_dir/"
    else
      # Fallback: cp with manual exclusions
      cp -r "$project_root/." "$dest_dir/" 2>/dev/null || true
      # Remove excluded dirs (use native paths for python3 on MINGW)
      local config
      config="$(didio_find_config)"
      if [[ -n "$config" ]]; then
        local native native_dest
        native="$(_vm_native_path "$config")"
        native_dest="$(_vm_native_path "$dest_dir")"
        python3 -c "
import json, shutil, os
with open('$native') as f:
    c = json.load(f)
excludes = c.get('vm', {}).get('sync_excludes', ['.git', 'node_modules', 'logs/'])
dest = '$native_dest'
for e in excludes:
    p = os.path.join(dest, e.rstrip('/'))
    if os.path.isdir(p):
        shutil.rmtree(p, ignore_errors=True)
    elif os.path.isfile(p):
        os.remove(p)
" 2>/dev/null || true
      fi
    fi
    echo "$dest_dir"
    return 0
  fi

  # Remote: rsync over SSH
  local host user port
  host="$(vm_get_host "$vm_name")"
  user="$(vm_get_user "$vm_name")"
  port="$(vm_get_port "$vm_name")"

  local excludes=()
  while IFS= read -r line; do
    [[ -n "$line" ]] && excludes+=("$line")
  done < <(_vm_sync_excludes)

  # Create dest dir on remote
  ssh -o ConnectTimeout=10 -o BatchMode=yes -p "$port" "${user}@${host}" "mkdir -p '$dest_dir'"

  rsync -az -e "ssh -o ConnectTimeout=10 -o BatchMode=yes -p $port" \
    "${excludes[@]}" \
    "$project_root/" "${user}@${host}:${dest_dir}/"

  echo "$dest_dir"
  return 0
}

# Collect results (logs, artifacts) from a VM back to local.
vm_collect_results() {
  local vm_name="${1:?vm_name required}"
  local feature_id="${2:?feature_id required}"
  local src_dir="${3:-$_VM_SYNC_DEFAULT_DEST}"

  if [[ "$(vm_enabled)" != "true" ]]; then
    echo "[vm_collect_results] VM management disabled" >&2
    return 1
  fi

  local project_root
  project_root="$(_vm_executor_project_root)"
  local local_log_dir="$project_root/logs/agents"
  mkdir -p "$local_log_dir"

  # Loopback: copy logs from sync dir
  if vm_is_loopback "$vm_name"; then
    local remote_logs="$src_dir/logs/agents"
    if [[ -d "$remote_logs" ]]; then
      # Copy any files matching the feature
      for f in "$remote_logs/${feature_id}"*; do
        [[ -f "$f" ]] && cp "$f" "$local_log_dir/" 2>/dev/null || true
      done
    fi
    echo "[vm_collect_results] Collected results for $feature_id from loopback"
    return 0
  fi

  # Remote: rsync logs back
  local host user port
  host="$(vm_get_host "$vm_name")"
  user="$(vm_get_user "$vm_name")"
  port="$(vm_get_port "$vm_name")"

  rsync -az -e "ssh -o ConnectTimeout=10 -o BatchMode=yes -p $port" \
    "${user}@${host}:${src_dir}/logs/agents/${feature_id}*" \
    "$local_log_dir/" 2>/dev/null || true

  echo "[vm_collect_results] Collected results for $feature_id from $vm_name"
  return 0
}

# Spawn a single agent on a VM.
vm_run_agent() {
  local vm_name="${1:?vm_name required}"
  local role="${2:?role required}"
  local feature_id="${3:?feature_id required}"
  local task_file="${4:?task_file required}"

  if [[ "$(vm_enabled)" != "true" ]]; then
    echo "[vm_run_agent] VM management disabled" >&2
    return 1
  fi

  local dest_dir="$_VM_SYNC_DEFAULT_DEST"

  # For loopback, run locally (same as normal spawn)
  if vm_is_loopback "$vm_name"; then
    echo "[vm_run_agent] Loopback: running $role for $feature_id locally"
    local didio_home="${DIDIO_HOME:-$HOME/.claude-didio-config}"
    "$didio_home/bin/didio-spawn-agent.sh" "$role" "$feature_id" "$task_file"
    return $?
  fi

  # Remote: sync project, run agent, collect results
  echo "[vm_run_agent] Syncing project to $vm_name..."
  vm_sync_project "$vm_name" "$dest_dir" >/dev/null

  echo "[vm_run_agent] Running $role for $feature_id on $vm_name..."
  vm_exec "$vm_name" "cd '$dest_dir' && ./bin/didio spawn-agent $role $feature_id $task_file"
  local exit_code=$?

  echo "[vm_run_agent] Collecting results from $vm_name..."
  vm_collect_results "$vm_name" "$feature_id" "$dest_dir"

  return $exit_code
}

# Run an entire wave on a VM.
vm_run_wave() {
  local vm_name="${1:?vm_name required}"
  local feature_id="${2:?feature_id required}"
  local wave_num="${3:?wave_num required}"

  if [[ "$(vm_enabled)" != "true" ]]; then
    echo "[vm_run_wave] VM management disabled" >&2
    return 1
  fi

  local dest_dir="$_VM_SYNC_DEFAULT_DEST"

  # For loopback, run locally
  if vm_is_loopback "$vm_name"; then
    echo "[vm_run_wave] Loopback: running wave $wave_num for $feature_id locally"
    local didio_home="${DIDIO_HOME:-$HOME/.claude-didio-config}"
    "$didio_home/bin/didio-run-wave.sh" "$feature_id" "$wave_num" developer
    return $?
  fi

  # Remote: sync, run wave, collect
  echo "[vm_run_wave] Syncing project to $vm_name..."
  vm_sync_project "$vm_name" "$dest_dir" >/dev/null

  echo "[vm_run_wave] Running wave $wave_num for $feature_id on $vm_name..."
  vm_exec "$vm_name" "cd '$dest_dir' && ./bin/didio run-wave $feature_id $wave_num developer"
  local exit_code=$?

  echo "[vm_run_wave] Collecting results from $vm_name..."
  vm_collect_results "$vm_name" "$feature_id" "$dest_dir"

  return $exit_code
}
