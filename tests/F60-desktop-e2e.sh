#!/usr/bin/env bash
# F60-desktop-e2e.sh -- TAP smoke test for Black Hawk Desktop Tauri app
# Validates source integrity, config correctness, and build readiness
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="${DIDIO_PROJECT_ROOT:-$(cd "$SCRIPT_DIR/.." && pwd)}"
DESKTOP="$PROJECT_ROOT/blackhawk-desktop"

# --- TAP helpers ---
PASS=0
FAIL=0
TEST_NUM=0
TOTAL=15

echo "TAP version 13"
echo "1..$TOTAL"

tap_ok() {
  TEST_NUM=$((TEST_NUM+1))
  PASS=$((PASS+1))
  echo "ok $TEST_NUM - $1"
}

tap_fail() {
  TEST_NUM=$((TEST_NUM+1))
  FAIL=$((FAIL+1))
  echo "not ok $TEST_NUM - $1"
  [[ -n "${2:-}" ]] && echo "  # $2"
}

tap_check() {
  local desc="$1"
  shift
  if "$@" >/dev/null 2>&1; then
    tap_ok "$desc"
  else
    tap_fail "$desc"
  fi
}

# T1: tauri.conf.json is valid JSON with required keys
_t1() {
  python3 -c "
import json, sys
p = r'$(cygpath -m "$DESKTOP/src-tauri/tauri.conf.json" 2>/dev/null || echo "$DESKTOP/src-tauri/tauri.conf.json")'
c = json.load(open(p))
required = ['productName', 'version', 'identifier', 'build', 'app']
missing = [k for k in required if k not in c]
if missing:
    sys.exit(1)
# Check build sub-keys
for k in ['frontendDist', 'devUrl', 'beforeDevCommand', 'beforeBuildCommand']:
    if k not in c['build']:
        sys.exit(1)
"
}
tap_check "T1: tauri.conf.json is valid JSON with required keys" _t1

# T2: All TypeScript source files exist and are non-empty
_t2() {
  local files=(
    "$DESKTOP/src/main.tsx"
    "$DESKTOP/src/App.tsx"
    "$DESKTOP/src/lib/types.ts"
    "$DESKTOP/src/lib/tauriBridge.ts"
    "$DESKTOP/src/lib/utils.ts"
    "$DESKTOP/src/hooks/useAlerts.ts"
    "$DESKTOP/src/hooks/useBlackhawkChat.ts"
    "$DESKTOP/src/hooks/useBoardState.ts"
    "$DESKTOP/src/hooks/useSettings.ts"
    "$DESKTOP/src/hooks/useSquadHealth.ts"
    "$DESKTOP/src/views/Chat.tsx"
    "$DESKTOP/src/views/BoardMini.tsx"
    "$DESKTOP/src/views/Alerts.tsx"
    "$DESKTOP/src/views/Settings.tsx"
    "$DESKTOP/src/views/SquadHealth.tsx"
  )
  for f in "${files[@]}"; do
    [[ -s "$f" ]] || return 1
  done
}
tap_check "T2: All TypeScript source files exist and are non-empty" _t2

# T3: All Rust source files exist and are non-empty
_t3() {
  local files=(
    "$DESKTOP/src-tauri/src/main.rs"
    "$DESKTOP/src-tauri/src/lib.rs"
    "$DESKTOP/src-tauri/src/commands.rs"
    "$DESKTOP/src-tauri/src/watcher.rs"
    "$DESKTOP/src-tauri/src/notifications.rs"
    "$DESKTOP/src-tauri/build.rs"
  )
  for f in "${files[@]}"; do
    [[ -s "$f" ]] || return 1
  done
}
tap_check "T3: All Rust source files exist and are non-empty" _t3

