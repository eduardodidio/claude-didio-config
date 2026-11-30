#!/usr/bin/env bash
# lib/confluence-connector.sh — Confluence REST API client functions
#
# This library is sourced by lib/confluence-sync.sh and bin/didio-confluence.sh.
# All functions are no-ops when Confluence integration is disabled.
#
# Dependencies:
#   - curl (for HTTP calls)
#   - python3 (for JSON manipulation)
#   - DIDIO_PROJECT_ROOT must be set before sourcing
#
# Auth: CONFLUENCE_API_TOKEN and CONFLUENCE_USER_EMAIL env vars
#       (or CONFLUENCE_PAT for PAT auth)
#
# Usage:
#   source "$PROJECT_ROOT/lib/confluence-connector.sh"

# Guard: only source once
[[ -n "${_CONFLUENCE_CONNECTOR_LOADED:-}" ]] && return 0
_CONFLUENCE_CONNECTOR_LOADED=1

# -- Resolve lib dir --
_CC_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export PYTHONPATH="${_CC_LIB_DIR}${PYTHONPATH:+:$PYTHONPATH}"

# ---------------------------------------------------------------------------
# Config
# ---------------------------------------------------------------------------

_CC_PROJECT_ROOT="${DIDIO_PROJECT_ROOT:-$PWD}"
_CC_CONFIG_FILE="$_CC_PROJECT_ROOT/didio.config.json"

# Read Confluence config field via python3
_cc_config() {
  local field="$1" default="${2:-}"
  python3 -c "
import json, sys
try:
    with open(sys.argv[1], 'r', encoding='utf-8') as f:
        cfg = json.load(f)
    val = cfg
    for key in sys.argv[2].split('.'):
        val = val.get(key, {}) if isinstance(val, dict) else {}
    if val == {} or val is None:
        print(sys.argv[3])
    else:
        print(val if isinstance(val, str) else json.dumps(val))
except Exception:
    print(sys.argv[3])
" "$_CC_CONFIG_FILE" "$field" "$default" 2>/dev/null
}

# Check if Confluence integration is enabled
confluence_is_enabled() {
  local enabled
  enabled="$(_cc_config "integrations.confluence.enabled" "false")"
  [[ "$enabled" == "true" ]]
}

# Get Confluence base URL
_cc_base_url() {
  _cc_config "integrations.confluence.base_url" ""
}

# Get Confluence space key
_cc_space_key() {
  _cc_config "integrations.confluence.space_key" ""
}

# Get parent page ID
_cc_parent_page_id() {
  _cc_config "integrations.confluence.parent_page_id" ""
}

# Get page prefix
_cc_page_prefix() {
  _cc_config "integrations.confluence.page_prefix" "didio-"
}

# Get sync dirs
_cc_sync_dirs() {
  _cc_config "integrations.confluence.sync_dirs" '["docs/adr", "docs/prd"]'
}

# ---------------------------------------------------------------------------
# Auth headers
# ---------------------------------------------------------------------------

# Build curl auth arguments
# Supports: token (email + API token), pat (Personal Access Token)
_cc_auth_args() {
  local auth_method
  auth_method="$(_cc_config "integrations.confluence.auth_method" "token")"

  case "$auth_method" in
    token)
      if [[ -n "${CONFLUENCE_USER_EMAIL:-}" && -n "${CONFLUENCE_API_TOKEN:-}" ]]; then
        echo "-u ${CONFLUENCE_USER_EMAIL}:${CONFLUENCE_API_TOKEN}"
      else
        echo ""
      fi
      ;;
    pat)
      if [[ -n "${CONFLUENCE_PAT:-}" ]]; then
        echo "-H \"Authorization: Bearer ${CONFLUENCE_PAT}\""
      else
        echo ""
      fi
      ;;
    *)
      echo ""
      ;;
  esac
}

# ---------------------------------------------------------------------------
# API Functions
# ---------------------------------------------------------------------------

