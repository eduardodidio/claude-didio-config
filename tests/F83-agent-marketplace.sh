#!/usr/bin/env bash
# tests/F83-agent-marketplace.sh -- E2E tests for Agent Marketplace (F83)
# TAP output format
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

# Create isolated test environment
TEST_DIR="$(mktemp -d)"
trap 'rm -rf "$TEST_DIR"' EXIT

# Set up test directory structure
mkdir -p "$TEST_DIR/bin" "$TEST_DIR/lib" "$TEST_DIR/logs/agents" \
         "$TEST_DIR/logs/warroom/cards" "$TEST_DIR/plugins"

cp "$PROJECT_ROOT/lib/marketplace.sh" "$TEST_DIR/lib/"
cp "$PROJECT_ROOT/bin/didio-marketplace.sh" "$TEST_DIR/bin/"
chmod +x "$TEST_DIR/bin/didio-marketplace.sh"

# Create test config
cat > "$TEST_DIR/didio.config.json" <<'JEOF'
{
  "turbo": false,
  "marketplace": {
    "enabled": false,
    "registry_path": "",
    "auto_update_registry": false,
    "min_quality_score": 3.0,
    "allow_publish": true
  }
}
JEOF

# Create a test registry in test dir (not real ~/.didio)
TEST_REGISTRY="$TEST_DIR/test-marketplace-registry.json"
cat > "$TEST_REGISTRY" <<'JEOF'
{
  "plugins": {},
  "last_updated": ""
}
JEOF

# Create a sample plugin directory
mkdir -p "$TEST_DIR/sample-plugin/tests"
cat > "$TEST_DIR/sample-plugin/plugin.json" <<'JEOF'
{
  "name": "sample-scanner",
  "version": "1.2.0",
  "description": "A sample security scanner plugin for testing",
  "author": "test-team",
  "tags": ["security", "scanning", "test"]
}
JEOF
echo "# Sample Scanner" > "$TEST_DIR/sample-plugin/README.md"
echo "echo test" > "$TEST_DIR/sample-plugin/tests/test.sh"

# Create a second plugin (for browse/search variety)
mkdir -p "$TEST_DIR/analytics-plugin"
cat > "$TEST_DIR/analytics-plugin/plugin.json" <<'JEOF'
{
  "name": "analytics-agent",
  "version": "0.9.0",
  "description": "Analytics and reporting agent",
  "author": "data-team",
  "tags": ["analytics", "reporting"]
}
JEOF

# Set env -- override registry path via monkey-patching
export DIDIO_PROJECT_ROOT="$TEST_DIR"
export DIDIO_HOME="$TEST_DIR"
export PYTHONPATH="$TEST_DIR/lib${PYTHONPATH:+:$PYTHONPATH}"

# Override mkt_registry_path to use test registry
_ORIG_MKT_LOADED=""
_source_lib() {
  unset _MKT_LOADED
  source "$TEST_DIR/lib/marketplace.sh"
  # Override registry path function to point to test registry
  mkt_registry_path() { echo "$TEST_REGISTRY"; }
}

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
  unset _MKT_LOADED
  source "$PROJECT_ROOT/lib/marketplace.sh"
  type mkt_browse &>/dev/null && \
  type mkt_publish &>/dev/null && \
  type mkt_install &>/dev/null && \
  type mkt_rate &>/dev/null && \
  type mkt_search &>/dev/null && \
  type mkt_info &>/dev/null && \
  type mkt_scan_all &>/dev/null
); then
  tap_pass "Library loads and exports all core functions"
else
  tap_fail "Library loads and exports all core functions"
fi

# ---------------------------------------------------------------------------
# Test 2: mkt_publish adds plugin to registry
# ---------------------------------------------------------------------------
PUB_OUT=$(
  _source_lib
  mkt_publish "$TEST_DIR/sample-plugin" 2>&1
)
if echo "$PUB_OUT" | grep -q "Published sample-scanner" && \
   python3 -c "
import json, sys
with open(sys.argv[1]) as f:
    r = json.load(f)
assert 'sample-scanner' in r['plugins'], 'plugin not in registry'
p = r['plugins']['sample-scanner']
assert p['version'] == '1.2.0', 'wrong version'
assert p['author'] == 'test-team', 'wrong author'
assert 'security' in p['tags'], 'missing tag'
" "$TEST_REGISTRY" 2>/dev/null; then
  tap_pass "mkt_publish adds plugin to registry with correct metadata"
