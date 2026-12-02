#!/usr/bin/env bash
# guardrail-scanner.sh — Scan codebase for CLAUDE.md guardrail violations
# Usage: guardrail-scanner.sh [--json] [--fix]
# Exit: 0=clean, 1=violations found
set -euo pipefail

# --- Options ---
JSON_OUTPUT=0
FIX_MODE=0
for arg in "$@"; do
  case "$arg" in
    --json) JSON_OUTPUT=1 ;;
    --fix)  FIX_MODE=1 ;;
  esac
done

# --- Project root detection ---
PROJECT_ROOT="${PROJECT_ROOT:-$(git rev-parse --show-toplevel 2>/dev/null || pwd)}"

# --- Counters and collectors ---
VIOLATIONS=0
WARNINGS=0
declare -a VIOLATION_MSGS=()
declare -a WARNING_MSGS=()

add_violation() {
  local file="$1" line="$2" msg="$3"
  VIOLATIONS=$((VIOLATIONS + 1))
  VIOLATION_MSGS+=("  ${file}:${line} -- ${msg}")
}

add_warning() {
  local file="$1" line="$2" msg="$3"
  WARNINGS=$((WARNINGS + 1))
  WARNING_MSGS+=("  ${file}:${line} -- ${msg}")
}

# --- Exclude patterns for grep ---
# Exclude non-project dirs, samples, the scanner itself, and test fixtures
# Directories to skip: non-project, generated, documentation, logs, tests, hooks
# Tests and hooks reference guardrail patterns in a protective/testing context
EXCLUDE_DIRS="--exclude-dir=node_modules --exclude-dir=Python --exclude-dir=.git --exclude-dir=vendor --exclude-dir=__pycache__ --exclude-dir=.venv --exclude-dir=gen --exclude-dir=blackhawk-desktop --exclude-dir=target --exclude-dir=dist --exclude-dir=build --exclude-dir=.next --exclude-dir=logs --exclude-dir=docs --exclude-dir=templates --exclude-dir=memory --exclude-dir=tests --exclude-dir=.githooks --exclude-dir=prompts"
EXCLUDE_FILES="--exclude=*.sample --exclude=guardrail-scanner.sh --exclude=delta-security.sh --exclude=*.min.js --exclude=*.lock --exclude=CLAUDE.md --exclude=*.md --exclude=*.mmd --exclude=*.json --exclude=*.jsonl --exclude=*.html"

scan_files() {
  # Run grep in project root with exclusions; return empty on no match
  grep -rn $EXCLUDE_DIRS $EXCLUDE_FILES "$@" "$PROJECT_ROOT" 2>/dev/null || true
}

[[ "$JSON_OUTPUT" -eq 0 ]] && echo "[guardrail-scanner] Scanning project for CLAUDE.md compliance..."

# =========================================================================
# GIT CHECKS
# =========================================================================

# 1. git rebase on shared branches
while IFS=: read -r file line content; do
  [[ -z "$file" ]] && continue
  rel="${file#$PROJECT_ROOT/}"
  add_violation "$rel" "$line" "git rebase on shared branch (CLAUDE.md: NUNCA rodar git rebase em branches compartilhadas)"
done < <(scan_files -P 'git\s+rebase\s.*(main|master|develop)')

# 2. git push --force / --force-with-lease
while IFS=: read -r file line content; do
  [[ -z "$file" ]] && continue
  rel="${file#$PROJECT_ROOT/}"
  add_violation "$rel" "$line" "git push --force (CLAUDE.md: NUNCA rodar git push --force)"
done < <(scan_files -P 'git\s+push\s+.*--(force|force-with-lease)')

# 3. git reset --hard (warning, not violation)
while IFS=: read -r file line content; do
  [[ -z "$file" ]] && continue
  rel="${file#$PROJECT_ROOT/}"
  add_warning "$rel" "$line" "git reset --hard (use with caution)"
done < <(scan_files -P 'git\s+reset\s+--hard')

# 4. --no-verify in scripts
while IFS=: read -r file line content; do
  [[ -z "$file" ]] && continue
  rel="${file#$PROJECT_ROOT/}"
  add_violation "$rel" "$line" "--no-verify flag (CLAUDE.md: NUNCA usar --no-verify)"
done < <(scan_files -P '--no-verify')

# 5. git add -A or git add .
while IFS=: read -r file line content; do
  [[ -z "$file" ]] && continue
  rel="${file#$PROJECT_ROOT/}"
  add_violation "$rel" "$line" "git add -A or git add . (CLAUDE.md: NUNCA usar git add -A ou git add .)"
done < <(scan_files -P 'git\s+add\s+(-A|\.)\s*($|[^/])')

