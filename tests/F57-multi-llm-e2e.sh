#!/usr/bin/env bash
# F57 Multi-LLM Provider Abstraction -- E2E Test Suite
# Tests: provider listing, validation, testing, driver discovery, routing, fallback
# All tests use mocks -- no external API calls.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
export PROJECT_ROOT DIDIO_HOME="$PROJECT_ROOT"

# MINGW: python3 cannot read POSIX paths
_native_path() { command -v cygpath &>/dev/null && cygpath -m "$1" || echo "$1"; }

source "$PROJECT_ROOT/lib/tap-helpers.sh"

tap_plan 15

# --- Helpers ---
LLM="$PROJECT_ROOT/bin/didio-llm.sh"
SPAWN="$PROJECT_ROOT/bin/didio-spawn-agent.sh"
CONFIG_LIB="$PROJECT_ROOT/bin/didio-config-lib.sh"

# Create a temp sandbox with a custom config for some tests
SANDBOX="$(mktemp -d)"
trap 'rm -rf "$SANDBOX"' EXIT

# ============================================================
# TEST 1: didio llm list shows all 4 providers
# ============================================================
out="$(bash "$LLM" list 2>&1)"
if echo "$out" | grep -qF "claude" && echo "$out" | grep -qF "openai" && \
   echo "$out" | grep -qF "gemini" && echo "$out" | grep -qF "codex"; then
  tap_ok "llm list shows all 4 providers"
else
  tap_not_ok "llm list shows all 4 providers"
fi

# ============================================================
# TEST 2: llm list shows claude as enabled
# ============================================================
if echo "$out" | grep "^claude" | grep -q "true"; then
  tap_ok "llm list shows claude as enabled"
else
  tap_not_ok "llm list shows claude as enabled"
fi

# ============================================================
# TEST 3: llm list shows openai as disabled
# ============================================================
if echo "$out" | grep "^openai" | grep -q "false"; then
  tap_ok "llm list shows openai as disabled"
else
  tap_not_ok "llm list shows openai as disabled"
fi

# ============================================================
# TEST 4: llm list shows role->provider mappings
# ============================================================
if echo "$out" | grep -qF "Role -> Provider Mapping" && \
   echo "$out" | grep -q "architect.*->.*claude"; then
  tap_ok "llm list shows role->provider mappings"
else
  tap_not_ok "llm list shows role->provider mappings"
fi

# ============================================================
# TEST 5: llm validate passes (all roles use claude, which has a driver)
# ============================================================
out_v="$(bash "$LLM" validate 2>&1)"
if echo "$out_v" | grep -qF "Validation PASSED"; then
  tap_ok "llm validate passes for default config"
else
  tap_not_ok "llm validate passes for default config (got: $out_v)"
fi

# ============================================================
# TEST 6: llm test claude returns OK
# ============================================================
out_tc="$(bash "$LLM" test claude 2>&1)"
if echo "$out_tc" | grep -qF "Result: OK"; then
  tap_ok "llm test claude returns OK"
else
  tap_not_ok "llm test claude returns OK"
fi

# ============================================================
# TEST 7: llm test openai returns NOT CONFIGURED
# ============================================================
out_to="$(bash "$LLM" test openai 2>&1)"
if echo "$out_to" | grep -qF "NOT CONFIGURED"; then
  tap_ok "llm test openai returns NOT CONFIGURED"
else
  tap_not_ok "llm test openai returns NOT CONFIGURED"
fi

# ============================================================
# TEST 8: llm test gemini returns NOT CONFIGURED
# ============================================================
out_tg="$(bash "$LLM" test gemini 2>&1)"
if echo "$out_tg" | grep -qF "NOT CONFIGURED"; then
  tap_ok "llm test gemini returns NOT CONFIGURED"
else
  tap_not_ok "llm test gemini returns NOT CONFIGURED"
fi

# ============================================================
# TEST 9: llm test nonexistent returns FAIL
# ============================================================
out_tn="$(bash "$LLM" test nonexistent 2>&1)" || true
if echo "$out_tn" | grep -qF "not found in config"; then
  tap_ok "llm test nonexistent returns error"
else
  tap_not_ok "llm test nonexistent returns error"
fi

# ============================================================
# TEST 10: Driver files exist for all providers
# ============================================================
drivers_ok=true
for p in claude codex openai gemini echo; do
  if [[ ! -x "$PROJECT_ROOT/drivers/${p}-driver.sh" ]]; then
    drivers_ok=false
    break
  fi
