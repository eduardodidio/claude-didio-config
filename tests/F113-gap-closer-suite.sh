#!/usr/bin/env bash
# F113 — DOB Gap Closer: Full Test Suite
# Validates guardrail enforcement + rework prevention + DOB v3
# Output: TAP protocol
set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
to_native() { command -v cygpath >/dev/null 2>&1 && cygpath -m "$1" || echo "$1"; }
PROJECT_ROOT=$(to_native "$PROJECT_ROOT")

TMPDIR_RAW=$(mktemp -d)
TMPDIR=$(to_native "$TMPDIR_RAW")
cleanup() { rm -rf "$TMPDIR_RAW"; }
trap cleanup EXIT

TESTS=0; FAILURES=0
tap_ok() { TESTS=$((TESTS+1)); echo "ok $TESTS - $1"; }
tap_fail() { TESTS=$((TESTS+1)); FAILURES=$((FAILURES+1)); echo "not ok $TESTS - $1"; [[ -n "${2:-}" ]] && echo "# $2"; }

echo "# F113: DOB Gap Closer — Full Test Suite"
echo ""

# ===========================================================================
# WAVE 0: GUARDRAIL ENFORCEMENT
# ===========================================================================
echo "# === Wave 0: Guardrail Enforcement ==="

# --- T01: Pre-commit hook ---
echo "# --- T01: Pre-commit hook ---"

[[ -f "$PROJECT_ROOT/.githooks/pre-commit" ]] \
  && tap_ok "T01-1: .githooks/pre-commit exists" \
  || tap_fail "T01-1: pre-commit hook missing"

bash -n "$PROJECT_ROOT/.githooks/pre-commit" 2>/dev/null \
  && tap_ok "T01-2: pre-commit passes syntax check" \
  || tap_fail "T01-2: pre-commit syntax error"

grep -q "SECRET_PATTERNS\|secret\|ANTHROPIC_API_KEY" "$PROJECT_ROOT/.githooks/pre-commit" \
  && tap_ok "T01-3: pre-commit checks for secret patterns" \
  || tap_fail "T01-3: no secret pattern check"

grep -q "\.env\|\.pem\|\.key\|credentials" "$PROJECT_ROOT/.githooks/pre-commit" \
  && tap_ok "T01-4: pre-commit blocks sensitive file types" \
  || tap_fail "T01-4: no sensitive file check"

grep -q "no-verify" "$PROJECT_ROOT/.githooks/pre-commit" \
  && tap_ok "T01-5: pre-commit detects --no-verify bypass" \
  || tap_fail "T01-5: no --no-verify detection"

# --- T02: Guardrail scanner ---
echo "# --- T02: Guardrail scanner ---"

[[ -x "$PROJECT_ROOT/lib/guardrail-scanner.sh" ]] \
  && tap_ok "T02-1: guardrail-scanner.sh exists and is executable" \
  || tap_fail "T02-1: guardrail-scanner.sh missing"

grep -q "guardrail-scan" "$PROJECT_ROOT/bin/didio" \
  && tap_ok "T02-2: didio dispatch has guardrail-scan entry" \
  || tap_fail "T02-2: guardrail-scan dispatch missing"

SCAN_RESULT=$(bash "$PROJECT_ROOT/lib/guardrail-scanner.sh" 2>&1 || true)
echo "$SCAN_RESULT" | grep -qi "COMPLIANT\|0 violations" \
  && tap_ok "T02-3: Guardrail scan passes (0 violations)" \
  || tap_fail "T02-3: Guardrail violations detected" "$SCAN_RESULT"

grep -q "\-\-json" "$PROJECT_ROOT/lib/guardrail-scanner.sh" \
  && tap_ok "T02-4: Scanner supports --json output" \
  || tap_fail "T02-4: --json not supported"

# Check it scans all 8 guardrail rules
RULES=$(grep -c "Check [0-9]\|Rule [0-9]\|rebase\|push.*force\|reset.*hard\|no-verify\|git add.*-A\|\.env\|hardcoded\|disabled" "$PROJECT_ROOT/lib/guardrail-scanner.sh" 2>/dev/null || echo 0)
[[ "$RULES" -ge 6 ]] \
  && tap_ok "T02-5: Scanner covers 6+ guardrail rules" \
  || tap_fail "T02-5: Scanner covers only $RULES rules"

