#!/usr/bin/env bash
# diagram-linter.sh — Validate Mermaid diagrams for syntax and staleness
# Usage: diagram-linter.sh [<FXX>] [--json]
# Exit: 0=clean, 1=errors found, 2=usage error
set -euo pipefail

# --- Defaults ---
DIAGRAMS_DIR="./docs/diagrams"
TASKS_DIR="./tasks/features"
FILTER_FEATURE=""
JSON_OUTPUT=0

# --- Parse args ---
for arg in "$@"; do
  case "$arg" in
    --json)   JSON_OUTPUT=1 ;;
    --help|-h)
      echo "Usage: diagram-linter.sh [<FXX>] [--json]"
      echo ""
      echo "Validates Mermaid .mmd diagrams for syntax, staleness, and completeness."
      echo ""
      echo "Options:"
      echo "  <FXX>    Lint only diagrams for a specific feature (e.g., F36)"
      echo "  --json   Output results as structured JSON"
      echo ""
      echo "Exit codes: 0=clean, 1=errors/warnings found, 2=usage error"
      exit 0
      ;;
    F[0-9]*)  FILTER_FEATURE="$arg" ;;
    *)
      echo "ERROR: Unknown argument '$arg'. Try --help." >&2
      exit 2
      ;;
  esac
done

# --- Validate directories ---
if [[ ! -d "$DIAGRAMS_DIR" ]]; then
  echo "ERROR: Diagrams directory not found: $DIAGRAMS_DIR" >&2
  exit 2
fi

# --- Collect diagram files ---
if [[ -n "$FILTER_FEATURE" ]]; then
  mapfile -t MMD_FILES < <(ls "$DIAGRAMS_DIR"/${FILTER_FEATURE}-*.mmd "$DIAGRAMS_DIR"/${FILTER_FEATURE}*.mmd 2>/dev/null | sort -u)
