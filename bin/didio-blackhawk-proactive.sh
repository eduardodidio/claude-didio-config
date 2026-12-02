#!/usr/bin/env bash
# didio-blackhawk-proactive.sh — Black Hawk proactive scheduler (work-stealing loop)
#
# Usage:
#   didio blackhawk proactive              # start the proactive scheduler
#   didio blackhawk proactive --dry-run    # preview what would happen
#   didio blackhawk proactive --once       # run one cycle then exit (for testing)
#   didio blackhawk proactive --daemon     # detach to background
#   didio blackhawk proactive --interval N # override interval (seconds)
#   didio blackhawk proactive --activate   # transition from dry-run to live mode
#
# Flags:
#   --dry-run      Preview what would happen without executing actions
#   --once         Run a single cycle and exit (useful for testing)
#   --daemon       Detach to background (nohup, PID in state file)
#   --interval N   Override interval_seconds from config
#   --activate     Transition from dry-run to live mode (requires 3+ successful dry-runs)
#   --help, -h     Show this help and exit
#
# Signal control:
#   logs/agents/signals/scheduler.stop    -> graceful shutdown
#   logs/agents/signals/scheduler.pause   -> pause (remove to resume)
#   logs/agents/signals/scheduler.resume  -> resume from pause
#
# Exit codes:
#   0 = success (or clean shutdown)
#   1 = runtime error
#   2 = config / preflight issue

set -euo pipefail

# ---------------------------------------------------------------------------
# Resolve paths
# ---------------------------------------------------------------------------

DIDIO_HOME="${DIDIO_HOME:-$HOME/.claude-didio-config}"
PROJECT_ROOT="${DIDIO_PROJECT_ROOT:-$(pwd)}"
export DIDIO_PROJECT_ROOT="$PROJECT_ROOT"
SIGNALS_DIR="$PROJECT_ROOT/logs/agents/signals"
AGENTS_DIR="$PROJECT_ROOT/logs/agents"
LOG_PREFIX="[blackhawk-proactive]"

# ---------------------------------------------------------------------------
# Source config lib
# ---------------------------------------------------------------------------

if [[ -f "$PROJECT_ROOT/bin/didio-config-lib.sh" ]]; then
  # shellcheck disable=SC1090
  source "$PROJECT_ROOT/bin/didio-config-lib.sh"
elif [[ -f "$DIDIO_HOME/bin/didio-config-lib.sh" ]]; then
  # shellcheck disable=SC1090
  source "$DIDIO_HOME/bin/didio-config-lib.sh"
else
  echo "$LOG_PREFIX ERROR: didio-config-lib.sh not found" >&2
  exit 2
fi

# ---------------------------------------------------------------------------
# Source scheduler engine
# ---------------------------------------------------------------------------

SCHED_LIB="$PROJECT_ROOT/lib/scheduler-engine.sh"
if [[ -f "$SCHED_LIB" ]]; then
  # shellcheck disable=SC1090
  source "$SCHED_LIB"
elif [[ -f "$DIDIO_HOME/lib/scheduler-engine.sh" ]]; then
  # shellcheck disable=SC1090
  source "$DIDIO_HOME/lib/scheduler-engine.sh"
else
  echo "$LOG_PREFIX ERROR: lib/scheduler-engine.sh not found" >&2
  echo "  Expected at: $SCHED_LIB" >&2
  exit 2
fi

# ---------------------------------------------------------------------------
# Source alert engine
# ---------------------------------------------------------------------------

ALERT_LIB="$PROJECT_ROOT/lib/alert-engine.sh"
if [[ -f "$ALERT_LIB" ]]; then
  # shellcheck disable=SC1090
  source "$ALERT_LIB"
elif [[ -f "$DIDIO_HOME/lib/alert-engine.sh" ]]; then
  # shellcheck disable=SC1090
  source "$DIDIO_HOME/lib/alert-engine.sh"
else
  echo "$LOG_PREFIX ERROR: lib/alert-engine.sh not found" >&2
  echo "  Expected at: $ALERT_LIB" >&2
  exit 2
fi

# ---------------------------------------------------------------------------
# Help
# ---------------------------------------------------------------------------

