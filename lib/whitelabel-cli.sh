#!/usr/bin/env bash
# whitelabel-cli.sh — CLI for white-label theme management
set -euo pipefail

PROJECT_ROOT="${DIDIO_PROJECT_ROOT:-$(pwd)}"

# Convert MSYS paths for Python compatibility
_PY_PROJECT_ROOT="$PROJECT_ROOT"
if command -v cygpath &>/dev/null; then
  _PY_PROJECT_ROOT="$(cygpath -m "$PROJECT_ROOT")"
fi

# Source whitelabel library
if [[ -f "${DIDIO_HOME:-$HOME/.claude-didio-config}/lib/whitelabel.sh" ]]; then
  source "${DIDIO_HOME:-$HOME/.claude-didio-config}/lib/whitelabel.sh"
elif [[ -f "$PROJECT_ROOT/lib/whitelabel.sh" ]]; then
  source "$PROJECT_ROOT/lib/whitelabel.sh"
else
  echo "ERROR: whitelabel.sh not found" >&2
  exit 1
fi

case "${1:-show}" in
  show)
    echo "=== White-Label Configuration ==="
    echo "Theme: $(wl_theme)"
    echo ""
    echo "System:     $(wl_get system.name)"
    echo "Assistant:  $(wl_get system.assistant)"
    echo ""
    echo "Boards:"
    echo "  Tactical:  $(wl_get boards.tactical)"
    echo "  Strategic: $(wl_get boards.strategic)"
    echo ""
    echo "Roles:"
    for role in handler gatekeeper architect developer techlead qa; do
      printf "  %-12s %s\n" "$role:" "$(wl_role_name $role)"
    done
    echo ""
    echo "Agents:"
    for agent in primary bravo charlie delta echo foxtrot golf hotel india juliet kilo lima mike november oscar papa; do
      printf "  %-12s %s\n" "$agent:" "$(wl_agent_name $agent)"
    done
    ;;
  labels)
    # Dump all labels as JSON
    _wl_init
    python3 -c "
import json
themes = json.load(open('$_WL_THEMES_FILE'))
theme_name = '$(wl_theme)'
print(json.dumps(themes.get(theme_name, {}), indent=2))
" 2>/dev/null
    ;;
  themes)
    _wl_init
    echo "Available themes:"
    python3 -c "
import json
themes = json.load(open('$_WL_THEMES_FILE'))
current = '$(wl_theme)'
for name, data in themes.items():
    marker = ' (active)' if name == current else ''
    print(f'  {name}: {data[\"meta\"][\"description\"]}{marker}')
" 2>/dev/null
    ;;
  set)
    NEW_THEME="${2:?theme name required (military|corporate)}"
    _wl_init
    python3 -c "
import json, sys

config_path = '$_PY_PROJECT_ROOT/didio.config.json'
themes_path = '$_WL_THEMES_FILE'
new_theme = '$NEW_THEME'

# Validate theme exists
themes = json.load(open(themes_path))
if new_theme not in themes:
    print(f'ERROR: unknown theme \"{new_theme}\". Available: {list(themes.keys())}', file=sys.stderr)
    sys.exit(1)

# Read, modify, write config
with open(config_path) as f:
    config = json.load(f)

config.setdefault('whitelabel', {})['theme'] = new_theme

with open(config_path, 'w') as f:
    json.dump(config, f, indent=2)
    f.write('\n')

print(f'Theme set to: {new_theme} ({themes[new_theme][\"meta\"][\"description\"]})')
" 2>/dev/null
    ;;
  help|--help|-h)
    echo "Usage: didio whitelabel show|labels|themes|set <theme>"
    echo ""
    echo "Subcommands:"
    echo "  show      Show current theme configuration (default)"
    echo "  labels    Dump all labels for current theme as JSON"
    echo "  themes    List available themes"
    echo "  set       Set active theme (military|corporate)"
    ;;
  *)
    echo "Usage: didio whitelabel show|labels|themes|set <theme>" >&2
    exit 1
    ;;
esac
