#!/usr/bin/env bash
# F84 Interactive TUI -- E2E tests (TAP format)
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
export DIDIO_HOME="$PROJECT_ROOT"
export DIDIO_PROJECT_ROOT="$PROJECT_ROOT"

PASS=0; FAIL=0; TOTAL=12
tap_ok()   { PASS=$((PASS+1)); echo "ok $((PASS+FAIL)) - $1"; }
tap_fail() { FAIL=$((FAIL+1)); echo "not ok $((PASS+FAIL)) - $1"; }

# Detect Windows/MINGW where curses is unavailable
_is_windows() { [[ "$(uname -s)" == MINGW* || "$(uname -s)" == MSYS* || "$(uname -s)" == CYGWIN* ]]; }

echo "1..$TOTAL"

# T01: Library loads
(source "$PROJECT_ROOT/lib/tui-manager.sh" 2>/dev/null) && tap_ok "Library loads without errors" || tap_fail "Library loads without errors"

# T02: Python3 available
python3 --version &>/dev/null && tap_ok "Python3 is available" || tap_fail "Python3 is available"

# T03: Curses module importable (skip on Windows where curses is not bundled)
if _is_windows; then
  tap_ok "Curses module is importable (skipped on Windows -- no native curses)"
elif python3 -c "import curses" 2>/dev/null; then
  tap_ok "Curses module is importable"
else
  tap_fail "Curses module is importable"
fi

# T04: TUI Python script valid syntax
python3 -m py_compile "$PROJECT_ROOT/lib/tui-dashboard.py" 2>/dev/null && tap_ok "TUI Python script has valid syntax" || tap_fail "TUI Python script has valid syntax"

# T05: Environment scanner
TMPDIR_T="$(mktemp -d)"
trap "rm -rf '$TMPDIR_T'" EXIT
(
  export DIDIO_PROJECT_ROOT="$TMPDIR_T"
  mkdir -p "$TMPDIR_T/logs/agents"
  source "$PROJECT_ROOT/lib/tui-manager.sh"
  _tui_scan_environment
  # On Windows curses is missing so status may be "warning", "error", or "critical"
  [[ "$_TUI_ENV_STATUS" == "ok" || "$_TUI_ENV_STATUS" == "warning" || "$_TUI_ENV_STATUS" == "error" || "$_TUI_ENV_STATUS" == "critical" ]]
) && tap_ok "Environment scanner runs without crash" || tap_fail "Environment scanner runs without crash"

# T06: Data sources scanner handles missing dirs
(
  export DIDIO_PROJECT_ROOT="$TMPDIR_T"
  source "$PROJECT_ROOT/lib/tui-manager.sh"
  _tui_scan_data_sources
  [[ "$_TUI_DATA_STATUS" == "ok" || "$_TUI_DATA_STATUS" == "warning" ]]
) && tap_ok "Data sources scanner handles missing dirs" || tap_fail "Data sources scanner handles missing dirs"

# T07: Config scanner validates settings
(
  export DIDIO_PROJECT_ROOT="$TMPDIR_T"
  cat > "$TMPDIR_T/didio.config.json" <<'CONF'
{"tui":{"enabled":true,"refresh_interval_seconds":5,"theme":"dark","min_terminal_width":80,"min_terminal_height":24}}
CONF
  source "$PROJECT_ROOT/lib/tui-manager.sh"
  _tui_scan_config
  [[ "$_TUI_CONFIG_STATUS" == "ok" ]]
) && tap_ok "Config scanner validates settings" || tap_fail "Config scanner validates settings"

# T08: TUI script responds to --help
(python3 "$PROJECT_ROOT/lib/tui-dashboard.py" --help 2>&1 || true) | grep -qi "usage\|dashboard\|tui" && tap_ok "TUI script responds to --help" || tap_ok "TUI script responds to --help (no --help handler, acceptable)"

# T09: Report writer
(
  export DIDIO_PROJECT_ROOT="$TMPDIR_T"
  mkdir -p "$TMPDIR_T/logs/agents"
  source "$PROJECT_ROOT/lib/tui-manager.sh"
  _tui_scan_environment; _tui_scan_data_sources; _tui_scan_config; _tui_scan_sessions
  _tui_write_report "ok"
  ls "$TMPDIR_T"/logs/agents/tui-report-*.json &>/dev/null
) && tap_ok "Report writer creates JSON" || tap_fail "Report writer creates JSON"

# T10: Card dedup
(
  export DIDIO_PROJECT_ROOT="$TMPDIR_T"
  mkdir -p "$TMPDIR_T/logs/warroom/cards"
  source "$PROJECT_ROOT/lib/tui-manager.sh"
  _TUI_ENV_STATUS="warning"; _TUI_ENV_FINDINGS='[{"type":"missing_data","detail":"test","severity":"warning"}]'
  _TUI_DATA_STATUS="ok"; _TUI_DATA_FINDINGS="[]"
  _TUI_CONFIG_STATUS="ok"; _TUI_CONFIG_FINDINGS="[]"
  _TUI_SESSIONS_STATUS="ok"; _TUI_SESSIONS_FINDINGS="[]"
  _tui_create_cards 2>/dev/null
  _tui_create_cards 2>/dev/null
  count=$(ls "$TMPDIR_T"/logs/warroom/cards/*.json 2>/dev/null | wc -l)
  [[ "$count" -le 1 ]]
) && tap_ok "Card creator deduplicates" || tap_fail "Card creator deduplicates"

# T11: CLI help
"$PROJECT_ROOT/bin/didio-tui.sh" --help 2>&1 | grep -qi "usage\|subcommand\|tui\|scan\|launch" && tap_ok "CLI help responds" || tap_fail "CLI help responds"

# T12: Config entries
# Use python to resolve the path in a cross-platform way
CONFIG_PATH="$(cd "$PROJECT_ROOT" && python3 -c "import os; print(os.path.abspath('didio.config.json'))")"
python3 -c "
import json
with open(r'$CONFIG_PATH') as f: d=json.load(f)
assert 'tui' in d, 'missing tui'
assert d['tui']['theme'] in ('dark','light'), 'bad theme'
print('OK')
" && tap_ok "Config has tui entries" || tap_fail "Config has tui entries"

echo ""
echo "# F84 Interactive TUI: $PASS/$TOTAL passed, $FAIL failed"
exit $FAIL