show_help() {
  cat <<'EOF'
USAGE:
  didio blackhawk proactive              Start the proactive scheduler
  didio blackhawk proactive --dry-run    Preview what would happen
  didio blackhawk proactive --once       Run one cycle then exit
  didio blackhawk proactive --daemon     Detach to background
  didio blackhawk proactive --interval N Override interval (seconds)
  didio blackhawk proactive --activate   Transition from dry-run to live

FLAGS:
  --dry-run      Preview actions without executing them
  --once         Run a single cycle and exit (testing)
  --daemon       Detach to background (nohup, PID in state)
  --interval N   Override interval_seconds from config
  --activate     Transition from dry-run to live (requires 3+ dry-run cycles)
  --help, -h     Show this help and exit

SIGNAL CONTROL:
  Create these files to control the loop:
  logs/agents/signals/scheduler.stop    Graceful shutdown
  logs/agents/signals/scheduler.pause   Pause the loop
  logs/agents/signals/scheduler.resume  Resume from pause

STATE MACHINE:
  backlog -> planning -> plan-ready -> [APPROVAL GATE] ->
  approved -> creating -> in-progress -> review -> done
                                           |
                                        failed -> retry-queue

CONFIG:
  blackhawk.proactive.enabled                      Kill switch (default: false)
  blackhawk.proactive.interval_seconds              Sleep between cycles (default: 60)
  blackhawk.proactive.max_parallel_plans            Max concurrent plans (default: 3)
  blackhawk.proactive.max_parallel_pipelines        Max concurrent pipelines (default: 2)
  blackhawk.proactive.max_retries                   Max retry attempts (default: 2)
  blackhawk.proactive.auto_approve_plans            Auto-approve plans (default: false)
  blackhawk.proactive.auto_approve_confidence_threshold  Min confidence (default: 0.9)
  blackhawk.proactive.backoff_on_empty              Backoff when idle (default: true)
  blackhawk.proactive.backoff_max_seconds           Max backoff (default: 300)
  blackhawk.proactive.backoff_multiplier            Backoff multiplier (default: 2.0)
  blackhawk.proactive.dry_run                       Config-level dry-run (default: true)
  blackhawk.proactive.require_gate                  Require autonomy gate (default: true)
  blackhawk.proactive.safety_limits.max_features_per_hour   Max features/hour (default: 3)
  blackhawk.proactive.safety_limits.max_tokens_per_hour     Max tokens/hour (default: 500000)
  blackhawk.proactive.safety_limits.pause_on_failure        Pause on failure (default: true)

EXIT CODES:
  0  Success / clean shutdown
  1  Runtime error
  2  Config / preflight issue
EOF
}

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

_now_iso() {
  date -u +"%Y-%m-%dT%H:%M:%SZ"
}

log_info() {
  echo "$LOG_PREFIX $(_now_iso) $*"
}

log_warn() {
  echo "$LOG_PREFIX $(_now_iso) WARN: $*" >&2
}

log_error() {
  echo "$LOG_PREFIX $(_now_iso) ERROR: $*" >&2
}

# ---------------------------------------------------------------------------
# Pre-flight checks
# ---------------------------------------------------------------------------

preflight() {
  local errors=0

  # 1. Config exists and blackhawk is enabled
  local config
  config="$(didio_find_config)"
  if [[ -z "$config" ]]; then
    log_error "didio.config.json not found. Run /install-claude-didio-framework first."
    return 2
  fi

  local enabled
  enabled="$(didio_blackhawk_enabled)"
  if [[ "$enabled" != "true" ]]; then
    log_error "Black Hawk Alpha is disabled in config (blackhawk.enabled = false)."
    return 2
  fi

  # 2. Check kill switch: proactive.enabled
  local proactive_enabled
  proactive_enabled="$(didio_read_config_path 'blackhawk.proactive.enabled' 'false')"
  if [[ "$proactive_enabled" != "true" ]]; then
    log_error "Proactive scheduler is disabled (blackhawk.proactive.enabled = false). Set to true to enable."
    return 2
  fi

  # 3. python3 available
  if ! command -v python3 >/dev/null 2>&1; then
    log_error "python3 is required but not found in PATH."
    errors=$((errors + 1))
  fi

  # 4. Ensure signals directory
  mkdir -p "$SIGNALS_DIR" 2>/dev/null || true

  # 5. Ensure agents directory
  mkdir -p "$AGENTS_DIR" 2>/dev/null || true

  if [[ $errors -gt 0 ]]; then
    return 2
  fi

  return 0
}

