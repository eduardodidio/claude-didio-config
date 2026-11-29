#!/usr/bin/env bash
# bin/didio-demo.sh -- Demo environment manager (F72)
#
# Usage:
#   didio demo setup     -- seed all demo data
#   didio demo start     -- setup + start board server
#   didio demo teardown  -- remove all DEMO-* data, restore config
#   didio demo reset     -- teardown + setup
#   didio demo status    -- show demo environment status
#
# All demo data uses DEMO- prefix for safe identification and cleanup.

set -euo pipefail

# -- Resolve paths --
PROJECT_ROOT="${DIDIO_PROJECT_ROOT:-$PWD}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LIB_DIR="$(cd "$SCRIPT_DIR/../lib" && pwd)"

CARDS_DIR="$PROJECT_ROOT/logs/warroom/cards"
ALERTS_DIR="$PROJECT_ROOT/logs/warroom/alerts"
AGENTS_DIR="$PROJECT_ROOT/logs/agents"
CONFIG_FILE="$PROJECT_ROOT/didio.config.json"
CONFIG_BACKUP="$PROJECT_ROOT/.didio.config.json.demo-backup"
BOARD_PID_FILE="$PROJECT_ROOT/logs/.demo-board.pid"

# Export for seed library
export DIDIO_PROJECT_ROOT="$PROJECT_ROOT"
export PYTHONPATH="${LIB_DIR}${PYTHONPATH:+:$PYTHONPATH}"

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

_info() {
  echo "[demo] $*"
}

_warn() {
  echo "[demo] WARN: $*" >&2
}

_error() {
  echo "[demo] ERROR: $*" >&2
}

_count_demo_files() {
  local dir="$1" prefix="$2"
  if [[ -d "$dir" ]]; then
    find "$dir" -maxdepth 1 -name "${prefix}*" -type f 2>/dev/null | wc -l | tr -d ' '
  else
    echo "0"
  fi
}

_count_real_files() {
  # Count non-DEMO files matching a pattern
  local dir="$1" pattern="$2" exclude_prefix="$3"
  if [[ -d "$dir" ]]; then
    find "$dir" -maxdepth 1 -name "$pattern" -type f 2>/dev/null | grep -v "$exclude_prefix" | wc -l | tr -d ' '
  else
    echo "0"
  fi
}

# ---------------------------------------------------------------------------
# Subcommand: setup
# ---------------------------------------------------------------------------
cmd_setup() {
  _info "Setting up demo environment..."

  # Check for existing real data and warn
  local real_cards real_alerts real_pipelines
  real_cards="$(_count_real_files "$CARDS_DIR" "WR-*.json" "DEMO-")"
  real_alerts="$(_count_real_files "$ALERTS_DIR" "ALT-*.json" "DEMO-")"
  real_pipelines="$(_count_real_files "$AGENTS_DIR" "pipeline-*.state.json" "DEMO-")"

  if [[ "$real_cards" -gt 0 || "$real_alerts" -gt 0 || "$real_pipelines" -gt 0 ]]; then
    _warn "Found existing real data: ${real_cards} cards, ${real_alerts} alerts, ${real_pipelines} pipelines"
    _warn "Demo data will coexist with real data. Use 'didio demo teardown' to remove only demo data."
  fi

  # Check for existing demo data
  local demo_cards
  demo_cards="$(_count_demo_files "$CARDS_DIR" "DEMO-")"
  if [[ "$demo_cards" -gt 0 ]]; then
    _warn "Demo data already exists ($demo_cards demo cards). Run 'didio demo reset' to refresh."
  fi

  # Backup config if not already backed up
  if [[ -f "$CONFIG_FILE" && ! -f "$CONFIG_BACKUP" ]]; then
    cp "$CONFIG_FILE" "$CONFIG_BACKUP"
    _info "Config backed up to $CONFIG_BACKUP"
  fi

  # Source and run seed library
  source "$LIB_DIR/demo-seed.sh"
  demo_seed_all

  _info "Demo environment ready!"
  _info "  Run 'didio demo start' to launch the board server"
  _info "  Run 'didio demo status' to see what was created"
}

