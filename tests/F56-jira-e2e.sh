#!/usr/bin/env bash
# tests/F56-jira-e2e.sh — E2E tests for the Jira connector (F56)
#
# Spins up a mock Jira server, then exercises all didio jira commands.
# Uses a temporary project root to avoid touching real data.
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
  echo "  PASS: $1"
}

_fail() {
  FAIL=$((FAIL + 1))
  TOTAL=$((TOTAL + 1))
  echo "  FAIL: $1"
}

# ---------------------------------------------------------------------------
# Setup: temporary sandbox
# ---------------------------------------------------------------------------

SANDBOX="$(mktemp -d)"
SANDBOX_NATIVE="$(_native_path "$SANDBOX")"
MOCK_PORT=18083
MOCK_PID=""

cleanup() {
  if [[ -n "${MOCK_PID:-}" ]]; then
    kill "$MOCK_PID" 2>/dev/null || true
    wait "$MOCK_PID" 2>/dev/null || true
  fi
  rm -rf "$SANDBOX" 2>/dev/null || true
}
trap cleanup EXIT

# Create sandbox structure
mkdir -p "$SANDBOX/logs/warroom/cards"
mkdir -p "$SANDBOX/lib"

# Copy libs to sandbox
cp "$PROJECT_ROOT/lib/jira-connector.sh" "$SANDBOX/lib/"
cp "$PROJECT_ROOT/lib/jira-sync.sh" "$SANDBOX/lib/"
cp "$PROJECT_ROOT/lib/didio_filelock.py" "$SANDBOX/lib/"
cp "$PROJECT_ROOT/lib/didio_schema.py" "$SANDBOX/lib/"

# Create a config with Jira disabled
cat > "$SANDBOX/didio.config.json" <<'CONF'
{
  "integrations": {
    "jira": {
      "enabled": false,
      "base_url": "",
      "project_key": "TEST",
      "auth_method": "token",
      "issue_type": "Task",
      "status_mapping": {
        "incoming": "To Do",
        "triaging": "In Analysis",
        "promoted": "Ready",
        "deferred": "Backlog",
        "archived": "Done"
      },
      "reverse_status_mapping": {
        "To Do": "incoming",
        "In Analysis": "triaging",
        "Ready": "promoted",
        "Backlog": "deferred",
        "Done": "archived"
      },
      "custom_field_warroom_id": "customfield_10100"
    }
  }
}
CONF

# Create a test card
cat > "$SANDBOX/logs/warroom/cards/WR-TEST-001.json" <<'CARD'
{
  "card_id": "WR-TEST-001",
  "title": "Test card for Jira sync",
  "body": "This is a test card body for E2E testing",
  "source": "operator",
  "created_at": "2026-11-29T10:00:00Z",
  "updated_at": null,
  "status": "incoming",
  "priority_suggestion": "medium",
  "overlord_assessment": null,
  "promoted_to": null,
  "tags": ["test"],
  "source_agent": null,
  "source_feature": null,
  "jira_key": null
}
CARD

cat > "$SANDBOX/logs/warroom/cards/WR-TEST-002.json" <<'CARD'
{
  "card_id": "WR-TEST-002",
  "title": "Pre-linked card",
  "body": "Card already linked to Jira",
  "source": "operator",
  "created_at": "2026-11-29T10:00:00Z",
  "updated_at": null,
  "status": "promoted",
  "priority_suggestion": "high",
  "overlord_assessment": null,
  "promoted_to": null,
  "tags": ["test", "jira"],
  "source_agent": null,
  "source_feature": null,
  "jira_key": null
}
CARD

export DIDIO_PROJECT_ROOT="$SANDBOX_NATIVE"
export PYTHONPATH="$(_native_path "$SANDBOX/lib")${PYTHONPATH:+:$PYTHONPATH}"

echo "============================================"
echo "F56 Jira Connector E2E Tests"
echo "============================================"
echo "Sandbox:    $SANDBOX"
echo "Mock port:  $MOCK_PORT"
echo ""

# ---------------------------------------------------------------------------
# Test Group 1: Disabled mode (no-ops)
# ---------------------------------------------------------------------------

echo "--- Test Group 1: Disabled mode ---"

# T1.1: didio jira status when disabled
output="$(bash "$PROJECT_ROOT/bin/didio-jira.sh" status 2>&1)" || true
if echo "$output" | grep -q "DISABLED"; then
  _pass "T1.1 - status shows DISABLED when integration off"
else
  _fail "T1.1 - status should show DISABLED (got: $output)"
fi

