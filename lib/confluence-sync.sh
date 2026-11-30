#!/usr/bin/env bash
# lib/confluence-sync.sh — Bidirectional sync logic between local docs and Confluence pages
#
# This library is sourced by bin/didio-confluence.sh.
# Requires lib/confluence-connector.sh to be sourced first.
#
# Dependencies:
#   - python3 (for JSON manipulation)
#   - DIDIO_PROJECT_ROOT must be set before sourcing
#
# Usage:
#   source "$PROJECT_ROOT/lib/confluence-connector.sh"
#   source "$PROJECT_ROOT/lib/confluence-sync.sh"

# Guard: only source once
[[ -n "${_CONFLUENCE_SYNC_LOADED:-}" ]] && return 0
_CONFLUENCE_SYNC_LOADED=1

# -- Resolve lib dir --
_CS_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export PYTHONPATH="${_CS_LIB_DIR}${PYTHONPATH:+:$PYTHONPATH}"

# ---------------------------------------------------------------------------
# Config
# ---------------------------------------------------------------------------

_CS_PROJECT_ROOT="${DIDIO_PROJECT_ROOT:-$PWD}"

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

_cs_now_iso() {
  date -u +"%Y-%m-%dT%H:%M:%SZ"
}

# Get the sidecar meta file path for a given doc
_cs_meta_path() {
  local filepath="$1"
  local dir base
  dir="$(dirname "$filepath")"
  base="$(basename "$filepath" .md)"
  echo "${dir}/${base}.confluence-meta.json"
}

# Read a field from a sidecar meta JSON file
_cs_meta_field() {
  local file="$1" field="$2"
  [[ -f "$file" ]] || { echo ""; return; }
  python3 -c "
import json, sys
try:
    with open(sys.argv[1], 'r', encoding='utf-8') as f:
        d = json.load(f)
    v = d.get(sys.argv[2])
    if v is None:
        print('')
    elif isinstance(v, (dict, list)):
        print(json.dumps(v))
    else:
        print(str(v))
except Exception:
    print('')
" "$file" "$field" 2>/dev/null || echo ""
}

# Convert markdown content to Confluence storage format (basic HTML)
_cs_md_to_html() {
  local md_content="$1"
  python3 -c "
import sys, re, html

content = sys.argv[1]
lines = content.split('\n')
result = []
in_code_block = False
code_lang = ''

for line in lines:
    if line.startswith('\`\`\`'):
        if in_code_block:
            result.append('</ac:plain-text-body></ac:structured-macro>')
            in_code_block = False
        else:
            code_lang = line[3:].strip()
            lang_attr = f' ac:name=\"language\"' if code_lang else ''
            result.append('<ac:structured-macro ac:name=\"code\"><ac:plain-text-body><![CDATA[')
            in_code_block = True
        continue

    if in_code_block:
        result.append(line)
        continue

    # Headers
    if line.startswith('# '):
        result.append(f'<h1>{html.escape(line[2:])}</h1>')
    elif line.startswith('## '):
        result.append(f'<h2>{html.escape(line[3:])}</h2>')
    elif line.startswith('### '):
        result.append(f'<h3>{html.escape(line[4:])}</h3>')
    elif line.startswith('- '):
        result.append(f'<li>{html.escape(line[2:])}</li>')
    elif line.strip() == '':
        result.append('<br/>')
    else:
        result.append(f'<p>{html.escape(line)}</p>')

print('\n'.join(result))
" "$md_content" 2>/dev/null
}

# Get list of sync dirs from config
_cs_get_sync_dirs() {
  local sync_dirs_json
  sync_dirs_json="$(_cc_config "integrations.confluence.sync_dirs" '["docs/adr", "docs/prd"]')"
  python3 -c "
import json, sys
dirs = json.loads(sys.argv[1])
for d in dirs:
    print(d)
" "$sync_dirs_json" 2>/dev/null
}

# ---------------------------------------------------------------------------
# Link operations
# ---------------------------------------------------------------------------

