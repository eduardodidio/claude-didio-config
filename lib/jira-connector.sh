#!/usr/bin/env bash
# lib/jira-connector.sh — Jira REST API client functions
#
# This library is sourced by lib/jira-sync.sh and bin/didio-jira.sh.
# All functions are no-ops when Jira integration is disabled.
#
# Dependencies:
#   - curl (for HTTP calls)
#   - python3 (for JSON manipulation)
#   - DIDIO_PROJECT_ROOT must be set before sourcing
#
# Auth: JIRA_API_TOKEN and JIRA_USER_EMAIL env vars (or JIRA_PAT for PAT auth)
#
# Usage:
#   source "$PROJECT_ROOT/lib/jira-connector.sh"

# Guard: only source once
[[ -n "${_JIRA_CONNECTOR_LOADED:-}" ]] && return 0
_JIRA_CONNECTOR_LOADED=1

# -- Resolve lib dir --
_JC_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export PYTHONPATH="${_JC_LIB_DIR}${PYTHONPATH:+:$PYTHONPATH}"

# ---------------------------------------------------------------------------
# Config
# ---------------------------------------------------------------------------

_JC_PROJECT_ROOT="${DIDIO_PROJECT_ROOT:-$PWD}"
_JC_CONFIG_FILE="$_JC_PROJECT_ROOT/didio.config.json"

# Read Jira config field via python3
_jc_config() {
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
" "$_JC_CONFIG_FILE" "$field" "$default" 2>/dev/null
}

# Check if Jira integration is enabled
jira_is_enabled() {
  local enabled
  enabled="$(_jc_config "integrations.jira.enabled" "false")"
  [[ "$enabled" == "true" ]]
}

# Get Jira base URL
_jc_base_url() {
  _jc_config "integrations.jira.base_url" ""
}

# Get Jira project key
_jc_project_key() {
  _jc_config "integrations.jira.project_key" ""
}

# Get issue type
_jc_issue_type() {
  _jc_config "integrations.jira.issue_type" "Task"
}

# Get status mapping (card status -> Jira status)
_jc_status_mapping() {
  _jc_config "integrations.jira.status_mapping" "{}"
}

# Get reverse status mapping (Jira status -> card status)
_jc_reverse_status_mapping() {
  _jc_config "integrations.jira.reverse_status_mapping" "{}"
}

# ---------------------------------------------------------------------------
# Auth headers
# ---------------------------------------------------------------------------

# Build curl auth arguments
# Supports: token (email + API token), pat (Personal Access Token)
_jc_auth_args() {
  local auth_method
  auth_method="$(_jc_config "integrations.jira.auth_method" "token")"

  case "$auth_method" in
    token)
      if [[ -n "${JIRA_USER_EMAIL:-}" && -n "${JIRA_API_TOKEN:-}" ]]; then
        echo "-u ${JIRA_USER_EMAIL}:${JIRA_API_TOKEN}"
      else
        echo ""
      fi
      ;;
    pat)
      if [[ -n "${JIRA_PAT:-}" ]]; then
        echo "-H \"Authorization: Bearer ${JIRA_PAT}\""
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

# jira_create_issue(project_key, summary, description, issue_type)
# Creates a Jira issue. Returns the issue key on stdout.
# Exit code: 0 on success, 1 on failure/disabled
jira_create_issue() {
  local project="${1:-}" summary="${2:-}" description="${3:-}" issue_type="${4:-}"

  if ! jira_is_enabled; then
    echo "[jira] Integration disabled — skipping create_issue" >&2
    return 1
  fi

  local base_url
  base_url="$(_jc_base_url)"
  [[ -z "$base_url" ]] && { echo "[jira] Error: base_url not configured" >&2; return 1; }

  [[ -z "$project" ]] && project="$(_jc_project_key)"
  [[ -z "$project" ]] && { echo "[jira] Error: project_key not configured" >&2; return 1; }

  [[ -z "$issue_type" ]] && issue_type="$(_jc_issue_type)"

  local payload
  payload="$(python3 -c "
import json, sys
print(json.dumps({
    'fields': {
        'project': {'key': sys.argv[1]},
        'summary': sys.argv[2],
        'description': sys.argv[3],
        'issuetype': {'name': sys.argv[4]}
    }
}))
" "$project" "$summary" "$description" "$issue_type")"

  local response
  response="$(curl -s -w "\n%{http_code}" \
    -X POST \
    -H "Content-Type: application/json" \
    ${JIRA_USER_EMAIL:+-u "${JIRA_USER_EMAIL}:${JIRA_API_TOKEN:-}"} \
    ${JIRA_PAT:+-H "Authorization: Bearer ${JIRA_PAT}"} \
    -d "$payload" \
    "${base_url}/rest/api/2/issue" 2>/dev/null)" || {
    echo "[jira] Error: curl failed" >&2
    return 1
  }

  local http_code body
  http_code="$(echo "$response" | tail -1)"
  body="$(echo "$response" | sed '$d')"

  if [[ "$http_code" =~ ^2[0-9][0-9]$ ]]; then
    local key
    key="$(python3 -c "import json,sys; print(json.loads(sys.argv[1]).get('key',''))" "$body" 2>/dev/null)"
    echo "$key"
    return 0
  else
    echo "[jira] Error: HTTP $http_code — $body" >&2
    return 1
  fi
}