# 6. Committed secret files (.env, credentials.*, *.pem, *.key)
while IFS= read -r file; do
  [[ -z "$file" ]] && continue
  rel="${file#$PROJECT_ROOT/}"
  # Skip .env.example and .env.sample
  [[ "$rel" == *.example ]] && continue
  [[ "$rel" == *.sample ]] && continue
  add_violation "$rel" "1" "Secret file committed (CLAUDE.md: NUNCA commitar arquivos com segredos)"
done < <(find "$PROJECT_ROOT" \
  \( -name node_modules -o -name .git -o -name Python -o -name vendor -o -name __pycache__ -o -name gen -o -name blackhawk-desktop -o -name target -o -name dist -o -name build -o -name .next -o -name logs \) -prune -o \
  \( -name ".env" -o -name "credentials.*" -o -name "*.pem" -o -name "*.key" \) -print 2>/dev/null || true)

# =========================================================================
# CODE CHECKS
# =========================================================================

# 7. Hardcoded secrets patterns (API keys, tokens, passwords)
while IFS=: read -r file line content; do
  [[ -z "$file" ]] && continue
  rel="${file#$PROJECT_ROOT/}"
  # Skip markdown docs, test fixtures, and this scanner
  case "$rel" in
    *.md|*.mmd|*.html|docs/*|templates/*) continue ;;
  esac
  add_violation "$rel" "$line" "Possible hardcoded secret (CLAUDE.md: NUNCA hardcodear secrets)"
done < <(scan_files -Pi "(api[_-]?key|api[_-]?secret|auth[_-]?token|password)\s*[:=]\s*['\"][A-Za-z0-9+/=_-]{16,}['\"]")

# 8. Disabled validation/auth patterns
while IFS=: read -r file line content; do
  [[ -z "$file" ]] && continue
  rel="${file#$PROJECT_ROOT/}"
  # Skip markdown/docs
  case "$rel" in
    *.md|*.mmd|docs/*|templates/*) continue ;;
  esac
  add_warning "$rel" "$line" "Disabled validation/auth pattern detected"
done < <(scan_files -Pi '(//\s*disabled|#\s*disabled|skip_auth|disable_validation|NOAUTH|bypass.?auth)')

# =========================================================================
# OUTPUT
# =========================================================================

if [[ "$JSON_OUTPUT" -eq 1 ]]; then
  # JSON output
  violations_json="["
  first=1
  for msg in "${VIOLATION_MSGS[@]+${VIOLATION_MSGS[@]}}"; do
    [[ "$first" -eq 1 ]] && first=0 || violations_json+=","
    # Escape for JSON
    escaped="${msg//\\/\\\\}"
    escaped="${escaped//\"/\\\"}"
    violations_json+="\"${escaped}\""
  done
  violations_json+="]"

  warnings_json="["
  first=1
  for msg in "${WARNING_MSGS[@]+${WARNING_MSGS[@]}}"; do
    [[ "$first" -eq 1 ]] && first=0 || warnings_json+=","
    escaped="${msg//\\/\\\\}"
    escaped="${escaped//\"/\\\"}"
    warnings_json+="\"${escaped}\""
  done
  warnings_json+="]"

  verdict="COMPLIANT"
  [[ "$VIOLATIONS" -gt 0 ]] && verdict="NON-COMPLIANT"

  cat <<ENDJSON
{
  "violations": $VIOLATIONS,
  "warnings": $WARNINGS,
  "verdict": "$verdict",
  "violation_details": $violations_json,
  "warning_details": $warnings_json
}
ENDJSON
else
  echo ""
  echo "VIOLATIONS: $VIOLATIONS"
  echo "WARNINGS: $WARNINGS"

  if [[ "${#VIOLATION_MSGS[@]}" -gt 0 ]]; then
    echo ""
    echo "Violations:"
    for msg in "${VIOLATION_MSGS[@]}"; do
      echo "$msg"
    done
  fi

  if [[ "${#WARNING_MSGS[@]}" -gt 0 ]]; then
    echo ""
    echo "Warnings:"
    for msg in "${WARNING_MSGS[@]}"; do
      echo "$msg"
    done
  fi

  echo ""
  if [[ "$VIOLATIONS" -gt 0 ]]; then
    echo "VERDICT: NON-COMPLIANT ($VIOLATIONS violations, $WARNINGS warnings)"
  else
    echo "VERDICT: COMPLIANT (0 violations, $WARNINGS warnings)"
  fi
fi

# Exit code: 0=clean (warnings OK), 1=violations found
[[ "$VIOLATIONS" -eq 0 ]]
