#!/usr/bin/env bash
# didio-blackhawk-promote.sh — Promote a triaged War Room card to a Standard Board feature
#
# Usage:
#   didio blackhawk promote <card-id>
#
# Reads the card JSON, validates that overlord_assessment.recommendation=promote,
# determines the next feature ID, creates a feature directory with README, updates the card,
# and prints the promotion summary.

set -euo pipefail

PROJECT_ROOT="${DIDIO_PROJECT_ROOT:-$PWD}"

# -- Resolve lib dir from script location for didio_filelock --
_SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
_LIB_DIR="$(cd "$_SCRIPT_DIR/../lib" && pwd)"
export PYTHONPATH="${_LIB_DIR}${PYTHONPATH:+:$PYTHONPATH}"
CARDS_DIR="$PROJECT_ROOT/logs/warroom/cards"
FEATURES_DIR="$PROJECT_ROOT/tasks/features"

# ---------------------------------------------------------------------------
# Helpers (shared with warroom CLI)
# ---------------------------------------------------------------------------

_now_iso() {
  date -u +"%Y-%m-%dT%H:%M:%SZ"
}

_json_escape() {
  local s="$1"
  s="${s//\\/\\\\}"
  s="${s//\"/\\\"}"
  s="${s//$'\n'/\\n}"
  s="${s//$'\r'/}"
  s="${s//$'\t'/\\t}"
  printf '%s' "$s"
}

# ---------------------------------------------------------------------------
# Feature ID allocation
# ---------------------------------------------------------------------------