# ---------------------------------------------------------------------------
# Signal handling
# ---------------------------------------------------------------------------

check_stop_signal() {
  [[ -f "$SIGNALS_DIR/scheduler.stop" ]]
}

check_pause_signal() {
  [[ -f "$SIGNALS_DIR/scheduler.pause" ]]
}

check_resume_signal() {
  [[ -f "$SIGNALS_DIR/scheduler.resume" ]]
}

clear_stop_signal() {
  rm -f "$SIGNALS_DIR/scheduler.stop" 2>/dev/null || true
}

clear_resume_signal() {
  rm -f "$SIGNALS_DIR/scheduler.resume" 2>/dev/null || true
}

wait_for_resume() {
  log_info "PAUSED. Waiting for resume signal (create $SIGNALS_DIR/scheduler.resume)"
  while check_pause_signal; do
    if check_stop_signal; then
      return 1
    fi
    if check_resume_signal; then
      rm -f "$SIGNALS_DIR/scheduler.pause" 2>/dev/null || true
      clear_resume_signal
      log_info "RESUMED."
      return 0
    fi
    sleep 2
  done
  log_info "RESUMED (pause signal removed)."
  clear_resume_signal
  return 0
}

# ---------------------------------------------------------------------------
# Core: one full proactive cycle
# ---------------------------------------------------------------------------

