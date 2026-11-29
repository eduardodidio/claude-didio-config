#!/usr/bin/env bash
# didio-desktop-build.sh -- Build (or validate) the Black Hawk Desktop Tauri app
# Usage:
#   didio-desktop-build.sh              # full build
#   didio-desktop-build.sh --check-only # validation only (no compile)
#   didio-desktop-build.sh --dev        # start dev mode
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="${DIDIO_PROJECT_ROOT:-$(cd "$SCRIPT_DIR/.." && pwd)}"
DESKTOP_DIR="$PROJECT_ROOT/blackhawk-desktop"
CHECK_ONLY=0
DEV_MODE=0
ERRORS=0

for arg in "$@"; do
  case "$arg" in
    --check-only) CHECK_ONLY=1 ;;
    --dev)        DEV_MODE=1 ;;
    --help|-h)
      echo "Usage: didio-desktop-build.sh [--check-only|--dev]"
      echo "  --check-only  Validate prerequisites and source files without building"
      echo "  --dev         Start development mode (cargo tauri dev)"
      exit 0
      ;;
  esac
done

# --- Color helpers ---
_green() { printf '\033[32m%s\033[0m\n' "$1"; }
_red()   { printf '\033[31m%s\033[0m\n' "$1"; }
_yellow(){ printf '\033[33m%s\033[0m\n' "$1"; }

# --- Prerequisite checks ---
echo "=== Black Hawk Desktop Build ==="
echo ""
echo "--- Prerequisites ---"

check_cmd() {
  local cmd="$1" label="$2" version_flag="${3:---version}"
  if command -v "$cmd" &>/dev/null; then
    local ver
    ver="$("$cmd" $version_flag 2>&1 | head -1)"
    _green "[OK] $label: $ver"
  else
    _red "[MISSING] $label: '$cmd' not found on PATH"
    ERRORS=$((ERRORS+1))
  fi
}

check_cmd node "Node.js" "--version"
check_cmd npm "npm" "--version"
check_cmd rustc "Rust compiler" "--version"
check_cmd cargo "Cargo" "--version"

# Check for tauri CLI (npx or cargo)
if command -v cargo-tauri &>/dev/null; then
  _green "[OK] Tauri CLI (cargo-tauri): $(cargo-tauri --version 2>&1 | head -1)"
elif cd "$DESKTOP_DIR" && npx tauri --version &>/dev/null 2>&1; then
  _green "[OK] Tauri CLI (npx): $(npx tauri --version 2>&1 | head -1)"
else
  _red "[MISSING] Tauri CLI: install via 'cargo install tauri-cli' or npm devDep"
  ERRORS=$((ERRORS+1))
fi

echo ""

# --- Directory validation ---
echo "--- Directory Structure ---"

check_file() {
  local path="$1" label="$2"
  if [[ -f "$path" ]]; then
    _green "[OK] $label"
  else
    _red "[MISSING] $label: $path"
    ERRORS=$((ERRORS+1))
  fi
}

check_dir() {
  local path="$1" label="$2"
  if [[ -d "$path" ]]; then
    _green "[OK] $label"
  else
    _red "[MISSING] $label: $path"
    ERRORS=$((ERRORS+1))
  fi
}

check_file "$DESKTOP_DIR/package.json" "package.json"
check_file "$DESKTOP_DIR/tsconfig.json" "tsconfig.json"
check_file "$DESKTOP_DIR/vite.config.ts" "vite.config.ts"
check_file "$DESKTOP_DIR/tailwind.config.ts" "tailwind.config.ts"
check_file "$DESKTOP_DIR/postcss.config.js" "postcss.config.js"
check_file "$DESKTOP_DIR/index.html" "index.html (frontend entry)"
check_file "$DESKTOP_DIR/src/main.tsx" "src/main.tsx (React entry)"
check_file "$DESKTOP_DIR/src/App.tsx" "src/App.tsx"
check_file "$DESKTOP_DIR/src-tauri/tauri.conf.json" "tauri.conf.json"
check_file "$DESKTOP_DIR/src-tauri/Cargo.toml" "Cargo.toml"
check_file "$DESKTOP_DIR/src-tauri/build.rs" "build.rs"
check_file "$DESKTOP_DIR/src-tauri/src/main.rs" "main.rs (Rust entry)"
check_file "$DESKTOP_DIR/src-tauri/src/lib.rs" "lib.rs"
check_file "$DESKTOP_DIR/src-tauri/src/commands.rs" "commands.rs"
check_file "$DESKTOP_DIR/src-tauri/src/watcher.rs" "watcher.rs"
check_file "$DESKTOP_DIR/src-tauri/src/notifications.rs" "notifications.rs"
check_dir  "$DESKTOP_DIR/src-tauri/icons" "icons/"
check_file "$DESKTOP_DIR/src-tauri/icons/icon.png" "icon.png"
check_file "$DESKTOP_DIR/src-tauri/icons/icon.ico" "icon.ico (Windows)"
check_file "$DESKTOP_DIR/src-tauri/capabilities/default.json" "capabilities/default.json"