# jira_update_issue(key, fields_json)
# Updates fields on an existing Jira issue.
# Exit code: 0 on success, 1 on failure/disabled
jira_update_issue() {
  local key="${1:-}" fields_json="${2:-}"

  if ! jira_is_enabled; then
    echo "[jira] Integration disabled — skipping update_issue" >&2
    return 1
  fi

  local base_url
  base_url="$(_jc_base_url)"
  [[ -z "$base_url" ]] && { echo "[jira] Error: base_url not configured" >&2; return 1; }
  [[ -z "$key" ]] && { echo "[jira] Error: issue key required" >&2; return 1; }

  local payload
  payload="{\"fields\": ${fields_json}}"

  local response
  response="$(curl -s -w "\n%{http_code}" \
    -X PUT \
    -H "Content-Type: application/json" \
    ${JIRA_USER_EMAIL:+-u "${JIRA_USER_EMAIL}:${JIRA_API_TOKEN:-}"} \
    ${JIRA_PAT:+-H "Authorization: Bearer ${JIRA_PAT}"} \
    -d "$payload" \
    "${base_url}/rest/api/2/issue/${key}" 2>/dev/null)" || {
    echo "[jira] Error: curl failed" >&2
    return 1
  }

  local http_code
  http_code="$(echo "$response" | tail -1)"

  if [[ "$http_code" =~ ^2[0-9][0-9]$ ]]; then
    return 0
  else
    local body
    body="$(echo "$response" | sed '$d')"
    echo "[jira] Error: HTTP $http_code — $body" >&2
    return 1
  fi
}

# jira_get_issue(key)
# Fetches issue details. Prints JSON to stdout.
# Exit code: 0 on success, 1 on failure/disabled
jira_get_issue() {
  local key="${1:-}"

  if ! jira_is_enabled; then
    echo "[jira] Integration disabled — skipping get_issue" >&2
    return 1
  fi

  local base_url
  base_url="$(_jc_base_url)"
  [[ -z "$base_url" ]] && { echo "[jira] Error: base_url not configured" >&2; return 1; }
  [[ -z "$key" ]] && { echo "[jira] Error: issue key required" >&2; return 1; }

  local response
  response="$(curl -s -w "\n%{http_code}" \
    -X GET \
    -H "Content-Type: application/json" \
    ${JIRA_USER_EMAIL:+-u "${JIRA_USER_EMAIL}:${JIRA_API_TOKEN:-}"} \
    ${JIRA_PAT:+-H "Authorization: Bearer ${JIRA_PAT}"} \
    "${base_url}/rest/api/2/issue/${key}" 2>/dev/null)" || {
    echo "[jira] Error: curl failed" >&2
    return 1
  }

  local http_code body
  http_code="$(echo "$response" | tail -1)"
  body="$(echo "$response" | sed '$d')"

  if [[ "$http_code" =~ ^2[0-9][0-9]$ ]]; then
    echo "$body"
    return 0
  else
    echo "[jira] Error: HTTP $http_code — $body" >&2
    return 1
  fi
}