run_proactive_cycle() {
  local max_plans="$1"
  local max_pipelines="$2"
  local max_retries="$3"
  local auto_approve="$4"
  local auto_approve_threshold="$5"
  local cycle_count="$6"

  log_info "--- Cycle $cycle_count start ---"

  local nothing_actionable=1

  # --- STEP 1: Classify all items ---
  local classified
  classified="$(scheduler_classify_all)"

  # --- STEP 2: Plan batch ---
  local backlog_count
  backlog_count="$(echo "$classified" | python3 -c "import json,sys; d=json.load(sys.stdin); print(len(d.get('backlog',[])))" 2>/dev/null || echo "0")"

  if [[ "$backlog_count" -gt 0 ]]; then
    nothing_actionable=0
    local planned=0
    local planning_count
    planning_count="$(echo "$classified" | python3 -c "import json,sys; d=json.load(sys.stdin); print(len(d.get('planning',[])))" 2>/dev/null || echo "0")"

    if [[ "$planning_count" -lt "$max_plans" ]]; then
      local items_to_plan
      items_to_plan="$(echo "$classified" | python3 -c "
import json, sys
d = json.load(sys.stdin)
limit = int(sys.argv[1]) - int(sys.argv[2])
items = d.get('backlog', [])[:limit]
for i in items:
    print(i.get('item_id', ''))
" "$max_plans" "$planning_count" 2>/dev/null || echo "")"

      while IFS= read -r item_id; do
        [[ -z "$item_id" ]] && continue
        if [[ "$DRY_RUN" == "1" ]]; then
          log_info "[DRY_RUN] Would plan item: $item_id"
        else
          log_info "Planning item: $item_id"
          scheduler_plan_item "$item_id" > /dev/null
        fi
        planned=$((planned + 1))
      done <<< "$items_to_plan"

      if [[ $planned -gt 0 ]]; then
        log_info "Planned $planned items this cycle"
      fi
    fi
  fi

  # --- STEP 3: Check approvals ---
  local pending_approval_count
  pending_approval_count="$(echo "$classified" | python3 -c "import json,sys; d=json.load(sys.stdin); print(len(d.get('pending-approval',[])))" 2>/dev/null || echo "0")"
  local plan_ready_count
  plan_ready_count="$(echo "$classified" | python3 -c "import json,sys; d=json.load(sys.stdin); print(len(d.get('plan-ready',[])))" 2>/dev/null || echo "0")"

  local total_pending=$((pending_approval_count + plan_ready_count))
  if [[ "$total_pending" -gt 0 ]]; then
    nothing_actionable=0
    if [[ "$auto_approve" == "true" ]]; then
      if [[ "$DRY_RUN" == "1" ]]; then
        log_info "[DRY_RUN] Would auto-approve $total_pending pending plans"
      else
        local approved_count
        approved_count="$(scheduler_approve_all_plans)"
        if [[ "$approved_count" -gt 0 ]]; then
          log_info "Auto-approved $approved_count plans"
        fi
      fi
    else
      log_info "$total_pending items pending approval (auto_approve=false)"
    fi
  fi

  # --- STEP 4: Create batch ---
  local approved_count_now
  # Re-classify after potential approvals
  classified="$(scheduler_classify_all)"
  approved_count_now="$(echo "$classified" | python3 -c "import json,sys; d=json.load(sys.stdin); print(len(d.get('approved',[])))" 2>/dev/null || echo "0")"

  if [[ "$approved_count_now" -gt 0 ]]; then
    nothing_actionable=0
    local created=0
    local in_progress_count
    in_progress_count="$(echo "$classified" | python3 -c "import json,sys; d=json.load(sys.stdin); print(len(d.get('in-progress',[])))" 2>/dev/null || echo "0")"

    if [[ "$in_progress_count" -lt "$max_pipelines" ]]; then
      local items_to_create
      items_to_create="$(echo "$classified" | python3 -c "
import json, sys
d = json.load(sys.stdin)
limit = int(sys.argv[1]) - int(sys.argv[2])
items = d.get('approved', [])[:limit]
for i in items:
    print(i.get('item_id', ''))
" "$max_pipelines" "$in_progress_count" 2>/dev/null || echo "")"

      while IFS= read -r item_id; do
        [[ -z "$item_id" ]] && continue
        if [[ "$DRY_RUN" == "1" ]]; then
          log_info "[DRY_RUN] Would create pipeline for: $item_id"
        else
          log_info "Creating pipeline for: $item_id"
          scheduler_create_pipeline "$item_id" > /dev/null
        fi
        created=$((created + 1))
      done <<< "$items_to_create"

      if [[ $created -gt 0 ]]; then
        log_info "Created $created pipelines this cycle"
      fi
    fi
  fi

  # --- STEP 5: Check progress ---
  local in_progress_items
  in_progress_items="$(echo "$classified" | python3 -c "
import json, sys
d = json.load(sys.stdin)
for i in d.get('in-progress', []):
    print(i.get('item_id', ''))
" 2>/dev/null || echo "")"

  while IFS= read -r item_id; do
    [[ -z "$item_id" ]] && continue
    nothing_actionable=0
    if [[ "$DRY_RUN" == "1" ]]; then
      log_info "[DRY_RUN] Would check progress for: $item_id"
    else
      local progress_status
      progress_status="$(scheduler_check_progress "$item_id")"
      if [[ "$progress_status" != "in-progress" ]]; then
        log_info "Item $item_id status changed to: $progress_status"
      fi
    fi
  done <<< "$in_progress_items"

  # --- STEP 6: Retry failed items ---
  local failed_items
  failed_items="$(echo "$classified" | python3 -c "
import json, sys
d = json.load(sys.stdin)
for i in d.get('failed', []):
    print(i.get('item_id', ''))
" 2>/dev/null || echo "")"

  while IFS= read -r item_id; do
    [[ -z "$item_id" ]] && continue
    nothing_actionable=0
    if [[ "$DRY_RUN" == "1" ]]; then
      log_info "[DRY_RUN] Would retry: $item_id"
    else
      local retry_result
      retry_result="$(scheduler_retry_item "$item_id" "$max_retries" 2>/dev/null || echo "max_retries_exceeded")"
      if [[ "$retry_result" == "max_retries_exceeded" ]]; then
        log_info "Item $item_id: max retries exceeded, skipping"
      else
        log_info "Item $item_id: $retry_result"
      fi
    fi
  done <<< "$failed_items"

  # --- STEP 7: Update state file ---
  if [[ "$DRY_RUN" != "1" ]] && [[ -f "$SCHEDULER_STATE_FILE" ]]; then
    local now
    now="$(_now_iso)"
    python3 -c "
import sys, json
sys.path.insert(0, '$_NATIVE_LIB_DIR')
from didio_filelock import locked_json_update

now = sys.argv[1]
cycle = int(sys.argv[2])

def update(d):
    d['last_scan'] = now
    d['cycle_count'] = cycle

locked_json_update(sys.argv[3], update)
" "$now" "$cycle_count" "$_NATIVE_STATE_FILE"
  fi

  log_info "--- Cycle $cycle_count end ---"

  # Return whether something was actionable (for backoff logic)
  if [[ $nothing_actionable -eq 1 ]]; then
    return 1  # nothing actionable
  fi
  return 0
}