# ---------------------------------------------------------------------------
# Subcommand: start
# ---------------------------------------------------------------------------
cmd_start() {
  # Setup first if no demo data exists
  local demo_cards
  demo_cards="$(_count_demo_files "$CARDS_DIR" "DEMO-")"
  if [[ "$demo_cards" -eq 0 ]]; then
    cmd_setup
  fi

  # Check if board server is already running
  if [[ -f "$BOARD_PID_FILE" ]]; then
    local old_pid
    old_pid="$(cat "$BOARD_PID_FILE" 2>/dev/null || echo "")"
    if [[ -n "$old_pid" ]] && kill -0 "$old_pid" 2>/dev/null; then
      _info "Board server already running (PID $old_pid)"
      _info "  Open http://localhost:8844 in your browser"
      return 0
    fi
    # Stale PID file
    rm -f "$BOARD_PID_FILE"
  fi

  # Start board server in background
  mkdir -p "$(dirname "$BOARD_PID_FILE")"
  _info "Starting board server on port 8844..."

  python3 "$SCRIPT_DIR/didio-board-server.py" --port 8844 --no-open &
  local pid=$!
  echo "$pid" > "$BOARD_PID_FILE"

  # Wait for server to be ready
  local retries=0
  while [[ $retries -lt 10 ]]; do
    if python3 -c "
import urllib.request, sys
try:
    urllib.request.urlopen('http://localhost:8844/api/warroom', timeout=1)
    sys.exit(0)
except:
    sys.exit(1)
" 2>/dev/null; then
      break
    fi
    retries=$((retries + 1))
    sleep 0.5
  done

  if [[ $retries -ge 10 ]]; then
    _warn "Board server may not be ready yet. Check http://localhost:8844"
  else
    _info "Board server running (PID $pid)"
    _info "  Open http://localhost:8844 in your browser"
  fi

  _info ""
  _info "Demo environment is live! Follow the demo script:"
  _info "  docs/presentation/demo-script.md"
}

# ---------------------------------------------------------------------------
# Subcommand: teardown
# ---------------------------------------------------------------------------
cmd_teardown() {
  _info "Tearing down demo environment..."

  local removed=0

  # Remove DEMO- cards
  if [[ -d "$CARDS_DIR" ]]; then
    for f in "$CARDS_DIR"/DEMO-*.json; do
      [[ -f "$f" ]] || continue
      rm -f "$f"
      removed=$((removed + 1))
    done
  fi

  # Remove DEMO- alerts
  if [[ -d "$ALERTS_DIR" ]]; then
    for f in "$ALERTS_DIR"/DEMO-*.json; do
      [[ -f "$f" ]] || continue
      rm -f "$f"
      removed=$((removed + 1))
    done
  fi

  # Remove DEMO- pipeline states
  if [[ -d "$AGENTS_DIR" ]]; then
    for f in "$AGENTS_DIR"/pipeline-DEMO-*.state.json; do
      [[ -f "$f" ]] || continue
      rm -f "$f"
      removed=$((removed + 1))
    done
  fi

  # Remove DEMO- agent reports
  if [[ -d "$AGENTS_DIR" ]]; then
    for f in "$AGENTS_DIR"/DEMO-*-report-*.json; do
      [[ -f "$f" ]] || continue
      rm -f "$f"
      removed=$((removed + 1))
    done
  fi

  # Stop board server if running via our PID
  if [[ -f "$BOARD_PID_FILE" ]]; then
    local pid
    pid="$(cat "$BOARD_PID_FILE" 2>/dev/null || echo "")"
    if [[ -n "$pid" ]] && kill -0 "$pid" 2>/dev/null; then
      _info "Stopping board server (PID $pid)..."
      kill "$pid" 2>/dev/null || true
      # Wait up to 3s for clean shutdown
      local retries=0
      while [[ $retries -lt 6 ]] && kill -0 "$pid" 2>/dev/null; do
        sleep 0.5
        retries=$((retries + 1))
      done
    fi
    rm -f "$BOARD_PID_FILE"
  fi

  # Restore config backup
  if [[ -f "$CONFIG_BACKUP" ]]; then
    cp "$CONFIG_BACKUP" "$CONFIG_FILE"
    rm -f "$CONFIG_BACKUP"
    _info "Config restored from backup"
  fi

  _info "Removed $removed demo files"
  _info "Teardown complete. Real data was not touched."
}

# ---------------------------------------------------------------------------
# Subcommand: reset
# ---------------------------------------------------------------------------
cmd_reset() {
  cmd_teardown
  echo ""
  cmd_setup
}