else
  tap_fail "mkt_publish adds plugin to registry" "$PUB_OUT"
fi

# Publish the second plugin too
(
  _source_lib
  mkt_publish "$TEST_DIR/analytics-plugin" 2>&1
) >/dev/null

# ---------------------------------------------------------------------------
# Test 3: mkt_browse lists registry entries
# ---------------------------------------------------------------------------
BROWSE_OUT=$(
  _source_lib
  mkt_browse 2>&1
)
if echo "$BROWSE_OUT" | grep -q "sample-scanner" && \
   echo "$BROWSE_OUT" | grep -q "analytics-agent"; then
  tap_pass "mkt_browse lists all registry entries"
else
  tap_fail "mkt_browse lists all registry entries" "$BROWSE_OUT"
fi

# ---------------------------------------------------------------------------
# Test 4: mkt_search finds by name
# ---------------------------------------------------------------------------
SEARCH_OUT=$(
  _source_lib
  mkt_search "sample" 2>&1
)
if echo "$SEARCH_OUT" | grep -q "sample-scanner" && \
   ! echo "$SEARCH_OUT" | grep -q "analytics-agent"; then
  tap_pass "mkt_search finds plugin by name"
else
  tap_fail "mkt_search finds plugin by name" "$SEARCH_OUT"
fi

# ---------------------------------------------------------------------------
# Test 5: mkt_search finds by tag
# ---------------------------------------------------------------------------
SEARCH_TAG_OUT=$(
  _source_lib
  mkt_search "analytics" 2>&1
)
if echo "$SEARCH_TAG_OUT" | grep -q "analytics-agent"; then
  tap_pass "mkt_search finds plugin by tag"
else
  tap_fail "mkt_search finds plugin by tag" "$SEARCH_TAG_OUT"
fi

# ---------------------------------------------------------------------------
# Test 6: mkt_rate updates avg rating
# ---------------------------------------------------------------------------
RATE_OUT=$(
  _source_lib
  mkt_rate "sample-scanner" 5 2>&1
  mkt_rate "sample-scanner" 4 2>&1
)
if python3 -c "
import json, sys
with open(sys.argv[1]) as f:
    r = json.load(f)
p = r['plugins']['sample-scanner']
assert p['ratings'] == [5, 4], f'unexpected ratings: {p[\"ratings\"]}'
assert p['avg_rating'] == 4.5, f'unexpected avg: {p[\"avg_rating\"]}'
" "$TEST_REGISTRY" 2>/dev/null; then
  tap_pass "mkt_rate updates ratings and avg correctly"
else
  tap_fail "mkt_rate updates ratings and avg correctly"
fi

# ---------------------------------------------------------------------------
# Test 7: mkt_install copies plugin to plugins dir
# ---------------------------------------------------------------------------
INSTALL_OUT=$(
  _source_lib
  mkt_install "sample-scanner" 2>&1
)
if [[ -d "$TEST_DIR/plugins/sample-scanner" ]] && \
   [[ -f "$TEST_DIR/plugins/sample-scanner/plugin.json" ]] && \
   python3 -c "
import json, sys
with open(sys.argv[1]) as f:
    r = json.load(f)
assert r['plugins']['sample-scanner']['install_count'] >= 1, 'install count not incremented'
" "$TEST_REGISTRY" 2>/dev/null; then
  tap_pass "mkt_install copies plugin and increments install count"
else
  tap_fail "mkt_install copies plugin and increments install count" "$INSTALL_OUT"
fi

# ---------------------------------------------------------------------------
# Test 8: Registry scanner reports stats
# ---------------------------------------------------------------------------
SCAN_REG_OUT=$(
  _source_lib
  _mkt_scan_registry
  echo "$_MKT_REGISTRY_STATUS"
  echo "$_MKT_REGISTRY_FINDINGS"
)
if echo "$SCAN_REG_OUT" | grep -q "ok" && \
   echo "$SCAN_REG_OUT" | grep -q "registry_stats"; then
  tap_pass "Registry scanner reports stats correctly"
else
  tap_fail "Registry scanner reports stats correctly" "$SCAN_REG_OUT"
fi