# ---------------------------------------------------------------------------
# Parse arguments
# ---------------------------------------------------------------------------

DRY_RUN="0"
RUN_ONCE="0"
DAEMON_MODE="0"
ACTIVATE_MODE="0"
INTERVAL_OVERRIDE=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --help|-h)
      show_help
      exit 0
      ;;
    --dry-run)
      DRY_RUN="1"
      shift
      ;;
    --once)
      RUN_ONCE="1"
      shift
      ;;
    --daemon)
      DAEMON_MODE="1"
      shift
      ;;
    --interval)
      INTERVAL_OVERRIDE="${2:-}"
      shift 2
      ;;
    --activate)
      ACTIVATE_MODE="1"
      shift
      ;;
    *)
      echo "$LOG_PREFIX Unknown option: $1" >&2
      echo "  Try: didio blackhawk proactive --help" >&2
      exit 1
      ;;
  esac
done

export DRY_RUN
export DIDIO_DRY_RUN="$DRY_RUN"

# ---------------------------------------------------------------------------
# Main — can be called directly or sourced and invoked as blackhawk_proactive_main
# ---------------------------------------------------------------------------

blackhawk_proactive_main() {
  # Re-parse args if called as main function
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --help|-h)
        show_help
        exit 0
        ;;
      --dry-run)
        DRY_RUN="1"
        export DRY_RUN
        export DIDIO_DRY_RUN="$DRY_RUN"
        shift
        ;;
      --once)
        RUN_ONCE="1"
        shift
        ;;
      --daemon)
        DAEMON_MODE="1"
        shift
        ;;
      --interval)
        INTERVAL_OVERRIDE="${2:-}"
        shift 2
        ;;
      --activate)
        ACTIVATE_MODE="1"
        shift
        ;;
      *)
        echo "$LOG_PREFIX Unknown option: $1" >&2
        exit 1
        ;;
    esac
  done

  # Preflight
  preflight || exit $?

  # Convert paths for python3 on MINGW/Cygwin
  _NATIVE_LIB_DIR="$(_se_native_path "$_SE_LIB_DIR")"
  _NATIVE_STATE_FILE="$(_se_native_path "$SCHEDULER_STATE_FILE")"

  # Read config values
  INTERVAL_SECONDS="$(didio_read_config_path 'blackhawk.proactive.interval_seconds' '60')"
  MAX_PARALLEL_PLANS="$(didio_read_config_path 'blackhawk.proactive.max_parallel_plans' '3')"
  MAX_PARALLEL_PIPELINES="$(didio_read_config_path 'blackhawk.proactive.max_parallel_pipelines' '2')"
  MAX_RETRIES="$(didio_read_config_path 'blackhawk.proactive.max_retries' '2')"
  AUTO_APPROVE="$(didio_read_config_path 'blackhawk.proactive.auto_approve_plans' 'false')"
  AUTO_APPROVE_THRESHOLD="$(didio_read_config_path 'blackhawk.proactive.auto_approve_confidence_threshold' '0.9')"
  BACKOFF_ON_EMPTY="$(didio_read_config_path 'blackhawk.proactive.backoff_on_empty' 'true')"
  BACKOFF_MAX="$(didio_read_config_path 'blackhawk.proactive.backoff_max_seconds' '300')"
  BACKOFF_MULTIPLIER="$(didio_read_config_path 'blackhawk.proactive.backoff_multiplier' '2.0')"

  # Read dry_run and safety_limits from config
  CONFIG_DRY_RUN="$(didio_read_config_path 'blackhawk.proactive.dry_run' 'true')"
  REQUIRE_GATE="$(didio_read_config_path 'blackhawk.proactive.require_gate' 'true')"
  SAFETY_MAX_FEATURES_PER_HOUR="$(didio_read_config_path 'blackhawk.proactive.safety_limits.max_features_per_hour' '3')"
  SAFETY_MAX_TOKENS_PER_HOUR="$(didio_read_config_path 'blackhawk.proactive.safety_limits.max_tokens_per_hour' '500000')"
  SAFETY_PAUSE_ON_FAILURE="$(didio_read_config_path 'blackhawk.proactive.safety_limits.pause_on_failure' 'true')"

  # Config-level dry_run overrides: if config says dry_run=true, force DRY_RUN=1
  if [[ "$CONFIG_DRY_RUN" == "true" && "$DRY_RUN" != "1" ]]; then
    log_info "Config dry_run=true — forcing dry-run mode (use --activate to go live)"
    DRY_RUN="1"
    export DRY_RUN
    export DIDIO_DRY_RUN="$DRY_RUN"
  fi

  # Handle --activate: transition from dry-run to live mode
  if [[ "$ACTIVATE_MODE" == "1" ]]; then
    log_info "Activation requested — checking dry-run history..."
    local dry_run_cycles=0
    local scheduler_log="$AGENTS_DIR/scheduler.log"
    if [[ -f "$scheduler_log" ]]; then
      dry_run_cycles="$(grep -c '\[DRY_RUN\].*Cycle.*end' "$scheduler_log" 2>/dev/null || echo "0")"
    fi
    # Also count from state file
    if [[ -f "${SCHEDULER_STATE_FILE:-}" ]]; then
      local state_cycles
      state_cycles="$(python3 -c "
