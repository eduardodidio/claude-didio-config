#!/usr/bin/env bash
# wave-context-extractor.sh — Extract focused context for wave N developers
# Usage: wave-context-extractor.sh <task-file> <wave-number> [prior-wave-summary]
# Output: focused context to stdout (or to file if --output specified)
#
# Extracts only:
#   - User Story section (always needed)
#   - Uncompleted ACs (lines matching `- [ ]` but NOT `- [x]`)
#   - Dev Notes section
#   - Prior wave summary (if provided)
#
# Flags:
#   --output <file>    Write to file instead of stdout
#   --full-context     Output entire task file unchanged (bypass)
set -euo pipefail

# --- Parse arguments ---
OUTPUT_FILE=""
FULL_CONTEXT=0
POSITIONAL=()

while [[ $# -gt 0 ]]; do
  case "$1" in
    --output)
      OUTPUT_FILE="${2:?--output requires a file path}"
      shift 2
      ;;
    --full-context)
      FULL_CONTEXT=1
      shift
      ;;
    *)
      POSITIONAL+=("$1")
      shift
      ;;
  esac
done

TASK_FILE="${POSITIONAL[0]:-}"
WAVE="${POSITIONAL[1]:-}"
PRIOR_SUMMARY="${POSITIONAL[2]:-}"

if [[ -z "$TASK_FILE" || -z "$WAVE" ]]; then
  echo "Usage: wave-context-extractor.sh [--output <file>] [--full-context] <task-file> <wave-number> [prior-wave-summary]" >&2
  exit 1
fi

if [[ ! -f "$TASK_FILE" ]]; then
  echo "[wave-context-extractor] task file not found: $TASK_FILE" >&2
  exit 1
fi

ORIGINAL_BYTES=$(wc -c < "$TASK_FILE")

# --- Full context bypass ---
if [[ "$FULL_CONTEXT" -eq 1 ]]; then
  if [[ -n "$OUTPUT_FILE" ]]; then
    cp "$TASK_FILE" "$OUTPUT_FILE"
  else
    cat "$TASK_FILE"
  fi
  echo "[wave-context-extractor] original=${ORIGINAL_BYTES}bytes extracted=${ORIGINAL_BYTES}bytes reduction=0%" >&2
  exit 0
fi

# --- Extract sections ---
# We use awk to pull out specific markdown sections.
# Strategy: read the file, identify section headers (## lines), and extract
# the content of User Story, Dev Notes, and Acceptance Criteria sections.

extract_section() {
  local file="$1"
  local section_name="$2"
  # Extract from "## <section_name>" until the next "## " or EOF
  awk -v sect="$section_name" '
    BEGIN { printing = 0 }
    /^## / {
      if (printing) { printing = 0 }
      # Case-insensitive match on the section name
      header = $0
      sub(/^## */, "", header)
      if (tolower(header) == tolower(sect)) { printing = 1 }
    }
    printing { print }
  ' "$file"
}

# Check if the file has standard sections; if not, output full file as fallback
has_sections=0
if grep -qE '^## (User Story|Dev Notes|Acceptance Criteria)' "$TASK_FILE" 2>/dev/null; then
  has_sections=1
fi

if [[ "$has_sections" -eq 0 ]]; then
  # Fallback: no standard sections found, output full file
  if [[ -n "$OUTPUT_FILE" ]]; then
    cp "$TASK_FILE" "$OUTPUT_FILE"
  else
    cat "$TASK_FILE"
  fi
  echo "[wave-context-extractor] original=${ORIGINAL_BYTES}bytes extracted=${ORIGINAL_BYTES}bytes reduction=0% (fallback: no standard sections)" >&2
  exit 0
fi

# --- Build extracted context ---
EXTRACTED=""

# 1. Title and metadata (everything before the first ## section)
HEADER=$(awk '/^## / { exit } { print }' "$TASK_FILE")
if [[ -n "$HEADER" ]]; then
  EXTRACTED+="$HEADER"
  EXTRACTED+=$'\n'
fi

# 2. User Story section (always included)
USER_STORY=$(extract_section "$TASK_FILE" "User Story")
if [[ -n "$USER_STORY" ]]; then
  EXTRACTED+="$USER_STORY"
  EXTRACTED+=$'\n\n'
fi

# 3. Dev Notes section (always included for context)
DEV_NOTES=$(extract_section "$TASK_FILE" "Dev Notes")
if [[ -n "$DEV_NOTES" ]]; then
  EXTRACTED+="$DEV_NOTES"
  EXTRACTED+=$'\n\n'
fi

# 4. Uncompleted Acceptance Criteria only
AC_SECTION=$(extract_section "$TASK_FILE" "Acceptance Criteria")
if [[ -n "$AC_SECTION" ]]; then
  # Keep the header, then only uncompleted items (- [ ])
  EXTRACTED+="## Acceptance Criteria (remaining)"
  EXTRACTED+=$'\n\n'
  UNCOMPLETED=$(echo "$AC_SECTION" | grep -E '^\s*- \[ \]' || true)
  if [[ -n "$UNCOMPLETED" ]]; then
    EXTRACTED+="$UNCOMPLETED"
    EXTRACTED+=$'\n'
  else
    EXTRACTED+="All acceptance criteria completed."
    EXTRACTED+=$'\n'
  fi
  EXTRACTED+=$'\n'
fi

# 5. Prior wave summary (if provided)
if [[ -n "$PRIOR_SUMMARY" && -f "$PRIOR_SUMMARY" ]]; then
  EXTRACTED+="## Prior Wave Summary"
  EXTRACTED+=$'\n\n'
  EXTRACTED+="$(cat "$PRIOR_SUMMARY")"
  EXTRACTED+=$'\n'
fi

# --- Output ---
if [[ -n "$OUTPUT_FILE" ]]; then
  # Ensure parent directory exists
  mkdir -p "$(dirname "$OUTPUT_FILE")"
  printf '%s\n' "$EXTRACTED" > "$OUTPUT_FILE"
  EXTRACTED_BYTES=$(wc -c < "$OUTPUT_FILE")
else
  printf '%s\n' "$EXTRACTED"
  EXTRACTED_BYTES=$(printf '%s\n' "$EXTRACTED" | wc -c)
fi

# --- Log reduction ---
if [[ "$ORIGINAL_BYTES" -gt 0 ]]; then
  REDUCTION=$(( (ORIGINAL_BYTES - EXTRACTED_BYTES) * 100 / ORIGINAL_BYTES ))
  # Clamp to 0 if negative (extracted could theoretically be larger with summary)
  if [[ "$REDUCTION" -lt 0 ]]; then
    REDUCTION=0
  fi
else
  REDUCTION=0
fi

echo "[wave-context-extractor] original=${ORIGINAL_BYTES}bytes extracted=${EXTRACTED_BYTES}bytes reduction=${REDUCTION}%" >&2