else
  mapfile -t MMD_FILES < <(ls "$DIAGRAMS_DIR"/*.mmd 2>/dev/null)
fi

TOTAL_FILES=${#MMD_FILES[@]}

TMP_DIR=$(mktemp -d)
trap 'rm -rf "$TMP_DIR"' EXIT

# ============================================================
# Check A: Syntax Validation — single awk pass per file is too slow on MINGW
# Instead: batch all files through one awk invocation
# ============================================================

# Build a file list for awk to process
printf '%s\n' "${MMD_FILES[@]+${MMD_FILES[@]}}" > "$TMP_DIR/file_list"

# Single awk invocation processes ALL diagram files
awk '
BEGIN {
  # Valid diagram types
  split("graph flowchart sequenceDiagram classDiagram stateDiagram stateDiagram-v2 erDiagram gantt pie journey gitgraph C4Context C4Container C4Component C4Deployment mindmap timeline block-beta ---", types_arr, " ")
  for (i in types_arr) valid_types[types_arr[i]] = 1

  current_file = ""
  found_type = 0
  first_token = ""
  open_brace = 0; close_brace = 0
  open_bracket = 0; close_bracket = 0
  open_paren = 0; close_paren = 0
  bad_quote_line = 0
  has_empty_node = 0
  is_empty = 1
  line_in_file = 0
}

function report_file() {
  if (current_file == "") return
  fname = current_file
  n = split(fname, parts, "/")
  bname = parts[n]
  errors = ""

  if (is_empty) {
    print bname "|empty file"
    return
  }

  if (!found_type) {
    errors = "no diagram type found"
  } else if (!(first_token in valid_types)) {
    errors = "invalid diagram type \x27" first_token "\x27"
  }

  if (open_brace != close_brace)
    errors = (errors != "" ? errors "; " : "") "unbalanced braces ({=" open_brace ", }=" close_brace ")"
  if (open_bracket != close_bracket)
    errors = (errors != "" ? errors "; " : "") "unbalanced brackets ([=" open_bracket ", ]=" close_bracket ")"
  if (open_paren != close_paren)
    errors = (errors != "" ? errors "; " : "") "unbalanced parentheses ((=" open_paren ", )=" close_paren ")"
  if (bad_quote_line > 0)
    errors = (errors != "" ? errors "; " : "") "unclosed quote at line " bad_quote_line
  if (has_empty_node)
    errors = (errors != "" ? errors "; " : "") "empty node detected ([] or ())"

  if (errors != "") print bname "|" errors
}

FNR == 1 {
  # New file — report previous and reset
  report_file()
  current_file = FILENAME
  found_type = 0
  first_token = ""
  open_brace = 0; close_brace = 0
  open_bracket = 0; close_bracket = 0
  open_paren = 0; close_paren = 0
  bad_quote_line = 0
  has_empty_node = 0
  is_empty = 1
  line_in_file = 0
}

{
  line_in_file++
  # Check if line is non-empty non-comment
  trimmed = $0
  gsub(/^[ \t]+/, "", trimmed)
  if (trimmed == "" || substr(trimmed, 1, 2) == "%%") next

  is_empty = 0

  # First meaningful line — extract diagram type
  if (!found_type) {
    found_type = 1
    split(trimmed, words, " ")
    first_token = words[1]
    # Also split by tab
    split(first_token, tw, "\t")
    first_token = tw[1]
  }

  # Count brackets (on non-comment lines)
  for (i = 1; i <= length($0); i++) {
    c = substr($0, i, 1)
    if (c == "{") open_brace++
    else if (c == "}") close_brace++
    else if (c == "[") open_bracket++
    else if (c == "]") close_bracket++
    else if (c == "(") open_paren++
    else if (c == ")") close_paren++
  }

  # Count double quotes
  q = gsub(/"/, "&", trimmed)
  if (q % 2 != 0 && bad_quote_line == 0) bad_quote_line = line_in_file

  # Empty nodes
  if (index($0, "[]") > 0 || index($0, "()") > 0) has_empty_node = 1
}

END {
  report_file()
}
' "${MMD_FILES[@]+${MMD_FILES[@]}}" > "$TMP_DIR/syntax_errors" 2>/dev/null || true

# ============================================================
# Check B: Staleness Detection — all in awk
# ============================================================
: > "$TMP_DIR/stale_warnings"

_source_dirs=""
[[ -d "./lib" ]] && _source_dirs="./lib"
[[ -d "./bin" ]] && _source_dirs="$_source_dirs ./bin"
[[ -d "$TASKS_DIR" ]] && _source_dirs="$_source_dirs $TASKS_DIR"

if [[ -n "$_source_dirs" ]]; then
  # Collect source mtimes + diagram mtimes, process in single awk
  {
    # Source files: S<TAB>mtime<TAB>path
    # shellcheck disable=SC2086
    find $_source_dirs -maxdepth 2 -type f -printf 'S\t%T@\t%p\n' 2>/dev/null
    # Diagram files: D<TAB>mtime<TAB>path
    for mmd_file in "${MMD_FILES[@]+${MMD_FILES[@]}}"; do
      find "$mmd_file" -maxdepth 0 -printf 'D\t%T@\t%p\n' 2>/dev/null
    done
  } | awk -F'\t' '
  {
    type = $1
    mtime = int($2)
    path = $3
    n = split(path, parts, "/")
    bn = parts[n]

    if (type == "S") {
      # Extract feature ID from source file or directory
      fid = ""
      if (match(bn, /[Ff]([0-9]+[A-Z]?)/, m)) {
        fid = "F" m[1]
      } else {
        # Try parent dir name for tasks/features/F25-xxx/file
        for (i = 1; i <= n-1; i++) {
          if (match(parts[i], /^(F[0-9]+[A-Z]?)-/, m)) {
            fid = m[1]
            break
          }
        }
      }
      if (fid == "") next
      if (mtime > src_mt[fid]) {
        src_mt[fid] = mtime
      }
    } else if (type == "D") {
      if (match(bn, /^(F[0-9]+[A-Z]?)-/, m)) {
        fid = m[1]
        diag_mt[bn] = mtime
        diag_fid[bn] = fid
      }
    }
  }
  END {
    for (bn in diag_mt) {
      fid = diag_fid[bn]
      if (fid in src_mt && src_mt[fid] > diag_mt[bn] && src_mt[fid] > 0) {
        src_date = strftime("%Y-%m-%d", src_mt[fid])
        diag_date = strftime("%Y-%m-%d", diag_mt[bn])
        print bn "|source updated " src_date ", diagram " diag_date
      }
    }
  }
  ' > "$TMP_DIR/stale_warnings" 2>/dev/null || true
fi

# ============================================================
# Check C: Completeness
# ============================================================
: > "$TMP_DIR/missing_warnings"
if [[ -d "$TASKS_DIR" ]]; then
  for dir in "$TASKS_DIR"/F*/; do
    [[ ! -d "$dir" ]] && continue
    dirname=$(basename "$dir")
    fid=""
    if [[ "$dirname" =~ ^(F[0-9]+[A-Z]?)- ]]; then
      fid="${BASH_REMATCH[1]}"
    else
      continue
    fi
    [[ -n "$FILTER_FEATURE" && "$fid" != "$FILTER_FEATURE" ]] && continue

    missing=""
    [[ ! -f "$DIAGRAMS_DIR/${fid}-architecture.mmd" ]] && missing="${fid}-architecture.mmd"
    [[ ! -f "$DIAGRAMS_DIR/${fid}-journey.mmd" ]] && missing="${missing:+$missing, }${fid}-journey.mmd"
    [[ -n "$missing" ]] && echo "${fid}|missing $missing" >> "$TMP_DIR/missing_warnings"
  done
fi

# ============================================================
# Output
# ============================================================
mapfile -t SYNTAX_ERRORS < "$TMP_DIR/syntax_errors"
mapfile -t STALE_WARNINGS < "$TMP_DIR/stale_warnings"
mapfile -t MISSING_WARNINGS < "$TMP_DIR/missing_warnings"

# Filter empty entries from mapfile of empty files
SYNTAX_COUNT=${#SYNTAX_ERRORS[@]}
STALE_COUNT=${#STALE_WARNINGS[@]}
MISSING_COUNT=${#MISSING_WARNINGS[@]}
[[ $SYNTAX_COUNT -eq 1 && -z "${SYNTAX_ERRORS[0]:-}" ]] && SYNTAX_COUNT=0 && SYNTAX_ERRORS=()
[[ $STALE_COUNT -eq 1 && -z "${STALE_WARNINGS[0]:-}" ]] && STALE_COUNT=0 && STALE_WARNINGS=()
[[ $MISSING_COUNT -eq 1 && -z "${MISSING_WARNINGS[0]:-}" ]] && MISSING_COUNT=0 && MISSING_WARNINGS=()

TOTAL_WARNINGS=$((STALE_COUNT + MISSING_COUNT))
TOTAL_ERRORS=$SYNTAX_COUNT

if [[ "$JSON_OUTPUT" -eq 1 ]]; then
  echo "{"
  echo "  \"total_files\": $TOTAL_FILES,"
  echo "  \"syntax_errors\": $SYNTAX_COUNT,"
  echo "  \"stale_warnings\": $STALE_COUNT,"
  echo "  \"missing_warnings\": $MISSING_COUNT,"

  echo "  \"errors\": ["
  idx=0
  for entry in "${SYNTAX_ERRORS[@]+${SYNTAX_ERRORS[@]}}"; do
    [[ -z "$entry" ]] && continue
    idx=$((idx + 1))
    efile="${entry%%|*}"
    ereason="${entry#*|}"
    ereason="${ereason//\"/\\\"}"
    printf '    {"file": "%s", "reason": "%s"}' "$efile" "$ereason"
    [[ $idx -lt $SYNTAX_COUNT ]] && echo "," || echo ""
  done
  echo "  ],"

  echo "  \"stale\": ["
  idx=0
  for entry in "${STALE_WARNINGS[@]+${STALE_WARNINGS[@]}}"; do
    [[ -z "$entry" ]] && continue
    idx=$((idx + 1))
    sfile="${entry%%|*}"
    sdetail="${entry#*|}"
    sdetail="${sdetail//\"/\\\"}"
    printf '    {"file": "%s", "detail": "%s"}' "$sfile" "$sdetail"
    [[ $idx -lt $STALE_COUNT ]] && echo "," || echo ""
  done
  echo "  ],"

  echo "  \"missing\": ["
  idx=0
  for entry in "${MISSING_WARNINGS[@]+${MISSING_WARNINGS[@]}}"; do
    [[ -z "$entry" ]] && continue
    idx=$((idx + 1))
    mfid="${entry%%|*}"
    mdetail="${entry#*|}"
    mdetail="${mdetail//\"/\\\"}"
    printf '    {"feature": "%s", "detail": "%s"}' "$mfid" "$mdetail"
    [[ $idx -lt $MISSING_COUNT ]] && echo "," || echo ""
  done
  echo "  ],"

  echo "  \"verdict\": \"$TOTAL_WARNINGS warnings, $TOTAL_ERRORS errors\""
  echo "}"
else
  echo "[diagram-linter] Scanning $TOTAL_FILES diagrams..."
  echo ""
  echo "Syntax Errors: $SYNTAX_COUNT"
  echo "Stale Diagrams: $STALE_COUNT"
  echo "Missing Diagrams: $MISSING_COUNT"

  if [[ $SYNTAX_COUNT -gt 0 ]]; then
    echo ""
    echo "Errors:"
    for entry in "${SYNTAX_ERRORS[@]}"; do
      [[ -z "$entry" ]] && continue
      efile="${entry%%|*}"
      ereason="${entry#*|}"
      echo "  $efile ($ereason)"
    done
  fi

  if [[ $STALE_COUNT -gt 0 ]]; then
    echo ""
    echo "Stale:"
    for entry in "${STALE_WARNINGS[@]}"; do
      [[ -z "$entry" ]] && continue
      sfile="${entry%%|*}"
      sdetail="${entry#*|}"
      echo "  $sfile ($sdetail)"
    done
  fi

  if [[ $MISSING_COUNT -gt 0 ]]; then
    echo ""
    echo "Missing:"
    for entry in "${MISSING_WARNINGS[@]}"; do
      [[ -z "$entry" ]] && continue
      mfid="${entry%%|*}"
      mdetail="${entry#*|}"
      echo "  $mfid -- $mdetail"
    done
  fi

  echo ""
  echo "VERDICT: $TOTAL_WARNINGS warnings, $TOTAL_ERRORS errors"
fi

# Exit code: 1 if any errors or warnings, 0 if clean
if [[ $((TOTAL_ERRORS + TOTAL_WARNINGS)) -gt 0 ]]; then
  exit 1
fi
exit 0
