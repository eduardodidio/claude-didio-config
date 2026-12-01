#!/usr/bin/env bash
# F108 — Command Center Foundation — TAP validation tests
# Tests validate the plan/contract since F108 creates a separate repo.
set -euo pipefail
cd "$(dirname "$0")/.."

PASS=0; FAIL=0; TOTAL=12
tap_ok()   { PASS=$((PASS+1)); echo "ok $((PASS+FAIL)) - $1"; }
tap_fail() { FAIL=$((FAIL+1)); echo "not ok $((PASS+FAIL)) - $1"; }

echo "TAP version 13"
echo "1..$TOTAL"

# 1. PRD exists
[[ -f docs/prd/F108-command-center-foundation.md ]] && tap_ok "PRD exists" || tap_fail "PRD missing"

# 2. Feature manifest exists
[[ -f tasks/features/F108-command-center-foundation/F108-README.md ]] && tap_ok "Feature manifest exists" || tap_fail "Feature manifest missing"

# 3. 12 task files exist
TASK_COUNT=$(ls tasks/features/F108-command-center-foundation/F108-T*.md 2>/dev/null | wc -l)
[[ "$TASK_COUNT" -eq 12 ]] && tap_ok "12 task files created ($TASK_COUNT)" || tap_fail "Expected 12 tasks, found $TASK_COUNT"

# 4. Wave 0 has 4 parallel tasks (T01-T04)
W0=$(grep -rl "Wave.\+0" tasks/features/F108-command-center-foundation/F108-T*.md 2>/dev/null | wc -l)
[[ "$W0" -eq 4 ]] && tap_ok "Wave 0 has 4 tasks" || tap_fail "Wave 0 has $W0 tasks (expected 4)"

# 5. Wave 1 has 4 parallel tasks (T05-T08)
W1=$(grep -rl "Wave.\+1" tasks/features/F108-command-center-foundation/F108-T*.md 2>/dev/null | wc -l)
[[ "$W1" -eq 4 ]] && tap_ok "Wave 1 has 4 tasks" || tap_fail "Wave 1 has $W1 tasks (expected 4)"

# 6. Wave 2 has 4 parallel tasks (T09-T12)
W2=$(grep -rl "Wave.\+2" tasks/features/F108-command-center-foundation/F108-T*.md 2>/dev/null | wc -l)
[[ "$W2" -eq 4 ]] && tap_ok "Wave 2 has 4 tasks" || tap_fail "Wave 2 has $W2 tasks (expected 4)"

# 7. T02 specifies Google OAuth auth
grep -q "Google OAuth" tasks/features/F108-command-center-foundation/F108-T02.md && tap_ok "T02 specifies Google OAuth" || tap_fail "T02 missing Google OAuth"

# 8. T02 whitelists correct email
grep -q "eduardorutkoskididio@gmail.com" tasks/features/F108-command-center-foundation/F108-T02.md && tap_ok "T02 whitelists correct email" || tap_fail "T02 missing email whitelist"

# 9. T03 defines persistence functions
grep -q "saveSnapshot" tasks/features/F108-command-center-foundation/F108-T03.md && tap_ok "T03 defines saveSnapshot" || tap_fail "T03 missing saveSnapshot"

# 10. T04 defines render.yaml with persistent disk
grep -q "persistent disk" tasks/features/F108-command-center-foundation/F108-T04.md 2>/dev/null || \
grep -q "mountPath" tasks/features/F108-command-center-foundation/F108-T04.md && tap_ok "T04 has persistent disk config" || tap_fail "T04 missing persistent disk"

# 11. T05 defines sync endpoint
grep -q "POST.*sync" tasks/features/F108-command-center-foundation/F108-T05.md && tap_ok "T05 defines POST sync endpoint" || tap_fail "T05 missing sync endpoint"

# 12. Architecture diagram exists
[[ -f docs/diagrams/F108-architecture.mmd ]] && tap_ok "Architecture diagram exists" || tap_fail "Architecture diagram missing"

echo ""
echo "# F108 plan validation: $PASS/$TOTAL passed"
[[ "$FAIL" -eq 0 ]] && echo "# ALL TESTS PASSED" || echo "# $FAIL FAILED"
exit "$FAIL"