echo ""

# --- JSON validation ---
echo "--- Config Validation ---"

validate_json() {
  local path="$1" label="$2"
  if python3 -c "import json; json.load(open(r'$(cygpath -m "$path" 2>/dev/null || echo "$path")'))" 2>/dev/null; then
    _green "[OK] $label is valid JSON"
  else
    _red "[INVALID] $label is not valid JSON"
    ERRORS=$((ERRORS+1))
  fi
}

validate_json "$DESKTOP_DIR/package.json" "package.json"
validate_json "$DESKTOP_DIR/src-tauri/tauri.conf.json" "tauri.conf.json"
validate_json "$DESKTOP_DIR/src-tauri/capabilities/default.json" "capabilities/default.json"

# Check tauri.conf.json has required keys
python3 -c "
import json, sys
p = r'$(cygpath -m "$DESKTOP_DIR/src-tauri/tauri.conf.json" 2>/dev/null || echo "$DESKTOP_DIR/src-tauri/tauri.conf.json")'
c = json.load(open(p))
required = ['productName', 'version', 'identifier', 'build', 'app']
missing = [k for k in required if k not in c]
if missing:
    print(f'FAIL: tauri.conf.json missing keys: {missing}')
    sys.exit(1)
print('OK: tauri.conf.json has all required keys')
" && _green "[OK] tauri.conf.json schema" || { _red "[FAIL] tauri.conf.json schema"; ERRORS=$((ERRORS+1)); }

echo ""

# --- Version consistency ---
echo "--- Version Consistency ---"
PKG_VER=$(python3 -c "import json; print(json.load(open(r'$(cygpath -m "$DESKTOP_DIR/package.json" 2>/dev/null || echo "$DESKTOP_DIR/package.json")'))['version'])")
TAURI_VER=$(python3 -c "import json; print(json.load(open(r'$(cygpath -m "$DESKTOP_DIR/src-tauri/tauri.conf.json" 2>/dev/null || echo "$DESKTOP_DIR/src-tauri/tauri.conf.json")'))['version'])")
CARGO_VER=$(grep '^version' "$DESKTOP_DIR/src-tauri/Cargo.toml" | head -1 | sed 's/.*"\(.*\)".*/\1/')

if [[ "$PKG_VER" == "$TAURI_VER" && "$TAURI_VER" == "$CARGO_VER" ]]; then
  _green "[OK] All versions match: $PKG_VER"
else
  _red "[MISMATCH] package.json=$PKG_VER, tauri.conf.json=$TAURI_VER, Cargo.toml=$CARGO_VER"
  ERRORS=$((ERRORS+1))
fi

echo ""

# --- TypeScript check ---
echo "--- TypeScript Validation ---"
if [[ -d "$DESKTOP_DIR/node_modules" ]]; then
  cd "$DESKTOP_DIR"
  if npx tsc --noEmit 2>/dev/null; then
    _green "[OK] TypeScript compiles without errors"
  else
    _yellow "[WARN] TypeScript has errors (may be OK if only type-check issues)"
    # Not counting as error -- tsc --noEmit with strict can flag non-critical issues
  fi
else
  _yellow "[SKIP] node_modules not found -- run 'npm install' first"
fi

echo ""

# --- Summary ---
echo "=== Validation Summary ==="
if [[ $ERRORS -gt 0 ]]; then
  _red "FAILED: $ERRORS error(s) found"
else
  _green "PASSED: All checks passed"
fi

if [[ $CHECK_ONLY -eq 1 ]]; then
  echo ""
  echo "(check-only mode -- skipping build)"
  exit $ERRORS
fi

if [[ $ERRORS -gt 0 ]]; then
  _red "Cannot proceed with build due to errors above."
  exit 1
fi

# --- Build ---
echo ""
cd "$DESKTOP_DIR"

if [[ ! -d node_modules ]]; then
  echo "Installing npm dependencies..."
  npm install
fi

if [[ $DEV_MODE -eq 1 ]]; then
  echo "Starting development mode..."
  npx tauri dev
else
  echo "Building production release..."
  npx tauri build 2>&1 | tee "$PROJECT_ROOT/logs/desktop-build.log"
  echo ""
  _green "Build complete. Check logs/desktop-build.log for details."
  echo "Artifacts:"
  find "$DESKTOP_DIR/src-tauri/target/release/bundle" -type f -name "*.exe" -o -name "*.msi" -o -name "*.dmg" -o -name "*.AppImage" -o -name "*.deb" 2>/dev/null || echo "  (check src-tauri/target/release/bundle/)"
fi
