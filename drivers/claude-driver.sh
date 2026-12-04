#!/usr/bin/env bash
#
# claude-driver.sh — Claude Code execution driver.
#
# Reproduces today's `claude -p` invocation verbatim (see
# tasks/features/F01-multi-model-providers/_brief/01-execution-provider-abstraction.md,
# "Current invocation"). Consumes the driver contract env vars defined in
# drivers/DRIVER_CONTRACT.md (F01-T02): DIDIO_PROMPT, DIDIO_MODEL,
# DIDIO_FALLBACK, DIDIO_EFFORT, DIDIO_LOG_FILE, DIDIO_ROLE, DIDIO_FEATURE,
# DIDIO_TASK_ID.
#
# AC3 fidelity: this reproduces the CURRENT didio-spawn-agent.sh invocation
# byte-for-byte, which DOES pass --effort (when DIDIO_EFFORT is set) and
# --allowedTools. (The F01 plan was written against an older snapshot that
# lacked these flags; preserving today's real behavior is what AC3 requires.)

set -uo pipefail

# Allow spawning claude CLI from within a Claude Code session. The env var
# CLAUDECODE is set by the parent session and triggers a "nested session"
# guard. Unsetting it is safe here because the driver runs in its own process
# with an isolated prompt — no shared runtime resources.
unset CLAUDECODE 2>/dev/null || true

# Read the prompt from a temp file (DIDIO_PROMPT_FILE) to avoid ARG_MAX
# limits on the command line (~24 KB on MINGW/Windows). The prompt is piped
# via stdin so it never touches the argument list.
_prompt_src=""
_cleanup_prompt=""
if [[ -n "${DIDIO_PROMPT_FILE:-}" && -f "$DIDIO_PROMPT_FILE" ]]; then
  _prompt_src="$DIDIO_PROMPT_FILE"
else
  # Fallback: write env var to a temp file
  _prompt_src="$(mktemp "${TMPDIR:-/tmp}/didio-claude-prompt.XXXXXX")"
  printf '%s' "$DIDIO_PROMPT" > "$_prompt_src"
  _cleanup_prompt="$_prompt_src"
fi

set +e
cat "$_prompt_src" | claude \
  -p \
  --output-format stream-json \
  --verbose \
  ${DIDIO_MODEL:+--model "$DIDIO_MODEL"} \
  ${DIDIO_FALLBACK:+--fallback-model "$DIDIO_FALLBACK"} \
  ${DIDIO_EFFORT:+--effort "$DIDIO_EFFORT"} \
  --dangerously-skip-permissions \
  --allowedTools "Edit Write MultiEdit Read Bash Glob Grep" \
  > "$DIDIO_LOG_FILE" 2>&1
EXIT_CODE=$?
set -e

[[ -n "$_cleanup_prompt" ]] && rm -f "$_cleanup_prompt"

exit $EXIT_CODE