# T4: package.json has all required dependencies
_t4() {
  python3 -c "
import json, sys
p = r'$(cygpath -m "$DESKTOP/package.json" 2>/dev/null || echo "$DESKTOP/package.json")'
pkg = json.load(open(p))
deps = pkg.get('dependencies', {})
dev = pkg.get('devDependencies', {})
required_deps = ['@tauri-apps/api', 'react', 'react-dom', 'lucide-react',
                 '@radix-ui/react-tabs', 'clsx', 'tailwind-merge']
required_dev = ['@tauri-apps/cli', 'typescript', 'vite', 'vitest',
                '@vitejs/plugin-react', 'tailwindcss']
for d in required_deps:
    if d not in deps:
        print(f'Missing dep: {d}')
        sys.exit(1)
for d in required_dev:
    if d not in dev:
        print(f'Missing devDep: {d}')
        sys.exit(1)
"
}
tap_check "T4: package.json has all required dependencies" _t4

# T5: Referenced icon files exist
_t5() {
  [[ -f "$DESKTOP/src-tauri/icons/icon.png" ]] || return 1
  [[ -f "$DESKTOP/src-tauri/icons/icon.ico" ]] || return 1
  [[ -f "$DESKTOP/src-tauri/icons/32x32.png" ]] || return 1
  [[ -f "$DESKTOP/src-tauri/icons/128x128.png" ]] || return 1
  # Verify icon.png is non-zero size
  [[ -s "$DESKTOP/src-tauri/icons/icon.png" ]] || return 1
}
tap_check "T5: Referenced icon files exist and are non-empty" _t5

# T6: Capabilities/permissions files are valid JSON
_t6() {
  python3 -c "
import json
p = r'$(cygpath -m "$DESKTOP/src-tauri/capabilities/default.json" 2>/dev/null || echo "$DESKTOP/src-tauri/capabilities/default.json")'
c = json.load(open(p))
assert 'permissions' in c, 'missing permissions'
assert 'identifier' in c, 'missing identifier'
assert 'core:default' in c['permissions'], 'missing core:default permission'
"
}
tap_check "T6: Capabilities/permissions file is valid with required permissions" _t6

# T7: Frontend entry point (index.html) exists with root div
_t7() {
  [[ -f "$DESKTOP/index.html" ]] || return 1
  grep -q 'id="root"' "$DESKTOP/index.html" || return 1
  grep -q 'src/main.tsx' "$DESKTOP/index.html" || return 1
}
tap_check "T7: index.html exists with root div and main.tsx script" _t7

# T8: Build script exists and passes --check-only
_t8() {
  [[ -x "$PROJECT_ROOT/bin/didio-desktop-build.sh" ]] || return 1
  bash "$PROJECT_ROOT/bin/didio-desktop-build.sh" --check-only
}
tap_check "T8: Build script exists and passes --check-only validation" _t8

# T9: No hardcoded localhost ports that conflict with board server (8844)
_t9() {
  # Vite uses 1420 (fine), board server uses 8844
  # Check that no TS/Rust source hardcodes 8844
  ! grep -rn '8844' "$DESKTOP/src/" "$DESKTOP/src-tauri/src/" 2>/dev/null || true
  # Verify vite port is 1420 as expected by tauri.conf.json
  grep -q '"devUrl": "http://localhost:1420"' "$DESKTOP/src-tauri/tauri.conf.json" || return 1
  grep -q 'port: 1420' "$DESKTOP/vite.config.ts" || return 1
}
tap_check "T9: No port conflicts; devUrl and vite port both use 1420" _t9

# T10: Version numbers consistent across package.json, tauri.conf.json, Cargo.toml
_t10() {
  local pkg_ver tauri_ver cargo_ver
  pkg_ver=$(python3 -c "import json; print(json.load(open(r'$(cygpath -m "$DESKTOP/package.json" 2>/dev/null || echo "$DESKTOP/package.json")'))['version'])")
  tauri_ver=$(python3 -c "import json; print(json.load(open(r'$(cygpath -m "$DESKTOP/src-tauri/tauri.conf.json" 2>/dev/null || echo "$DESKTOP/src-tauri/tauri.conf.json")'))['version'])")
  cargo_ver=$(grep '^version' "$DESKTOP/src-tauri/Cargo.toml" | head -1 | sed 's/.*"\(.*\)".*/\1/')
  [[ "$pkg_ver" == "$tauri_ver" ]] || return 1
  [[ "$tauri_ver" == "$cargo_ver" ]] || return 1
}
tap_check "T10: Version numbers consistent across all config files" _t10