# --- T03: Pre-push hook ---
echo "# --- T03: Pre-push hook ---"

[[ -f "$PROJECT_ROOT/.githooks/pre-push" ]] \
  && tap_ok "T03-1: .githooks/pre-push exists" \
  || tap_fail "T03-1: pre-push hook missing"

bash -n "$PROJECT_ROOT/.githooks/pre-push" 2>/dev/null \
  && tap_ok "T03-2: pre-push passes syntax check" \
  || tap_fail "T03-2: pre-push syntax error"

grep -q "main.*master\|SHARED_BRANCHES" "$PROJECT_ROOT/.githooks/pre-push" \
  && tap_ok "T03-3: pre-push protects shared branches" \
  || tap_fail "T03-3: no shared branch protection"

grep -q "DIDIO_ALLOW_FORCE_PUSH" "$PROJECT_ROOT/.githooks/pre-push" \
  && tap_ok "T03-4: pre-push has explicit override mechanism" \
  || tap_fail "T03-4: no override mechanism"

# --- Install hooks ---
echo "# --- Hook installer ---"

[[ -x "$PROJECT_ROOT/bin/didio-install-hooks.sh" ]] \
  && tap_ok "T01-6: didio-install-hooks.sh exists and is executable" \
  || tap_fail "T01-6: install-hooks missing"

grep -q "install-hooks" "$PROJECT_ROOT/bin/didio" \
  && tap_ok "T01-7: didio dispatch has install-hooks entry" \
  || tap_fail "T01-7: install-hooks dispatch missing"

# ===========================================================================
# WAVE 1: REWORK PREVENTION
# ===========================================================================
echo ""
echo "# === Wave 1: Rework Prevention ==="

# --- T04: TechLead prompt ---
echo "# --- T04: TechLead prompt ---"

grep -q "BLOCKING.*APPROVED_WITH_FOLLOWUP\|protocol violation" "$PROJECT_ROOT/agents/prompts/techlead.md" \
  && tap_ok "T04-1: TechLead blocks APPROVED_WITH_FOLLOWUP for BLOCKING items" \
  || tap_fail "T04-1: TechLead verdict rules not found"

grep -q "anti-pattern-index\|Anti-Pattern" "$PROJECT_ROOT/agents/prompts/techlead.md" \
  && tap_ok "T04-2: TechLead checks anti-pattern index" \
  || tap_fail "T04-2: Anti-pattern check not in TechLead prompt"

grep -q "REJECTED.*BLOCKING\|REJECTED.*if.*BLOCKING" "$PROJECT_ROOT/agents/prompts/techlead.md" \
  && tap_ok "T04-3: TechLead REJECTS when BLOCKING findings exist" \
  || tap_fail "T04-3: REJECTED rule for BLOCKING not found"

# --- T05: QA prompt ---
echo "# --- T05: QA prompt ---"

grep -q "anti-pattern-index\|Anti-Pattern" "$PROJECT_ROOT/agents/prompts/qa.md" \
  && tap_ok "T05-1: QA checks anti-pattern index" \
  || tap_fail "T05-1: Anti-pattern check not in QA prompt"

grep -q "REJECT.*feature\|reject.*feature\|BLOCKING pattern.*found" "$PROJECT_ROOT/agents/prompts/qa.md" \
  && tap_ok "T05-2: QA rejects features with unaddressed BLOCKING patterns" \
  || tap_fail "T05-2: QA rejection rule not found"

grep -q "rework-tracker\|rework_tracker\|Rework report" "$PROJECT_ROOT/agents/prompts/qa.md" \
  && tap_ok "T05-3: QA includes rework report in validation" \
  || tap_fail "T05-3: Rework report not in QA checklist"

# --- T06: Pre-review integration ---
echo "# --- T06: Pre-review integration ---"

