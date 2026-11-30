#!/usr/bin/env bash
# plugin-loader.sh -- Plugin SDK: discover, load, validate, and manage plugins.
#
# Source this file (do NOT execute directly):
#   source "$DIDIO_HOME/lib/plugin-loader.sh"
#
# Scanners:
#   _plugin_scan_installed    Report installed plugins, versions, status
#   _plugin_scan_health       Check each plugin's health (manifest, scanner.sh)
#   _plugin_scan_updates      Compare plugin versions with registry (placeholder)
#   _plugin_scan_conflicts    Check for naming conflicts between plugins
#
# Main entry:
#   plugin_scan_all [--dry-run]   Run all scanners, write report, create cards

[[ -n "${_PLUGIN_LOADER_LOADED:-}" ]] && return 0
_PLUGIN_LOADER_LOADED=1

# -- Resolve lib dir for didio_filelock --
_PLUGIN_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export PYTHONPATH="${_PLUGIN_LIB_DIR}${PYTHONPATH:+:$PYTHONPATH}"

_plugin_project_root() {
  if [[ -n "${DIDIO_PROJECT_ROOT:-}" ]]; then echo "$DIDIO_PROJECT_ROOT"
  elif [[ -n "${PROJECT_ROOT:-}" ]]; then echo "$PROJECT_ROOT"
  else echo "$PWD"; fi
}

_plugin_native_path() {
  if command -v cygpath &>/dev/null; then cygpath -m "$1"; else echo "$1"; fi
}

_plugin_now_iso() { date -u +"%Y-%m-%dT%H:%M:%SZ"; }
_plugin_timestamp_id() { date -u +"%Y%m%d-%H%M%S"; }

_plugin_worst_status() {
  local worst="ok"
  for s in "$@"; do
    case "$s" in
      critical) echo "critical"; return 0 ;;
      warning)  worst="warning" ;;
    esac
  done
  echo "$worst"
}

# Scanner result variables
_PLUGIN_INSTALLED_STATUS="ok";   _PLUGIN_INSTALLED_FINDINGS="[]"
_PLUGIN_HEALTH_STATUS="ok";      _PLUGIN_HEALTH_FINDINGS="[]"
_PLUGIN_UPDATES_STATUS="ok";     _PLUGIN_UPDATES_FINDINGS="[]"
_PLUGIN_CONFLICTS_STATUS="ok";   _PLUGIN_CONFLICTS_FINDINGS="[]"

# ---------------------------------------------------------------------------
# Config helpers
# ---------------------------------------------------------------------------
_plugin_config_dir() {
  local root; root="$(_plugin_project_root)"
  local cfg="$root/didio.config.json"
  if [[ -f "$cfg" ]]; then
    local dir
    dir="$(python3 -c "
import json, sys
try:
    with open(sys.argv[1]) as f: c = json.load(f)
    print(c.get('plugins',{}).get('dir','plugins'))
except: print('plugins')
" "$(_plugin_native_path "$cfg")" 2>/dev/null)"
    echo "${dir:-plugins}"
  else
    echo "plugins"
  fi
}

_plugin_config_enabled() {
  local root; root="$(_plugin_project_root)"
  local cfg="$root/didio.config.json"
  if [[ -f "$cfg" ]]; then
    python3 -c "
import json, sys
try:
    with open(sys.argv[1]) as f: c = json.load(f)
    print('true' if c.get('plugins',{}).get('enabled', False) else 'false')
except: print('false')
" "$(_plugin_native_path "$cfg")" 2>/dev/null
  else
    echo "false"
  fi
}

_plugin_config_max() {
  local root; root="$(_plugin_project_root)"
  local cfg="$root/didio.config.json"
  if [[ -f "$cfg" ]]; then
    python3 -c "
import json, sys
try:
    with open(sys.argv[1]) as f: c = json.load(f)
    print(c.get('plugins',{}).get('max_plugins', 20))
except: print(20)
" "$(_plugin_native_path "$cfg")" 2>/dev/null
  else
    echo "20"
  fi
}