import json, sys
try:
    with open(sys.argv[1]) as f:
        d = json.load(f)
    print(d.get('cycle_count', 0))
except:
    print(0)
" "$_NATIVE_STATE_FILE" 2>/dev/null || echo "0")"
      if [[ "$state_cycles" -gt "$dry_run_cycles" ]]; then
        dry_run_cycles="$state_cycles"
      fi
    fi

    local required_cycles=3
    if [[ "$dry_run_cycles" -ge "$required_cycles" ]]; then
      log_info "Found $dry_run_cycles dry-run cycles (>= $required_cycles required). Activating live mode..."
      # Update config to set dry_run: false
      local config_file
      config_file="$(didio_find_config)"
      if [[ -n "$config_file" ]]; then
        python3 -c "
import json, sys
config_path = sys.argv[1]
with open(config_path, 'r') as f:
    config = json.load(f)
config.setdefault('blackhawk', {}).setdefault('proactive', {})['dry_run'] = False
with open(config_path, 'w') as f:
    json.dump(config, f, indent=2)
    f.write('\n')
" "$config_file"
        log_info "Config updated: blackhawk.proactive.dry_run = false"
        log_info "Proactive scheduler is now LIVE. Run without --activate to start."
      else
        log_error "Could not find didio.config.json to update"
        exit 2
      fi
    else
      local remaining=$((required_cycles - dry_run_cycles))
      log_error "Only $dry_run_cycles dry-run cycles completed. Need $remaining more before activation."
      log_error "Run the scheduler in dry-run mode ($required_cycles cycles minimum) first."
      exit 2
    fi
    exit 0
  fi

  # Safety limits tracking
  FEATURES_STARTED_THIS_HOUR=0
  HOUR_WINDOW_START="$(date +%s)"

  # Override interval if specified
  if [[ -n "$INTERVAL_OVERRIDE" ]]; then
    INTERVAL_SECONDS="$INTERVAL_OVERRIDE"
  fi

  local current_interval="$INTERVAL_SECONDS"

  log_info "Black Hawk proactive scheduler starting"
  log_info "  Interval: ${INTERVAL_SECONDS}s"
  log_info "  Max parallel plans: $MAX_PARALLEL_PLANS"
  log_info "  Max parallel pipelines: $MAX_PARALLEL_PIPELINES"
  log_info "  Max retries: $MAX_RETRIES"
  log_info "  Auto-approve: $AUTO_APPROVE"
  log_info "  Dry run: $DRY_RUN (config=$CONFIG_DRY_RUN)"
  log_info "  Run once: $RUN_ONCE"
  log_info "  Safety limits: max_features/hr=$SAFETY_MAX_FEATURES_PER_HOUR, pause_on_failure=$SAFETY_PAUSE_ON_FAILURE"

  if [[ "$DRY_RUN" == "1" ]]; then
    log_info "[DRY_RUN] No actions will be executed"
  fi

  # Daemon mode: detach to background
  if [[ "$DAEMON_MODE" == "1" ]]; then
    log_info "Detaching to background (daemon mode)..."
    nohup "$0" --interval "$INTERVAL_SECONDS" > "$AGENTS_DIR/scheduler.log" 2>&1 &
    local daemon_pid=$!
    log_info "Daemon PID: $daemon_pid"
    # Write PID to state file
    if [[ -f "$SCHEDULER_STATE_FILE" ]]; then
      python3 -c "