# jira_search(jql)
# Runs a JQL search. Prints JSON array of issues to stdout.
# Exit code: 0 on success, 1 on failure/disabled
jira_search() {
  local jql="${1:-}"

  if ! jira_is_enabled; then
    echo "[jira] Integration disabled — skipping search" >&2
    return 1
  fi

  local base_url
  base_url="$(_jc_base_url)"
  [[ -z "$base_url" ]] && { echo "[jira] Error: base_url not configured" >&2; return 1; }

  local encoded_jql
  encoded_jql="$(python3 -c "import urllib.parse,sys; print(urllib.parse.quote(sys.argv[1]))" "$jql" 2>/dev/null)"

  local response
  response="$(curl -s -w "\n%{http_code}" \
    -X GET \
    -H "Content-Type: application/json" \
    ${JIRA_USER_EMAIL:+-u "${JIRA_USER_EMAIL}:${JIRA_API_TOKEN:-}"} \
    ${JIRA_PAT:+-H "Authorization: Bearer ${JIRA_PAT}"} \
    "${base_url}/rest/api/2/search?jql=${encoded_jql}&maxResults=50" 2>/dev/null)" || {
    echo "[jira] Error: curl failed" >&2
    return 1
  }

  local http_code body
  http_code="$(echo "$response" | tail -1)"
  body="$(echo "$response" | sed '$d')"

  if [[ "$http_code" =~ ^2[0-9][0-9]$ ]]; then
    echo "$body"
    return 0
  else
    echo "[jira] Error: HTTP $http_code — $body" >&2
    return 1
  fi
}

# jira_transition(key, transition_id)
# Moves an issue to a new status via transition.
# Exit code: 0 on success, 1 on failure/disabled
jira_transition() {
  local key="${1:-}" transition_id="${2:-}"

  if ! jira_is_enabled; then
    echo "[jira] Integration disabled — skipping transition" >&2
    return 1
  fi

  local base_url
  base_url="$(_jc_base_url)"
  [[ -z "$base_url" ]] && { echo "[jira] Error: base_url not configured" >&2; return 1; }
  [[ -z "$key" ]] && { echo "[jira] Error: issue key required" >&2; return 1; }
  [[ -z "$transition_id" ]] && { echo "[jira] Error: transition_id required" >&2; return 1; }

  local payload="{\"transition\": {\"id\": \"${transition_id}\"}}"

  local response
  response="$(curl -s -w "\n%{http_code}" \
    -X POST \
    -H "Content-Type: application/json" \
    ${JIRA_USER_EMAIL:+-u "${JIRA_USER_EMAIL}:${JIRA_API_TOKEN:-}"} \
    ${JIRA_PAT:+-H "Authorization: Bearer ${JIRA_PAT}"} \
    -d "$payload" \
    "${base_url}/rest/api/2/issue/${key}/transitions" 2>/dev/null)" || {
    echo "[jira] Error: curl failed" >&2
    return 1
  }

  local http_code
  http_code="$(echo "$response" | tail -1)"

  if [[ "$http_code" =~ ^2[0-9][0-9]$ ]]; then
    return 0
  else
    local body
    body="$(echo "$response" | sed '$d')"
    echo "[jira] Error: HTTP $http_code — $body" >&2
    return 1
  fi
}

# jira_config_summary()
# Prints a human-readable summary of the Jira config (for `didio jira status`).
jira_config_summary() {
  local enabled base_url project_key auth_method
  enabled="$(_jc_config "integrations.jira.enabled" "false")"
  base_url="$(_jc_config "integrations.jira.base_url" "(not set)")"
  project_key="$(_jc_config "integrations.jira.project_key" "(not set)")"
  auth_method="$(_jc_config "integrations.jira.auth_method" "token")"

  echo "Jira Integration Status"
  echo "======================="
  echo "  Enabled:      $enabled"
  echo "  Base URL:     ${base_url:-(not set)}"
  echo "  Project Key:  ${project_key:-(not set)}"
  echo "  Auth Method:  $auth_method"

  if [[ "$enabled" == "true" ]]; then
    if [[ -n "${JIRA_USER_EMAIL:-}" || -n "${JIRA_PAT:-}" ]]; then
      echo "  Credentials:  configured (env vars set)"
    else
      echo "  Credentials:  MISSING (set JIRA_USER_EMAIL+JIRA_API_TOKEN or JIRA_PAT)"
    fi
  else
    echo ""
    echo "  Integration is DISABLED. To enable:"
    echo "    1. Set integrations.jira.enabled=true in didio.config.json"
    echo "    2. Configure base_url and project_key"
    echo "    3. Set JIRA_USER_EMAIL and JIRA_API_TOKEN env vars"
  fi
}