# confluence_get_page(title)
# Fetches a page by title. Prints JSON to stdout.
# Exit code: 0 on success, 1 on failure/disabled
confluence_get_page() {
  local title="${1:-}"

  if ! confluence_is_enabled; then
    echo "[confluence] Integration disabled — skipping get_page" >&2
    # Return mock response when disabled
    echo '{"results": [], "size": 0}'
    return 0
  fi

  local base_url space_key
  base_url="$(_cc_base_url)"
  space_key="$(_cc_space_key)"
  [[ -z "$base_url" ]] && { echo "[confluence] Error: base_url not configured" >&2; return 1; }
  [[ -z "$title" ]] && { echo "[confluence] Error: title required" >&2; return 1; }

  local encoded_title
  encoded_title="$(python3 -c "import urllib.parse,sys; print(urllib.parse.quote(sys.argv[1]))" "$title" 2>/dev/null)"

  local url="${base_url}/wiki/rest/api/content?title=${encoded_title}&spaceKey=${space_key}&expand=version,body.storage"

  local response
  response="$(curl -s -w "\n%{http_code}" \
    -X GET \
    -H "Content-Type: application/json" \
    ${CONFLUENCE_USER_EMAIL:+-u "${CONFLUENCE_USER_EMAIL}:${CONFLUENCE_API_TOKEN:-}"} \
    ${CONFLUENCE_PAT:+-H "Authorization: Bearer ${CONFLUENCE_PAT}"} \
    "$url" 2>/dev/null)" || {
    echo "[confluence] Error: curl failed" >&2
    return 1
  }

  local http_code body
  http_code="$(echo "$response" | tail -1)"
  body="$(echo "$response" | sed '$d')"

  if [[ "$http_code" =~ ^2[0-9][0-9]$ ]]; then
    echo "$body"
    return 0
  else
    echo "[confluence] Error: HTTP $http_code — $body" >&2
    return 1
  fi
}

# confluence_create_page(title, body, parent_id)
# Creates a new Confluence page. Prints JSON response to stdout.
# Exit code: 0 on success, 1 on failure/disabled
confluence_create_page() {
  local title="${1:-}" body="${2:-}" parent_id="${3:-}"

  if ! confluence_is_enabled; then
    echo "[confluence] Integration disabled — skipping create_page" >&2
    # Return mock response when disabled
    local mock_id="mock-$(date +%s)"
    echo "{\"id\": \"${mock_id}\", \"title\": \"${title}\", \"version\": {\"number\": 1}, \"status\": \"current\"}"
    return 0
  fi

  local base_url space_key
  base_url="$(_cc_base_url)"
  space_key="$(_cc_space_key)"
  [[ -z "$base_url" ]] && { echo "[confluence] Error: base_url not configured" >&2; return 1; }
  [[ -z "$title" ]] && { echo "[confluence] Error: title required" >&2; return 1; }

  [[ -z "$parent_id" ]] && parent_id="$(_cc_parent_page_id)"

  local payload
  payload="$(python3 -c "
import json, sys
page = {
    'type': 'page',
    'title': sys.argv[1],
    'space': {'key': sys.argv[2]},
    'body': {
        'storage': {
            'value': sys.argv[3],
            'representation': 'storage'
        }
    }
}
if sys.argv[4]:
    page['ancestors'] = [{'id': sys.argv[4]}]
print(json.dumps(page))
" "$title" "$space_key" "$body" "$parent_id")"

  local response
  response="$(curl -s -w "\n%{http_code}" \
    -X POST \
    -H "Content-Type: application/json" \
    ${CONFLUENCE_USER_EMAIL:+-u "${CONFLUENCE_USER_EMAIL}:${CONFLUENCE_API_TOKEN:-}"} \
    ${CONFLUENCE_PAT:+-H "Authorization: Bearer ${CONFLUENCE_PAT}"} \
    -d "$payload" \
    "${base_url}/wiki/rest/api/content" 2>/dev/null)" || {
    echo "[confluence] Error: curl failed" >&2
    return 1
  }

  local http_code resp_body
  http_code="$(echo "$response" | tail -1)"
  resp_body="$(echo "$response" | sed '$d')"

  if [[ "$http_code" =~ ^2[0-9][0-9]$ ]]; then
    echo "$resp_body"
    return 0
  else
    echo "[confluence] Error: HTTP $http_code — $resp_body" >&2
    return 1
  fi
}

# confluence_update_page(page_id, title, body, version)
# Updates an existing Confluence page. Prints JSON response to stdout.
# Exit code: 0 on success, 1 on failure/disabled
confluence_update_page() {
  local page_id="${1:-}" title="${2:-}" body="${3:-}" version="${4:-1}"

  if ! confluence_is_enabled; then
    echo "[confluence] Integration disabled — skipping update_page" >&2
    # Return mock response when disabled
    local new_ver=$((version + 1))
    echo "{\"id\": \"${page_id}\", \"title\": \"${title}\", \"version\": {\"number\": ${new_ver}}, \"status\": \"current\"}"
    return 0
  fi

  local base_url
  base_url="$(_cc_base_url)"
  [[ -z "$base_url" ]] && { echo "[confluence] Error: base_url not configured" >&2; return 1; }
  [[ -z "$page_id" ]] && { echo "[confluence] Error: page_id required" >&2; return 1; }

  local new_version=$((version + 1))

  local payload
  payload="$(python3 -c "
import json, sys
page = {
    'type': 'page',
    'title': sys.argv[1],
    'body': {
        'storage': {
            'value': sys.argv[2],
            'representation': 'storage'
        }
    },
    'version': {
        'number': int(sys.argv[3])
    }
}
print(json.dumps(page))
" "$title" "$body" "$new_version")"

  local response
  response="$(curl -s -w "\n%{http_code}" \
    -X PUT \
    -H "Content-Type: application/json" \
    ${CONFLUENCE_USER_EMAIL:+-u "${CONFLUENCE_USER_EMAIL}:${CONFLUENCE_API_TOKEN:-}"} \
    ${CONFLUENCE_PAT:+-H "Authorization: Bearer ${CONFLUENCE_PAT}"} \
    -d "$payload" \
    "${base_url}/wiki/rest/api/content/${page_id}" 2>/dev/null)" || {
    echo "[confluence] Error: curl failed" >&2
    return 1
  }

  local http_code resp_body
  http_code="$(echo "$response" | tail -1)"
  resp_body="$(echo "$response" | sed '$d')"

  if [[ "$http_code" =~ ^2[0-9][0-9]$ ]]; then
    echo "$resp_body"
    return 0
  else
    echo "[confluence] Error: HTTP $http_code — $resp_body" >&2
    return 1
  fi
}

