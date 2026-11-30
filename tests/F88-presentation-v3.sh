#!/usr/bin/env bash
# F88 -- Presentation Package v3 E2E Tests (12 TAP)
set -euo pipefail

PASS=0; FAIL=0; TOTAL=0
_pass() { PASS=$((PASS+1)); TOTAL=$((TOTAL+1)); echo "  PASS: $1"; }
_fail() { FAIL=$((FAIL+1)); TOTAL=$((TOTAL+1)); echo "  FAIL: $1"; }

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export DIDIO_HOME="$SCRIPT_DIR"

PRES_DIR="$SCRIPT_DIR/docs/presentation"
DIAG_DIR="$SCRIPT_DIR/docs/diagrams"

echo "=== F88 -- Presentation Package v3 E2E Tests ==="
echo ""

# --- Test 1: slides-v3.md exists and is non-empty ---
if [[ -s "$PRES_DIR/slides-v3.md" ]]; then
  _pass "T01 slides-v3.md exists and is non-empty"
else
  _fail "T01 slides-v3.md exists and is non-empty"
fi

# --- Test 2: exec-summary-v3.md exists and is non-empty ---
if [[ -s "$PRES_DIR/exec-summary-v3.md" ]]; then
  _pass "T02 exec-summary-v3.md exists and is non-empty"
else
  _fail "T02 exec-summary-v3.md exists and is non-empty"
fi

# --- Test 3: demo-script-v3.md exists and is non-empty ---
if [[ -s "$PRES_DIR/demo-script-v3.md" ]]; then
  _pass "T03 demo-script-v3.md exists and is non-empty"
else
  _fail "T03 demo-script-v3.md exists and is non-empty"
fi

# --- Test 4: feature-matrix.md exists and is non-empty ---
if [[ -s "$PRES_DIR/feature-matrix.md" ]]; then
  _pass "T04 feature-matrix.md exists and is non-empty"
else
  _fail "T04 feature-matrix.md exists and is non-empty"
fi

# --- Test 5: squad-roster.md exists and is non-empty ---
if [[ -s "$PRES_DIR/squad-roster.md" ]]; then
  _pass "T05 squad-roster.md exists and is non-empty"
else
  _fail "T05 squad-roster.md exists and is non-empty"
fi

# --- Test 6: roi-calculator.md exists and is non-empty ---
if [[ -s "$PRES_DIR/roi-calculator.md" ]]; then
  _pass "T06 roi-calculator.md exists and is non-empty"
else
  _fail "T06 roi-calculator.md exists and is non-empty"
fi

# --- Test 7: slides-v3.md has 30+ slides (count --- separators or ## headers) ---
SLIDE_COUNT=$(grep -c '^\-\-\-$' "$PRES_DIR/slides-v3.md" || echo 0)
if [[ $SLIDE_COUNT -ge 30 ]]; then
  _pass "T07 slides-v3.md has 30+ slides (found $SLIDE_COUNT separators)"
else
  _fail "T07 slides-v3.md has 30+ slides (found $SLIDE_COUNT separators, need 30+)"
fi

# --- Test 8: feature-matrix.md mentions at least 50 features ---
FEATURE_COUNT=$(grep -cE '^\| F[0-9]' "$PRES_DIR/feature-matrix.md" || echo 0)
if [[ $FEATURE_COUNT -ge 50 ]]; then
  _pass "T08 feature-matrix.md mentions 50+ features (found $FEATURE_COUNT)"
else
  _fail "T08 feature-matrix.md mentions 50+ features (found $FEATURE_COUNT, need 50+)"
fi

# --- Test 9: demo-script-v3.md has 15 steps ---
STEP_COUNT=$(grep -cE '^## Step [0-9]+' "$PRES_DIR/demo-script-v3.md" || echo 0)
if [[ $STEP_COUNT -ge 15 ]]; then
  _pass "T09 demo-script-v3.md has 15+ steps (found $STEP_COUNT)"
else
  _fail "T09 demo-script-v3.md has 15+ steps (found $STEP_COUNT, need 15+)"
fi

# --- Test 10: squad-roster.md mentions all 11 agents ---
MISSING_AGENTS=""
for agent in Bravo Charlie Delta Echo Foxtrot Golf Hotel India Juliet Kilo Alpha; do
  if ! grep -q "$agent" "$PRES_DIR/squad-roster.md"; then
    MISSING_AGENTS="$MISSING_AGENTS $agent"
  fi
done
if [[ -z "$MISSING_AGENTS" ]]; then
  _pass "T10 squad-roster.md mentions all 11 agents"
else
  _fail "T10 squad-roster.md missing agents:$MISSING_AGENTS"
fi

# --- Test 11: F88-architecture.mmd is valid mermaid (starts with graph) ---
if [[ -s "$DIAG_DIR/F88-architecture.mmd" ]] && head -1 "$DIAG_DIR/F88-architecture.mmd" | grep -qE '^(graph|flowchart|sequenceDiagram|classDiagram|stateDiagram)'; then
  _pass "T11 F88-architecture.mmd is valid mermaid"
else
  _fail "T11 F88-architecture.mmd is valid mermaid"
fi

# --- Test 12: F88-journey.mmd is valid mermaid (starts with graph) ---
if [[ -s "$DIAG_DIR/F88-journey.mmd" ]] && head -1 "$DIAG_DIR/F88-journey.mmd" | grep -qE '^(graph|flowchart|sequenceDiagram|classDiagram|stateDiagram)'; then
  _pass "T12 F88-journey.mmd is valid mermaid"
else
  _fail "T12 F88-journey.mmd is valid mermaid"
fi

echo ""
echo "TAP: $PASS/$TOTAL passed, $FAIL failed"
[[ $FAIL -eq 0 ]]
