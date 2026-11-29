#!/usr/bin/env bash
#
# gemini-driver.sh -- Google Gemini API execution driver.
#
# Wraps curl to Google's Generative Language API (generateContent endpoint).
# Consumes the driver contract env vars defined in drivers/DRIVER_CONTRACT.md:
# DIDIO_PROMPT, DIDIO_MODEL, DIDIO_FALLBACK, DIDIO_EFFORT, DIDIO_LOG_FILE,
# DIDIO_ROLE, DIDIO_FEATURE, DIDIO_TASK_ID.
#
# Requires: GEMINI_API_KEY env var set with a valid API key.
# If not set, writes an error NDJSON line and exits 1.
#
# Model mapping: DIDIO_MODEL should be a Gemini model id (e.g.
# "gemini-2.0-flash", "gemini-1.5-pro"). If empty, defaults to
# "gemini-2.0-flash".
#
# Known gaps:
#   - DIDIO_FALLBACK is accepted for contract compatibility but unused:
#     Gemini API has no automatic fallback mechanism.
#   - DIDIO_EFFORT is accepted for contract compatibility but unused:
#     Gemini does not have a comparable flag.
#   - Streaming: response is non-streaming (single JSON response). The full
#     response is converted to NDJSON for log compatibility.

set -uo pipefail

# Resolve base URL from config or fall back to default.
GEMINI_BASE_URL="${GEMINI_BASE_URL:-https://generativelanguage.googleapis.com/v1beta}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
_config_lib="$SCRIPT_DIR/../bin/didio-config-lib.sh"
if [[ -f "$_config_lib" ]]; then
  # shellcheck disable=SC1090
  source "$_config_lib"
  _base="$(didio_provider_base_url gemini 2>/dev/null || true)"
  [[ -n "$_base" ]] && GEMINI_BASE_URL="$_base"
fi

# Check API key
if [[ -z "${GEMINI_API_KEY:-}" ]]; then
  {
    printf '{"type":"error","provider":"gemini","message":"GEMINI_API_KEY not set","role":"%s","feature":"%s","task_id":"%s"}\n' \
      "${DIDIO_ROLE:-}" "${DIDIO_FEATURE:-}" "${DIDIO_TASK_ID:-}"
  } >> "$DIDIO_LOG_FILE" 2>&1
  echo "[gemini-driver] GEMINI_API_KEY environment variable not set" >&2
  exit 1
fi

MODEL="${DIDIO_MODEL:-gemini-2.0-flash}"

# Build the request JSON. Gemini uses a different schema than OpenAI.
# python3 is used for safe JSON encoding of the prompt.
REQUEST_JSON="$(python3 -c "
import json, os
prompt = os.environ.get('DIDIO_PROMPT', '')
req = {
    'contents': [{'parts': [{'text': prompt}]}],
    'generationConfig': {
        'temperature': 0.7,
        'maxOutputTokens': 16384
    }
}
print(json.dumps(req))
" 2>/dev/null)" || {
  printf '{"type":"error","provider":"gemini","message":"failed to build request JSON"}\n' >> "$DIDIO_LOG_FILE" 2>&1
  exit 1
}

export MODEL

# Gemini API uses the model name in the URL path and the API key as a query parameter.
set +e
curl -s -w '\n' \
  -X POST "${GEMINI_BASE_URL}/models/${MODEL}:generateContent?key=${GEMINI_API_KEY}" \
  -H "Content-Type: application/json" \
  -d "$REQUEST_JSON" \
  > "$DIDIO_LOG_FILE" 2>&1
EXIT_CODE=$?
set -e

# Append a metadata line for log compatibility
{
  printf '{"type":"driver_meta","provider":"gemini","model":"%s","role":"%s","feature":"%s","task_id":"%s","exit_code":%d}\n' \
    "$MODEL" "${DIDIO_ROLE:-}" "${DIDIO_FEATURE:-}" "${DIDIO_TASK_ID:-}" "$EXIT_CODE"
} >> "$DIDIO_LOG_FILE" 2>&1

exit $EXIT_CODE
