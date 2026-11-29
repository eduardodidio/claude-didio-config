#!/usr/bin/env bash
# lib/jira-sync.sh — Bidirectional sync logic between War Room cards and Jira issues
#
# This library is sourced by bin/didio-jira.sh.
# Requires lib/jira-connector.sh to be sourced first.
#
# Dependencies:
#   - python3 (for JSON manipulation)
#   - DIDIO_PROJECT_ROOT must be set before sourcing
#
# Usage:
#   source "$PROJECT_ROOT/lib/jira-connector.sh"
#   source "$PROJECT_ROOT/lib/jira-sync.sh"

# Guard: only source once
[[ -n "${_JIRA_SYNC_LOADED:-}" ]] && return 0
_JIRA_SYNC_LOADED=1

# -- Resolve lib dir --
_JS_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export PYTHONPATH="${_JS_LIB_DIR}${PYTHONPATH:+:$PYTHONPATH}"

# ---------------------------------------------------------------------------
# Config
# ---------------------------------------------------------------------------

_JS_PROJECT_ROOT="${DIDIO_PROJECT_ROOT:-$PWD}"
_JS_CARDS_DIR="$_JS_PROJECT_ROOT/logs/warroom/cards"

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

_js_now_iso() {
  date -u +"%Y-%m-%dT%H:%M:%SZ"
}

# Read a field from a card JSON file
_js_card_field() {
  local file="$1" field="$2"
  python3 -c "
import json, sys
with open(sys.argv[1], 'r', encoding='utf-8') as f:
    d = json.load(f)
v = d.get(sys.argv[2])
if v is None:
    print('')
elif isinstance(v, (dict, list)):
    print(json.dumps(v))
else:
    print(str(v))
" "$file" "$field" 2>/dev/null || echo ""
}

# Update a field in a card JSON file (using locked_json_update for safety)
_js_card_update_field() {
  local file="$1" field="$2" value="$3"
  python3 -c "
import json, sys
from didio_filelock import locked_json_update

def update(d):
    d[sys.argv[2]] = sys.argv[3] if sys.argv[3] != 'null' else None
    d['updated_at'] = sys.argv[4]

locked_json_update(sys.argv[1], update)
" "$file" "$field" "$value" "$(_js_now_iso)" 2>/dev/null
}

# Map card status to Jira status name
_js_card_status_to_jira() {
  local card_status="$1"
  local mapping
  mapping="$(_jc_config "integrations.jira.status_mapping" "{}")"
  python3 -c "
import json, sys
mapping = json.loads(sys.argv[1])
print(mapping.get(sys.argv[2], 'To Do'))
" "$mapping" "$card_status" 2>/dev/null
}

# Map Jira status name to card status
_js_jira_status_to_card() {
  local jira_status="$1"
  local mapping
  mapping="$(_jc_config "integrations.jira.reverse_status_mapping" "{}")"
  python3 -c "
import json, sys
mapping = json.loads(sys.argv[1])
print(mapping.get(sys.argv[2], 'incoming'))
" "$mapping" "$jira_status" 2>/dev/null
}

# ---------------------------------------------------------------------------
# Link operations
# ---------------------------------------------------------------------------

# jira_link_card(card_id, jira_key)
# Associates a War Room card with a Jira issue by writing jira_key to the card.
jira_link_card() {
  local card_id="${1:-}" jira_key="${2:-}"

  [[ -z "$card_id" ]] && { echo "[jira-sync] Error: card_id required" >&2; return 1; }
  [[ -z "$jira_key" ]] && { echo "[jira-sync] Error: jira_key required" >&2; return 1; }

  local card_file="$_JS_CARDS_DIR/${card_id}.json"
  if [[ ! -f "$card_file" ]]; then
    echo "[jira-sync] Error: card '$card_id' not found at $card_file" >&2
    return 1
  fi

  # Write jira_key to card
  python3 -c "
import json, sys
from didio_filelock import locked_json_update

def update(d):
    d['jira_key'] = sys.argv[2]
    d['updated_at'] = sys.argv[3]

locked_json_update(sys.argv[1], update)
" "$card_file" "$jira_key" "$(_js_now_iso)"

  echo "Linked card $card_id -> Jira $jira_key"
  return 0
}

# ---------------------------------------------------------------------------
# Push: War Room card -> Jira issue
# ---------------------------------------------------------------------------