# T1.2: didio jira push when disabled
output="$(bash "$PROJECT_ROOT/bin/didio-jira.sh" push WR-TEST-001 2>&1)" || true
if echo "$output" | grep -qi "disabled"; then
  _pass "T1.2 - push is no-op when disabled"
else
  _fail "T1.2 - push should report disabled (got: $output)"
fi

# T1.3: didio jira pull when disabled
output="$(bash "$PROJECT_ROOT/bin/didio-jira.sh" pull TEST-1 2>&1)" || true
if echo "$output" | grep -qi "disabled"; then
  _pass "T1.3 - pull is no-op when disabled"
else
  _fail "T1.3 - pull should report disabled (got: $output)"
fi

# T1.4: didio jira sync when disabled
output="$(bash "$PROJECT_ROOT/bin/didio-jira.sh" sync 2>&1)" || true
if echo "$output" | grep -qi "disabled"; then
  _pass "T1.4 - sync is no-op when disabled"
else
  _fail "T1.4 - sync should report disabled (got: $output)"
fi

# T1.5: didio jira help
output="$(bash "$PROJECT_ROOT/bin/didio-jira.sh" help 2>&1)" || true
if echo "$output" | grep -q "USAGE"; then
  _pass "T1.5 - help shows usage"
else
  _fail "T1.5 - help should show USAGE (got: $output)"
fi

# ---------------------------------------------------------------------------
# Test Group 2: Link (works even when disabled since it's local-only)
# ---------------------------------------------------------------------------

echo ""
echo "--- Test Group 2: Link operations ---"

# T2.1: Link card to Jira key
output="$(bash "$PROJECT_ROOT/bin/didio-jira.sh" link WR-TEST-001 TEST-999 2>&1)" || true
if echo "$output" | grep -q "Linked"; then
  _pass "T2.1 - link card to Jira key"
else
  _fail "T2.1 - link should report success (got: $output)"
fi

# T2.2: Verify jira_key was written to card
jira_key="$(python3 -c "
import json
with open('$SANDBOX_NATIVE/logs/warroom/cards/WR-TEST-001.json') as f:
    d = json.load(f)
print(d.get('jira_key', ''))
")"
if [[ "$jira_key" == "TEST-999" ]]; then
  _pass "T2.2 - jira_key stored in card JSON"
else
  _fail "T2.2 - jira_key should be TEST-999 (got: $jira_key)"
fi

# T2.3: Link with invalid card_id
output="$(bash "$PROJECT_ROOT/bin/didio-jira.sh" link WR-NONEXIST TEST-1 2>&1)" || true
if echo "$output" | grep -qi "not found\|error"; then
  _pass "T2.3 - link rejects invalid card_id"
else
  _fail "T2.3 - link should reject invalid card (got: $output)"
fi

# T2.4: Link missing args
output="$(bash "$PROJECT_ROOT/bin/didio-jira.sh" link 2>&1)" || true
if echo "$output" | grep -qi "usage"; then
  _pass "T2.4 - link shows usage on missing args"
else
  _fail "T2.4 - link should show usage (got: $output)"
fi

# ---------------------------------------------------------------------------
# Test Group 3: Enabled mode with mock server
# ---------------------------------------------------------------------------

echo ""
echo "--- Test Group 3: Enabled mode with mock Jira server ---"

# Start mock Jira server
python3 "$PROJECT_ROOT/tests/F56-mock-jira-server.py" --port "$MOCK_PORT" &
MOCK_PID=$!

# Wait for server to start
for i in $(seq 1 20); do
  if curl -s "http://127.0.0.1:${MOCK_PORT}/rest/api/2/search?jql=test" >/dev/null 2>&1; then
    break
  fi
  sleep 0.2
done

# Enable Jira in config with mock server URL
python3 -c "
import json
with open('$SANDBOX_NATIVE/didio.config.json', 'r') as f:
    cfg = json.load(f)
cfg['integrations']['jira']['enabled'] = True
cfg['integrations']['jira']['base_url'] = 'http://127.0.0.1:${MOCK_PORT}'
cfg['integrations']['jira']['project_key'] = 'TEST'
with open('$SANDBOX_NATIVE/didio.config.json', 'w') as f:
    json.dump(cfg, f, indent=2)
"

# Reset WR-TEST-001 jira_key for push test
python3 -c "
import json
with open('$SANDBOX_NATIVE/logs/warroom/cards/WR-TEST-001.json', 'r') as f:
    d = json.load(f)
d['jira_key'] = None
with open('$SANDBOX_NATIVE/logs/warroom/cards/WR-TEST-001.json', 'w') as f:
    json.dump(d, f, indent=2)
"

