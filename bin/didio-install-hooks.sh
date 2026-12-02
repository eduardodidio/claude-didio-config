#!/usr/bin/env bash
# didio-install-hooks — Install git hooks for the project
# Usage: didio install-hooks
set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
HOOKS_DIR="$PROJECT_ROOT/.githooks"

if [[ ! -d "$HOOKS_DIR" ]]; then
  echo "[didio-install-hooks] No .githooks directory found at $HOOKS_DIR" >&2
  exit 1
fi

git config core.hooksPath "$HOOKS_DIR"
echo "[didio-install-hooks] Git hooks installed from $HOOKS_DIR"
echo "[didio-install-hooks] Hooks: $(ls "$HOOKS_DIR" | tr '\n' ' ')"