# ---------------------------------------------------------------------------
# Test 9: Installed scanner detects outdated
# ---------------------------------------------------------------------------
# Update registry version to simulate outdated local plugin
python3 -c "
import json, sys
with open(sys.argv[1], 'r') as f:
    r = json.load(f)
r['plugins']['sample-scanner']['version'] = '2.0.0'
with open(sys.argv[1], 'w') as f:
    json.dump(r, f, indent=2)
" "$TEST_REGISTRY"

SCAN_INST_OUT=$(
  _source_lib
  _mkt_scan_installed
  echo "$_MKT_INSTALLED_STATUS"
  echo "$_MKT_INSTALLED_FINDINGS"
)
if echo "$SCAN_INST_OUT" | grep -q "warning" && \
   echo "$SCAN_INST_OUT" | grep -q "outdated_plugin"; then
  tap_pass "Installed scanner detects outdated plugins"
else
  tap_fail "Installed scanner detects outdated plugins" "$SCAN_INST_OUT"
fi

# Reset version back
python3 -c "
import json, sys
with open(sys.argv[1], 'r') as f:
    r = json.load(f)
r['plugins']['sample-scanner']['version'] = '1.2.0'
with open(sys.argv[1], 'w') as f:
    json.dump(r, f, indent=2)
" "$TEST_REGISTRY"

# ---------------------------------------------------------------------------
# Test 10: Report writer correct schema
# ---------------------------------------------------------------------------
REPORT_OUT=$(
  _source_lib
  _mkt_scan_registry
  _mkt_scan_installed
  _mkt_scan_quality
  _mkt_scan_adoption
  mkt_generate_report 2>&1
)
REPORT_FILE="$(echo "$REPORT_OUT" | tail -1)"
if [[ -f "$REPORT_FILE" ]] && python3 -c "
import json, sys
with open(sys.argv[1]) as f:
    r = json.load(f)
assert r['type'] == 'marketplace_report', 'wrong type'
assert 'generated_at' in r, 'missing generated_at'
assert 'overall_status' in r, 'missing overall_status'
assert 'scanners' in r, 'missing scanners'
scanners = r['scanners']
for key in ('registry', 'installed', 'quality', 'adoption'):
    assert key in scanners, f'missing scanner: {key}'
    assert 'status' in scanners[key], f'missing status in {key}'
    assert 'findings' in scanners[key], f'missing findings in {key}'
" "$REPORT_FILE" 2>/dev/null; then
  tap_pass "Report writer produces correct schema"
else
  tap_fail "Report writer produces correct schema" "$REPORT_OUT"
fi

# ---------------------------------------------------------------------------
# Test 11: CLI help
# ---------------------------------------------------------------------------
CLI_HELP_OUT=$(
  "$TEST_DIR/bin/didio-marketplace.sh" "help" 2>&1
)
if echo "$CLI_HELP_OUT" | grep -q "SUBCOMMANDS" && \
   echo "$CLI_HELP_OUT" | grep -q "browse" && \
   echo "$CLI_HELP_OUT" | grep -q "publish" && \
   echo "$CLI_HELP_OUT" | grep -q "install" && \
   echo "$CLI_HELP_OUT" | grep -q "rate" && \
   echo "$CLI_HELP_OUT" | grep -q "search" && \
   echo "$CLI_HELP_OUT" | grep -q "info" && \
   echo "$CLI_HELP_OUT" | grep -q "scan"; then
  tap_pass "CLI help text shows all subcommands"
else
  tap_fail "CLI help text shows all subcommands" "$CLI_HELP_OUT"
fi

# ---------------------------------------------------------------------------
# Test 12: Config has marketplace entries
# ---------------------------------------------------------------------------
if python3 -c "
import json, sys
with open(sys.argv[1], 'r', encoding='utf-8') as f:
    cfg = json.load(f)
assert 'marketplace' in cfg, 'marketplace key missing'
m = cfg['marketplace']
assert 'enabled' in m, 'enabled missing'
assert 'registry_path' in m, 'registry_path missing'
assert 'min_quality_score' in m, 'min_quality_score missing'
assert 'allow_publish' in m, 'allow_publish missing'
assert 'auto_update_registry' in m, 'auto_update_registry missing'
" "$PROJECT_ROOT/didio.config.json" 2>/dev/null; then
  tap_pass "Config: marketplace block exists in didio.config.json"
else
  tap_fail "Config: marketplace block exists in didio.config.json"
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
