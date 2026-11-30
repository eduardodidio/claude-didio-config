#!/usr/bin/env bash
# tests/F61-confluence-e2e.sh — E2E tests for the Confluence connector (F61)
#
# Exercises all didio confluence commands using a temporary sandbox
# with Confluence integration disabled (mock mode).
#
# Exit code: 0 if all tests pass, 1 otherwise.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

# -- Native path helper for MINGW --
_native_path() {
  command -v cygpath &>/dev/null && cygpath -m "$1" || echo "$1"
}

PASS=0
FAIL=0
TOTAL=0

_pass() {
  PASS=$((PASS + 1))
  TOTAL=$((TOTAL + 1))
  echo "ok $TOTAL - $1"
}

_fail() {
  FAIL=$((FAIL + 1))
  TOTAL=$((TOTAL + 1))
  echo "not ok $TOTAL - $1"
}

# ---------------------------------------------------------------------------
# Setup: temporary sandbox
# ---------------------------------------------------------------------------

SANDBOX="$(mktemp -d)"
SANDBOX_NATIVE="$(_native_path "$SANDBOX")"

cleanup() {
  rm -rf "$SANDBOX" 2>/dev/null || true
}
trap cleanup EXIT

# Create sandbox structure
mkdir -p "$SANDBOX/docs/adr"
mkdir -p "$SANDBOX/docs/prd"
mkdir -p "$SANDBOX/lib"

# Copy libs to sandbox
cp "$PROJECT_ROOT/lib/confluence-connector.sh" "$SANDBOX/lib/"
cp "$PROJECT_ROOT/lib/confluence-sync.sh" "$SANDBOX/lib/"

# Create a test ADR doc
cat > "$SANDBOX/docs/adr/0001-test-architecture.md" <<'DOC'
# ADR-0001: Test Architecture Decision

## Status
Accepted

## Context
This is a test ADR for E2E testing of the Confluence connector.

## Decision
We will use this test document to validate bidirectional sync.

## Consequences
Tests will pass.
DOC

# Create a test PRD doc
cat > "$SANDBOX/docs/prd/test-feature.md" <<'DOC'
# PRD: Test Feature

## Overview
A test product requirements document.

## Requirements
- Requirement 1
- Requirement 2
DOC

# Create a config with Confluence disabled
cat > "$SANDBOX/didio.config.json" <<'CONF'
{
  "integrations": {
    "confluence": {
      "enabled": false,
      "base_url": "",
      "space_key": "TEST",
      "auth_method": "token",
      "parent_page_id": "",
      "sync_dirs": ["docs/adr", "docs/prd"],
      "sync_interval_minutes": 15,
      "page_prefix": "didio-"
    }
  }
}
CONF

export DIDIO_PROJECT_ROOT="$SANDBOX_NATIVE"
export PYTHONPATH="$(_native_path "$SANDBOX/lib")${PYTHONPATH:+:$PYTHONPATH}"

echo "1..15"
echo "# F61 Confluence Connector E2E Tests"
echo "# Sandbox: $SANDBOX"
echo ""

# ---------------------------------------------------------------------------
# Test Group 1: File existence and structure
# ---------------------------------------------------------------------------

echo "# --- Test Group 1: File existence and structure ---"

# T1: Config block exists
if python3 -c "
import json
with open('$SANDBOX_NATIVE/didio.config.json') as f:
    cfg = json.load(f)
assert 'confluence' in cfg.get('integrations', {})
" 2>/dev/null; then
  _pass "Config: integrations.confluence block exists"
else
  _fail "Config: integrations.confluence block missing"
fi

# T2: Connector lib exists and sources
if [[ -f "$PROJECT_ROOT/lib/confluence-connector.sh" ]]; then
  (
    export DIDIO_PROJECT_ROOT="$SANDBOX_NATIVE"
    source "$SANDBOX/lib/confluence-connector.sh" 2>/dev/null
  ) && _pass "Connector lib: lib/confluence-connector.sh exists and sources" \
    || _fail "Connector lib: lib/confluence-connector.sh failed to source"
else
  _fail "Connector lib: lib/confluence-connector.sh does not exist"
fi

# T3: Sync lib exists and sources
if [[ -f "$PROJECT_ROOT/lib/confluence-sync.sh" ]]; then
  (
    export DIDIO_PROJECT_ROOT="$SANDBOX_NATIVE"
    source "$SANDBOX/lib/confluence-connector.sh" 2>/dev/null
    source "$SANDBOX/lib/confluence-sync.sh" 2>/dev/null
  ) && _pass "Sync lib: lib/confluence-sync.sh exists and sources" \
    || _fail "Sync lib: lib/confluence-sync.sh failed to source"
else
  _fail "Sync lib: lib/confluence-sync.sh does not exist"
fi

# T4: CLI script exists
if [[ -f "$PROJECT_ROOT/bin/didio-confluence.sh" ]]; then
  _pass "CLI script: bin/didio-confluence.sh exists"
else
  _fail "CLI script: bin/didio-confluence.sh does not exist"
fi

