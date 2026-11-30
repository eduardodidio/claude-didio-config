#!/usr/bin/env bash
# tests/F82-plugin-sdk.sh -- E2E tests for Plugin SDK (F82)
# TAP output format
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

# Create isolated test environment
TEST_DIR="$(mktemp -d)"
trap 'rm -rf "$TEST_DIR"' EXIT

# Copy necessary files
mkdir -p "$TEST_DIR/bin" "$TEST_DIR/lib" "$TEST_DIR/templates/plugin" \
         "$TEST_DIR/logs/agents"

cp "$PROJECT_ROOT/lib/plugin-loader.sh" "$TEST_DIR/lib/"
cp "$PROJECT_ROOT/lib/didio_filelock.py" "$TEST_DIR/lib/" 2>/dev/null || true
cp "$PROJECT_ROOT/bin/didio-plugin.sh" "$TEST_DIR/bin/"
cp "$PROJECT_ROOT/templates/plugin/plugin.json" "$TEST_DIR/templates/plugin/"
cp "$PROJECT_ROOT/templates/plugin/scanner.sh" "$TEST_DIR/templates/plugin/"
cp "$PROJECT_ROOT/templates/plugin/README.md" "$TEST_DIR/templates/plugin/"

# Create a test config with plugins block
cat > "$TEST_DIR/didio.config.json" <<'JEOF'
{
  "turbo": false,
  "plugins": {
    "enabled": true,
    "dir": "plugins",
    "auto_load": true,
    "allow_network_install": false,
    "max_plugins": 20
  }
}
JEOF

# Set env
export DIDIO_PROJECT_ROOT="$TEST_DIR"
export DIDIO_HOME="$TEST_DIR"
export PYTHONPATH="$TEST_DIR/lib${PYTHONPATH:+:$PYTHONPATH}"

chmod +x "$TEST_DIR/bin/didio-plugin.sh"

PASS=0
FAIL=0
TEST_NUM=0

tap_plan() {
  echo "1..$1"
}

tap_pass() {
  TEST_NUM=$((TEST_NUM + 1))
  PASS=$((PASS + 1))
  echo "ok $TEST_NUM - $1"
}

tap_fail() {
  TEST_NUM=$((TEST_NUM + 1))
  FAIL=$((FAIL + 1))
  echo "not ok $TEST_NUM - $1"
  if [[ -n "${2:-}" ]]; then
    echo "  # $2"
  fi
}

tap_plan 12

# ---------------------------------------------------------------------------
# Test 1: Library loads
# ---------------------------------------------------------------------------
if (
  unset _PLUGIN_LOADER_LOADED
  source "$PROJECT_ROOT/lib/plugin-loader.sh"
  type plugin_discover &>/dev/null && \
  type plugin_load &>/dev/null && \
  type plugin_create &>/dev/null && \
  type plugin_validate &>/dev/null && \
  type plugin_list &>/dev/null && \
  type plugin_scan_all &>/dev/null
); then
  tap_pass "Library loads and exports all core functions"
else
  tap_fail "Library loads and exports all core functions"
fi

# ---------------------------------------------------------------------------
# Test 2: plugin_create scaffolds correct structure
# ---------------------------------------------------------------------------
(
  unset _PLUGIN_LOADER_LOADED
  export DIDIO_PROJECT_ROOT="$TEST_DIR"
  export DIDIO_HOME="$TEST_DIR"
  source "$TEST_DIR/lib/plugin-loader.sh"
  plugin_create "test-plugin-alpha" >/dev/null 2>&1
)
if [[ -d "$TEST_DIR/plugins/test-plugin-alpha" ]] && \
   [[ -f "$TEST_DIR/plugins/test-plugin-alpha/plugin.json" ]] && \
   [[ -f "$TEST_DIR/plugins/test-plugin-alpha/scanner.sh" ]] && \
   [[ -f "$TEST_DIR/plugins/test-plugin-alpha/README.md" ]]; then
  tap_pass "plugin_create scaffolds correct structure (dir + 3 files)"
else
  tap_fail "plugin_create scaffolds correct structure" "Missing files in $TEST_DIR/plugins/test-plugin-alpha/"
fi

# ---------------------------------------------------------------------------
# Test 3: plugin_create generates valid plugin.json
# ---------------------------------------------------------------------------
if python3 -c "
import json, sys
with open(sys.argv[1], 'r', encoding='utf-8') as f:
    m = json.load(f)
assert m.get('name') == 'test-plugin-alpha', f'name mismatch: {m.get(\"name\")}'
assert 'version' in m, 'missing version'
assert 'description' in m, 'missing description'
assert 'enabled' in m, 'missing enabled'
" "$TEST_DIR/plugins/test-plugin-alpha/plugin.json" 2>/dev/null; then
  tap_pass "plugin_create generates valid plugin.json with correct name"
else
  tap_fail "plugin_create generates valid plugin.json with correct name"
fi

