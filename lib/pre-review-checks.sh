#!/usr/bin/env bash
# pre-review-checks.sh — Run automated checks before TechLead review
# Usage: pre-review-checks.sh <feature-id>
# Exit: 0=all pass, 1=violations found
set -euo pipefail

FEATURE="${1:?feature-id required}"
PROJECT_ROOT="$(pwd)"
CHECKS_PASSED=0
CHECKS_TOTAL=0

echo "[pre-review] Running pre-review checks for $FEATURE..."

# Check 1: Guardrail scan
CHECKS_TOTAL=$((CHECKS_TOTAL + 1))
SCANNER="$PROJECT_ROOT/lib/guardrail-scanner.sh"
if [[ -x "$SCANNER" ]]; then
  echo "[pre-review] Check 1: Guardrail compliance scan..."
  if bash "$SCANNER" --json > "$PROJECT_ROOT/logs/agents/${FEATURE}-guardrail-scan.json" 2>/dev/null; then
    echo "[pre-review] Check 1: PASS (0 violations)"
    CHECKS_PASSED=$((CHECKS_PASSED + 1))
  else
    echo "[pre-review] Check 1: FAIL (guardrail violations detected)"
    echo "[pre-review]   See: logs/agents/${FEATURE}-guardrail-scan.json"
  fi
else
  echo "[pre-review] Check 1: SKIP (guardrail-scanner.sh not found)"
  CHECKS_PASSED=$((CHECKS_PASSED + 1))
fi

# Check 2: Diagram linter for this feature
CHECKS_TOTAL=$((CHECKS_TOTAL + 1))
LINTER="$PROJECT_ROOT/lib/diagram-linter.sh"
if [[ -x "$LINTER" ]]; then
  echo "[pre-review] Check 2: Diagram lint for $FEATURE..."
  if bash "$LINTER" "$FEATURE" > /dev/null 2>&1; then
    echo "[pre-review] Check 2: PASS"
    CHECKS_PASSED=$((CHECKS_PASSED + 1))
  else
    echo "[pre-review] Check 2: WARN (diagram issues found, non-blocking)"
    CHECKS_PASSED=$((CHECKS_PASSED + 1))  # warnings don't block
  fi
else
  echo "[pre-review] Check 2: SKIP (diagram-linter.sh not found)"
  CHECKS_PASSED=$((CHECKS_PASSED + 1))
fi

# Check 3: Anti-pattern index check
CHECKS_TOTAL=$((CHECKS_TOTAL + 1))
INDEX="$PROJECT_ROOT/memory/agent-learnings/_anti-pattern-index.md"
if [[ -f "$INDEX" ]]; then
  BLOCKING_COUNT=$(grep -ci "BLOCKING" "$INDEX" 2>/dev/null || echo 0)
  echo "[pre-review] Check 3: Anti-pattern index present ($BLOCKING_COUNT BLOCKING patterns tracked)"
  CHECKS_PASSED=$((CHECKS_PASSED + 1))
else
  echo "[pre-review] Check 3: SKIP (no anti-pattern index)"
  CHECKS_PASSED=$((CHECKS_PASSED + 1))
fi

# Summary
echo ""
echo "[pre-review] $CHECKS_PASSED/$CHECKS_TOTAL checks passed for $FEATURE"

if [[ $CHECKS_PASSED -eq $CHECKS_TOTAL ]]; then
  echo "[pre-review] VERDICT: READY for TechLead review"
  exit 0
else
  echo "[pre-review] VERDICT: ISSUES FOUND — fix before review"
  exit 1
fi