import sys, json
sys.path.insert(0, '$_NATIVE_LIB_DIR')
from didio_filelock import locked_json_update
def update(d):
    d['pid'] = int(sys.argv[1])
    d['status'] = 'running'
locked_json_update(sys.argv[2], update)
" "$daemon_pid" "$_NATIVE_STATE_FILE"
    fi
    exit 0
  fi

  # Clear any leftover stop signal from previous run
  clear_stop_signal

  # Initialize state if needed
  if [[ ! -f "$SCHEDULER_STATE_FILE" ]]; then
    scheduler_write_state "$(python3 -c "
import json
state = {
    'status': 'running',
    'pid': None,
    'started_at': None,
    'last_scan': None,
    'current_interval': 60,
    'cycle_count': 0,
    'queue': [],
    'pending_approvals': [],
    'stats': {
        'total_planned': 0,
        'total_created': 0,
        'total_completed': 0,
        'total_failed': 0,
        'total_retried': 0
    }
}
print(json.dumps(state))
")"
  fi

  # Update state to running
  local now
  now="$(_now_iso)"
  python3 -c "
import sys, json
sys.path.insert(0, '$_NATIVE_LIB_DIR')
from didio_filelock import locked_json_update
def update(d):
    d['status'] = 'running'
    d['pid'] = $$
    d['started_at'] = sys.argv[1]
    d['current_interval'] = int(sys.argv[2])
locked_json_update(sys.argv[3], update)
" "$now" "$INTERVAL_SECONDS" "$_NATIVE_STATE_FILE" 2>/dev/null || true

  # Graceful shutdown on SIGINT / SIGTERM
  RUNNING=1
  _shutdown() {
    echo ""
    log_info "Received signal, shutting down gracefully..."
    RUNNING=0
  }
  trap _shutdown INT TERM

  # Main loop
  local cycle_count=0
  while [[ $RUNNING -eq 1 ]]; do
    # a. Check for stop signal
    if check_stop_signal; then
      log_info "Stop signal detected, shutting down..."
      clear_stop_signal
      break
    fi

    # b. Check for pause signal
    if check_pause_signal; then
      # Update state
      python3 -c "
import sys, json
sys.path.insert(0, '$_NATIVE_LIB_DIR')
from didio_filelock import locked_json_update
def update(d): d['status'] = 'paused'
locked_json_update(sys.argv[1], update)
" "$_NATIVE_STATE_FILE" 2>/dev/null || true

      wait_for_resume || {
        log_info "Stop signal during pause, shutting down..."
        clear_stop_signal
        break
      }

      # Update state back to running
      python3 -c "
