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

# Build the request JSON. The prompt is passed as a single user message.
# python3 is used for safe JSON encoding of the prompt (which may contain
# quotes, newlines, and special characters).
REQUEST_JSON="$(python3 -c "
import json, os
prompt = os.environ.get('DIDIO_PROMPT', '')
model = os.environ.get('MODEL', 'gpt-4o')
req = {
    'model': model,
    'messages': [{'role': 'user', 'content': prompt}],
    'temperature': 0.7,
    'max_tokens': 16384
}
print(json.dumps(req))
" 2>/dev/null)" || {
  printf '{"type":"error","provider":"openai","message":"failed to build request JSON"}\n' >> "$DIDIO_LOG_FILE" 2>&1
  exit 1
}

export MODEL

set +e
curl -s -w '\n' \
  -X POST "${OPENAI_BASE_URL}/chat/completions" \
  -H "Content-Type: application/json" \
  -H "Authorization: Bearer ${OPENAI_API_KEY}" \
  -d "$REQUEST_JSON" \
  > "$DIDIO_LOG_FILE" 2>&1
EXIT_CODE=$?
set -e

# Append a metadata line for log compatibility
{
  printf '{"type":"driver_meta","provider":"openai","model":"%s","role":"%s","feature":"%s","task_id":"%s","exit_code":%d}\n' \
    "$MODEL" "${DIDIO_ROLE:-}" "${DIDIO_FEATURE:-}" "${DIDIO_TASK_ID:-}" "$EXIT_CODE"
} >> "$DIDIO_LOG_FILE" 2>&1

exit $EXIT_CODE