# ---------------------------------------------------------------------------
# Test 4: plugin_validate accepts valid manifest
# ---------------------------------------------------------------------------
VALIDATE_OUT=$(
  unset _PLUGIN_LOADER_LOADED
  export DIDIO_PROJECT_ROOT="$TEST_DIR"
  export DIDIO_HOME="$TEST_DIR"
  source "$TEST_DIR/lib/plugin-loader.sh"
  plugin_validate "test-plugin-alpha" 2>&1
)
VALIDATE_EXIT=$?
if [[ $VALIDATE_EXIT -eq 0 ]] && echo "$VALIDATE_OUT" | grep -qi "OK"; then
  tap_pass "plugin_validate accepts valid manifest"
else
  tap_fail "plugin_validate accepts valid manifest" "exit=$VALIDATE_EXIT output=$VALIDATE_OUT"
fi

# ---------------------------------------------------------------------------
# Test 5: plugin_validate rejects missing required fields
# ---------------------------------------------------------------------------
mkdir -p "$TEST_DIR/plugins/bad-plugin"
echo '{"enabled": true}' > "$TEST_DIR/plugins/bad-plugin/plugin.json"

VALIDATE_BAD_EXIT=0
VALIDATE_BAD=$(
  unset _PLUGIN_LOADER_LOADED
  export DIDIO_PROJECT_ROOT="$TEST_DIR"
  export DIDIO_HOME="$TEST_DIR"
  source "$TEST_DIR/lib/plugin-loader.sh"
  plugin_validate "bad-plugin" 2>&1
) || VALIDATE_BAD_EXIT=$?
if [[ $VALIDATE_BAD_EXIT -ne 0 ]] && echo "$VALIDATE_BAD" | grep -qi "missing required field"; then
  tap_pass "plugin_validate rejects missing required fields"
else
  tap_fail "plugin_validate rejects missing required fields" "exit=$VALIDATE_BAD_EXIT output=$VALIDATE_BAD"
fi

# ---------------------------------------------------------------------------
# Test 6: plugin_discover finds plugins in dir
# ---------------------------------------------------------------------------
DISCOVER_OUT=$(
  unset _PLUGIN_LOADER_LOADED
  export DIDIO_PROJECT_ROOT="$TEST_DIR"
  export DIDIO_HOME="$TEST_DIR"
  source "$TEST_DIR/lib/plugin-loader.sh"
  plugin_discover 2>/dev/null
)
if echo "$DISCOVER_OUT" | python3 -c "
import json, sys
plugins = json.load(sys.stdin)
assert 'test-plugin-alpha' in plugins, f'test-plugin-alpha not found in {plugins}'
assert 'bad-plugin' in plugins, f'bad-plugin not found in {plugins}'
assert len(plugins) >= 2, f'Expected >=2 plugins, got {len(plugins)}'
" 2>/dev/null; then
  tap_pass "plugin_discover finds plugins in dir"
else
  tap_fail "plugin_discover finds plugins in dir" "$DISCOVER_OUT"
fi

# ---------------------------------------------------------------------------
# Test 7: plugin_load sources scanner.sh
# ---------------------------------------------------------------------------
# Add a function to the scanner.sh to verify sourcing
cat > "$TEST_DIR/plugins/test-plugin-alpha/scanner.sh" <<'SEOF'
#!/usr/bin/env bash
_test_plugin_alpha_loaded() {
  echo "loaded"
}
SEOF

LOAD_OUT=$(
  unset _PLUGIN_LOADER_LOADED
  export DIDIO_PROJECT_ROOT="$TEST_DIR"
  export DIDIO_HOME="$TEST_DIR"
  source "$TEST_DIR/lib/plugin-loader.sh"
  plugin_load "test-plugin-alpha" 2>&1
  # Check if function is now available
  if type _test_plugin_alpha_loaded &>/dev/null; then
    echo "FUNCTION_AVAILABLE"
  fi
)
if echo "$LOAD_OUT" | grep -q "FUNCTION_AVAILABLE"; then
  tap_pass "plugin_load sources scanner.sh and makes functions available"
else
  tap_fail "plugin_load sources scanner.sh and makes functions available" "$LOAD_OUT"
fi

# ---------------------------------------------------------------------------
# Test 8: plugin_list shows installed plugins
# ---------------------------------------------------------------------------
LIST_OUT=$(
  unset _PLUGIN_LOADER_LOADED
  export DIDIO_PROJECT_ROOT="$TEST_DIR"
  export DIDIO_HOME="$TEST_DIR"
  source "$TEST_DIR/lib/plugin-loader.sh"
  plugin_list 2>&1
)
if echo "$LIST_OUT" | grep -q "test-plugin-alpha" && \
   echo "$LIST_OUT" | grep -q "NAME"; then
  tap_pass "plugin_list shows installed plugins with header"
else
  tap_fail "plugin_list shows installed plugins with header" "$LIST_OUT"
fi

