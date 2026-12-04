#!/usr/bin/env bash
#
# openai-driver.sh -- OpenAI Chat Completions API execution driver.
#
# Wraps curl to OpenAI's /v1/chat/completions endpoint.
# Consumes the driver contract env vars defined in drivers/DRIVER_CONTRACT.md:
# DIDIO_PROMPT, DIDIO_MODEL, DIDIO_FALLBACK, DIDIO_EFFORT, DIDIO_LOG_FILE,
# DIDIO_ROLE, DIDIO_FEATURE, DIDIO_TASK_ID.
#
# Requires: OPENAI_API_KEY env var set with a valid API key.
# If not set, writes an error NDJSON line and exits 1.
#
# Model mapping: DIDIO_MODEL should be an OpenAI model id (e.g. "gpt-4o",
# "gpt-4-turbo", "o1-preview"). If empty, defaults to "gpt-4o".
#
# Known gaps:
#   - DIDIO_FALLBACK is accepted for contract compatibility but unused:
#     OpenAI API has no automatic fallback mechanism.
#   - DIDIO_EFFORT is accepted for contract compatibility but unused:
#     OpenAI does not have a comparable flag (reasoning_effort is model-specific).
#   - Streaming: response is non-streaming (single JSON response). The full
#     response is converted to NDJSON for log compatibility.

set -uo pipefail

# Resolve base URL from config (via config-lib if available) or fall back to default.
OPENAI_BASE_URL="${OPENAI_BASE_URL:-https://api.openai.com/v1}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
_config_lib="$SCRIPT_DIR/../bin/didio-config-lib.sh"
if [[ -f "$_config_lib" ]]; then
  # shellcheck disable=SC1090
  source "$_config_lib"
  _base="$(didio_provider_base_url openai 2>/dev/null || true)"
  [[ -n "$_base" ]] && OPENAI_BASE_URL="$_base"
fi

# Check API key
if [[ -z "${OPENAI_API_KEY:-}" ]]; then
  {
    printf '{"type":"error","provider":"openai","message":"OPENAI_API_KEY not set","role":"%s","feature":"%s","task_id":"%s"}\n' \
      "${DIDIO_ROLE:-}" "${DIDIO_FEATURE:-}" "${DIDIO_TASK_ID:-}"
  } >> "$DIDIO_LOG_FILE" 2>&1
  echo "[openai-driver] OPENAI_API_KEY environment variable not set" >&2
  exit 1
fi

MODEL="${DIDIO_MODEL:-gpt-4o}"

# Build the request JSON. The prompt is read from DIDIO_PROMPT_FILE (or the
# env var as fallback) and written to a temp file for curl -d @file, avoiding
# ARG_MAX limits on the command line.
_prompt_src="${DIDIO_PROMPT_FILE:-}"
_cleanup_prompt=""
if [[ -z "$_prompt_src" || ! -f "$_prompt_src" ]]; then
  _prompt_src="$(mktemp "${TMPDIR:-/tmp}/didio-openai-prompt.XXXXXX")"
  printf '%s' "$DIDIO_PROMPT" > "$_prompt_src"
  _cleanup_prompt="$_prompt_src"
fi

_req_file="$(mktemp "${TMPDIR:-/tmp}/didio-openai-req.XXXXXX")"

python3 -c "
import json, sys
with open(sys.argv[1], 'r', encoding='utf-8') as f:
    prompt = f.read()
model = sys.argv[2]
req = {
    'model': model,
    'messages': [{'role': 'user', 'content': prompt}],
    'temperature': 0.7,
    'max_tokens': 16384
}
with open(sys.argv[3], 'w', encoding='utf-8') as out:
    json.dump(req, out)
" "$_prompt_src" "$MODEL" "$_req_file" 2>/dev/null || {
  printf '{"type":"error","provider":"openai","message":"failed to build request JSON"}\n' >> "$DIDIO_LOG_FILE" 2>&1
  rm -f "$_req_file" "$_cleanup_prompt"
  exit 1
}

export MODEL

set +e
curl -s -w '\n' \
  -X POST "${OPENAI_BASE_URL}/chat/completions" \
  -H "Content-Type: application/json" \
  -H "Authorization: Bearer ${OPENAI_API_KEY}" \
  -d @"$_req_file" \
  > "$DIDIO_LOG_FILE" 2>&1
EXIT_CODE=$?
set -e

rm -f "$_req_file" "$_cleanup_prompt"

# Append a metadata line for log compatibility
{
  printf '{"type":"driver_meta","provider":"openai","model":"%s","role":"%s","feature":"%s","task_id":"%s","exit_code":%d}\n' \
    "$MODEL" "${DIDIO_ROLE:-}" "${DIDIO_FEATURE:-}" "${DIDIO_TASK_ID:-}" "$EXIT_CODE"
} >> "$DIDIO_LOG_FILE" 2>&1

exit $EXIT_CODE