# ---------------------------------------------------------------------------
# Subcommand: status
# ---------------------------------------------------------------------------
cmd_status() {
  echo "=== Demo Environment Status ==="
  echo ""

  # Demo data counts
  local demo_cards demo_alerts demo_pipelines demo_reports
  demo_cards="$(_count_demo_files "$CARDS_DIR" "DEMO-")"
  demo_alerts="$(_count_demo_files "$ALERTS_DIR" "DEMO-")"
  demo_pipelines="$(_count_demo_files "$AGENTS_DIR" "pipeline-DEMO-")"
  demo_reports="$(find "$AGENTS_DIR" -maxdepth 1 -name "DEMO-*-report-*.json" -type f 2>/dev/null | wc -l | tr -d ' ')"

  echo "Demo data:"
  echo "  War Room cards:    $demo_cards"
  echo "  Alerts:            $demo_alerts"
  echo "  Pipeline states:   $demo_pipelines"
  echo "  Agent reports:     $demo_reports"
  echo ""

  # Real data counts
  local real_cards real_alerts real_pipelines
  real_cards="$(_count_real_files "$CARDS_DIR" "WR-*.json" "DEMO-")"
  real_alerts="$(_count_real_files "$ALERTS_DIR" "ALT-*.json" "DEMO-")"
  real_pipelines="$(_count_real_files "$AGENTS_DIR" "pipeline-*.state.json" "DEMO-")"

  echo "Real data (not touched by teardown):"
  echo "  War Room cards:    $real_cards"
  echo "  Alerts:            $real_alerts"
  echo "  Pipeline states:   $real_pipelines"
  echo ""

  # Board server status
  if [[ -f "$BOARD_PID_FILE" ]]; then
    local pid
    pid="$(cat "$BOARD_PID_FILE" 2>/dev/null || echo "")"
    if [[ -n "$pid" ]] && kill -0 "$pid" 2>/dev/null; then
      echo "Board server:       RUNNING (PID $pid, http://localhost:8844)"
    else
      echo "Board server:       STOPPED (stale PID file)"
      rm -f "$BOARD_PID_FILE"
    fi
  else
    echo "Board server:       STOPPED"
  fi
  echo ""

  # Config backup
  if [[ -f "$CONFIG_BACKUP" ]]; then
    echo "Config backup:      present ($CONFIG_BACKUP)"
  else
    echo "Config backup:      none"
  fi

  echo ""
  if [[ "$demo_cards" -gt 0 ]]; then
    echo "Demo is ACTIVE. Run 'didio demo start' to launch the board."
  else
    echo "No demo data. Run 'didio demo setup' to create demo data."
  fi
  echo "================================"
}

# ---------------------------------------------------------------------------
# Help
# ---------------------------------------------------------------------------
cmd_help() {
  cat <<'EOF'
USAGE:
  didio demo setup      Create all demo data (cards, pipelines, alerts, reports)
  didio demo start      Setup + launch board server on port 8844
  didio demo teardown   Remove all DEMO-* data and restore config
  didio demo reset      Teardown + setup (quick restart)
  didio demo status     Show demo environment status

NOTES:
  - All demo data uses DEMO- prefix on IDs
  - Teardown NEVER touches real (non-DEMO) data
  - Config is backed up before setup and restored on teardown
  - Board server PID is tracked for clean shutdown

ENVIRONMENT:
  DIDIO_PROJECT_ROOT    Project root directory (default: cwd)

EXAMPLES:
  didio demo setup      # Seed data for a presentation
  didio demo start      # Setup + open board at localhost:8844
  didio demo teardown   # Clean up after presentation
  didio demo reset      # Quick restart between demo runs
EOF
}

# ---------------------------------------------------------------------------
# Main dispatcher
# ---------------------------------------------------------------------------

SUBCMD="${1:-}"
shift || true

case "$SUBCMD" in
  setup)     cmd_setup ;;
  start)     cmd_start ;;
  teardown)  cmd_teardown ;;
  reset)     cmd_reset ;;
  status)    cmd_status ;;
  help|--help|-h|"")
    cmd_help
    ;;
  *)
    _error "Unknown subcommand '$SUBCMD'. Try 'didio demo help'."
    exit 1
    ;;
esac