# ---------------------------------------------------------------------------
# Core: plugin_discover
# ---------------------------------------------------------------------------
plugin_discover() {
  local root; root="$(_plugin_project_root)"
  local plugins_dir="$root/$(_plugin_config_dir)"

  if [[ ! -d "$plugins_dir" ]]; then
    echo "[]"
    return 0
  fi

  python3 -c "
import json, os, sys

plugins_dir = sys.argv[1]
plugins = []

if os.path.isdir(plugins_dir):
    for entry in sorted(os.listdir(plugins_dir)):
        plugin_path = os.path.join(plugins_dir, entry)
        manifest = os.path.join(plugin_path, 'plugin.json')
        if os.path.isdir(plugin_path) and os.path.isfile(manifest):
            plugins.append(entry)

print(json.dumps(plugins))
" "$(_plugin_native_path "$plugins_dir")"
}

# ---------------------------------------------------------------------------
# Core: plugin_validate <name>
# ---------------------------------------------------------------------------
plugin_validate() {
  local name="${1:?plugin_validate requires a plugin name}"
  local root; root="$(_plugin_project_root)"
  local plugins_dir="$root/$(_plugin_config_dir)"
  local plugin_path="$plugins_dir/$name"
  local manifest="$plugin_path/plugin.json"

  if [[ ! -d "$plugin_path" ]]; then
    echo "ERROR: plugin directory not found: $plugin_path" >&2
    return 1
  fi

  if [[ ! -f "$manifest" ]]; then
    echo "ERROR: plugin.json not found in $plugin_path" >&2
    return 1
  fi

  python3 -c "
import json, sys

manifest_path = sys.argv[1]
errors = []

try:
    with open(manifest_path, 'r', encoding='utf-8') as f:
        m = json.load(f)
except json.JSONDecodeError as e:
    print(f'ERROR: invalid JSON in plugin.json: {e}', file=sys.stderr)
    sys.exit(1)
except Exception as e:
    print(f'ERROR: cannot read plugin.json: {e}', file=sys.stderr)
    sys.exit(1)

required = ['name', 'version', 'description']
for key in required:
    if key not in m or not m[key]:
        errors.append(f'missing required field: {key}')

if 'enabled' in m and not isinstance(m['enabled'], bool):
    errors.append('enabled must be boolean')

if 'scanners' in m and not isinstance(m['scanners'], list):
    errors.append('scanners must be a list')

if 'commands' in m and not isinstance(m['commands'], list):
    errors.append('commands must be a list')

if errors:
    for e in errors:
        print(f'ERROR: {e}', file=sys.stderr)
    sys.exit(1)
else:
    print(f'OK: plugin \"{m.get(\"name\",\"?\")}\" v{m.get(\"version\",\"?\")} is valid')
    sys.exit(0)
" "$(_plugin_native_path "$manifest")"
}

# ---------------------------------------------------------------------------
# Core: plugin_load <name>
# ---------------------------------------------------------------------------
plugin_load() {
  local name="${1:?plugin_load requires a plugin name}"
  local root; root="$(_plugin_project_root)"
  local plugins_dir="$root/$(_plugin_config_dir)"
  local plugin_path="$plugins_dir/$name"
  local manifest="$plugin_path/plugin.json"
  local scanner="$plugin_path/scanner.sh"

  if ! plugin_validate "$name" >/dev/null 2>&1; then
    echo "ERROR: plugin '$name' failed validation" >&2
    return 1
  fi

  # Check if enabled
  local enabled
  enabled="$(python3 -c "
import json, sys
with open(sys.argv[1]) as f: m = json.load(f)
print('true' if m.get('enabled', True) else 'false')
" "$(_plugin_native_path "$manifest")" 2>/dev/null)"

  if [[ "$enabled" == "false" ]]; then
    echo "[plugin] Skipping disabled plugin: $name"
    return 0
  fi

  # Source scanner.sh if exists
  if [[ -f "$scanner" ]]; then
    # shellcheck disable=SC1090
    source "$scanner"
    echo "[plugin] Loaded plugin: $name (scanner.sh sourced)"
  else
    echo "[plugin] Loaded plugin: $name (no scanner.sh)"
  fi
}

