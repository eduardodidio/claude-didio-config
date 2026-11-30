#!/usr/bin/env bash
# F58-vm-e2e.sh -- E2E tests for External VM Resource Management
#
# Tests the VM management CLI and libraries using localhost loopback mode.
# No real SSH connections needed. Uses a fully isolated sandbox.
#
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

PASS=0
FAIL=0
TOTAL=0

# Portable path for python3 on MINGW
_native_path() {
  command -v cygpath &>/dev/null && cygpath -m "$1" || echo "$1"
}

pass() {
  PASS=$((PASS+1))
  TOTAL=$((TOTAL+1))
  echo "  PASS: $1"
}

fail() {
  FAIL=$((FAIL+1))
  TOTAL=$((TOTAL+1))
  echo "  FAIL: $1"
}

# ---------------------------------------------------------------------------
# Setup: fully isolated sandbox (never modify real config)
# ---------------------------------------------------------------------------

TMPDIR_TEST="$(mktemp -d)"
trap 'rm -rf "$TMPDIR_TEST"' EXIT

# Create a minimal fake project root for testing
SANDBOX="$TMPDIR_TEST/sandbox"
mkdir -p "$SANDBOX/bin" "$SANDBOX/lib" "$SANDBOX/logs/agents"

# Copy only the needed scripts (not the whole project)
cp "$PROJECT_ROOT/bin/didio-config-lib.sh" "$SANDBOX/bin/"
cp "$PROJECT_ROOT/bin/didio-vm.sh" "$SANDBOX/bin/"
cp "$PROJECT_ROOT/lib/vm-manager.sh" "$SANDBOX/lib/"
cp "$PROJECT_ROOT/lib/vm-executor.sh" "$SANDBOX/lib/"

# Create enabled config
python3 -c "
import json, os
c = {
    'vm': {
        'enabled': True,
        'default_user': 'testuser',
        'sync_excludes': ['.git', 'node_modules'],
        'pool': [
            {
                'name': 'test-loopback',
                'host': '127.0.0.1',
                'user': 'testuser',
                'port': 22,
                'capabilities': ['loopback', 'test'],
                'max_agents': 4
            },
            {
                'name': 'test-vm-02',
                'host': '192.168.99.99',
                'user': 'remote',
                'port': 2222,
                'capabilities': ['gpu', 'high-memory'],
                'max_agents': 8
            }
        ]
    }
}
dest = '$(_native_path "$SANDBOX/didio.config.json")'
with open(dest, 'w') as f:
    json.dump(c, f, indent=2)
" 2>/dev/null

# Create disabled config in a separate file
DISABLED_CONFIG="$TMPDIR_TEST/disabled.config.json"
python3 -c "
import json
c = {'vm': {'enabled': False, 'pool': []}}
with open('$(_native_path "$DISABLED_CONFIG")', 'w') as f:
    json.dump(c, f, indent=2)
" 2>/dev/null

# Add some test content to the sandbox so sync has something to copy
echo "test-file-content" > "$SANDBOX/README.md"
mkdir -p "$SANDBOX/.git"
echo "fake-git" > "$SANDBOX/.git/HEAD"

# Point everything at the sandbox
export PROJECT_ROOT="$SANDBOX"
export DIDIO_HOME="$SANDBOX"

# Source config lib from sandbox
source "$SANDBOX/bin/didio-config-lib.sh"
source "$SANDBOX/lib/vm-manager.sh"
source "$SANDBOX/lib/vm-executor.sh"

echo "=== F58 External VM Resource Management — E2E Tests ==="
echo ""

# ---------------------------------------------------------------------------
# Test Group 1: Disabled state
# ---------------------------------------------------------------------------
echo "--- Group 1: Disabled state ---"

# Swap to disabled config
cp "$DISABLED_CONFIG" "$SANDBOX/didio.config.json"

out="$(vm_enabled)"
if [[ "$out" == "false" ]]; then
  pass "vm_enabled returns false when disabled"
else
  fail "vm_enabled should return false, got: $out"
fi

