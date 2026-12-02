#!/usr/bin/env bash
# F115+F116 — Desktop refinement test suite
# Output: TAP protocol
set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
to_native() { command -v cygpath >/dev/null 2>&1 && cygpath -m "$1" || echo "$1"; }
PROJECT_ROOT=$(to_native "$PROJECT_ROOT")

TESTS=0; FAILURES=0
tap_ok() { TESTS=$((TESTS+1)); echo "ok $TESTS - $1"; }
tap_fail() { TESTS=$((TESTS+1)); FAILURES=$((FAILURES+1)); echo "not ok $TESTS - $1"; [[ -n "${2:-}" ]] && echo "# $2"; }

echo "# F115+F116: Desktop Refinement Test Suite"

# F115 tests
echo "# --- F115: System Tray Mini-Panel ---"

# Tauri config
python3 -c "
import json
c = json.load(open('$PROJECT_ROOT/blackhawk-desktop/src-tauri/tauri.conf.json'))
w = c['app']['windows'][0]
assert w['visible'] == False, f'visible={w[\"visible\"]}'
assert w['width'] == 280, f'width={w[\"width\"]}'
assert w['height'] == 400, f'height={w[\"height\"]}'
assert w['decorations'] == False
assert w['skipTaskbar'] == True
assert w['alwaysOnTop'] == True
print('OK')
" 2>&1 | grep -q "OK" && tap_ok "F115-1: Tauri config: hidden, 280x400, no decorations, skipTaskbar, alwaysOnTop" \
  || tap_fail "F115-1: Tauri config incorrect"

# main.rs has position logic
grep -q "set_position\|Physical\|position" "$PROJECT_ROOT/blackhawk-desktop/src-tauri/src/main.rs" \
  && tap_ok "F115-2: main.rs positions popup near tray" \
  || tap_fail "F115-2: No positioning logic"

# main.rs has focus loss handler
grep -q "Focused(false)\|focus.*hide\|on_window_event" "$PROJECT_ROOT/blackhawk-desktop/src-tauri/src/main.rs" \
  && tap_ok "F115-3: main.rs auto-hides on focus loss" \
  || tap_fail "F115-3: No focus-loss handler"

# App.tsx has status bar
grep -q "All clear\|status_ok\|alert" "$PROJECT_ROOT/blackhawk-desktop/src/App.tsx" \
  && tap_ok "F115-4: App.tsx has status bar" \
  || tap_fail "F115-4: No status bar"

# App.tsx has approve action
grep -q "approve\|Approve\|handleApprove\|approve_action" "$PROJECT_ROOT/blackhawk-desktop/src/App.tsx" \
  && tap_ok "F115-5: App.tsx has approve action" \
  || tap_fail "F115-5: No approve action"

# App.tsx has dashboard links
grep -q "localhost:7777\|openInBrowser\|open_in_browser\|Dashboard" "$PROJECT_ROOT/blackhawk-desktop/src/App.tsx" \
  && tap_ok "F115-6: App.tsx has dashboard links" \
  || tap_fail "F115-6: No dashboard links"

# open_in_browser command exists
grep -q "open_in_browser" "$PROJECT_ROOT/blackhawk-desktop/src-tauri/src/commands.rs" \
  && tap_ok "F115-7: open_in_browser Tauri command exists" \
  || tap_fail "F115-7: No open_in_browser command"

# Whitelabel hook exists
[[ -f "$PROJECT_ROOT/blackhawk-desktop/src/hooks/useWhitelabel.ts" ]] \
  && tap_ok "F115-8: useWhitelabel hook exists" \
  || tap_fail "F115-8: No whitelabel hook"

# F116 tests
echo "# --- F116: Personal Use Guard ---"

# Guard script exists
[[ -x "$PROJECT_ROOT/lib/command-center-guard.sh" ]] \
  && tap_ok "F116-1: command-center-guard.sh exists and is executable" \
  || tap_fail "F116-1: Guard script missing"

# Config has command_center section
python3 -c "
import json
c = json.load(open('$PROJECT_ROOT/didio.config.json'))
cc = c['command_center']
assert cc['enabled'] == False
assert cc['personal_use_acknowledged'] == False
assert cc['deploy_target'] == 'local'
print('OK')
" 2>&1 | grep -q "OK" && tap_ok "F116-2: Config has command_center with safe defaults" \
  || tap_fail "F116-2: Config incorrect"

# Guard blocks when not acknowledged
RESULT=$(bash -c "source '$PROJECT_ROOT/lib/command-center-guard.sh' && cc_guard_check" 2>&1; echo "EXIT:$?")
echo "$RESULT" | grep -q "EXIT:1" \
  && tap_ok "F116-3: Guard blocks sync when not acknowledged (exit 1)" \
  || tap_fail "F116-3: Guard did not block" "$RESULT"

# Papa has guard check
grep -q "command-center-guard\|cc_guard_check" "$PROJECT_ROOT/lib/agent-papa.sh" \
  && tap_ok "F116-4: agent-papa.sh has guard check wired" \
  || tap_fail "F116-4: Papa missing guard"

# didio dispatch has command-center
grep -q "command-center)" "$PROJECT_ROOT/bin/didio" \
  && tap_ok "F116-5: didio dispatch has command-center entry" \
  || tap_fail "F116-5: No command-center dispatch"

# README has personal use warning
grep -qi "personal use\|NOT recommended.*corporate\|personal_use_acknowledged" "$PROJECT_ROOT/README.md" \
  && tap_ok "F116-6: README has personal-use disclaimer" \
  || tap_fail "F116-6: No disclaimer in README"

# CC status command in commands.rs
grep -q "get_command_center_status\|command_center_status" "$PROJECT_ROOT/blackhawk-desktop/src-tauri/src/commands.rs" \
  && tap_ok "F116-7: get_command_center_status Tauri command exists" \
  || tap_fail "F116-7: No CC status command"

# Personal badge in App.tsx
grep -qi "Personal\|ccActive\|command.center" "$PROJECT_ROOT/blackhawk-desktop/src/App.tsx" \
  && tap_ok "F116-8: Mini-panel has Personal badge" \
  || tap_fail "F116-8: No Personal badge in mini-panel"

# Cross-cutting
echo "# --- Cross-cutting ---"

bash -n "$PROJECT_ROOT/lib/command-center-guard.sh" 2>/dev/null \
  && tap_ok "CC-1: guard script passes bash -n" \
  || tap_fail "CC-1: guard syntax error"

bash -n "$PROJECT_ROOT/bin/didio" 2>/dev/null \
  && tap_ok "CC-2: didio passes bash -n" \
  || tap_fail "CC-2: didio syntax error"

python3 -c "import json; json.load(open('$PROJECT_ROOT/didio.config.json'))" 2>/dev/null \
  && tap_ok "CC-3: config is valid JSON" \
  || tap_fail "CC-3: config JSON invalid"

echo ""
echo "1..$TESTS"
echo "TAP: $((TESTS - FAILURES))/$TESTS passed, $FAILURES failed"
[[ $FAILURES -eq 0 ]] && echo "# PASS" && exit 0
echo "# FAIL: $FAILURES test(s) failed" && exit 1