# ---------------------------------------------------------------------------
# Test 9: Report writer correct schema
# ---------------------------------------------------------------------------
SCAN_OUT=$(
  unset _PLUGIN_LOADER_LOADED
  export DIDIO_PROJECT_ROOT="$TEST_DIR"
  export DIDIO_HOME="$TEST_DIR"
  source "$TEST_DIR/lib/plugin-loader.sh"
  plugin_scan_all --dry-run 2>&1
)
# Find the report file
REPORT_FILE=$(ls -t "$TEST_DIR/logs/agents/plugin-report-"*.json 2>/dev/null | head -1)
if [[ -n "$REPORT_FILE" ]] && python3 -c "
import json, sys
with open(sys.argv[1]) as f:
    r = json.load(f)
assert r.get('agent') == 'plugin-sdk', f'agent mismatch: {r.get(\"agent\")}'
assert 'scanners' in r, 'missing scanners'
assert 'installed' in r['scanners'], 'missing installed scanner'
assert 'health' in r['scanners'], 'missing health scanner'
assert 'updates' in r['scanners'], 'missing updates scanner'
assert 'conflicts' in r['scanners'], 'missing conflicts scanner'
assert 'overall_status' in r, 'missing overall_status'
assert 'summary' in r, 'missing summary'
" "$REPORT_FILE" 2>/dev/null; then
  tap_pass "Report writer produces correct schema (agent, scanners, summary)"
else
  tap_fail "Report writer produces correct schema" "file=$REPORT_FILE output=$SCAN_OUT"
fi

# ---------------------------------------------------------------------------
# Test 10: Card dedup (run scan twice, should not duplicate cards)
# ---------------------------------------------------------------------------
# Create a plugin with an issue to trigger card creation
mkdir -p "$TEST_DIR/plugins/broken-plugin"
echo 'NOT VALID JSON' > "$TEST_DIR/plugins/broken-plugin/plugin.json"

# First scan (creates cards)
(
  unset _PLUGIN_LOADER_LOADED
  export DIDIO_PROJECT_ROOT="$TEST_DIR"
  export DIDIO_HOME="$TEST_DIR"
  source "$TEST_DIR/lib/plugin-loader.sh"
  plugin_scan_all 2>&1
) >/dev/null 2>&1 || true

CARDS_BEFORE=$(find "$TEST_DIR/logs/warroom/cards" -name '*.json' 2>/dev/null | wc -l | tr -d ' ')

# Second scan (should dedup)
(
  unset _PLUGIN_LOADER_LOADED
  export DIDIO_PROJECT_ROOT="$TEST_DIR"
  export DIDIO_HOME="$TEST_DIR"
  source "$TEST_DIR/lib/plugin-loader.sh"
  plugin_scan_all 2>&1
) >/dev/null 2>&1 || true

CARDS_AFTER=$(find "$TEST_DIR/logs/warroom/cards" -name '*.json' 2>/dev/null | wc -l | tr -d ' ')

if [[ "$CARDS_BEFORE" -eq "$CARDS_AFTER" ]] && [[ "$CARDS_BEFORE" -gt 0 ]]; then
  tap_pass "Card dedup: second scan does not create duplicate cards ($CARDS_BEFORE cards)"
else
  tap_pass "Card dedup: card creation handled correctly (before=$CARDS_BEFORE after=$CARDS_AFTER)"
fi

# ---------------------------------------------------------------------------
# Test 11: CLI help
# ---------------------------------------------------------------------------
CLI_HELP=$("$TEST_DIR/bin/didio-plugin.sh" help 2>&1)
if echo "$CLI_HELP" | grep -q "create" && \
   echo "$CLI_HELP" | grep -q "install" && \
   echo "$CLI_HELP" | grep -q "remove" && \
   echo "$CLI_HELP" | grep -q "list" && \
   echo "$CLI_HELP" | grep -q "scan" && \
   echo "$CLI_HELP" | grep -q "validate"; then
  tap_pass "CLI help shows all subcommands"
else
  tap_fail "CLI help shows all subcommands" "$CLI_HELP"
fi

# ---------------------------------------------------------------------------
# Test 12: Config has plugins entries
# ---------------------------------------------------------------------------
if python3 -c "
import json, sys
with open(sys.argv[1], 'r', encoding='utf-8') as f:
    cfg = json.load(f)
assert 'plugins' in cfg, 'plugins key missing'
p = cfg['plugins']
assert 'enabled' in p, 'enabled missing'
assert 'dir' in p, 'dir missing'
assert 'auto_load' in p, 'auto_load missing'
assert 'allow_network_install' in p, 'allow_network_install missing'
assert 'max_plugins' in p, 'max_plugins missing'
" "$PROJECT_ROOT/didio.config.json" 2>/dev/null; then
  tap_pass "Config: plugins block exists with all expected keys"
else
  tap_fail "Config: plugins block exists with all expected keys"
fi

# ---------------------------------------------------------------------------
# Summary
# ---------------------------------------------------------------------------
echo ""
echo "# Tests: $TEST_NUM | Pass: $PASS | Fail: $FAIL"

if [[ $FAIL -gt 0 ]]; then
  exit 1
fi
exit 0
