#!/usr/bin/env bash
#
# codex-driver.sh — Codex CLI execution driver.
#
# Runs `codex exec` headless, consuming the driver contract env vars defined
# in drivers/DRIVER_CONTRACT.md (F01-T02): DIDIO_PROMPT, DIDIO_MODEL,
# DIDIO_FALLBACK, DIDIO_EFFORT, DIDIO_LOG_FILE, DIDIO_ROLE, DIDIO_FEATURE,
# DIDIO_TASK_ID.
#
# Equivalence map (see _brief/01-execution-provider-abstraction.md):
#   --json  ~ Claude --output-format stream-json --verbose
#   --yolo  ~ Claude --dangerously-skip-permissions (bypass approvals+sandbox)
#   --model ~ Claude --model
#
# Known gaps:
#   - DIDIO_FALLBACK is accepted for contract compatibility but unused:
#     Codex has no --fallback-model equivalent (single-model, no automatic
#     fallback).
#   - DIDIO_EFFORT is accepted for contract compatibility but unused: effort
#     is model/config-dependent in Codex, not a CLI flag.
#
# Event schema note: Codex's --json NDJSON event shapes differ from Claude's
# stream-json events; the normalizer (F01-T11) is responsible for mapping
# both into a common schema.
#
# The prompt is passed via stdin (not as a positional arg) because prompts
# may be large/multiline.

set -uo pipefail

# Read prompt from temp file to avoid ARG_MAX limits on MINGW/Windows.
_prompt_src=""
_cleanup_prompt=""
if [[ -n "${DIDIO_PROMPT_FILE:-}" && -f "$DIDIO_PROMPT_FILE" ]]; then
  _prompt_src="$DIDIO_PROMPT_FILE"
else
  _prompt_src="$(mktemp "${TMPDIR:-/tmp}/didio-codex-prompt.XXXXXX")"
  printf '%s' "$DIDIO_PROMPT" > "$_prompt_src"
  _cleanup_prompt="$_prompt_src"
fi

set +e
codex exec \
  --json \
  --yolo \
  ${DIDIO_MODEL:+--model "$DIDIO_MODEL"} \
  - < "$_prompt_src" \
  > "$DIDIO_LOG_FILE" 2>&1
EXIT_CODE=$?
set -e

[[ -n "$_cleanup_prompt" ]] && rm -f "$_cleanup_prompt"

exit $EXIT_CODE