# T3.1: Status shows enabled
output="$(bash "$PROJECT_ROOT/bin/didio-jira.sh" status 2>&1)" || true
if echo "$output" | grep -q "true"; then
  _pass "T3.1 - status shows enabled: true"
else
  _fail "T3.1 - status should show enabled (got: $output)"
fi

# T3.2: Push card creates Jira issue
output="$(bash "$PROJECT_ROOT/bin/didio-jira.sh" push WR-TEST-001 2>&1)" || true
if echo "$output" | grep -q "Created.*TEST-"; then
  _pass "T3.2 - push creates Jira issue"
else
  _fail "T3.2 - push should create issue (got: $output)"
fi

# T3.3: Verify card now has jira_key
jira_key="$(python3 -c "
import json
with open('$SANDBOX_NATIVE/logs/warroom/cards/WR-TEST-001.json') as f:
    d = json.load(f)
print(d.get('jira_key', ''))
")"
if [[ "$jira_key" =~ ^TEST-[0-9]+$ ]]; then
  _pass "T3.3 - card has jira_key after push ($jira_key)"
else
  _fail "T3.3 - card should have jira_key (got: $jira_key)"
fi

# T3.4: Push again updates (no new issue created)
output="$(bash "$PROJECT_ROOT/bin/didio-jira.sh" push WR-TEST-001 2>&1)" || true
if echo "$output" | grep -q "Updated"; then
  _pass "T3.4 - re-push updates existing issue"
else
  _fail "T3.4 - re-push should update (got: $output)"
fi

# T3.5: Pull creates a new card from mock issue
# First, create an issue on the mock server directly
issue_key="$(curl -s -X POST -H "Content-Type: application/json" \
  -d '{"fields":{"summary":"Issue from Jira","description":"Test pull","project":{"key":"TEST"},"issuetype":{"name":"Task"}}}' \
  "http://127.0.0.1:${MOCK_PORT}/rest/api/2/issue" | python3 -c "import json,sys; print(json.load(sys.stdin).get('key',''))")"

output="$(bash "$PROJECT_ROOT/bin/didio-jira.sh" pull "$issue_key" 2>&1)" || true
if echo "$output" | grep -q "Created card.*linked to"; then
  _pass "T3.5 - pull creates War Room card from Jira issue ($issue_key)"
else
  _fail "T3.5 - pull should create card (got: $output)"
fi

# T3.6: Verify pulled card exists and has jira_key
found=false
for card_file in "$SANDBOX/logs/warroom/cards"/WR-*.json; do
  [[ -f "$card_file" ]] || continue
  linked="$(python3 -c "
import json
with open('$(_native_path "$card_file")') as f:
    d = json.load(f)
print(d.get('jira_key', ''))
")"
  if [[ "$linked" == "$issue_key" ]]; then
    found=true
    break
  fi
done
if [[ "$found" == "true" ]]; then
  _pass "T3.6 - pulled card has correct jira_key"
else
  _fail "T3.6 - should find card linked to $issue_key"
fi

# T3.7: Pull again updates existing card (idempotent)
output="$(bash "$PROJECT_ROOT/bin/didio-jira.sh" pull "$issue_key" 2>&1)" || true
if echo "$output" | grep -q "Updating card\|Updated card"; then
  _pass "T3.7 - re-pull updates existing card (idempotent)"
else
  _fail "T3.7 - re-pull should update (got: $output)"
fi

# T3.8: Sync runs both phases
output="$(bash "$PROJECT_ROOT/bin/didio-jira.sh" sync 2>&1)" || true
if echo "$output" | grep -q "Sync complete"; then
  _pass "T3.8 - sync completes both phases"
else
  _fail "T3.8 - sync should complete (got: $output)"
fi

# T3.9: Sync status shows linked count
output="$(bash "$PROJECT_ROOT/bin/didio-jira.sh" status 2>&1)" || true
if echo "$output" | grep -q "Linked to Jira:"; then
  _pass "T3.9 - status shows linked card count"
else
  _fail "T3.9 - status should show linked count (got: $output)"
fi

# T3.10: Unknown subcommand shows error
output="$(bash "$PROJECT_ROOT/bin/didio-jira.sh" foobar 2>&1)" || true
if echo "$output" | grep -q "unknown subcommand"; then
  _pass "T3.10 - unknown subcommand rejected"
else
  _fail "T3.10 - should reject unknown subcommand (got: $output)"
fi

# ---------------------------------------------------------------------------
# Summary
# ---------------------------------------------------------------------------

echo ""
echo "============================================"
echo "Results: $PASS passed, $FAIL failed (total: $TOTAL)"
echo "============================================"

if [[ $FAIL -gt 0 ]]; then
  exit 1
fi
exit 0