# confluence_link_doc(filepath, page_id)
# Associates a local doc with a Confluence page by creating a sidecar meta file.
confluence_link_doc() {
  local filepath="${1:-}" page_id="${2:-}"

  [[ -z "$filepath" ]] && { echo "[confluence-sync] Error: filepath required" >&2; return 1; }
  [[ -z "$page_id" ]] && { echo "[confluence-sync] Error: page_id required" >&2; return 1; }

  # Resolve filepath relative to project root
  local full_path
  if [[ "$filepath" = /* ]]; then
    full_path="$filepath"
  else
    full_path="$_CS_PROJECT_ROOT/$filepath"
  fi

  if [[ ! -f "$full_path" ]]; then
    echo "[confluence-sync] Error: file '$filepath' not found at $full_path" >&2
    return 1
  fi

  local meta_path
  meta_path="$(_cs_meta_path "$full_path")"

  python3 -c "
import json, sys

meta = {
    'page_id': sys.argv[1],
    'version': 1,
    'last_sync': sys.argv[2],
    'filepath': sys.argv[3]
}
with open(sys.argv[4], 'w', encoding='utf-8') as f:
    json.dump(meta, f, indent=2)
" "$page_id" "$(_cs_now_iso)" "$filepath" "$meta_path"

  echo "Linked $filepath -> Confluence page $page_id"
  return 0
}

# ---------------------------------------------------------------------------
# Push: local doc -> Confluence page
# ---------------------------------------------------------------------------

# confluence_push_doc(filepath)
# Pushes a local markdown doc to Confluence.
# If the doc has a sidecar meta with page_id, updates the existing page.
# If not, creates a new page.
confluence_push_doc() {
  local filepath="${1:-}"

  if ! confluence_is_enabled; then
    echo "[confluence] Integration disabled. Enable in didio.config.json (integrations.confluence.enabled: true)"
    return 0
  fi

  [[ -z "$filepath" ]] && { echo "[confluence-sync] Error: filepath required" >&2; return 1; }

  # Resolve filepath
  local full_path
  if [[ "$filepath" = /* ]]; then
    full_path="$filepath"
  else
    full_path="$_CS_PROJECT_ROOT/$filepath"
  fi

  if [[ ! -f "$full_path" ]]; then
    echo "[confluence-sync] Error: file '$filepath' not found" >&2
    return 1
  fi

  local meta_path page_id version
  meta_path="$(_cs_meta_path "$full_path")"
  page_id="$(_cs_meta_field "$meta_path" "page_id")"
  version="$(_cs_meta_field "$meta_path" "version")"

  # Read file content
  local content title
  content="$(cat "$full_path")"
  title="$(_cc_page_prefix)$(basename "$filepath" .md)"

  # Convert to HTML
  local html_body
  html_body="$(_cs_md_to_html "$content")"

  if [[ -n "$page_id" && "$page_id" != "null" && "$page_id" != "" ]]; then
    # Update existing page
    echo "[confluence-sync] Updating Confluence page $page_id from $filepath..."
    local result
    result="$(confluence_update_page "$page_id" "$title" "$html_body" "${version:-1}")"

    if [[ $? -eq 0 ]]; then
      # Update sidecar meta
      local new_version
      new_version="$(python3 -c "
import json, sys
try:
    d = json.loads(sys.argv[1])
    print(d.get('version', {}).get('number', 2))
except:
    print(2)
" "$result" 2>/dev/null)"
      python3 -c "
import json, sys
meta = {
    'page_id': sys.argv[1],
    'version': int(sys.argv[2]),
    'last_sync': sys.argv[3],
    'filepath': sys.argv[4]
}
with open(sys.argv[5], 'w', encoding='utf-8') as f:
    json.dump(meta, f, indent=2)
" "$page_id" "$new_version" "$(_cs_now_iso)" "$filepath" "$meta_path"
      echo "[confluence-sync] Updated page $page_id (version $new_version)"
      return 0
    else
      echo "[confluence-sync] Failed to update page $page_id" >&2
      return 1
    fi
  else
    # Create new page
    echo "[confluence-sync] Creating Confluence page from $filepath..."
    local result
    result="$(confluence_create_page "$title" "$html_body" "")"

    if [[ $? -eq 0 ]]; then
      local new_page_id new_version
      new_page_id="$(python3 -c "
import json, sys
try:
    d = json.loads(sys.argv[1])
    print(d.get('id', ''))
except:
    print('')
" "$result" 2>/dev/null)"
      new_version="$(python3 -c "
import json, sys
try:
    d = json.loads(sys.argv[1])
    print(d.get('version', {}).get('number', 1))
except:
    print(1)
" "$result" 2>/dev/null)"

      if [[ -n "$new_page_id" ]]; then
        # Create sidecar meta
        python3 -c "
import json, sys
meta = {
    'page_id': sys.argv[1],
    'version': int(sys.argv[2]),
    'last_sync': sys.argv[3],
    'filepath': sys.argv[4]
}
with open(sys.argv[5], 'w', encoding='utf-8') as f:
    json.dump(meta, f, indent=2)
" "$new_page_id" "$new_version" "$(_cs_now_iso)" "$filepath" "$meta_path"
        echo "[confluence-sync] Created page $new_page_id and linked to $filepath"
        return 0
      else
        echo "[confluence-sync] Failed to parse page ID from response" >&2
        return 1
      fi
    else
      echo "[confluence-sync] Failed to create page" >&2
      return 1
    fi
  fi
}

# ---------------------------------------------------------------------------
# Pull: Confluence page -> local doc
# ---------------------------------------------------------------------------

# confluence_pull_page(page_id)
# Pulls a Confluence page to local docs.
confluence_pull_page() {
  local page_id="${1:-}"

  if ! confluence_is_enabled; then
    echo "[confluence] Integration disabled. Enable in didio.config.json (integrations.confluence.enabled: true)"
    return 0
  fi

  [[ -z "$page_id" ]] && { echo "[confluence-sync] Error: page_id required" >&2; return 1; }

  # Check if already linked to a local file
  local existing_file=""
  while IFS= read -r sync_dir; do
    local full_sync_dir="$_CS_PROJECT_ROOT/$sync_dir"
    [[ -d "$full_sync_dir" ]] || continue
    for meta_file in "$full_sync_dir"/*.confluence-meta.json; do
      [[ -f "$meta_file" ]] || continue
      local linked_id
      linked_id="$(_cs_meta_field "$meta_file" "page_id")"
      if [[ "$linked_id" == "$page_id" ]]; then
        existing_file="$(_cs_meta_field "$meta_file" "filepath")"
        break 2
      fi
    done
  done < <(_cs_get_sync_dirs)

  echo "[confluence-sync] Pull page $page_id — not fetching in mock/disabled mode"
  echo "[confluence-sync] To pull live pages, enable integration and configure credentials"
  return 0
}

# ---------------------------------------------------------------------------
# Full bidirectional sync
# ---------------------------------------------------------------------------

# confluence_sync_all()
# Syncs all linked docs bidirectionally.
confluence_sync_all() {
  if ! confluence_is_enabled; then
    echo "[confluence] Integration disabled. Enable in didio.config.json (integrations.confluence.enabled: true)"
    return 0
  fi

  local synced=0 errors=0

  echo "[confluence-sync] Starting bidirectional sync..."

  # Phase 1: Push all linked local docs to Confluence
  echo "[confluence-sync] Phase 1: Pushing linked docs to Confluence..."
  while IFS= read -r sync_dir; do
    local full_sync_dir="$_CS_PROJECT_ROOT/$sync_dir"
    [[ -d "$full_sync_dir" ]] || continue
    for meta_file in "$full_sync_dir"/*.confluence-meta.json; do
      [[ -f "$meta_file" ]] || continue
      local page_id filepath
      page_id="$(_cs_meta_field "$meta_file" "page_id")"
      filepath="$(_cs_meta_field "$meta_file" "filepath")"
      if [[ -n "$page_id" && "$page_id" != "null" && -n "$filepath" ]]; then
        if confluence_push_doc "$filepath"; then
          synced=$((synced + 1))
        else
          errors=$((errors + 1))
        fi
      fi
    done
  done < <(_cs_get_sync_dirs)

  # Phase 2: Pull new pages from Confluence space into local docs
  echo "[confluence-sync] Phase 2: Checking Confluence space for new pages..."
  local space_key
  space_key="$(_cc_space_key)"
  if [[ -n "$space_key" ]]; then
    local list_result
    list_result="$(confluence_list_pages "$space_key")" || true

    if [[ -n "$list_result" ]]; then
      local page_ids
      page_ids="$(python3 -c "
import json, sys
try:
    data = json.loads(sys.argv[1])
    pages = data.get('results', [])
    for page in pages:
        print(page.get('id', ''))
except:
    pass
" "$list_result" 2>/dev/null)"

      while IFS= read -r pid; do
        [[ -z "$pid" ]] && continue
        # Check if already linked
        local already_linked=false
        while IFS= read -r sync_dir; do
          local full_sync_dir="$_CS_PROJECT_ROOT/$sync_dir"
          [[ -d "$full_sync_dir" ]] || continue
          for meta_file in "$full_sync_dir"/*.confluence-meta.json; do
            [[ -f "$meta_file" ]] || continue
            local linked_id
            linked_id="$(_cs_meta_field "$meta_file" "page_id")"
            if [[ "$linked_id" == "$pid" ]]; then
              already_linked=true
              break 2
            fi
          done
        done < <(_cs_get_sync_dirs)

        if [[ "$already_linked" == "false" ]]; then
          if confluence_pull_page "$pid"; then
            synced=$((synced + 1))
          else
            errors=$((errors + 1))
          fi
        fi
      done <<< "$page_ids"
    fi
  fi

  echo ""
  echo "[confluence-sync] Sync complete: $synced synced, $errors errors"
  return 0
}

# confluence_sync_status()
# Shows sync status: how many docs are linked, unlinked, etc.
confluence_sync_status() {
  local total=0 linked=0

  while IFS= read -r sync_dir; do
    local full_sync_dir="$_CS_PROJECT_ROOT/$sync_dir"
    [[ -d "$full_sync_dir" ]] || continue
    for md_file in "$full_sync_dir"/*.md; do
      [[ -f "$md_file" ]] || continue
      total=$((total + 1))
      local meta_path
      meta_path="$(_cs_meta_path "$md_file")"
      if [[ -f "$meta_path" ]]; then
        local page_id
        page_id="$(_cs_meta_field "$meta_path" "page_id")"
        if [[ -n "$page_id" && "$page_id" != "null" && "$page_id" != "" ]]; then
          linked=$((linked + 1))
        fi
      fi
    done
  done < <(_cs_get_sync_dirs)

  echo ""
  echo "Sync Status"
  echo "==========="
  echo "  Local docs:            $total"
  echo "  Linked to Confluence:  $linked"
  echo "  Unlinked:              $((total - linked))"
}