# confluence_list_pages(space_key)
# Lists all pages in a Confluence space. Prints JSON to stdout.
# Exit code: 0 on success, 1 on failure/disabled
confluence_list_pages() {
  local space="${1:-}"

  if ! confluence_is_enabled; then
    echo "[confluence] Integration disabled — skipping list_pages" >&2
    # Return mock response when disabled
    echo '{"results": [], "size": 0}'
    return 0
  fi

  local base_url
  base_url="$(_cc_base_url)"
  [[ -z "$base_url" ]] && { echo "[confluence] Error: base_url not configured" >&2; return 1; }
  [[ -z "$space" ]] && space="$(_cc_space_key)"
  [[ -z "$space" ]] && { echo "[confluence] Error: space_key not configured" >&2; return 1; }

  local response
  response="$(curl -s -w "\n%{http_code}" \
    -X GET \
    -H "Content-Type: application/json" \
    ${CONFLUENCE_USER_EMAIL:+-u "${CONFLUENCE_USER_EMAIL}:${CONFLUENCE_API_TOKEN:-}"} \
    ${CONFLUENCE_PAT:+-H "Authorization: Bearer ${CONFLUENCE_PAT}"} \
    "${base_url}/wiki/rest/api/content?spaceKey=${space}&limit=100&expand=version" 2>/dev/null)" || {
    echo "[confluence] Error: curl failed" >&2
    return 1
  }

  local http_code body
  http_code="$(echo "$response" | tail -1)"
  body="$(echo "$response" | sed '$d')"

  if [[ "$http_code" =~ ^2[0-9][0-9]$ ]]; then
    echo "$body"
    return 0
  else
    echo "[confluence] Error: HTTP $http_code — $body" >&2
    return 1
  fi
}

# confluence_config_summary()
# Prints a human-readable summary of the Confluence config.
confluence_config_summary() {
  local enabled base_url space_key auth_method parent_page_id page_prefix
  enabled="$(_cc_config "integrations.confluence.enabled" "false")"
  base_url="$(_cc_config "integrations.confluence.base_url" "(not set)")"
  space_key="$(_cc_config "integrations.confluence.space_key" "(not set)")"
  auth_method="$(_cc_config "integrations.confluence.auth_method" "token")"
  parent_page_id="$(_cc_config "integrations.confluence.parent_page_id" "(not set)")"
  page_prefix="$(_cc_config "integrations.confluence.page_prefix" "didio-")"

  echo "Confluence Integration Status"
  echo "============================="
  echo "  Enabled:        $enabled"
  echo "  Base URL:       ${base_url:-(not set)}"
  echo "  Space Key:      ${space_key:-(not set)}"
  echo "  Auth Method:    $auth_method"
  echo "  Parent Page ID: ${parent_page_id:-(not set)}"
  echo "  Page Prefix:    $page_prefix"

  if [[ "$enabled" == "true" ]]; then
    if [[ -n "${CONFLUENCE_USER_EMAIL:-}" || -n "${CONFLUENCE_PAT:-}" ]]; then
      echo "  Credentials:    configured (env vars set)"
    else
      echo "  Credentials:    MISSING (set CONFLUENCE_USER_EMAIL+CONFLUENCE_API_TOKEN or CONFLUENCE_PAT)"
    fi
  else
    echo ""
    echo "  Integration is DISABLED. To enable:"
    echo "    1. Set integrations.confluence.enabled=true in didio.config.json"
    echo "    2. Configure base_url and space_key"
    echo "    3. Set CONFLUENCE_USER_EMAIL and CONFLUENCE_API_TOKEN env vars"
  fi
}