out="$(vm_list)"
if echo "$out" | grep -qi "disabled"; then
  pass "vm_list shows disabled message"
else
  fail "vm_list should show disabled message, got: $out"
fi

out="$(vm_check "anything" 2>&1 || true)"
if echo "$out" | grep -qi "disabled"; then
  pass "vm_check shows disabled message when disabled"
else
  fail "vm_check should show disabled, got: $out"
fi

out="$(vm_exec "anything" "echo hi" 2>&1 || true)"
if echo "$out" | grep -qi "disabled"; then
  pass "vm_exec shows disabled message when disabled"
else
  fail "vm_exec should show disabled, got: $out"
fi

out="$(vm_sync_project "anything" 2>&1 || true)"
if echo "$out" | grep -qi "disabled"; then
  pass "vm_sync_project shows disabled message when disabled"
else
  fail "vm_sync_project should show disabled, got: $out"
fi

# Restore enabled config
python3 -c "
import json
c = {
    'vm': {
        'enabled': True,
        'default_user': 'testuser',
        'sync_excludes': ['.git', 'node_modules'],
        'pool': [
            {'name': 'test-loopback', 'host': '127.0.0.1', 'user': 'testuser', 'port': 22, 'capabilities': ['loopback', 'test'], 'max_agents': 4},
            {'name': 'test-vm-02', 'host': '192.168.99.99', 'user': 'remote', 'port': 2222, 'capabilities': ['gpu', 'high-memory'], 'max_agents': 8}
        ]
    }
}
with open('$(_native_path "$SANDBOX/didio.config.json")', 'w') as f:
    json.dump(c, f, indent=2)
" 2>/dev/null

echo ""

# ---------------------------------------------------------------------------
# Test Group 2: Enabled state — vm_list
# ---------------------------------------------------------------------------
echo "--- Group 2: VM listing ---"

out="$(vm_list)"
if echo "$out" | grep -q "test-loopback"; then
  pass "vm_list shows test-loopback VM"
else
  fail "vm_list should list test-loopback, got: $out"
fi

if echo "$out" | grep -q "test-vm-02"; then
  pass "vm_list shows test-vm-02 VM"
else
  fail "vm_list should list test-vm-02, got: $out"
fi

echo ""

# ---------------------------------------------------------------------------
# Test Group 3: VM field accessors
# ---------------------------------------------------------------------------
echo "--- Group 3: VM field accessors ---"

host="$(vm_get_host "test-loopback")"
if [[ "$host" == "127.0.0.1" ]]; then
  pass "vm_get_host returns correct host"
else
  fail "vm_get_host should return 127.0.0.1, got: $host"
fi

user="$(vm_get_user "test-loopback")"
if [[ "$user" == "testuser" ]]; then
  pass "vm_get_user returns correct user"
else
  fail "vm_get_user should return testuser, got: $user"
fi

port="$(vm_get_port "test-vm-02")"
if [[ "$port" == "2222" ]]; then
  pass "vm_get_port returns correct port"
else
  fail "vm_get_port should return 2222, got: $port"
fi

if vm_is_loopback "test-loopback"; then
  pass "vm_is_loopback detects loopback VM"
else
  fail "vm_is_loopback should return true for test-loopback"
fi

if ! vm_is_loopback "test-vm-02"; then
  pass "vm_is_loopback returns false for remote VM"
else
  fail "vm_is_loopback should return false for test-vm-02"
fi

echo ""

# ---------------------------------------------------------------------------
# Test Group 4: VM check (loopback)
# ---------------------------------------------------------------------------
echo "--- Group 4: VM connectivity ---"

out="$(vm_check "test-loopback")"
if echo "$out" | grep -q "reachable"; then
  pass "vm_check loopback is reachable"
else
  fail "vm_check loopback should be reachable, got: $out"
fi

out="$(vm_check "nonexistent" 2>&1 || true)"
if echo "$out" | grep -q "not found"; then
  pass "vm_check unknown VM returns not found"
else
  fail "vm_check unknown should return not found, got: $out"
fi

echo ""

