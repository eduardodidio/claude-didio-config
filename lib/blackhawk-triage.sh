#!/usr/bin/env bash
# lib/blackhawk-triage.sh — Core triage functions for the Black Hawk Alpha agent
#
# This library is sourced by bin/didio-blackhawk-triage.sh (T10).
# It provides: gather_knowledge, assess_card, promote_card, triage_batch.
#
# Dependencies:
#   - python3 (for JSON manipulation)
#   - bin/didio-warroom.sh helpers (card format)
#   - bin/didio-spawn-agent.sh (for agent spawning)
#   - bin/didio-blackhawk-promote.sh (for promotion bridge)
#   - bin/didio-blackhawk-defer.sh (for deferral)

# Guard: only source once
[[ -n "${_BLACKHAWK_TRIAGE_LOADED:-}" ]] && return 0
_BLACKHAWK_TRIAGE_LOADED=1

# -- Resolve lib dir for didio_filelock --
_OT_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export PYTHONPATH="${_OT_LIB_DIR}${PYTHONPATH:+:$PYTHONPATH}"

# ---------------------------------------------------------------------------
# Config
# ---------------------------------------------------------------------------

_OT_PROJECT_ROOT="${DIDIO_PROJECT_ROOT:-$PWD}"
_OT_CARDS_DIR="$_OT_PROJECT_ROOT/logs/warroom/cards"
_OT_FEATURES_DIR="$_OT_PROJECT_ROOT/tasks/features"
_OT_WARROOM_DIR="$_OT_PROJECT_ROOT/logs/warroom"
_OT_CONFIG_FILE="$_OT_PROJECT_ROOT/didio.config.json"

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

_ot_now_iso() {
  date -u +"%Y-%m-%dT%H:%M:%SZ"
}

_ot_today() {
  date -u +"%Y%m%d"
}

# Read a config value from didio.config.json via python3
_ot_config_val() {
  local path="$1" default="${2:-}"
  if [[ ! -f "$_OT_CONFIG_FILE" ]]; then
    echo "$default"
    return
  fi
  python3 -c "
import json, sys
with open(sys.argv[1], 'r', encoding='utf-8') as f:
    d = json.load(f)
keys = sys.argv[2].split('.')
v = d
for k in keys:
    if isinstance(v, dict):
        v = v.get(k)
    else:
        v = None
        break
if v is None:
    print(sys.argv[3] if len(sys.argv) > 3 else '')
else:
    if isinstance(v, bool):
        print('true' if v else 'false')
    elif isinstance(v, list):
        print(','.join(str(x) for x in v))
    else:
        print(str(v))
" "$_OT_CONFIG_FILE" "$path" "$default" 2>/dev/null || echo "$default"
}

# Read a JSON field from a card file
_ot_card_field() {
  local file="$1" field="$2"
  python3 -c "
import json, sys
with open(sys.argv[1], 'r', encoding='utf-8') as f:
    d = json.load(f)
v = d.get(sys.argv[2])
if v is None:
    print('')
elif isinstance(v, list):
    print(', '.join(str(x) for x in v))
elif isinstance(v, dict):
    print(json.dumps(v, indent=2))
else:
    print(str(v))
" "$file" "$field" 2>/dev/null || echo ""
}