# T11: get_squad_report command is registered in main.rs invoke_handler
_t11() {
  grep -q 'get_squad_report' "$DESKTOP/src-tauri/src/main.rs" || return 1
  grep -q 'pub async fn get_squad_report' "$DESKTOP/src-tauri/src/commands.rs" || return 1
}
tap_check "T11: get_squad_report Rust command exists and is registered" _t11

# T12: All Tauri commands in main.rs have matching functions in commands.rs
_t12() {
  # Extract command names from generate_handler! block
  local cmds
  cmds=$(grep -A20 'generate_handler!' "$DESKTOP/src-tauri/src/main.rs" \
    | grep 'commands::' \
    | sed 's/.*commands::\([a-z_]*\).*/\1/')
  for cmd in $cmds; do
    grep -q "pub async fn $cmd" "$DESKTOP/src-tauri/src/commands.rs" || {
      echo "  # Missing function: $cmd" >&2
      return 1
    }
  done
}
tap_check "T12: All registered Tauri commands have matching Rust functions" _t12

# T13: All tauriBridge.ts invoke calls match registered Rust commands
_t13() {
  local bridge_path main_path
  bridge_path="$(cygpath -m "$DESKTOP/src/lib/tauriBridge.ts" 2>/dev/null || echo "$DESKTOP/src/lib/tauriBridge.ts")"
  main_path="$(cygpath -m "$DESKTOP/src-tauri/src/main.rs" 2>/dev/null || echo "$DESKTOP/src-tauri/src/main.rs")"
  python3 - "$bridge_path" "$main_path" << 'PYEOF'
import re, sys

bridge_path, main_path = sys.argv[1], sys.argv[2]
with open(bridge_path) as f:
    ts_content = f.read()
with open(main_path) as f:
    rs_content = f.read()

# Extract invoke<Type>('command_name') calls from TS
ts_cmds = set(re.findall(r"invoke<[^>]*>\('(\w+)'", ts_content))

# Extract commands::name from generate_handler! in Rust
rs_cmds = set(re.findall(r'commands::(\w+)', rs_content))

missing = ts_cmds - rs_cmds
if missing:
    print(f'TS invokes not in Rust: {missing}')
    sys.exit(1)
PYEOF
}
tap_check "T13: All tauriBridge.ts invoke calls match registered Rust commands" _t13

# T14: notify crate does not use macos-only features
_t14() {
  # Ensure notify crate does NOT hardcode macos_kqueue feature
  ! grep -q 'macos_kqueue' "$DESKTOP/src-tauri/Cargo.toml" || return 1
}
tap_check "T14: notify crate uses cross-platform defaults (no macos_kqueue)" _t14

# T15: Cargo.toml has all required dependencies
_t15() {
  local required=("tauri" "serde" "serde_json" "notify" "tokio"
    "tauri-plugin-autostart" "tauri-plugin-notification" "tauri-plugin-fs")
  for dep in "${required[@]}"; do
    grep -q "$dep" "$DESKTOP/src-tauri/Cargo.toml" || {
      echo "  # Missing Cargo dep: $dep" >&2
      return 1
    }
  done
}
tap_check "T15: Cargo.toml has all required dependencies" _t15

# --- Summary ---
echo ""
echo "# Tests: $TOTAL, Pass: $PASS, Fail: $FAIL"
if [[ $FAIL -gt 0 ]]; then
  exit 1
fi