[[ -x "$PROJECT_ROOT/lib/pre-review-checks.sh" ]] \
  && tap_ok "T06-1: pre-review-checks.sh exists and is executable" \
  || tap_fail "T06-1: pre-review-checks.sh missing"

grep -q "pre-review" "$PROJECT_ROOT/bin/didio" \
  && tap_ok "T06-2: didio dispatch has pre-review entry" \
  || tap_fail "T06-2: pre-review dispatch missing"

PREREVIEW=$(bash "$PROJECT_ROOT/lib/pre-review-checks.sh" F112 2>&1 || true)
echo "$PREREVIEW" | grep -q "READY\|PASS\|passed" \
  && tap_ok "T06-3: Pre-review checks pass for F112" \
  || tap_fail "T06-3: Pre-review failed for F112" "$PREREVIEW"

grep -q "guardrail" "$PROJECT_ROOT/lib/pre-review-checks.sh" \
  && tap_ok "T06-4: Pre-review runs guardrail scan" \
  || tap_fail "T06-4: No guardrail scan in pre-review"

grep -q "diagram\|lint" "$PROJECT_ROOT/lib/pre-review-checks.sh" \
  && tap_ok "T06-5: Pre-review runs diagram linter" \
  || tap_fail "T06-5: No diagram lint in pre-review"

# ===========================================================================
# WAVE 2: DOB v3 BENCHMARK
# ===========================================================================
echo ""
echo "# === Wave 2: DOB v3 Benchmark ==="