# ---------------------------------------------------------------------------
# Core: plugin_load_all
# ---------------------------------------------------------------------------
plugin_load_all() {
  local discovered
  discovered="$(plugin_discover)"
  local count
  count="$(echo "$discovered" | python3 -c "import json,sys; print(len(json.load(sys.stdin)))")"

  if [[ "$count" -eq 0 ]]; then
    echo "[plugin] No plugins discovered"
    return 0
  fi

  local names
  names="$(echo "$discovered" | python3 -c "
import json, sys
for name in json.load(sys.stdin):
    print(name)
")"

  local loaded=0
  while IFS= read -r name; do
    if plugin_load "$name" 2>/dev/null; then
      loaded=$((loaded + 1))
    fi
  done <<< "$names"

  echo "[plugin] Loaded $loaded of $count plugin(s)"
}

# ---------------------------------------------------------------------------
# Core: plugin_create <name>
# ---------------------------------------------------------------------------
plugin_create() {
  local name="${1:?plugin_create requires a plugin name}"
  local root; root="$(_plugin_project_root)"
  local plugins_dir="$root/$(_plugin_config_dir)"
  local plugin_path="$plugins_dir/$name"
  local didio_home="${DIDIO_HOME:-$root}"

  if [[ -d "$plugin_path" ]]; then
    echo "ERROR: plugin '$name' already exists at $plugin_path" >&2
    return 1
  fi

  # Check max plugins
  local max_plugins
  max_plugins="$(_plugin_config_max)"
  local current_count
  current_count="$(plugin_discover | python3 -c "import json,sys; print(len(json.load(sys.stdin)))" 2>/dev/null || echo 0)"
  if [[ "$current_count" -ge "$max_plugins" ]]; then
    echo "ERROR: max plugins ($max_plugins) reached. Remove a plugin first." >&2
    return 1
  fi

  mkdir -p "$plugin_path"

  # Copy from templates if available, else generate inline
  local tpl_dir="$didio_home/templates/plugin"
  if [[ -f "$tpl_dir/plugin.json" ]]; then
    sed "s/{{PLUGIN_NAME}}/$name/g" "$tpl_dir/plugin.json" > "$plugin_path/plugin.json"
  else
    cat > "$plugin_path/plugin.json" <<PJEOF
{
  "name": "$name",
  "version": "1.0.0",
  "description": "TODO: describe what $name does",
  "author": "",
  "scanners": [],
  "commands": [],
  "config_schema": {},
  "enabled": true
}
PJEOF
  fi

  if [[ -f "$tpl_dir/scanner.sh" ]]; then
    sed "s/{{PLUGIN_NAME}}/$name/g" "$tpl_dir/scanner.sh" > "$plugin_path/scanner.sh"
  else
    cat > "$plugin_path/scanner.sh" <<'SEOF'
#!/usr/bin/env bash
# scanner.sh -- Plugin scanner functions
# Sourced by plugin_load; define scanner functions here.
SEOF
  fi

  if [[ -f "$tpl_dir/README.md" ]]; then
    sed "s/{{PLUGIN_NAME}}/$name/g" "$tpl_dir/README.md" > "$plugin_path/README.md"
  else
    cat > "$plugin_path/README.md" <<REOF
# Plugin: $name

TODO: describe what this plugin does.
REOF
  fi

  echo "[plugin] Created plugin scaffold at $plugin_path"
}

# ---------------------------------------------------------------------------
# Core: plugin_install <path>
# ---------------------------------------------------------------------------
plugin_install() {
  local src_path="${1:?plugin_install requires a source path}"
  local root; root="$(_plugin_project_root)"
  local plugins_dir="$root/$(_plugin_config_dir)"

  if [[ ! -d "$src_path" ]]; then
    echo "ERROR: source path not found: $src_path" >&2
    return 1
  fi

  if [[ ! -f "$src_path/plugin.json" ]]; then
    echo "ERROR: no plugin.json found in $src_path" >&2
    return 1
  fi

  local name
  name="$(python3 -c "
import json, sys
with open(sys.argv[1]) as f: m = json.load(f)
print(m.get('name', ''))
" "$(_plugin_native_path "$src_path/plugin.json")" 2>/dev/null)"

  if [[ -z "$name" ]]; then
    echo "ERROR: plugin.json missing 'name' field" >&2
    return 1
  fi

  local dest="$plugins_dir/$name"
  if [[ -d "$dest" ]]; then
    echo "ERROR: plugin '$name' already installed at $dest" >&2
    return 1
  fi

  mkdir -p "$plugins_dir"
  cp -r "$src_path" "$dest"

  # Validate after copy
  if plugin_validate "$name" >/dev/null 2>&1; then
    echo "[plugin] Installed plugin '$name' from $src_path"
  else
    echo "WARN: plugin '$name' installed but has validation issues" >&2
  fi
}

