#!/usr/bin/env bash
# whitelabel.sh — Theme/skin label resolver for claude-didio-config
# Source this file; then call wl_get <path> to resolve labels.
#
# Example:
#   source lib/whitelabel.sh
#   echo "$(wl_get system.name) is ready"  # "Black Hawk is ready" or "Didio Orchestrator is ready"

# Resolve theme from config (default: military)
_WL_THEME=""
_WL_THEMES_FILE=""

_wl_init() {
  if [[ -n "$_WL_THEME" ]]; then
    return 0  # already initialized
  fi

  local project_root="${DIDIO_PROJECT_ROOT:-$(pwd)}"

  # Find themes file
  _WL_THEMES_FILE="$project_root/lib/whitelabel-themes.json"
  if [[ ! -f "$_WL_THEMES_FILE" ]]; then
    _WL_THEMES_FILE="${DIDIO_HOME:-$HOME/.claude-didio-config}/lib/whitelabel-themes.json"
  fi

  # Convert MSYS paths (/c/...) to Windows paths (C:/...) for Python compatibility
  local _config_path="$project_root/didio.config.json"
  if command -v cygpath &>/dev/null; then
    _WL_THEMES_FILE="$(cygpath -m "$_WL_THEMES_FILE")"
    _config_path="$(cygpath -m "$_config_path")"
  fi

  # Read theme from config
  if [[ -f "$project_root/didio.config.json" ]]; then
    _WL_THEME=$(python3 -c "
import json
try:
    c = json.load(open('$_config_path'))
    print(c.get('whitelabel', {}).get('theme', 'military'))
except Exception:
    print('military')
" 2>/dev/null)
  fi

  if [[ -z "$_WL_THEME" ]]; then
    _WL_THEME="military"
  fi
}

# wl_get <dotpath> — resolve a label from the current theme
# Example: wl_get "system.name" -> "Black Hawk" or "Didio Orchestrator"
wl_get() {
  _wl_init
  local path="$1"
  if [[ ! -f "$_WL_THEMES_FILE" ]]; then
    # Fallback: return empty string if themes file missing
    echo ""
    return 0
  fi
  python3 -c "
import json
themes = json.load(open('$_WL_THEMES_FILE'))
theme = themes.get('$_WL_THEME', themes.get('military', {}))
keys = '$path'.split('.')
v = theme
for k in keys:
    if not isinstance(v, dict):
        v = ''
        break
    v = v.get(k, '')
    if not v:
        break
print(v if isinstance(v, str) else '')
" 2>/dev/null
}

# wl_theme — return current theme name
wl_theme() {
  _wl_init
  echo "$_WL_THEME"
}

# wl_agent_name <internal-key> — resolve agent display name
# Example: wl_agent_name "bravo" -> "Bravo" or "CI Analyst"
wl_agent_name() {
  wl_get "agents.${1:-primary}"
}

# wl_role_name <role> — resolve role display name
wl_role_name() {
  wl_get "roles.${1:-developer}"
}

# wl_board_name <type> — resolve board display name (tactical/strategic)
wl_board_name() {
  wl_get "boards.${1:-tactical}"
}

# wl_concept <key> — resolve concept label
wl_concept() {
  wl_get "concepts.${1:-ops}"
}

# wl_ui <key> — resolve UI action label
wl_ui() {
  wl_get "ui.${1:-approve_action}"
}
