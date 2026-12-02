#!/usr/bin/env bash
# command-center-guard.sh — Verify operator acknowledged personal-use-only
# Usage: source this, then call cc_guard_check
# Exit: 0=acknowledged, 1=not acknowledged
set -euo pipefail

cc_guard_check() {
  local project_root="${DIDIO_PROJECT_ROOT:-$(pwd)}"
  local config="$project_root/didio.config.json"

  if [[ ! -f "$config" ]]; then
    echo "[command-center] WARNING: no didio.config.json found" >&2
    return 1
  fi

  local enabled acknowledged
  enabled=$(python3 -c "import json; c=json.load(open('$config')); print(c.get('command_center',{}).get('enabled', False))" 2>/dev/null || echo "False")
  acknowledged=$(python3 -c "import json; c=json.load(open('$config')); print(c.get('command_center',{}).get('personal_use_acknowledged', False))" 2>/dev/null || echo "False")

  if [[ "$enabled" != "True" ]]; then
    echo "[command-center] Command Center is disabled in config." >&2
    echo "[command-center] Enable with: didio.config.json -> command_center.enabled: true" >&2
    return 1
  fi

  if [[ "$acknowledged" != "True" ]]; then
    echo "" >&2
    echo "================================================================" >&2
    echo "  WARNING: Remote Command Center — PERSONAL USE ONLY" >&2
    echo "================================================================" >&2
    echo "" >&2
    echo "  The Remote Command Center exposes pipeline data externally." >&2
    echo "  This feature is NOT RECOMMENDED for corporate environments." >&2
    echo "" >&2
    echo "  Risks:" >&2
    echo "  - Pipeline state visible outside the local network" >&2
    echo "  - Approval actions accessible via browser" >&2
    echo "  - Agent logs may contain sensitive project information" >&2
    echo "" >&2
    echo "  For personal/home-lab use only." >&2
    echo "" >&2
    echo "  To acknowledge and enable, set in didio.config.json:" >&2
    echo "    command_center.personal_use_acknowledged: true" >&2
    echo "" >&2
    echo "================================================================" >&2
    return 1
  fi

  # Acknowledged — show brief reminder
  echo "[command-center] Personal-use mode active. Data may be exposed externally." >&2
  return 0
}

# cc_guard_acknowledge — programmatically set the flag
cc_guard_acknowledge() {
  local project_root="${DIDIO_PROJECT_ROOT:-$(pwd)}"
  local config="$project_root/didio.config.json"

  python3 -c "
import json
c = json.load(open('$config'))
cc = c.setdefault('command_center', {})
cc['enabled'] = True
cc['personal_use_acknowledged'] = True
with open('$config', 'w') as f:
    json.dump(c, f, indent=2)
print('[command-center] Acknowledged. Command Center enabled for personal use.')
" 2>/dev/null
}