# ---------------------------------------------------------------------------
# Core: plugin_remove <name>
# ---------------------------------------------------------------------------
plugin_remove() {
  local name="${1:?plugin_remove requires a plugin name}"
  local root; root="$(_plugin_project_root)"
  local plugins_dir="$root/$(_plugin_config_dir)"
  local plugin_path="$plugins_dir/$name"

  if [[ ! -d "$plugin_path" ]]; then
    echo "ERROR: plugin '$name' not found" >&2
    return 1
  fi

  rm -rf "$plugin_path"
  echo "[plugin] Removed plugin '$name'"
}

# ---------------------------------------------------------------------------
# Core: plugin_list
# ---------------------------------------------------------------------------
plugin_list() {
  local root; root="$(_plugin_project_root)"
  local plugins_dir="$root/$(_plugin_config_dir)"
  local plugins_dir_py; plugins_dir_py="$(_plugin_native_path "$plugins_dir")"

  python3 -c "
import json, os, sys

plugins_dir = sys.argv[1]
output_json = '--json' in sys.argv[2:]

if not os.path.isdir(plugins_dir):
    if output_json:
        print(json.dumps([]))
    else:
        print('No plugins directory found.')
    sys.exit(0)

plugins = []
for entry in sorted(os.listdir(plugins_dir)):
    plugin_path = os.path.join(plugins_dir, entry)
    manifest_path = os.path.join(plugin_path, 'plugin.json')
    if not os.path.isdir(plugin_path):
        continue

    info = {'name': entry, 'status': 'error', 'version': '?', 'description': ''}

    if not os.path.isfile(manifest_path):
        info['status'] = 'error'
        info['error'] = 'missing plugin.json'
    else:
        try:
            with open(manifest_path) as f:
                m = json.load(f)
            info['version'] = m.get('version', '?')
            info['description'] = m.get('description', '')
            info['author'] = m.get('author', '')
            if m.get('enabled', True):
                info['status'] = 'loaded'
            else:
                info['status'] = 'disabled'
        except Exception as e:
            info['status'] = 'error'
            info['error'] = str(e)

    plugins.append(info)

if output_json:
    print(json.dumps(plugins, indent=2))
else:
    if not plugins:
        print('No plugins installed.')
    else:
        print(f'{\"NAME\":<20} {\"VERSION\":<10} {\"STATUS\":<10} {\"DESCRIPTION\"}')
        print('-' * 70)
        for p in plugins:
            print(f'{p[\"name\"]:<20} {p[\"version\"]:<10} {p[\"status\"]:<10} {p[\"description\"][:30]}')
" "$plugins_dir_py" "$@"
}