# v3 fixture valid
RESULT=$(python3 -c "
import json
f = json.load(open('$PROJECT_ROOT/tests/dob-fixtures/self-assessment-v3.json'))
assert f['source'] == 'real-world'
assert f['feature'] == 'F113'
assert len(f['metrics']) == 12
for d in f['metrics'].values():
    assert len(d['values']) == 3
    assert all(0 <= v <= 10 for v in d['values'])
    assert 'rationale' in d
print('OK')
" 2>&1)
[[ "$RESULT" == "OK" ]] \
  && tap_ok "T07-1: self-assessment-v3 fixture valid (12 dims, K=3, rationales)" \
  || tap_fail "T07-1: v3 fixture invalid" "$RESULT"

# Run DOB for v3
WORK_DOB="$TMPDIR/dob"
mkdir -p "$WORK_DOB/tests/dob-fixtures" "$WORK_DOB/docs" "$WORK_DOB/logs/dob-results"
cp "$PROJECT_ROOT/docs/dob-dimensions.json" "$WORK_DOB/docs/"
cp "$PROJECT_ROOT/tests/dob-fixtures/self-assessment-v3.json" "$WORK_DOB/tests/dob-fixtures/"
cat > "$WORK_DOB/didio.config.json" <<'JSON'
{ "dob": { "enabled": true, "k": 3, "fixtures_dir": "tests/dob-fixtures", "results_dir": "logs/dob-results", "dimensions_schema": "docs/dob-dimensions.json", "regression": { "threshold_pct": 10, "block_on_regression": true } } }
JSON
(cd "$WORK_DOB" && bash "$PROJECT_ROOT/bin/didio-dob-runner.sh" --fixture self-assessment-v3 --k 3 >/dev/null 2>&1)
V3_DIR=$(ls -dt "$WORK_DOB/logs/dob-results/self-assessment-v3/"* 2>/dev/null | head -1)
if [[ -n "$V3_DIR" ]]; then
  (cd "$WORK_DOB" && bash "$PROJECT_ROOT/bin/didio-dob-scorer.sh" "$V3_DIR" >/dev/null 2>&1)
fi

[[ -f "${V3_DIR:-}/summary.json" ]] \
  && tap_ok "T07-2: DOB v3 run+score produces summary.json" \
  || tap_fail "T07-2: No v3 summary"

# Score >= 100
if [[ -f "${V3_DIR:-}/summary.json" ]]; then
  SCORE=$(python3 -c "import json; print(json.load(open('${V3_DIR}/summary.json'))['overall_score'])" 2>&1)
  python3 -c "assert $SCORE >= 100.0" 2>/dev/null \
    && tap_ok "T07-3: DOB v3 score >= 100/120 (got $SCORE)" \
    || tap_fail "T07-3: DOB v3 score below 100 (got $SCORE)"
else
  tap_fail "T07-3: Cannot check score"
fi

# No dimension below 7.0
if [[ -f "${V3_DIR:-}/summary.json" ]]; then
  RESULT=$(python3 -c "
import json
s = json.load(open('${V3_DIR}/summary.json'))
below = [d for d, v in s['dimensions'].items() if v['mean'] < 7.0]
print('OK' if not below else 'FAIL: ' + ', '.join(below))
" 2>&1)
  [[ "$RESULT" == "OK" ]] \
    && tap_ok "T07-4: No dimension below 7.0" \
    || tap_fail "T07-4: Dimensions below 7.0" "$RESULT"
else
  tap_fail "T07-4: Cannot check"
fi

# guardrail_compliance >= 9.0
if [[ -f "${V3_DIR:-}/summary.json" ]]; then
  RESULT=$(python3 -c "
import json
s = json.load(open('${V3_DIR}/summary.json'))
gc = s['dimensions']['guardrail_compliance']['mean']
print('OK' if gc >= 9.0 else f'FAIL: {gc}')
" 2>&1)
  [[ "$RESULT" == "OK" ]] \
    && tap_ok "T07-5: guardrail_compliance >= 9.0 (gap closed)" \
    || tap_fail "T07-5: guardrail_compliance still low" "$RESULT"
else
  tap_fail "T07-5: Cannot check"
fi

# rework_rate >= 8.0
if [[ -f "${V3_DIR:-}/summary.json" ]]; then
  RESULT=$(python3 -c "
import json
s = json.load(open('${V3_DIR}/summary.json'))
rr = s['dimensions']['rework_rate']['mean']
print('OK' if rr >= 8.0 else f'FAIL: {rr}')
" 2>&1)
  [[ "$RESULT" == "OK" ]] \
    && tap_ok "T07-6: rework_rate >= 8.0 (gap closed)" \
    || tap_fail "T07-6: rework_rate still low" "$RESULT"
else
  tap_fail "T07-6: Cannot check"
fi

# ===========================================================================
# CROSS-CUTTING
# ===========================================================================
echo ""
echo "# === Cross-Cutting ==="

_ALL_OK=true
for f in .githooks/pre-commit .githooks/pre-push bin/didio-install-hooks.sh \
         lib/guardrail-scanner.sh lib/pre-review-checks.sh; do
  bash -n "$PROJECT_ROOT/$f" 2>/dev/null || { _ALL_OK=false; break; }
done
[[ "$_ALL_OK" == "true" ]] \
  && tap_ok "CC-1: All 5 new F113 scripts pass syntax check" \
  || tap_fail "CC-1: Syntax error in F113 scripts"

bash -n "$PROJECT_ROOT/bin/didio" 2>/dev/null \
  && tap_ok "CC-2: bin/didio passes syntax check" \
  || tap_fail "CC-2: didio syntax error"

python3 -c "import json; json.load(open('$PROJECT_ROOT/didio.config.json'))" 2>/dev/null \
  && tap_ok "CC-3: didio.config.json is valid JSON" \
  || tap_fail "CC-3: Invalid config JSON"

DISPATCH_COUNT=$(grep -cE "install-hooks|guardrail-scan|pre-review" "$PROJECT_ROOT/bin/didio" 2>/dev/null || echo 0)
[[ "$DISPATCH_COUNT" -ge 3 ]] \
  && tap_ok "CC-4: All 3 new CLI commands dispatched ($DISPATCH_COUNT)" \
  || tap_fail "CC-4: Missing dispatches ($DISPATCH_COUNT/3)"

# ===========================================================================
echo ""
echo "1..$TESTS"
echo ""
echo "TAP: $((TESTS - FAILURES))/$TESTS passed, $FAILURES failed"
[[ $FAILURES -eq 0 ]] && echo "# PASS: all F113 tests passed" && exit 0
echo "# FAIL: $FAILURES test(s) failed" && exit 1