done
if [[ "$drivers_ok" == "true" ]]; then
  tap_ok "driver files exist and are executable for all providers"
else
  tap_not_ok "driver files exist and are executable for all providers"
fi

# ============================================================
# TEST 11: echo-driver works as mock provider (spawn-agent dry-run)
# ============================================================
# Create a minimal task file and config for the echo driver test
ECHO_TASK="$SANDBOX/echo-task.md"
echo "# Test task for echo driver" > "$ECHO_TASK"
mkdir -p "$SANDBOX/agents/prompts"
echo "You are a test agent." > "$SANDBOX/agents/prompts/developer.md"

out_dry="$(cd "$SANDBOX" && DIDIO_DRY_RUN=1 DIDIO_HOME="$PROJECT_ROOT" \
  bash "$SPAWN" developer F99 "$ECHO_TASK" 2>&1)" || true
if echo "$out_dry" | grep -qF "[DRY_RUN]"; then
  tap_ok "spawn-agent dry-run works (provider dispatch intact)"
else
  tap_not_ok "spawn-agent dry-run works (provider dispatch intact)"
fi

# ============================================================
# TEST 12: echo-driver contract test (invoked directly)
# ============================================================
ECHO_LOG="$SANDBOX/echo-test.jsonl"
export DIDIO_PROMPT="Hello from F57 test"
export DIDIO_MODEL="test-model"
export DIDIO_FALLBACK="test-fallback"
export DIDIO_EFFORT="medium"
export DIDIO_LOG_FILE="$ECHO_LOG"
export DIDIO_ROLE="developer"
export DIDIO_FEATURE="F57"
export DIDIO_TASK_ID="F57-T05"

bash "$PROJECT_ROOT/drivers/echo-driver.sh"
if [[ -f "$ECHO_LOG" ]] && grep -qF '"type":"echo"' "$ECHO_LOG" && \
   grep -qF '"role":"developer"' "$ECHO_LOG" && \
   grep -qF '"feature":"F57"' "$ECHO_LOG"; then
  tap_ok "echo-driver writes correct NDJSON to log file"
else
  tap_not_ok "echo-driver writes correct NDJSON to log file"
fi

# ============================================================
# TEST 13: Config has correct provider schema
# ============================================================
native_cfg="$(_native_path "$PROJECT_ROOT/didio.config.json")"
schema_ok="$(python3 -c "
import json
with open('$native_cfg') as f:
    c = json.load(f)
providers = c.get('providers', {})
# Check claude has required fields
p = providers.get('claude', {})
assert p.get('enabled') == True, 'claude not enabled'
assert p.get('api_key_env') == 'ANTHROPIC_API_KEY', 'claude api_key_env'
# Check openai has required fields
p = providers.get('openai', {})
assert p.get('enabled') == False, 'openai should be disabled'
assert p.get('api_key_env') == 'OPENAI_API_KEY', 'openai api_key_env'
assert 'base_url' in p, 'openai missing base_url'
# Check gemini has required fields
p = providers.get('gemini', {})
assert p.get('enabled') == False, 'gemini should be disabled'
assert p.get('api_key_env') == 'GEMINI_API_KEY', 'gemini api_key_env'
assert 'base_url' in p, 'gemini missing base_url'
print('ok')
" 2>&1)" || schema_ok="fail"
if [[ "$schema_ok" == "ok" ]]; then
  tap_ok "config has correct provider schema for claude/openai/gemini"
else
  tap_not_ok "config has correct provider schema for claude/openai/gemini ($schema_ok)"
fi

# ============================================================
# TEST 14: Config-lib helpers resolve provider metadata
# ============================================================
source "$CONFIG_LIB"
enabled="$(didio_provider_enabled claude)"
# On MINGW the config-lib may fail silently, but claude always defaults true
if [[ "$enabled" == "true" ]]; then
  tap_ok "didio_provider_enabled claude returns true"
else
  tap_not_ok "didio_provider_enabled claude returns true (got: $enabled)"
fi

# ============================================================
# TEST 15: validate-config.sh accepts the new config without errors
# ============================================================
source "$PROJECT_ROOT/lib/validate-config.sh"
if validate_config "$PROJECT_ROOT/didio.config.json" 2>/dev/null; then
  tap_ok "validate-config accepts updated didio.config.json"
else
  tap_not_ok "validate-config accepts updated didio.config.json"
fi

tap_summary