# ---------------------------------------------------------------------------
# Scanner: Installed plugins
# ---------------------------------------------------------------------------
_plugin_scan_installed() {
  local root; root="$(_plugin_project_root)"
  local plugins_dir="$root/$(_plugin_config_dir)"
  local plugins_dir_py; plugins_dir_py="$(_plugin_native_path "$plugins_dir")"

  local result
  result="$(python3 -c "
import json, os, sys

plugins_dir = sys.argv[1]
findings = []

if not os.path.isdir(plugins_dir):
    findings.append({
        'type': 'no_plugins_dir',
        'detail': 'Plugin directory does not exist',
        'severity': 'info'
    })
    print(json.dumps({'status': 'ok', 'findings': findings}))
    sys.exit(0)

count = 0
for entry in sorted(os.listdir(plugins_dir)):
    plugin_path = os.path.join(plugins_dir, entry)
    manifest_path = os.path.join(plugin_path, 'plugin.json')
    if os.path.isdir(plugin_path) and os.path.isfile(manifest_path):
        try:
            with open(manifest_path) as f:
                m = json.load(f)
            findings.append({
                'type': 'installed_plugin',
                'detail': f'Plugin {entry} v{m.get(\"version\",\"?\")} ({\"enabled\" if m.get(\"enabled\",True) else \"disabled\"})',
                'severity': 'info',
                'plugin': entry,
                'version': m.get('version', '?'),
                'enabled': m.get('enabled', True)
            })
            count += 1
        except Exception as e:
            findings.append({
                'type': 'plugin_manifest_error',
                'detail': f'Plugin {entry}: manifest error: {e}',
                'severity': 'warning',
                'plugin': entry
            })

findings.insert(0, {
    'type': 'plugins_summary',
    'detail': f'{count} plugin(s) installed',
    'severity': 'info',
    'count': count
})

worst = 'ok'
for f in findings:
    if f.get('severity') == 'critical': worst = 'critical'; break
    elif f.get('severity') == 'warning': worst = 'warning'
print(json.dumps({'status': worst, 'findings': findings}))
" "$plugins_dir_py" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _PLUGIN_INSTALLED_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _PLUGIN_INSTALLED_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Scanner: Plugin health
# ---------------------------------------------------------------------------
_plugin_scan_health() {
  local root; root="$(_plugin_project_root)"
  local plugins_dir="$root/$(_plugin_config_dir)"
  local plugins_dir_py; plugins_dir_py="$(_plugin_native_path "$plugins_dir")"

  local result
  result="$(python3 -c "
import json, os, sys, subprocess

plugins_dir = sys.argv[1]
findings = []

if not os.path.isdir(plugins_dir):
    print(json.dumps({'status': 'ok', 'findings': []}))
    sys.exit(0)

for entry in sorted(os.listdir(plugins_dir)):
    plugin_path = os.path.join(plugins_dir, entry)
    manifest_path = os.path.join(plugin_path, 'plugin.json')
    scanner_path = os.path.join(plugin_path, 'scanner.sh')

    if not os.path.isdir(plugin_path):
        continue

    health = 'ok'
    issues = []

    # Check manifest
    if not os.path.isfile(manifest_path):
        health = 'critical'
        issues.append('missing plugin.json')
    else:
        try:
            with open(manifest_path) as f:
                m = json.load(f)
            for req in ['name', 'version', 'description']:
                if req not in m or not m[req]:
                    health = 'warning'
                    issues.append(f'missing required field: {req}')
        except json.JSONDecodeError:
            health = 'critical'
            issues.append('invalid JSON in plugin.json')
        except Exception as e:
            health = 'warning'
            issues.append(f'cannot read manifest: {e}')

    # Check scanner.sh exists and is parseable
    if os.path.isfile(scanner_path):
        try:
            result = subprocess.run(['bash', '-n', scanner_path],
                                     capture_output=True, timeout=5)
            if result.returncode != 0:
                health = 'warning'
                issues.append('scanner.sh has syntax errors')
        except Exception:
            pass

    severity = 'info' if health == 'ok' else health
    detail = f'Plugin {entry}: health={health}'
    if issues:
        detail += f' issues=[{\", \".join(issues)}]'
    findings.append({
        'type': 'plugin_health',
        'detail': detail,
        'severity': severity,
        'plugin': entry,
        'health': health,
        'issues': issues
    })

worst = 'ok'
for f in findings:
    if f.get('severity') == 'critical': worst = 'critical'; break
    elif f.get('severity') == 'warning': worst = 'warning'
print(json.dumps({'status': worst, 'findings': findings}))
" "$plugins_dir_py" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _PLUGIN_HEALTH_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _PLUGIN_HEALTH_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Scanner: Plugin updates (placeholder -- no registry yet)
# ---------------------------------------------------------------------------
_plugin_scan_updates() {
  _PLUGIN_UPDATES_STATUS="ok"
  _PLUGIN_UPDATES_FINDINGS="[]"
  # Future: compare with marketplace/registry versions
}

# ---------------------------------------------------------------------------
# Scanner: Plugin conflicts
# ---------------------------------------------------------------------------
_plugin_scan_conflicts() {
  local root; root="$(_plugin_project_root)"
  local plugins_dir="$root/$(_plugin_config_dir)"
  local plugins_dir_py; plugins_dir_py="$(_plugin_native_path "$plugins_dir")"

  local result
  result="$(python3 -c "
import json, os, sys

plugins_dir = sys.argv[1]
findings = []

if not os.path.isdir(plugins_dir):
    print(json.dumps({'status': 'ok', 'findings': []}))
    sys.exit(0)

scanner_names = {}   # scanner -> [plugins]
command_names = {}   # command -> [plugins]

for entry in sorted(os.listdir(plugins_dir)):
    plugin_path = os.path.join(plugins_dir, entry)
    manifest_path = os.path.join(plugin_path, 'plugin.json')

    if not os.path.isdir(plugin_path) or not os.path.isfile(manifest_path):
        continue

    try:
        with open(manifest_path) as f:
            m = json.load(f)
    except Exception:
        continue

    for s in m.get('scanners', []):
        scanner_names.setdefault(s, []).append(entry)
    for c in m.get('commands', []):
        command_names.setdefault(c, []).append(entry)

# Check for duplicates
for name, plugins in scanner_names.items():
    if len(plugins) > 1:
        findings.append({
            'type': 'scanner_conflict',
            'detail': f'Scanner \"{name}\" defined in multiple plugins: {\", \".join(plugins)}',
            'severity': 'warning',
            'scanner': name,
            'plugins': plugins
        })

for name, plugins in command_names.items():
    if len(plugins) > 1:
        findings.append({
            'type': 'command_conflict',
            'detail': f'Command \"{name}\" defined in multiple plugins: {\", \".join(plugins)}',
            'severity': 'warning',
            'command': name,
            'plugins': plugins
        })

worst = 'ok'
for f in findings:
    if f.get('severity') == 'critical': worst = 'critical'; break
    elif f.get('severity') == 'warning': worst = 'warning'
print(json.dumps({'status': worst, 'findings': findings}))
" "$plugins_dir_py" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _PLUGIN_CONFLICTS_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _PLUGIN_CONFLICTS_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Report writer
# ---------------------------------------------------------------------------
_plugin_write_report() {
  local root; root="$(_plugin_project_root)"
  local report_dir="$root/logs/agents"
  local report_dir_py; report_dir_py="$(_plugin_native_path "$report_dir")"
  local ts; ts="$(_plugin_timestamp_id)"
  local report_file="$report_dir/plugin-report-${ts}.json"
  local report_file_py; report_file_py="$(_plugin_native_path "$report_file")"
  local overall="$1"

  mkdir -p "$report_dir"

  python3 -c "
import json, sys, glob, os
from datetime import datetime, timezone

report_file = sys.argv[1]; report_dir = sys.argv[2]; overall = sys.argv[3]
installed_s = sys.argv[4]; installed_f = sys.argv[5]
health_s = sys.argv[6]; health_f = sys.argv[7]
updates_s = sys.argv[8]; updates_f = sys.argv[9]
conflicts_s = sys.argv[10]; conflicts_f = sys.argv[11]

now = datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')
all_f = json.loads(installed_f) + json.loads(health_f) + json.loads(updates_f) + json.loads(conflicts_f)

report = {
    'agent': 'plugin-sdk',
    'report_id': 'PL-' + os.path.basename(report_file).replace('plugin-report-','').replace('.json',''),
    'timestamp': now,
    'scanners': {
        'installed': {'status': installed_s, 'findings': json.loads(installed_f)},
        'health': {'status': health_s, 'findings': json.loads(health_f)},
        'updates': {'status': updates_s, 'findings': json.loads(updates_f)},
        'conflicts': {'status': conflicts_s, 'findings': json.loads(conflicts_f)}
    },
    'overall_status': overall,
    'summary': {
        'total_findings': len(all_f),
        'critical': sum(1 for f in all_f if f.get('severity') == 'critical')
    },
    'cards_created': []
}

with open(report_file, 'w') as f:
    json.dump(report, f, indent=2); f.write('\n')

reports = sorted(glob.glob(os.path.join(report_dir, 'plugin-report-*.json')))
while len(reports) > 50: os.remove(reports.pop(0))

print(report_file)
" "$report_file_py" "$report_dir_py" "$overall" \
  "$_PLUGIN_INSTALLED_STATUS" "$_PLUGIN_INSTALLED_FINDINGS" \
  "$_PLUGIN_HEALTH_STATUS" "$_PLUGIN_HEALTH_FINDINGS" \
  "$_PLUGIN_UPDATES_STATUS" "$_PLUGIN_UPDATES_FINDINGS" \
  "$_PLUGIN_CONFLICTS_STATUS" "$_PLUGIN_CONFLICTS_FINDINGS"
}

# ---------------------------------------------------------------------------
# Card creator
# ---------------------------------------------------------------------------
_plugin_create_cards() {
  local root; root="$(_plugin_project_root)"
  local cards_dir="$root/logs/warroom/cards"
  local cards_dir_py; cards_dir_py="$(_plugin_native_path "$cards_dir")"

  python3 -c "
import json, sys, glob, os
from didio_filelock import next_seq_id, atomic_write_json
from datetime import datetime, timezone

cards_dir = sys.argv[1]
all_findings = json.loads(sys.argv[2]) + json.loads(sys.argv[3]) + json.loads(sys.argv[4]) + json.loads(sys.argv[5])
now = datetime.now(timezone.utc)

actionable = [f for f in all_findings if f.get('severity') in ('warning','critical')]
if not actionable: sys.exit(0)

by_type = {}
for f in actionable: by_type.setdefault(f.get('type','unknown'), []).append(f)

existing_titles = set()
if os.path.isdir(cards_dir):
    for cf in glob.glob(os.path.join(cards_dir, '*.json')):
        try:
            with open(cf, 'r') as fh:
                card = json.load(fh)
            if card.get('status') in ('incoming','triaging'):
                existing_titles.add(card.get('title',''))
        except Exception: pass

created = []
for ft, findings in by_type.items():
    title = f'[Plugin] {ft.replace(\"_\",\" \").title()}'
    if title in existing_titles: continue
    worst_sev = 'critical' if any(f.get('severity')=='critical' for f in findings) else 'warning'
    priority = 'high' if worst_sev == 'critical' else 'medium'
    lines = [f'Plugin SDK scanner detected {len(findings)} finding(s):','']
    for f in findings:
        lines.append(f'- **{f.get(\"severity\",\"?\").upper()}**: {f.get(\"detail\",\"\")}')
    body = chr(10).join(lines)

    date_str = now.strftime('%Y%m%d')
    prefix = f'WR-{date_str}-'
    card_id, filepath = next_seq_id(cards_dir, prefix)

    card = {
        'card_id': card_id, 'title': title, 'body': body,
        'source': 'agent', 'created_at': now.strftime('%Y-%m-%dT%H:%M:%SZ'),
        'updated_at': None, 'status': 'incoming', 'priority_suggestion': priority,
        'overlord_assessment': None, 'promoted_to': None,
        'tags': ['plugin','sdk',ft], 'source_agent': 'plugin-sdk',
        'source_feature': None
    }
    atomic_write_json(filepath, card)
    created.append(card_id)

if created: print(f'[plugin] Created {len(created)} War Room card(s): {\" \".join(created)}')
else: print('[plugin] No new cards created')
" "$cards_dir_py" \
  "$_PLUGIN_INSTALLED_FINDINGS" "$_PLUGIN_HEALTH_FINDINGS" \
  "$_PLUGIN_UPDATES_FINDINGS" "$_PLUGIN_CONFLICTS_FINDINGS"
}

# ---------------------------------------------------------------------------
# Main entry point
# ---------------------------------------------------------------------------
plugin_scan_all() {
  local dry_run=0
  [[ "${1:-}" == "--dry-run" || "${1:-}" == "1" ]] && dry_run=1

  _plugin_scan_installed
  _plugin_scan_health
  _plugin_scan_updates
  _plugin_scan_conflicts

  local overall
  overall="$(_plugin_worst_status "$_PLUGIN_INSTALLED_STATUS" "$_PLUGIN_HEALTH_STATUS" "$_PLUGIN_UPDATES_STATUS" "$_PLUGIN_CONFLICTS_STATUS")"

  local report_file
  report_file="$(_plugin_write_report "$overall")"

  if [[ $dry_run -eq 0 ]]; then
    _plugin_create_cards
  fi

  local mode="Scan"
  [[ $dry_run -eq 1 ]] && mode="DRY RUN"
  echo "[plugin] ${mode} complete: installed=${_PLUGIN_INSTALLED_STATUS} health=${_PLUGIN_HEALTH_STATUS} updates=${_PLUGIN_UPDATES_STATUS} conflicts=${_PLUGIN_CONFLICTS_STATUS} overall=${overall}"
  if [[ -n "${report_file:-}" ]]; then
    echo "[plugin] Report: ${report_file}"
  fi
}