# Scan tasks/features/ for directories matching F<digits>-* and return the
# next sequential feature number. Handles race conditions by checking if the
# directory already exists and incrementing.
_next_feature_id() {
  local max=0
  if [[ -d "$FEATURES_DIR" ]]; then
    for dir in "$FEATURES_DIR"/F[0-9]*-*/; do
      [[ -d "$dir" ]] || continue
      local base
      base="$(basename "$dir")"
      # Extract numeric part: F32-foo -> 32
      local num_str="${base#F}"
      num_str="${num_str%%-*}"
      # Skip non-pure-numeric (e.g. F29A, FXX)
      [[ "$num_str" =~ ^[0-9]+$ ]] || continue
      local num=$((10#$num_str))
      if [[ $num -gt $max ]]; then max=$num; fi
    done
    # Also check _tmp-brief files (e.g. F29A-_tmp-brief.md patterns)
    for brief in "$FEATURES_DIR"/F[0-9]*-_tmp-brief.md; do
      [[ -f "$brief" ]] || continue
      local base
      base="$(basename "$brief")"
      local num_str="${base#F}"
      num_str="${num_str%%-*}"
      # Only pure numeric (skip F29A etc)
      if [[ "$num_str" =~ ^[0-9]+$ ]]; then
        local num=$((10#$num_str)) 2>/dev/null || continue
        if [[ $num -gt $max ]]; then max=$num; fi
      fi
    done
  fi
  local next=$((max + 1))
  printf 'F%02d' "$next"
}

# ---------------------------------------------------------------------------
# Slugify a title for directory/file naming
# ---------------------------------------------------------------------------
_slugify() {
  local title="$1"
  # Lowercase, replace spaces/special chars with hyphens, trim
  echo "$title" \
    | tr '[:upper:]' '[:lower:]' \
    | sed 's/[^a-z0-9]/-/g; s/--*/-/g; s/^-//; s/-$//' \
    | cut -c1-40
}

# ---------------------------------------------------------------------------
# Main: promote
# ---------------------------------------------------------------------------

cmd_help() {
  cat <<'EOF'
USAGE:
  didio blackhawk promote <card-id>

Promotes a triaged War Room card to a Standard Board feature.

Requirements:
  - Card must exist in logs/warroom/cards/
  - Card must have overlord_assessment with recommendation="promote"

Actions:
  - Determines next feature ID (scans tasks/features/)
  - Creates feature directory: tasks/features/<FXX>-<slug>/
  - Creates README: tasks/features/<FXX>-<slug>/<FXX>-README.md
  - Updates card: promoted_to="<FXX>", status="promoted"
  - Prints: "Promoted WR-XXX -> F<NN>: <title>"
EOF
}

cmd_promote() {
  if [[ $# -lt 1 ]]; then
    echo "Usage: didio blackhawk promote <card-id>" >&2
    exit 1
  fi

  local card_id="$1"
  local card_file="$CARDS_DIR/${card_id}.json"

  # 1. Validate card exists
  if [[ ! -f "$card_file" ]]; then
    echo "Error: card '$card_id' not found at $card_file" >&2
    exit 1
  fi

  # 2. Guard: check card status before promotion
  local card_status promoted_to_existing
  card_status="$(python3 -c "
import json, sys
with open(sys.argv[1], 'r', encoding='utf-8') as f:
    d = json.load(f)
print(d.get('status', ''))
" "$card_file" 2>/dev/null || echo "")"

  case "$card_status" in
    promoted)
      promoted_to_existing="$(python3 -c "
import json, sys
with open(sys.argv[1], 'r', encoding='utf-8') as f:
    d = json.load(f)
print(d.get('promoted_to', ''))
" "$card_file" 2>/dev/null || echo "")"
      echo "Warning: card '$card_id' is already promoted (promoted_to=${promoted_to_existing}). Skipping." >&2
      exit 0
      ;;
    incoming|triaged)
      # OK to promote
      ;;
    *)
      echo "Error: card '$card_id' has status '$card_status'; only 'incoming' or 'triaged' cards can be promoted." >&2
      exit 1
      ;;
  esac

  # 3. Validate assessment exists and recommendation is "promote"
  local recommendation
  recommendation="$(python3 -c "
import json, sys
with open(sys.argv[1], 'r', encoding='utf-8') as f:
    d = json.load(f)
a = d.get('overlord_assessment')
if a and isinstance(a, dict):
    print(a.get('recommendation', ''))
else:
    print('')
" "$card_file" 2>/dev/null || echo "")"

  if [[ -z "$recommendation" ]]; then
    echo "Error: card '$card_id' has no overlord_assessment. Run triage first." >&2
    exit 1
  fi

  if [[ "$recommendation" != "promote" ]]; then
    echo "Error: card '$card_id' assessment recommendation is '$recommendation', not 'promote'." >&2
    exit 1
  fi

  # 4. Read card title and body
  local title body
  title="$(python3 -c "
import json, sys
with open(sys.argv[1], 'r', encoding='utf-8') as f:
    d = json.load(f)
print(d.get('title', ''))
" "$card_file")"

  body="$(python3 -c "
import json, sys
with open(sys.argv[1], 'r', encoding='utf-8') as f:
    d = json.load(f)
print(d.get('body', ''))
" "$card_file")"

  # 5. Determine next feature ID (atomic: mkdir fails if dir exists)
  mkdir -p "$FEATURES_DIR"
  local slug
  slug="$(_slugify "$title")"

  local feature_id feature_dir
  feature_id="$(_next_feature_id)"
  feature_dir="$FEATURES_DIR/${feature_id}-${slug}"

  # Atomic directory creation: mkdir (without -p) fails if dir exists
  while ! mkdir "$feature_dir" 2>/dev/null; do
    local num="${feature_id#F}"
    num=$((10#$num + 1))
    feature_id="$(printf 'F%02d' "$num")"
    feature_dir="$FEATURES_DIR/${feature_id}-${slug}"
  done

  local readme_file="$feature_dir/${feature_id}-README.md"
  cat > "$readme_file" <<EOF
# ${feature_id} -- ${title}

**Status:** planned
**Origin:** War Room card ${card_id}

## Goal

${body:-(no body provided in War Room card)}

## Wave Manifest

_To be planned by Architect._
EOF

  # 7. Update card JSON: promoted_to, status, updated_at
  local now
  now="$(_now_iso)"

  python3 -c "
import sys
from didio_filelock import locked_json_update

feature_id = sys.argv[2]
now = sys.argv[3]
title = sys.argv[4]

def update(d):
    d['promoted_to'] = feature_id
    d['status'] = 'promoted'
    d['updated_at'] = now
    if d.get('overlord_assessment') and isinstance(d['overlord_assessment'], dict):
        d['overlord_assessment']['promoted_as'] = feature_id + ' -- ' + title

locked_json_update(sys.argv[1], update)
" "$card_file" "$feature_id" "$now" "$title"

  # 8. Print summary
  echo "Promoted ${card_id} -> ${feature_id}: ${title}"
  echo "  Directory: ${feature_dir}"
  echo "  README: ${readme_file}"
}

# ---------------------------------------------------------------------------
# Dispatcher
# ---------------------------------------------------------------------------

if [[ "${1:-}" == "--help" || "${1:-}" == "-h" ]]; then
  cmd_help
  exit 0
fi

cmd_promote "$@"