# jira_sync_card_to_jira(card_id)
# Creates or updates a Jira issue from a War Room card.
# If the card already has a jira_key, updates the existing issue.
# If not, creates a new issue and links it.
jira_sync_card_to_jira() {
  local card_id="${1:-}"

  if ! jira_is_enabled; then
    echo "[jira-sync] Integration disabled — skipping push" >&2
    return 1
  fi

  [[ -z "$card_id" ]] && { echo "[jira-sync] Error: card_id required" >&2; return 1; }

  local card_file="$_JS_CARDS_DIR/${card_id}.json"
  if [[ ! -f "$card_file" ]]; then
    echo "[jira-sync] Error: card '$card_id' not found" >&2
    return 1
  fi

  local title body status jira_key
  title="$(_js_card_field "$card_file" "title")"
  body="$(_js_card_field "$card_file" "body")"
  status="$(_js_card_field "$card_file" "status")"
  jira_key="$(_js_card_field "$card_file" "jira_key")"

  # Build description with War Room metadata
  local description="[War Room Card: ${card_id}]\n\n${body:-No description}"

  if [[ -n "$jira_key" && "$jira_key" != "null" ]]; then
    # Update existing issue
    echo "[jira-sync] Updating Jira issue $jira_key from card $card_id..."
    local fields_json
    fields_json="$(python3 -c "
import json, sys
print(json.dumps({
    'summary': sys.argv[1],
    'description': sys.argv[2].replace('\\\\n', '\n')
}))
" "$title" "$description")"

    if jira_update_issue "$jira_key" "$fields_json"; then
      echo "[jira-sync] Updated $jira_key"
      return 0
    else
      echo "[jira-sync] Failed to update $jira_key" >&2
      return 1
    fi
  else
    # Create new issue
    echo "[jira-sync] Creating Jira issue from card $card_id..."
    local new_key
    new_key="$(jira_create_issue "" "$title" "${description//\\n/$'\n'}" "")"

    if [[ -n "$new_key" && "$new_key" != "" ]]; then
      # Link back to card
      jira_link_card "$card_id" "$new_key"
      echo "[jira-sync] Created $new_key and linked to $card_id"
      return 0
    else
      echo "[jira-sync] Failed to create Jira issue" >&2
      return 1
    fi
  fi
}

# ---------------------------------------------------------------------------
# Pull: Jira issue -> War Room card
# ---------------------------------------------------------------------------

# jira_sync_jira_to_card(jira_key)
# Creates a War Room card from a Jira issue, or updates if already linked.
jira_sync_jira_to_card() {
  local jira_key="${1:-}"

  if ! jira_is_enabled; then
    echo "[jira-sync] Integration disabled — skipping pull" >&2
    return 1
  fi

  [[ -z "$jira_key" ]] && { echo "[jira-sync] Error: jira_key required" >&2; return 1; }

  # Check if a card already links to this Jira key
  local existing_card=""
  for card_file in "$_JS_CARDS_DIR"/WR-*.json; do
    [[ -f "$card_file" ]] || continue
    local linked_key
    linked_key="$(_js_card_field "$card_file" "jira_key")"
    if [[ "$linked_key" == "$jira_key" ]]; then
      existing_card="$(_js_card_field "$card_file" "card_id")"
      break
    fi
  done

  # Fetch issue from Jira
  echo "[jira-sync] Fetching Jira issue $jira_key..."
  local issue_json
  issue_json="$(jira_get_issue "$jira_key")" || {
    echo "[jira-sync] Failed to fetch $jira_key" >&2
    return 1
  }

  # Extract fields
  local summary description jira_status
  summary="$(python3 -c "
import json, sys
d = json.loads(sys.argv[1])
print(d.get('fields', {}).get('summary', ''))
" "$issue_json" 2>/dev/null)"
  description="$(python3 -c "
import json, sys
d = json.loads(sys.argv[1])
print(d.get('fields', {}).get('description', '') or '')
" "$issue_json" 2>/dev/null)"
  jira_status="$(python3 -c "
import json, sys
d = json.loads(sys.argv[1])
print(d.get('fields', {}).get('status', {}).get('name', 'To Do'))
" "$issue_json" 2>/dev/null)"

  local card_status
  card_status="$(_js_jira_status_to_card "$jira_status")"

  if [[ -n "$existing_card" ]]; then
    # Update existing card
    echo "[jira-sync] Updating card $existing_card from Jira $jira_key..."
    local card_file="$_JS_CARDS_DIR/${existing_card}.json"
    python3 -c "
import json, sys
from didio_filelock import locked_json_update

def update(d):
    d['title'] = sys.argv[2]
    d['body'] = sys.argv[3]
    d['status'] = sys.argv[4]
    d['updated_at'] = sys.argv[5]

locked_json_update(sys.argv[1], update)
" "$card_file" "$summary" "$description" "$card_status" "$(_js_now_iso)"
    echo "[jira-sync] Updated card $existing_card"
    return 0
  else
    # Create new card via warroom add, then link
    echo "[jira-sync] Creating War Room card from Jira $jira_key..."
    mkdir -p "$_JS_CARDS_DIR"

    local result
    result="$(python3 -c "
import sys, os
sys.path.insert(0, os.environ.get('PYTHONPATH', '').split(':')[0] if os.environ.get('PYTHONPATH') else '.')
from didio_filelock import next_seq_id, atomic_write_json
import json, datetime

cards_dir = sys.argv[1]
today = datetime.datetime.now(datetime.timezone.utc).strftime('%Y%m%d')
now = datetime.datetime.now(datetime.timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')
prefix = 'WR-' + today + '-'
card_id, filepath = next_seq_id(cards_dir, prefix)

card = {
    'card_id': card_id,
    'title': sys.argv[2],
    'body': sys.argv[3],
    'source': 'jira-sync',
    'created_at': now,
    'updated_at': None,
    'status': sys.argv[4],
    'priority_suggestion': 'medium',
    'overlord_assessment': None,
    'promoted_to': None,
    'tags': ['jira', sys.argv[5]],
    'source_agent': None,
    'source_feature': None,
    'jira_key': sys.argv[5]
}
atomic_write_json(filepath, card)
print(card_id)
print(filepath)
" "$_JS_CARDS_DIR" "$summary" "$description" "$card_status" "$jira_key")"

    local card_id
    card_id="$(echo "$result" | head -1)"
    echo "[jira-sync] Created card $card_id linked to $jira_key"
    return 0
  fi
}

# ---------------------------------------------------------------------------
# Full bidirectional sync
# ---------------------------------------------------------------------------

# jira_sync_all()
# Syncs all linked cards bidirectionally.
# Cards with jira_key: push updates to Jira.
# (Pull from Jira requires a project search, so we search for issues with warroom labels.)
jira_sync_all() {
  if ! jira_is_enabled; then
    echo "[jira-sync] Integration disabled — skipping sync" >&2
    return 1
  fi

  local synced=0 errors=0

  echo "[jira-sync] Starting bidirectional sync..."

  # Phase 1: Push all linked cards to Jira
  echo "[jira-sync] Phase 1: Pushing linked cards to Jira..."
  for card_file in "$_JS_CARDS_DIR"/WR-*.json; do
    [[ -f "$card_file" ]] || continue
    local jira_key
    jira_key="$(_js_card_field "$card_file" "jira_key")"
    if [[ -n "$jira_key" && "$jira_key" != "null" && "$jira_key" != "" ]]; then
      local card_id
      card_id="$(_js_card_field "$card_file" "card_id")"
      if jira_sync_card_to_jira "$card_id"; then
        synced=$((synced + 1))
      else
        errors=$((errors + 1))
      fi
    fi
  done

  # Phase 2: Search Jira for issues with warroom labels and pull new ones
  echo "[jira-sync] Phase 2: Pulling from Jira project..."
  local project_key
  project_key="$(_jc_project_key)"
  if [[ -n "$project_key" ]]; then
    local search_result
    search_result="$(jira_search "project=${project_key} ORDER BY updated DESC")" || true

    if [[ -n "$search_result" ]]; then
      local issue_keys
      issue_keys="$(python3 -c "
import json, sys
try:
    data = json.loads(sys.argv[1])
    issues = data.get('issues', [])
    for issue in issues:
        print(issue.get('key', ''))
except:
    pass
" "$search_result" 2>/dev/null)"

      while IFS= read -r issue_key; do
        [[ -z "$issue_key" ]] && continue
        # Check if already linked
        local already_linked=false
        for card_file in "$_JS_CARDS_DIR"/WR-*.json; do
          [[ -f "$card_file" ]] || continue
          local linked
          linked="$(_js_card_field "$card_file" "jira_key")"
          if [[ "$linked" == "$issue_key" ]]; then
            already_linked=true
            break
          fi
        done

        if [[ "$already_linked" == "false" ]]; then
          if jira_sync_jira_to_card "$issue_key"; then
            synced=$((synced + 1))
          else
            errors=$((errors + 1))
          fi
        fi
      done <<< "$issue_keys"
    fi
  fi

  echo ""
  echo "[jira-sync] Sync complete: $synced synced, $errors errors"
  return 0
}

# jira_sync_status()
# Shows sync status: how many cards are linked, last sync time, etc.
jira_sync_status() {
  local total=0 linked=0

  for card_file in "$_JS_CARDS_DIR"/WR-*.json; do
    [[ -f "$card_file" ]] || continue
    total=$((total + 1))
    local jira_key
    jira_key="$(_js_card_field "$card_file" "jira_key")"
    if [[ -n "$jira_key" && "$jira_key" != "null" && "$jira_key" != "" ]]; then
      linked=$((linked + 1))
    fi
  done

  echo ""
  echo "Sync Status"
  echo "==========="
  echo "  War Room cards:  $total"
  echo "  Linked to Jira:  $linked"
  echo "  Unlinked:        $((total - linked))"
}