# ---------------------------------------------------------------------------
# Test Group 5: VM exec (loopback)
# ---------------------------------------------------------------------------
echo "--- Group 5: VM exec ---"

out="$(vm_exec "test-loopback" "echo hello-from-vm")"
if [[ "$out" == "hello-from-vm" ]]; then
  pass "vm_exec loopback executes command"
else
  fail "vm_exec should return 'hello-from-vm', got: $out"
fi

out="$(vm_exec "test-loopback" "pwd")"
if [[ -n "$out" ]]; then
  pass "vm_exec loopback returns pwd output"
else
  fail "vm_exec pwd should return a path"
fi

echo ""

# ---------------------------------------------------------------------------
# Test Group 6: VM copy (loopback)
# ---------------------------------------------------------------------------
echo "--- Group 6: VM copy ---"

TEST_FILE="$TMPDIR_TEST/test-upload.txt"
echo "test-content-12345" > "$TEST_FILE"
COPY_DEST="$TMPDIR_TEST/copy-dest/uploaded.txt"

vm_copy_to "test-loopback" "$TEST_FILE" "$COPY_DEST"
if [[ -f "$COPY_DEST" ]] && grep -q "test-content-12345" "$COPY_DEST"; then
  pass "vm_copy_to loopback copies file"
else
  fail "vm_copy_to should copy file to destination"
fi

DOWNLOAD_DEST="$TMPDIR_TEST/downloaded.txt"
vm_copy_from "test-loopback" "$COPY_DEST" "$DOWNLOAD_DEST"
if [[ -f "$DOWNLOAD_DEST" ]] && grep -q "test-content-12345" "$DOWNLOAD_DEST"; then
  pass "vm_copy_from loopback copies file back"
else
  fail "vm_copy_from should copy file from source"
fi

TEST_DIR="$TMPDIR_TEST/test-dir"
mkdir -p "$TEST_DIR/sub"
echo "file-a" > "$TEST_DIR/a.txt"
echo "file-b" > "$TEST_DIR/sub/b.txt"
DIR_DEST="$TMPDIR_TEST/dir-copy"

vm_copy_to "test-loopback" "$TEST_DIR" "$DIR_DEST"
if [[ -f "$DIR_DEST/a.txt" ]] && [[ -f "$DIR_DEST/sub/b.txt" ]]; then
  pass "vm_copy_to loopback copies directory"
else
  fail "vm_copy_to should copy entire directory"
fi

echo ""

# ---------------------------------------------------------------------------
# Test Group 7: VM allocate
# ---------------------------------------------------------------------------
echo "--- Group 7: VM allocate ---"

vm_name="$(vm_allocate)"
if [[ "$vm_name" == "test-loopback" ]]; then
  pass "vm_allocate returns first VM"
else
  fail "vm_allocate should return test-loopback, got: $vm_name"
fi

vm_name="$(vm_allocate "gpu")"
if [[ "$vm_name" == "test-vm-02" ]]; then
  pass "vm_allocate with capability filter works"
else
  fail "vm_allocate gpu should return test-vm-02, got: $vm_name"
fi

vm_name="$(vm_allocate "nonexistent-cap" || true)"
if [[ -z "$vm_name" ]]; then
  pass "vm_allocate with unknown capability returns empty"
else
  fail "vm_allocate nonexistent should return empty, got: $vm_name"
fi

echo ""

# ---------------------------------------------------------------------------
# Test Group 8: VM sync project (loopback, small sandbox)
# ---------------------------------------------------------------------------
echo "--- Group 8: VM sync project ---"

SYNC_DEST="$TMPDIR_TEST/sync-output"
out="$(vm_sync_project "test-loopback" "$SYNC_DEST")"
if [[ -d "$SYNC_DEST" ]]; then
  pass "vm_sync_project creates sync directory"
else
  fail "vm_sync_project should create sync directory"
fi

if [[ -f "$SYNC_DEST/README.md" ]]; then
  pass "vm_sync_project copies project files"
else
  fail "vm_sync_project should copy README.md"
fi