# T5: CLI dispatch entry in bin/didio
if grep -q "confluence" "$PROJECT_ROOT/bin/didio" 2>/dev/null; then
  _pass "CLI dispatch: confluence entry exists in bin/didio"
else
  _fail "CLI dispatch: confluence entry missing from bin/didio"
fi

# ---------------------------------------------------------------------------
# Test Group 2: Disabled mode
# ---------------------------------------------------------------------------

echo ""
echo "# --- Test Group 2: Disabled mode ---"

# T6: Status when disabled shows DISABLED
output="$(bash "$PROJECT_ROOT/bin/didio-confluence.sh" status 2>&1)" || true
if echo "$output" | grep -q "DISABLED"; then
  _pass "Status when disabled: shows DISABLED message"
else
  _fail "Status when disabled: should show DISABLED (got: $output)"
fi

# T7: Push when disabled shows disabled
output="$(bash "$PROJECT_ROOT/bin/didio-confluence.sh" push docs/adr/0001-test-architecture.md 2>&1)" || true
if echo "$output" | grep -qi "disabled"; then
  _pass "Push when disabled: shows disabled message"
else
  _fail "Push when disabled: should show disabled (got: $output)"
fi

# T8: Pull when disabled shows disabled
output="$(bash "$PROJECT_ROOT/bin/didio-confluence.sh" pull 12345 2>&1)" || true
if echo "$output" | grep -qi "disabled"; then
  _pass "Pull when disabled: shows disabled message"
else
  _fail "Pull when disabled: should show disabled (got: $output)"
fi

# T9: Sync when disabled shows disabled
output="$(bash "$PROJECT_ROOT/bin/didio-confluence.sh" sync 2>&1)" || true
if echo "$output" | grep -qi "disabled"; then
  _pass "Sync when disabled: shows disabled message"
else
  _fail "Sync when disabled: should show disabled (got: $output)"
fi

# ---------------------------------------------------------------------------
# Test Group 3: Mock mode and functional tests
# ---------------------------------------------------------------------------

echo ""
echo "# --- Test Group 3: Mock mode and functional tests ---"

# T10: Connector returns synthetic JSON when disabled
output="$(
  export DIDIO_PROJECT_ROOT="$SANDBOX_NATIVE"
  source "$SANDBOX/lib/confluence-connector.sh"
  confluence_get_page "test-page" 2>/dev/null
)"
if echo "$output" | python3 -c "import json,sys; d=json.load(sys.stdin); assert 'results' in d" 2>/dev/null; then
  _pass "Mock mode: connector returns synthetic JSON (get_page)"
else
  _fail "Mock mode: connector should return synthetic JSON (got: $output)"
fi

# T11: Sync status counts linked/unlinked docs
output="$(bash "$PROJECT_ROOT/bin/didio-confluence.sh" status 2>&1)" || true
if echo "$output" | grep -q "Local docs:"; then
  _pass "Sync status: counts linked/unlinked docs"
else
  _fail "Sync status: should count docs (got: $output)"
fi

# T12: Link command creates .confluence-meta.json sidecar
output="$(bash "$PROJECT_ROOT/bin/didio-confluence.sh" link docs/adr/0001-test-architecture.md 99999 2>&1)" || true
if [[ -f "$SANDBOX/docs/adr/0001-test-architecture.confluence-meta.json" ]]; then
  # Verify content
  page_id="$(python3 -c "
import json
with open('$SANDBOX_NATIVE/docs/adr/0001-test-architecture.confluence-meta.json') as f:
    d = json.load(f)
print(d.get('page_id', ''))
")"
  if [[ "$page_id" == "99999" ]]; then
    _pass "Link command: creates .confluence-meta.json sidecar with correct page_id"
  else
    _fail "Link command: sidecar page_id should be 99999 (got: $page_id)"
  fi
else
  _fail "Link command: .confluence-meta.json sidecar not created (output: $output)"
fi

# T13: Config summary displays correctly
output="$(
  export DIDIO_PROJECT_ROOT="$SANDBOX_NATIVE"
  source "$SANDBOX/lib/confluence-connector.sh"
  confluence_config_summary
)" || true
if echo "$output" | grep -q "Confluence Integration Status"; then
  _pass "Config summary: displays correctly"
else
  _fail "Config summary: should display title (got: $output)"
fi

# T14: Help text shows usage
output="$(bash "$PROJECT_ROOT/bin/didio-confluence.sh" help 2>&1)" || true
if echo "$output" | grep -q "USAGE"; then
  _pass "Help text: shows USAGE"
else
  _fail "Help text: should show USAGE (got: $output)"
fi

# T15: Unknown subcommand shows error
output="$(bash "$PROJECT_ROOT/bin/didio-confluence.sh" foobar 2>&1)" || true
if echo "$output" | grep -q "unknown subcommand"; then
  _pass "Unknown subcommand: rejected with error"
else
  _fail "Unknown subcommand: should reject (got: $output)"
fi

# ---------------------------------------------------------------------------
# Summary
# ---------------------------------------------------------------------------

echo ""
echo "# Results: $PASS passed, $FAIL failed (total: $TOTAL)"

if [[ $FAIL -gt 0 ]]; then
  exit 1
fi
exit 0
