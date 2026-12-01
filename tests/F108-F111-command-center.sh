#!/usr/bin/env bash
# F108-F111 — Command Center + Mobile UI + Voice + Agent Papa — TAP validation
set -euo pipefail
cd "$(dirname "$0")/.."

PASS=0; FAIL=0; TOTAL=20
tap_ok()   { PASS=$((PASS+1)); echo "ok $((PASS+FAIL)) - $1"; }
tap_fail() { FAIL=$((FAIL+1)); echo "not ok $((PASS+FAIL)) - $1"; }

echo "TAP version 13"
echo "1..$TOTAL"

CC_DIR="C:/Workspace/didio-command-center"

# === F108 — Foundation ===
# 1. PRD exists
[[ -f docs/prd/F108-command-center-foundation.md ]] && tap_ok "F108 PRD exists" || tap_fail "F108 PRD missing"

# 2. Command Center repo exists
[[ -d "$CC_DIR/src" ]] && tap_ok "F108 repo scaffold exists" || tap_fail "F108 repo missing"

# 3. NextAuth config
[[ -f "$CC_DIR/src/lib/auth.ts" ]] && tap_ok "F108 auth.ts exists" || tap_fail "F108 auth missing"

# 4. Persistence layer
[[ -f "$CC_DIR/src/lib/persistence.ts" ]] && tap_ok "F108 persistence.ts exists" || tap_fail "F108 persistence missing"

# 5. Render deploy config
[[ -f "$CC_DIR/render.yaml" ]] && tap_ok "F108 render.yaml exists" || tap_fail "F108 render.yaml missing"

# 6. Auth middleware
[[ -f "$CC_DIR/src/middleware.ts" ]] && tap_ok "F108 middleware.ts exists" || tap_fail "F108 middleware missing"

# 7. Sync API route
[[ -f "$CC_DIR/src/app/api/projects/[slug]/sync/route.ts" ]] && tap_ok "F108 sync route exists" || tap_fail "F108 sync route missing"

# 8. Projects list API
[[ -f "$CC_DIR/src/app/api/projects/route.ts" ]] && tap_ok "F108 projects route exists" || tap_fail "F108 projects route missing"

# 9. Health endpoint
[[ -f "$CC_DIR/src/app/api/health/route.ts" ]] && tap_ok "F108 health route exists" || tap_fail "F108 health route missing"

# 10. PWA manifest
[[ -f "$CC_DIR/public/manifest.json" ]] && tap_ok "F108 manifest.json exists" || tap_fail "F108 manifest missing"

# === F109 — Mobile UI ===
# 11. Project detail page
[[ -f "$CC_DIR/src/app/project/[slug]/page.tsx" ]] && tap_ok "F109 project page exists" || tap_fail "F109 project page missing"

# 12. Client view component
[[ -f "$CC_DIR/src/app/project/[slug]/ProjectView.tsx" ]] && tap_ok "F109 ProjectView.tsx exists" || tap_fail "F109 ProjectView missing"

# 13. Bottom navigation in ProjectView
grep -q "bottom-0" "$CC_DIR/src/app/project/[slug]/ProjectView.tsx" && tap_ok "F109 bottom nav present" || tap_fail "F109 bottom nav missing"

# 14. 5 tabs defined
TAB_COUNT=$(grep -c "key:.*label:" "$CC_DIR/src/app/project/[slug]/ProjectView.tsx" 2>/dev/null || echo "0")
[[ "$TAB_COUNT" -ge 5 ]] && tap_ok "F109 5+ tabs defined ($TAB_COUNT)" || tap_fail "F109 only $TAB_COUNT tabs"

# === F110 — Commands + Voice ===
# 15. Command palette exists
grep -q "CommandsTab" "$CC_DIR/src/app/project/[slug]/ProjectView.tsx" && tap_ok "F110 CommandsTab present" || tap_fail "F110 CommandsTab missing"

# 16. Voice feedback (SpeechSynthesis)
grep -q "speechSynthesis" "$CC_DIR/src/app/project/[slug]/ProjectView.tsx" && tap_ok "F110 TTS voice present" || tap_fail "F110 TTS missing"

# 17. Actions API route
[[ -f "$CC_DIR/src/app/api/actions/[slug]/route.ts" ]] && tap_ok "F110 actions route exists" || tap_fail "F110 actions route missing"

# === F111 — Agent Papa ===
# 18. Agent Papa script
[[ -f lib/agent-papa.sh ]] && tap_ok "F111 agent-papa.sh exists" || tap_fail "F111 agent-papa.sh missing"

# 19. Papa registered in didio CLI
grep -q "papa" bin/didio && tap_ok "F111 'papa' in didio CLI" || tap_fail "F111 papa not in CLI"

# 20. Papa has sync/poll/loop commands
grep -q "cmd_sync\|cmd_poll\|cmd_loop" lib/agent-papa.sh && tap_ok "F111 sync/poll/loop commands" || tap_fail "F111 commands missing"

echo ""
echo "# F108-F111 Command Center validation: $PASS/$TOTAL passed"
[[ "$FAIL" -eq 0 ]] && echo "# ALL TESTS PASSED" || echo "# $FAIL FAILED"
exit "$FAIL"