if [[ ! -d "$SYNC_DEST/.git" ]]; then
  pass "vm_sync_project excludes .git"
else
  fail "vm_sync_project should exclude .git directory"
fi

echo ""

# ---------------------------------------------------------------------------
# Test Group 9: VM collect results (loopback)
# ---------------------------------------------------------------------------
echo "--- Group 9: VM collect results ---"

FAKE_LOG_DIR="$SYNC_DEST/logs/agents"
mkdir -p "$FAKE_LOG_DIR"
echo '{"test":"log"}' > "$FAKE_LOG_DIR/F99-test-agent.jsonl"

vm_collect_results "test-loopback" "F99" "$SYNC_DEST" >/dev/null 2>&1
if [[ -f "$SANDBOX/logs/agents/F99-test-agent.jsonl" ]]; then
  pass "vm_collect_results copies logs back"
else
  fail "vm_collect_results should copy F99 logs back"
fi

echo ""

# ---------------------------------------------------------------------------
# Test Group 10: CLI commands
# ---------------------------------------------------------------------------
echo "--- Group 10: CLI commands ---"

out="$(bash "$SANDBOX/bin/didio-vm.sh" list 2>&1)"
if echo "$out" | grep -q "test-loopback"; then
  pass "didio vm list works via CLI"
else
  fail "didio vm list CLI should show test-loopback, got: $out"
fi

out="$(bash "$SANDBOX/bin/didio-vm.sh" check test-loopback 2>&1)"
if echo "$out" | grep -q "reachable"; then
  pass "didio vm check works via CLI"
else
  fail "didio vm check CLI should show reachable, got: $out"
fi

out="$(bash "$SANDBOX/bin/didio-vm.sh" exec test-loopback "echo cli-test" 2>&1)"
if echo "$out" | grep -q "cli-test"; then
  pass "didio vm exec works via CLI"
else
  fail "didio vm exec CLI should show cli-test, got: $out"
fi

out="$(bash "$SANDBOX/bin/didio-vm.sh" status 2>&1)"
if echo "$out" | grep -q "Total VMs"; then
  pass "didio vm status works via CLI"
else
  fail "didio vm status CLI should show Total VMs, got: $out"
fi

out="$(bash "$SANDBOX/bin/didio-vm.sh" help 2>&1)"
if echo "$out" | grep -q "Usage:"; then
  pass "didio vm help works via CLI"
else
  fail "didio vm help CLI should show Usage, got: $out"
fi

set +e
out="$(bash "$SANDBOX/bin/didio-vm.sh" nonexistent 2>&1)"
exit_code=$?
set -e
if [[ $exit_code -ne 0 ]]; then
  pass "didio vm unknown subcommand exits non-zero"
else
  fail "didio vm unknown should exit non-zero"
fi

echo ""

# ---------------------------------------------------------------------------
# Test Group 11: Disabled CLI
# ---------------------------------------------------------------------------
echo "--- Group 11: Disabled state via CLI ---"

cp "$DISABLED_CONFIG" "$SANDBOX/didio.config.json"

out="$(bash "$SANDBOX/bin/didio-vm.sh" list 2>&1)"
if echo "$out" | grep -qi "disabled"; then
  pass "didio vm list disabled shows message"
else
  fail "didio vm list disabled should show disabled, got: $out"
fi

out="$(bash "$SANDBOX/bin/didio-vm.sh" status 2>&1)"
if echo "$out" | grep -qi "disabled"; then
  pass "didio vm status disabled shows message"
else
  fail "didio vm status disabled should show disabled, got: $out"
fi

echo ""

# ---------------------------------------------------------------------------
# Summary
# ---------------------------------------------------------------------------
echo "=== F58 E2E Results ==="
echo "TAP: $PASS/$TOTAL passed, $FAIL failed"
echo "  FAIL: $FAIL / $TOTAL"
echo ""

if [[ $FAIL -gt 0 ]]; then
  echo "RESULT: FAILED"
  exit 1
else
  echo "RESULT: ALL PASSED"
  exit 0
fi