import sys, json
sys.path.insert(0, '$_NATIVE_LIB_DIR')
from didio_filelock import locked_json_update
def update(d): d['status'] = 'running'
locked_json_update(sys.argv[1], update)
" "$_NATIVE_STATE_FILE" 2>/dev/null || true
    fi

    # c. Re-check kill switch each cycle (config may have changed)
    local proactive_enabled
    proactive_enabled="$(didio_read_config_path 'blackhawk.proactive.enabled' 'false')"
    if [[ "$proactive_enabled" != "true" ]]; then
      log_info "Kill switch activated (blackhawk.proactive.enabled=false), shutting down..."
      break
    fi

    # d. Safety limits: reset hour window if needed, check feature count
    local now_epoch
    now_epoch="$(date +%s)"
    local elapsed=$(( now_epoch - HOUR_WINDOW_START ))
    if [[ $elapsed -ge 3600 ]]; then
      FEATURES_STARTED_THIS_HOUR=0
      HOUR_WINDOW_START="$now_epoch"
    fi

    if [[ "$DRY_RUN" != "1" ]] && [[ "$FEATURES_STARTED_THIS_HOUR" -ge "$SAFETY_MAX_FEATURES_PER_HOUR" ]]; then
      local remaining_secs=$(( 3600 - elapsed ))
      log_warn "Safety limit reached: $FEATURES_STARTED_THIS_HOUR features this hour (max=$SAFETY_MAX_FEATURES_PER_HOUR). Pausing for ${remaining_secs}s."
      touch "$SIGNALS_DIR/scheduler.pause"
      wait_for_resume || {
        log_info "Stop signal during safety pause, shutting down..."
        clear_stop_signal
        break
      }
      # Reset after pause
      FEATURES_STARTED_THIS_HOUR=0
      HOUR_WINDOW_START="$(date +%s)"
    fi

    # e. Run one cycle
    cycle_count=$((cycle_count + 1))
    local cycle_had_work=0
    set +e
    run_proactive_cycle "$MAX_PARALLEL_PLANS" "$MAX_PARALLEL_PIPELINES" \
      "$MAX_RETRIES" "$AUTO_APPROVE" "$AUTO_APPROVE_THRESHOLD" "$cycle_count"
    cycle_had_work=$?
    set -e

    # Track features started (approximate: if cycle had work and not dry-run)
    if [[ $cycle_had_work -eq 0 ]] && [[ "$DRY_RUN" != "1" ]]; then
      FEATURES_STARTED_THIS_HOUR=$((FEATURES_STARTED_THIS_HOUR + 1))
    fi

    # f. Safety: pause on failure if configured
    if [[ "$SAFETY_PAUSE_ON_FAILURE" == "true" ]] && [[ "$DRY_RUN" != "1" ]]; then
      local failed_count
      failed_count="$(scheduler_classify_all 2>/dev/null | python3 -c "import json,sys; d=json.load(sys.stdin); print(len(d.get('failed',[])))" 2>/dev/null || echo "0")"
      if [[ "$failed_count" -gt 0 ]]; then
        log_warn "Safety: $failed_count failed items detected and pause_on_failure=true. Pausing scheduler."
        touch "$SIGNALS_DIR/scheduler.pause"
        wait_for_resume || {
          log_info "Stop signal during failure pause, shutting down..."
          clear_stop_signal
          break
        }
      fi
    fi

    # g. If --once, exit after first cycle
    if [[ "$RUN_ONCE" == "1" ]]; then
      log_info "Single cycle complete (--once). Exiting."
      break
    fi

    # h. Backoff logic
    if [[ $cycle_had_work -eq 1 ]] && [[ "$BACKOFF_ON_EMPTY" == "true" ]]; then
      # Nothing actionable -- increase interval
      current_interval="$(python3 -c "
import sys
cur = float(sys.argv[1])
mult = float(sys.argv[2])
mx = float(sys.argv[3])
new = min(cur * mult, mx)
print(int(new))
" "$current_interval" "$BACKOFF_MULTIPLIER" "$BACKOFF_MAX" 2>/dev/null || echo "$current_interval")"
      log_info "Nothing actionable, backing off to ${current_interval}s"
    else
      # Reset interval
      current_interval="$INTERVAL_SECONDS"
    fi

    # Update current_interval in state
    python3 -c "
import sys, json
sys.path.insert(0, '$_NATIVE_LIB_DIR')
from didio_filelock import locked_json_update
def update(d): d['current_interval'] = int(sys.argv[1])
locked_json_update(sys.argv[2], update)
" "$current_interval" "$_NATIVE_STATE_FILE" 2>/dev/null || true

    # i. Sleep (in 1-second increments for signal responsiveness)
    log_info "Next cycle in ${current_interval}s..."
    local slept=0
    while [[ $slept -lt $current_interval && $RUNNING -eq 1 ]]; do
      if check_stop_signal; then
        log_info "Stop signal detected during sleep, shutting down..."
        clear_stop_signal
        RUNNING=0
        break
      fi
      if check_pause_signal; then
        wait_for_resume || {
          RUNNING=0
          break
        }
      fi
      sleep 1
      slept=$((slept + 1))
    done
  done

  # Update state to stopped
  python3 -c "
import sys, json
sys.path.insert(0, '$_NATIVE_LIB_DIR')
from didio_filelock import locked_json_update
def update(d):
    d['status'] = 'stopped'
    d['pid'] = None
locked_json_update(sys.argv[1], update)
" "$_NATIVE_STATE_FILE" 2>/dev/null || true

  log_info "Black Hawk proactive scheduler stopped."
  exit 0
}

# If run directly (not sourced), execute main
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
  _NATIVE_LIB_DIR="$(_se_native_path "${_SE_LIB_DIR:-$PWD/lib}")"
  _NATIVE_STATE_FILE="$(_se_native_path "${SCHEDULER_STATE_FILE:-$PWD/logs/agents/scheduler-state.json}")"
  blackhawk_proactive_main "$@"
fi