# ---------------------------------------------------------------------------
# gather_knowledge()
#
# Reads all configured knowledge sources and writes a consolidated context
# file for the Black Hawk Alpha agent prompt.
#
# Output: logs/warroom/.triage-context.md
# ---------------------------------------------------------------------------
gather_knowledge() {
  mkdir -p "$_OT_WARROOM_DIR"
  local ctx_file="$_OT_WARROOM_DIR/.triage-context.md"
  local sources
  sources="$(_ot_config_val "blackhawk.knowledge_sources" "adr,learnings")"

  # Max context size in bytes (configurable, default 50 KB)
  local max_ctx_bytes
  max_ctx_bytes="$(_ot_config_val "blackhawk.max_context_bytes" "51200")"

  # Per-section line limits (keep context focused, not exhaustive)
  local adr_lines=10          # title + decision summary per ADR
  local learnings_lines=15    # key patterns per role
  local readme_lines=5        # title + goal per feature
  local decision_lines=8      # compact JSON per decision
  local governance_lines=8    # compact JSON per review

  cat > "$ctx_file" <<'HEADER'
# Triage Context (auto-generated, summarized)

This context was gathered for the Black Hawk Alpha triage session.
Each source is truncated to key lines for efficiency.

HEADER

  # -- ADRs (title + decision only) --
  if [[ "$sources" == *"adr"* ]] || true; then
    echo "## Architecture Decision Records" >> "$ctx_file"
    echo "" >> "$ctx_file"
    if compgen -G "$_OT_PROJECT_ROOT/docs/adr/*.md" > /dev/null 2>&1; then
      for adr in "$_OT_PROJECT_ROOT"/docs/adr/*.md; do
        echo "### $(basename "$adr")" >> "$ctx_file"
        echo "" >> "$ctx_file"
        head -"$adr_lines" "$adr" >> "$ctx_file"
        echo "" >> "$ctx_file"
        echo "---" >> "$ctx_file"
        echo "" >> "$ctx_file"
      done
    else
      echo "_No ADRs found._" >> "$ctx_file"
      echo "" >> "$ctx_file"
    fi
  fi

  # -- Agent learnings (truncated per file) --
  if [[ "$sources" == *"learnings"* ]]; then
    echo "## Agent Learnings" >> "$ctx_file"
    echo "" >> "$ctx_file"
    if compgen -G "$_OT_PROJECT_ROOT/memory/agent-learnings/*.md" > /dev/null 2>&1; then
      for learn in "$_OT_PROJECT_ROOT"/memory/agent-learnings/*.md; do
        echo "### $(basename "$learn")" >> "$ctx_file"
        echo "" >> "$ctx_file"
        head -"$learnings_lines" "$learn" >> "$ctx_file"
        echo "" >> "$ctx_file"
        echo "---" >> "$ctx_file"
        echo "" >> "$ctx_file"
      done
    else
      echo "_No learnings found._" >> "$ctx_file"
      echo "" >> "$ctx_file"
    fi
  fi

  # -- Feature READMEs (title + goal only, for dedup detection) --
  echo "## Existing Features" >> "$ctx_file"
  echo "" >> "$ctx_file"
  if compgen -G "$_OT_FEATURES_DIR/*/F*-README.md" > /dev/null 2>&1; then
    for readme in "$_OT_FEATURES_DIR"/*/F*-README.md; do
      echo "### $(basename "$(dirname "$readme")")" >> "$ctx_file"
      echo "" >> "$ctx_file"
      head -"$readme_lines" "$readme" >> "$ctx_file"
      echo "" >> "$ctx_file"
    done
  else
    echo "_No feature READMEs found._" >> "$ctx_file"
    echo "" >> "$ctx_file"
  fi

  # -- Recent decisions (last 5, truncated) --
  echo "## Recent Decisions" >> "$ctx_file"
  echo "" >> "$ctx_file"
  if compgen -G "$_OT_PROJECT_ROOT/logs/decisions/D-*.json" > /dev/null 2>&1; then
    # shellcheck disable=SC2012
    ls -t "$_OT_PROJECT_ROOT"/logs/decisions/D-*.json 2>/dev/null | head -5 | while read -r dfile; do
      echo "### $(basename "$dfile")" >> "$ctx_file"
      echo '```json' >> "$ctx_file"
      head -"$decision_lines" "$dfile" >> "$ctx_file"
      echo '```' >> "$ctx_file"
      echo "" >> "$ctx_file"
    done
  else
    echo "_No decision records found._" >> "$ctx_file"
    echo "" >> "$ctx_file"
  fi

  # -- Recent governance reviews (last 5, truncated) --
  echo "## Recent Governance Reviews" >> "$ctx_file"
  echo "" >> "$ctx_file"
  if compgen -G "$_OT_PROJECT_ROOT/logs/governance/G-*.json" > /dev/null 2>&1; then
    # shellcheck disable=SC2012
    ls -t "$_OT_PROJECT_ROOT"/logs/governance/G-*.json 2>/dev/null | head -5 | while read -r gfile; do
      echo "### $(basename "$gfile")" >> "$ctx_file"
      echo '```json' >> "$ctx_file"
      head -"$governance_lines" "$gfile" >> "$ctx_file"
      echo '```' >> "$ctx_file"
      echo "" >> "$ctx_file"
    done
  else
    echo "_No governance records found._" >> "$ctx_file"
    echo "" >> "$ctx_file"
  fi

  # -- Hard cap: truncate if context exceeds max_ctx_bytes --
  local ctx_size
  ctx_size=$(wc -c < "$ctx_file")
  if [[ $ctx_size -gt $max_ctx_bytes ]]; then
    echo "[blackhawk-triage] WARN: context ${ctx_size}B exceeds cap ${max_ctx_bytes}B -- truncating" >&2
    local total_lines
    total_lines=$(wc -l < "$ctx_file")
    # Binary search for the line count that fits within the byte cap
    local lo=1 hi=$total_lines mid
    while [[ $lo -lt $hi ]]; do
      mid=$(( (lo + hi + 1) / 2 ))
      local mid_size
      mid_size=$(head -n "$mid" "$ctx_file" | wc -c)
      if [[ $mid_size -le $max_ctx_bytes ]]; then
        lo=$mid
      else
        hi=$((mid - 1))
      fi
    done
    head -n "$lo" "$ctx_file" > "${ctx_file}.tmp"
    mv "${ctx_file}.tmp" "$ctx_file"
    echo "" >> "$ctx_file"
    echo "_[Context truncated at ${max_ctx_bytes}B cap]_" >> "$ctx_file"
  fi

  local final_size
  final_size=$(wc -c < "$ctx_file")
  echo "[blackhawk-triage] Knowledge context written to $ctx_file (${final_size}B)" >&2
  echo "$ctx_file"
}

# ---------------------------------------------------------------------------
# assess_card(card_id)
#
# Runs the full Black Hawk Alpha assessment on a single card.
# 1. Set status to "triaging"
# 2. Spawn Black Hawk Alpha agent
# 3. Parse output and write overlord_assessment to card JSON
# 4. Update status based on recommendation
# ---------------------------------------------------------------------------
assess_card() {
  local card_id="${1:?card_id required}"
  local card_file="$_OT_CARDS_DIR/${card_id}.json"

  if [[ ! -f "$card_file" ]]; then
    echo "Error: card '$card_id' not found at $card_file" >&2
    return 1
  fi

  local now
  now="$(_ot_now_iso)"

  # 1. Set status to "triaging" (locked to prevent concurrent overwrite)
  python3 -c "
import sys
from didio_filelock import locked_json_update

def update(d):
    d['status'] = 'triaging'
    d['updated_at'] = sys.argv[2]

locked_json_update(sys.argv[1], update)
" "$card_file" "$now"

  echo "[blackhawk-triage] Card $card_id -> triaging" >&2

  # 2. Gather context (reuse if already generated this session)
  local ctx_file="$_OT_WARROOM_DIR/.triage-context.md"
  if [[ ! -f "$ctx_file" ]]; then
    ctx_file="$(gather_knowledge)"
  fi

  # 3. Spawn the Black Hawk Alpha agent
  #    Build a task payload that includes the card JSON + triage context
  local task_payload_file="$_OT_WARROOM_DIR/.triage-task-${card_id}.md"
  cat > "$task_payload_file" <<EOF
# Triage Card: ${card_id}

## Card Data
\`\`\`json
$(cat "$card_file")
\`\`\`

## Triage Context
$(cat "$ctx_file")

## Instructions

Assess this card following the Black Hawk Alpha triage process. Write your assessment
as a JSON object with these fields:
- recommendation: promote|defer|archive|needs_input
- priority: low|medium|high|max
- rationale: 2-3 sentences
- promoted_as: (only if recommending promote) suggested feature title
- knowledge_refs: list of ADRs or learnings that informed this decision
- questions: (only if needs_input) list of questions

Output your assessment as a fenced JSON block:
\`\`\`json
{ "recommendation": "...", "priority": "...", ... }
\`\`\`
EOF

  local spawn_exit=0
  if [[ "${DIDIO_DRY_RUN:-0}" == "1" ]]; then
    echo "[blackhawk-triage][DRY_RUN] Would spawn blackhawk-alpha agent for $card_id" >&2
    # In dry-run, skip the agent spawn and leave card in triaging
    return 0
  fi

  # Spawn blackhawk-alpha agent; capture output for assessment parsing
  local agent_output_file="$_OT_WARROOM_DIR/.triage-output-${card_id}.txt"
  set +e
  bash "${DIDIO_HOME:-$HOME/.claude-didio-config}/bin/didio-spawn-agent.sh" \
    blackhawk-alpha "TRIAGE" "$task_payload_file" \
    > "$agent_output_file" 2>&1
  spawn_exit=$?
  set -e

  if [[ $spawn_exit -ne 0 ]]; then
    echo "[blackhawk-triage] WARN: Black Hawk Alpha agent exited with code $spawn_exit for $card_id" >&2
  fi

  # 4. Parse agent output to extract the assessment JSON block
  local assessment_json
  assessment_json="$(python3 -c "
import re, sys, json

with open(sys.argv[1], 'r', encoding='utf-8', errors='replace') as f:
    content = f.read()

# Find JSON block in fenced code blocks
pattern = r'\`\`\`json\s*\n(.*?)\n\s*\`\`\`'
matches = re.findall(pattern, content, re.DOTALL)

# Find the assessment block (has 'recommendation' key)
for m in matches:
    try:
        d = json.loads(m)
        if 'recommendation' in d:
            print(json.dumps(d))
            sys.exit(0)
    except json.JSONDecodeError:
        continue

# Fallback: try to find any JSON object with 'recommendation'
pattern2 = r'\{[^{}]*\"recommendation\"[^{}]*\}'
matches2 = re.findall(pattern2, content)
for m in matches2:
    try:
        d = json.loads(m)
        if 'recommendation' in d:
            print(json.dumps(d))
            sys.exit(0)
    except json.JSONDecodeError:
        continue

# No assessment found
print('')
" "$agent_output_file" 2>/dev/null || echo "")"

  # 5. Write overlord_assessment to card JSON
  now="$(_ot_now_iso)"

  if [[ -n "$assessment_json" ]]; then
    # Validate assessment fields before writing to card
    local validation_result
    validation_result="$(python3 -c "
import json, sys

raw = sys.argv[1]
d = json.loads(raw)
errors = []
valid_recs = ['promote', 'defer', 'archive', 'needs_input']
valid_priorities = ['low', 'medium', 'high', 'max']

rec = d.get('recommendation', '')
if rec not in valid_recs:
    errors.append('recommendation \\'' + str(rec) + '\\' not in ' + str(valid_recs))

pri = d.get('priority', '')
if pri not in valid_priorities:
    d['priority'] = 'medium'
    d['_priority_warning'] = 'invalid priority \\'' + str(pri) + '\\' defaulted to medium'
    print('WARN: priority \\'' + str(pri) + '\\' invalid, defaulting to medium', file=sys.stderr)

rationale = d.get('rationale', '')
if not rationale or not str(rationale).strip():
    errors.append('rationale is empty or missing')

if errors:
    print(json.dumps({'valid': False, 'errors': errors}))
else:
    print(json.dumps({'valid': True, 'data': d}))
" "$assessment_json" 2>&1)"

    # Separate stderr warnings from stdout JSON
    local validation_json
    validation_json="$(echo "$validation_result" | grep -v '^WARN:' || true)"
    local validation_warnings
    validation_warnings="$(echo "$validation_result" | grep '^WARN:' || true)"

    # Print any warnings to stderr
    if [[ -n "$validation_warnings" ]]; then
      echo "$validation_warnings" >&2
    fi

    local is_valid
    is_valid="$(python3 -c "
import json, sys
d = json.loads(sys.argv[1])
print('true' if d.get('valid') else 'false')
" "$validation_json" 2>/dev/null || echo "false")"

    if [[ "$is_valid" == "true" ]]; then
      # Extract corrected assessment (with defaulted priority if applicable)
      local corrected_json
      corrected_json="$(python3 -c "
import json, sys
d = json.loads(sys.argv[1])
print(json.dumps(d.get('data', {})))
" "$validation_json")"

      # Locked read-modify-write to prevent concurrent assessment overwrite
      python3 -c "
import json, sys, os
sys.path.insert(0, os.path.join(os.environ.get('DIDIO_PROJECT_ROOT', os.getcwd()), 'lib'))
from didio_filelock import locked_json_update

assessment_raw = sys.argv[2]
now = sys.argv[3]

def update(d):
    assessment = json.loads(assessment_raw)
    assessment['assessed_at'] = now
    d['overlord_assessment'] = assessment
    d['updated_at'] = now
    rec = assessment.get('recommendation', 'needs_input')
    if rec == 'promote':
        d['status'] = 'promoted'
    elif rec == 'defer':
        d['status'] = 'deferred'
    elif rec == 'archive':
        d['status'] = 'archived'
    else:
        d['status'] = 'triaging'
    return rec

rec = locked_json_update(sys.argv[1], update)
print(rec)
" "$card_file" "$corrected_json" "$now"
    else
      # Validation failed: set card to triage_failed with error details
      local error_msg
      error_msg="$(python3 -c "
import json, sys
d = json.loads(sys.argv[1])
errs = d.get('errors', [])
print('Assessment validation failed: ' + '; '.join(errs))
" "$validation_json")"

      echo "[blackhawk-triage] VALIDATION FAILED for $card_id: $error_msg" >&2

      python3 -c "
import json, sys, os
sys.path.insert(0, os.path.join(os.environ.get('DIDIO_PROJECT_ROOT', os.getcwd()), 'lib'))
from didio_filelock import locked_json_update

now = sys.argv[2]
error_msg = sys.argv[3]
raw_assessment = sys.argv[4]

def update(d):
    d['overlord_assessment'] = {
        'assessed_at': now,
        'recommendation': None,
        'error': error_msg,
        'raw_assessment': raw_assessment
    }
    d['status'] = 'triage_failed'
    d['updated_at'] = now

locked_json_update(sys.argv[1], update)
" "$card_file" "$now" "$error_msg" "$assessment_json"
      echo "triage_failed"
    fi
  else
    # The agent has tool access and may have written the assessment directly
    # to the card JSON (via Write/Edit). Check the card file before falling
    # back to the generic "needs_input" override.
    local agent_wrote_assessment=""
    agent_wrote_assessment="$(python3 -c "
import json, sys
with open(sys.argv[1], 'r', encoding='utf-8') as f:
    d = json.load(f)
a = d.get('overlord_assessment')
if a and isinstance(a, dict):
    rec = a.get('recommendation', '')
    valid = ['promote', 'defer', 'archive', 'needs_input']
    if rec in valid and a.get('rationale'):
        print(rec)
    else:
        print('')
else:
    print('')
" "$card_file" 2>/dev/null || echo "")"

    if [[ -n "$agent_wrote_assessment" ]]; then
      # Agent already updated the card — respect its assessment
      echo "[blackhawk-triage] Agent wrote assessment directly to card $card_id (recommendation=$agent_wrote_assessment)" >&2

      # Ensure status matches the recommendation
      python3 -c "
import json, sys, os
sys.path.insert(0, os.path.join(os.environ.get('DIDIO_PROJECT_ROOT', os.getcwd()), 'lib'))
from didio_filelock import locked_json_update

def update(d):
    a = d.get('overlord_assessment', {})
    rec = a.get('recommendation', 'needs_input')
    if rec == 'promote':
        d['status'] = 'promoted'
    elif rec == 'defer':
        d['status'] = 'deferred'
    elif rec == 'archive':
        d['status'] = 'archived'
    else:
        d['status'] = rec
    return rec

rec = locked_json_update(sys.argv[1], update)
print(rec)
" "$card_file"
    else
      echo "[blackhawk-triage] WARN: No assessment extracted for $card_id; leaving as needs_input" >&2
      python3 -c "
import sys
from didio_filelock import locked_json_update

now = sys.argv[2]

def update(d):
    d['overlord_assessment'] = {
        'assessed_at': now,
        'recommendation': 'needs_input',
        'priority': 'medium',
        'rationale': 'Black Hawk Alpha agent did not produce a parseable assessment. Manual review needed.',
        'knowledge_refs': [],
        'questions': ['Agent output could not be parsed. Please review manually.']
    }
    d['status'] = 'needs_input'
    d['updated_at'] = now

locked_json_update(sys.argv[1], update)
" "$card_file" "$now"
      echo "needs_input"
    fi
  fi

  # Cleanup temp files
  rm -f "$task_payload_file" "$agent_output_file"
}

# ---------------------------------------------------------------------------
# promote_card(card_id)
#
# Called when Black Hawk Alpha recommends "promote". Delegates to the promote script.
# ---------------------------------------------------------------------------
promote_card() {
  local card_id="${1:?card_id required}"
  bash "${DIDIO_HOME:-$HOME/.claude-didio-config}/bin/didio-blackhawk-promote.sh" "$card_id"
}

# ---------------------------------------------------------------------------
# triage_batch()
#
# Process all INCOMING cards, respecting max_concurrent_promotions.
# Writes triage summary to logs/warroom/triage-<timestamp>.json
# ---------------------------------------------------------------------------
triage_batch() {
  mkdir -p "$_OT_CARDS_DIR" "$_OT_WARROOM_DIR"

  # Read config limits
  local max_promotions
  max_promotions="$(_ot_config_val "blackhawk.max_concurrent_promotions" "5")"
  local requires_confirmation
  requires_confirmation="$(_ot_config_val "blackhawk.promotion_requires_confirmation" "false")"

  # Count current promoted cards (not yet picked up)
  local current_promoted=0
  for card_file in "$_OT_CARDS_DIR"/WR-*.json; do
    [[ -f "$card_file" ]] || continue
    local status
    status="$(_ot_card_field "$card_file" "status")"
    if [[ "$status" == "promoted" ]]; then
      current_promoted=$((current_promoted + 1))
    fi
  done

  local promotions_remaining=$((max_promotions - current_promoted))
  if [[ $promotions_remaining -lt 0 ]]; then promotions_remaining=0; fi

  echo "[blackhawk-triage] Batch triage: max_promotions=$max_promotions current=$current_promoted remaining=$promotions_remaining" >&2

  # Gather knowledge once for the batch
  gather_knowledge > /dev/null

  # Collect incoming cards
  local cards_processed=0
  local promote_count=0
  local defer_count=0
  local archive_count=0
  local needs_input_count=0
  local results_json="[]"

  for card_file in "$_OT_CARDS_DIR"/WR-*.json; do
    [[ -f "$card_file" ]] || continue
    local status
    status="$(_ot_card_field "$card_file" "status")"
    [[ "$status" != "incoming" ]] && continue

    local card_id
    card_id="$(_ot_card_field "$card_file" "card_id")"

    echo "[blackhawk-triage] Processing $card_id..." >&2

    # Assess the card
    local recommendation
    recommendation="$(assess_card "$card_id")"
    cards_processed=$((cards_processed + 1))

    # Build result entry
    local result_entry=""
    case "$recommendation" in
      promote)
        if [[ $promotions_remaining -gt 0 && "$requires_confirmation" != "true" ]]; then
          promote_card "$card_id"
          promotions_remaining=$((promotions_remaining - 1))
          promote_count=$((promote_count + 1))

          local promoted_to
          promoted_to="$(_ot_card_field "$card_file" "promoted_to")"
          local title
          title="$(_ot_card_field "$card_file" "title")"

          result_entry="{\"card_id\":\"$card_id\",\"recommendation\":\"promote\",\"promoted_as\":\"$promoted_to -- $title\"}"
        elif [[ "$requires_confirmation" == "true" ]]; then
          echo "[blackhawk-triage] Card $card_id recommended for promotion but requires confirmation" >&2
          python3 -c "
import sys
from didio_filelock import locked_json_update
now = sys.argv[2]
def update(d):
    d['status'] = 'triaging'
    d['updated_at'] = now
locked_json_update(sys.argv[1], update)
" "$card_file" "$(_ot_now_iso)"
          needs_input_count=$((needs_input_count + 1))
          result_entry="{\"card_id\":\"$card_id\",\"recommendation\":\"promote\",\"note\":\"awaiting confirmation\"}"
        else
          echo "[blackhawk-triage] Card $card_id recommended for promotion but limit reached" >&2
          needs_input_count=$((needs_input_count + 1))
          result_entry="{\"card_id\":\"$card_id\",\"recommendation\":\"promote\",\"note\":\"promotion limit reached\"}"
        fi
        ;;
      defer)
        defer_count=$((defer_count + 1))
        local rationale
        rationale="$(python3 -c "
import json, sys
with open(sys.argv[1], 'r', encoding='utf-8') as f:
    d = json.load(f)
a = d.get('overlord_assessment', {})
print(a.get('rationale', ''))
" "$card_file" 2>/dev/null || echo "")"
        local esc_rationale="${rationale//\"/\\\"}"
        result_entry="{\"card_id\":\"$card_id\",\"recommendation\":\"defer\",\"rationale\":\"$esc_rationale\"}"
        ;;
      archive)
        archive_count=$((archive_count + 1))
        result_entry="{\"card_id\":\"$card_id\",\"recommendation\":\"archive\"}"
        ;;
      *)
        needs_input_count=$((needs_input_count + 1))
        result_entry="{\"card_id\":\"$card_id\",\"recommendation\":\"needs_input\"}"
        ;;
    esac

    # Append to results array
    if [[ -n "$result_entry" ]]; then
      results_json="$(python3 -c "
import json, sys
arr = json.loads(sys.argv[1])
entry = json.loads(sys.argv[2])
arr.append(entry)
print(json.dumps(arr))
" "$results_json" "$result_entry")"
    fi
  done

  # Write triage summary
  local today
  today="$(_ot_today)"

  # Determine sequence number for triage ID
  local triage_seq=1
  if compgen -G "$_OT_WARROOM_DIR/triage-*.json" > /dev/null 2>&1; then
    local max_seq=0
    for f in "$_OT_WARROOM_DIR"/triage-*.json; do
      local bname
      bname="$(basename "$f" .json)"
      local snum="${bname##*-}"
      if [[ "$snum" =~ ^[0-9]+$ ]]; then
        local n=$((10#$snum))
        if [[ $n -gt $max_seq ]]; then max_seq=$n; fi
      fi
    done
    triage_seq=$((max_seq + 1))
  fi

  local triage_id
  triage_id="$(printf 'OT-%s-%03d' "$today" "$triage_seq")"
  local now
  now="$(_ot_now_iso)"

  local summary_file="$_OT_WARROOM_DIR/triage-${today}-$(printf '%03d' "$triage_seq").json"

  python3 -c "
import json, sys

triage_id = sys.argv[1]
timestamp = sys.argv[2]
cards_processed = int(sys.argv[3])
results = json.loads(sys.argv[4])
promotions_remaining = int(sys.argv[5])
output_file = sys.argv[6]

summary = {
    'triage_id': triage_id,
    'timestamp': timestamp,
    'cards_processed': cards_processed,
    'results': results,
    'promotions_remaining': promotions_remaining
}

with open(output_file, 'w', encoding='utf-8') as f:
    json.dump(summary, f, indent=2)
    f.write('\n')
" "$triage_id" "$now" "$cards_processed" "$results_json" "$promotions_remaining" "$summary_file"

  echo "[blackhawk-triage] Batch complete: processed=$cards_processed promote=$promote_count defer=$defer_count archive=$archive_count needs_input=$needs_input_count" >&2
  echo "[blackhawk-triage] Summary: $summary_file" >&2
  echo "Triage complete: $cards_processed cards processed (promote=$promote_count defer=$defer_count archive=$archive_count needs_input=$needs_input_count)"
}

# ---------------------------------------------------------------------------
# CLI compatibility aliases (unprefixed wrappers)
#
# The CLI (bin/didio-blackhawk-triage.sh) calls these functions without
# the _ot_ prefix. These aliases let the CLI source this lib and use the
# functions directly.
# ---------------------------------------------------------------------------

_now_iso() { _ot_now_iso; }
_card_field() { _ot_card_field "$@"; }

# Read a nested field from the overlord_assessment object in a card JSON
_assessment_field() {
  local file="$1" field="$2"
  python3 -c "
import json, sys
with open(sys.argv[1], 'r', encoding='utf-8') as f:
    d = json.load(f)
a = d.get('overlord_assessment')
if a and isinstance(a, dict):
    v = a.get(sys.argv[2], '')
    if isinstance(v, (dict, list)):
        print(json.dumps(v))
    else:
        print(str(v) if v else '')
else:
    print('')
" "$file" "$field" 2>/dev/null || echo ""
}
