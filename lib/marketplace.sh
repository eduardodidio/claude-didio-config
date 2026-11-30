#!/usr/bin/env bash
# marketplace.sh -- Agent Marketplace library: share plugins/agents across teams.
#
# Source this file (do NOT execute directly):
#   source "$DIDIO_HOME/lib/marketplace.sh"
#
# Core functions:
#   mkt_registry_path          Returns path to marketplace registry
#   mkt_browse [--tag TAG]     List available plugins from registry
#   mkt_publish <plugin_dir>   Register a plugin in the marketplace
#   mkt_install <name>         Install a plugin from marketplace to local plugins/
#   mkt_rate <name> <1-5>      Add a star rating to a plugin
#   mkt_search <query>         Search registry by name/description/tags
#   mkt_info <name>            Show detailed info about a marketplace plugin
#
# Scanners:
#   _mkt_scan_registry         Registry stats: total, avg rating, most popular
#   _mkt_scan_installed        Compare installed vs registry (outdated, available, custom)
#   _mkt_scan_quality          Quality signals: has README, tests, version, description
#   _mkt_scan_adoption         Track install counts, rating distributions, flag low-rated
#
# Main entry:
#   mkt_scan_all [--dry-run]   Run all scanners, write report, create cards

# -- Guard against double-source --
[[ -n "${_MKT_LOADED:-}" ]] && return 0
_MKT_LOADED=1

# -- Resolve lib dir --
_MKT_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export PYTHONPATH="${_MKT_LIB_DIR}${PYTHONPATH:+:$PYTHONPATH}"

_mkt_project_root() {
  if [[ -n "${DIDIO_PROJECT_ROOT:-}" ]]; then echo "$DIDIO_PROJECT_ROOT"
  elif [[ -n "${PROJECT_ROOT:-}" ]]; then echo "$PROJECT_ROOT"
  else echo "$PWD"; fi
}

_mkt_native_path() {
  if command -v cygpath &>/dev/null; then cygpath -m "$1"; else echo "$1"; fi
}

_mkt_now_iso() { date -u +"%Y-%m-%dT%H:%M:%SZ"; }
_mkt_timestamp_id() { date -u +"%Y%m%d-%H%M%S"; }

_mkt_worst_status() {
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
_MKT_REGISTRY_STATUS="ok";   _MKT_REGISTRY_FINDINGS="[]"
_MKT_INSTALLED_STATUS="ok";  _MKT_INSTALLED_FINDINGS="[]"
_MKT_QUALITY_STATUS="ok";    _MKT_QUALITY_FINDINGS="[]"
_MKT_ADOPTION_STATUS="ok";   _MKT_ADOPTION_FINDINGS="[]"

# ---------------------------------------------------------------------------
# Config helpers
# ---------------------------------------------------------------------------
_mkt_config_value() {
  local key="$1" default="${2:-}"
  local root; root="$(_mkt_project_root)"
  local cfg="$root/didio.config.json"
  if [[ -f "$cfg" ]]; then
    local val
    val="$(python3 -c "
import json, sys
with open(sys.argv[1], 'r', encoding='utf-8') as f:
    cfg = json.load(f)
keys = sys.argv[2].split('.')
v = cfg
for k in keys:
    if isinstance(v, dict) and k in v:
        v = v[k]
    else:
        print(sys.argv[3])
        sys.exit(0)
print(v)
" "$cfg" "$key" "$default" 2>/dev/null)"
    echo "$val"
  else
    echo "$default"
  fi
}

# ---------------------------------------------------------------------------
# Registry path
# ---------------------------------------------------------------------------
mkt_registry_path() {
  local configured
  configured="$(_mkt_config_value "marketplace.registry_path" "~/.didio/marketplace-registry.json")"
  # Expand ~ to HOME
  configured="${configured/#\~/$HOME}"
  echo "$configured"
}

# ---------------------------------------------------------------------------
# Ensure registry exists (create empty on first use)
# ---------------------------------------------------------------------------
_mkt_ensure_registry() {
  local reg
  reg="$(mkt_registry_path)"
  if [[ ! -f "$reg" ]]; then
    mkdir -p "$(dirname "$reg")"
    cat > "$reg" <<'JEOF'
{
  "plugins": {},
  "last_updated": ""
}
JEOF
  fi
  echo "$reg"
}

# ---------------------------------------------------------------------------
# mkt_publish <plugin_dir>
# ---------------------------------------------------------------------------
mkt_publish() {
  local plugin_dir="${1:?mkt_publish requires a plugin directory}"
  local plugin_json="$plugin_dir/plugin.json"

  if [[ ! -f "$plugin_json" ]]; then
    echo "ERROR: $plugin_dir/plugin.json not found" >&2
    return 1
  fi

  local reg
  reg="$(_mkt_ensure_registry)"
  local reg_py; reg_py="$(_mkt_native_path "$reg")"
  local dir_py; dir_py="$(_mkt_native_path "$plugin_dir")"

  python3 -c "
import json, sys, os
from datetime import datetime, timezone

plugin_path = sys.argv[1]
registry_path = sys.argv[2]

with open(os.path.join(plugin_path, 'plugin.json'), 'r', encoding='utf-8') as f:
    plugin = json.load(f)

name = plugin.get('name', '')
if not name:
    print('ERROR: plugin.json must have a \"name\" field', file=sys.stderr)
    sys.exit(1)

with open(registry_path, 'r', encoding='utf-8') as f:
    registry = json.load(f)

now = datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')

entry = {
    'name': name,
    'version': plugin.get('version', '0.1.0'),
    'description': plugin.get('description', ''),
    'author': plugin.get('author', 'unknown'),
    'source_path': os.path.abspath(plugin_path),
    'published_at': now,
    'tags': plugin.get('tags', []),
    'ratings': registry.get('plugins', {}).get(name, {}).get('ratings', []),
    'avg_rating': registry.get('plugins', {}).get(name, {}).get('avg_rating', 0),
    'install_count': registry.get('plugins', {}).get(name, {}).get('install_count', 0)
}

registry.setdefault('plugins', {})[name] = entry
registry['last_updated'] = now

with open(registry_path, 'w', encoding='utf-8') as f:
    json.dump(registry, f, indent=2)

print(f'Published {name} v{entry[\"version\"]} to marketplace')
" "$dir_py" "$reg_py"
}

# ---------------------------------------------------------------------------
# mkt_browse [--tag TAG]
# ---------------------------------------------------------------------------
mkt_browse() {
  local tag_filter=""
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --tag) tag_filter="${2:-}"; shift 2 ;;
      *) shift ;;
    esac
  done

  local reg
  reg="$(_mkt_ensure_registry)"
  local reg_py; reg_py="$(_mkt_native_path "$reg")"

  python3 -c "
import json, sys

registry_path = sys.argv[1]
tag_filter = sys.argv[2] if len(sys.argv) > 2 else ''

with open(registry_path, 'r', encoding='utf-8') as f:
    registry = json.load(f)

plugins = registry.get('plugins', {})
if not plugins:
    print('No plugins in marketplace.')
    sys.exit(0)

print(f'{'NAME':25} {'VERSION':10} {'RATING':8} {'INSTALLS':10} {'DESCRIPTION'}')
print('-' * 80)

for name, p in sorted(plugins.items()):
    tags = p.get('tags', [])
    if tag_filter and tag_filter not in tags:
        continue
    avg = p.get('avg_rating', 0)
    rating_str = f'{avg:.1f}' if avg > 0 else 'n/a'
    installs = p.get('install_count', 0)
    desc = (p.get('description', '') or '')[:30]
    print(f'{name:25} {p.get(\"version\",\"?\"):10} {rating_str:8} {installs:<10} {desc}')
" "$reg_py" "$tag_filter"
}

# ---------------------------------------------------------------------------
# mkt_search <query>
# ---------------------------------------------------------------------------
mkt_search() {
  local query="${1:?mkt_search requires a query}"

  local reg
  reg="$(_mkt_ensure_registry)"
  local reg_py; reg_py="$(_mkt_native_path "$reg")"

  python3 -c "
import json, sys

registry_path = sys.argv[1]
query = sys.argv[2].lower()

with open(registry_path, 'r', encoding='utf-8') as f:
    registry = json.load(f)

plugins = registry.get('plugins', {})
results = []
for name, p in plugins.items():
    searchable = ' '.join([
        name.lower(),
        p.get('description', '').lower(),
        ' '.join(p.get('tags', []))
    ])
    if query in searchable:
        results.append(p)

if not results:
    print(f'No plugins found matching \"{query}\"')
    sys.exit(0)

print(f'Found {len(results)} plugin(s) matching \"{query}\":')
print()
for p in results:
    tags_str = ', '.join(p.get('tags', [])) if p.get('tags') else 'none'
    avg = p.get('avg_rating', 0)
    rating_str = f'{avg:.1f}' if avg > 0 else 'n/a'
    print(f'  {p[\"name\"]} v{p.get(\"version\",\"?\")} (rating: {rating_str}) -- {p.get(\"description\",\"\")}')
    print(f'    tags: {tags_str}')
" "$reg_py" "$query"
}

# ---------------------------------------------------------------------------
# mkt_info <name>
# ---------------------------------------------------------------------------
mkt_info() {
  local name="${1:?mkt_info requires a plugin name}"

  local reg
  reg="$(_mkt_ensure_registry)"
  local reg_py; reg_py="$(_mkt_native_path "$reg")"

  python3 -c "
import json, sys

registry_path = sys.argv[1]
name = sys.argv[2]

with open(registry_path, 'r', encoding='utf-8') as f:
    registry = json.load(f)

p = registry.get('plugins', {}).get(name)
if not p:
    print(f'Plugin \"{name}\" not found in marketplace')
    sys.exit(1)

avg = p.get('avg_rating', 0)
ratings = p.get('ratings', [])
rating_str = f'{avg:.1f} ({len(ratings)} ratings)' if avg > 0 else 'no ratings yet'

print(f'Name:        {p[\"name\"]}')
print(f'Version:     {p.get(\"version\", \"?\")}')
print(f'Author:      {p.get(\"author\", \"unknown\")}')
print(f'Description: {p.get(\"description\", \"\")}')
print(f'Tags:        {', '.join(p.get(\"tags\", [])) or \"none\"}')
print(f'Rating:      {rating_str}')
print(f'Installs:    {p.get(\"install_count\", 0)}')
print(f'Published:   {p.get(\"published_at\", \"?\")}')
print(f'Source:      {p.get(\"source_path\", \"?\")}')
" "$reg_py" "$name"
}

# ---------------------------------------------------------------------------
# mkt_rate <name> <1-5>
# ---------------------------------------------------------------------------
mkt_rate() {
  local name="${1:?mkt_rate requires a plugin name}"
  local score="${2:?mkt_rate requires a score (1-5)}"

  if [[ "$score" -lt 1 || "$score" -gt 5 ]] 2>/dev/null; then
    echo "ERROR: Rating must be between 1 and 5" >&2
    return 1
  fi

  local reg
  reg="$(_mkt_ensure_registry)"
  local reg_py; reg_py="$(_mkt_native_path "$reg")"

  python3 -c "
import json, sys
from datetime import datetime, timezone

registry_path = sys.argv[1]
name = sys.argv[2]
score = int(sys.argv[3])

with open(registry_path, 'r', encoding='utf-8') as f:
    registry = json.load(f)

p = registry.get('plugins', {}).get(name)
if not p:
    print(f'Plugin \"{name}\" not found in marketplace', file=sys.stderr)
    sys.exit(1)

ratings = p.get('ratings', [])
ratings.append(score)
p['ratings'] = ratings
p['avg_rating'] = round(sum(ratings) / len(ratings), 1)

registry['last_updated'] = datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')

with open(registry_path, 'w', encoding='utf-8') as f:
    json.dump(registry, f, indent=2)

print(f'Rated {name}: {score}/5 (new avg: {p[\"avg_rating\"]})')
" "$reg_py" "$name" "$score"
}

# ---------------------------------------------------------------------------
# mkt_install <name>
# ---------------------------------------------------------------------------
mkt_install() {
  local name="${1:?mkt_install requires a plugin name}"

  local reg
  reg="$(_mkt_ensure_registry)"
  local reg_py; reg_py="$(_mkt_native_path "$reg")"
  local root; root="$(_mkt_project_root)"
  local root_py; root_py="$(_mkt_native_path "$root")"

  python3 -c "
import json, sys, os, shutil
from datetime import datetime, timezone

registry_path = sys.argv[1]
name = sys.argv[2]
project_root = sys.argv[3]

with open(registry_path, 'r', encoding='utf-8') as f:
    registry = json.load(f)

p = registry.get('plugins', {}).get(name)
if not p:
    print(f'Plugin \"{name}\" not found in marketplace', file=sys.stderr)
    sys.exit(1)

source = p.get('source_path', '')
if not source or not os.path.isdir(source):
    print(f'Source path \"{source}\" not found or not a directory', file=sys.stderr)
    sys.exit(1)

target = os.path.join(project_root, 'plugins', name)
os.makedirs(os.path.dirname(target), exist_ok=True)

if os.path.exists(target):
    shutil.rmtree(target)
shutil.copytree(source, target)

# Increment install count
p['install_count'] = p.get('install_count', 0) + 1
registry['last_updated'] = datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')

with open(registry_path, 'w', encoding='utf-8') as f:
    json.dump(registry, f, indent=2)

print(f'Installed {name} v{p.get(\"version\",\"?\")} to plugins/{name}')
" "$reg_py" "$name" "$root_py"
}

# ---------------------------------------------------------------------------
# Scanner: Registry Stats
# ---------------------------------------------------------------------------
_mkt_scan_registry() {
  local reg
  reg="$(_mkt_ensure_registry)"
  local reg_py; reg_py="$(_mkt_native_path "$reg")"

  local result
  result="$(python3 -c "
import json, sys

registry_path = sys.argv[1]

with open(registry_path, 'r', encoding='utf-8') as f:
    registry = json.load(f)

plugins = registry.get('plugins', {})
total = len(plugins)
findings = []

if total == 0:
    findings.append({
        'type': 'empty_registry',
        'detail': 'Marketplace registry is empty. Publish plugins with mkt_publish.',
        'severity': 'info'
    })
    result = {'status': 'ok', 'findings': findings}
    print(json.dumps(result))
    sys.exit(0)

# Stats
all_ratings = []
most_installs = ('', 0)
most_recent = ('', '')

for name, p in plugins.items():
    ratings = p.get('ratings', [])
    all_ratings.extend(ratings)
    ic = p.get('install_count', 0)
    if ic > most_installs[1]:
        most_installs = (name, ic)
    pub = p.get('published_at', '')
    if pub > most_recent[1]:
        most_recent = (name, pub)

avg_all = round(sum(all_ratings) / len(all_ratings), 1) if all_ratings else 0

findings.append({
    'type': 'registry_stats',
    'detail': f'Registry: {total} plugins, avg rating {avg_all}, most popular: {most_installs[0]} ({most_installs[1]} installs), recently published: {most_recent[0]}',
    'severity': 'info',
    'total': total,
    'avg_rating': avg_all,
    'most_popular': most_installs[0],
    'most_recent': most_recent[0]
})

result = {'status': 'ok', 'findings': findings}
print(json.dumps(result))
" "$reg_py" 2>/dev/null)"

  if [[ -n "$result" ]]; then
    _MKT_REGISTRY_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin).get('status','ok'))")"
    _MKT_REGISTRY_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin).get('findings',[])))")"
  fi
}

# ---------------------------------------------------------------------------
# Scanner: Installed vs Registry
# ---------------------------------------------------------------------------
_mkt_scan_installed() {
  local root; root="$(_mkt_project_root)"
  local root_py; root_py="$(_mkt_native_path "$root")"
  local reg
  reg="$(_mkt_ensure_registry)"
  local reg_py; reg_py="$(_mkt_native_path "$reg")"

  local result
  result="$(python3 -c "
import json, sys, os

registry_path = sys.argv[1]
project_root = sys.argv[2]

with open(registry_path, 'r', encoding='utf-8') as f:
    registry = json.load(f)

plugins_dir = os.path.join(project_root, 'plugins')
installed = set()
findings = []
status = 'ok'

if os.path.isdir(plugins_dir):
    for d in os.listdir(plugins_dir):
        if os.path.isdir(os.path.join(plugins_dir, d)):
            installed.add(d)

registry_plugins = set(registry.get('plugins', {}).keys())

# Custom (installed but not in registry)
custom = installed - registry_plugins
for c in sorted(custom):
    findings.append({
        'type': 'custom_plugin',
        'detail': f'Plugin \"{c}\" is installed locally but not in registry (custom)',
        'severity': 'info',
        'plugin': c
    })

# Available (in registry but not installed)
available = registry_plugins - installed
for a in sorted(available):
    findings.append({
        'type': 'available_plugin',
        'detail': f'Plugin \"{a}\" is in registry but not installed',
        'severity': 'info',
        'plugin': a
    })

# Outdated (installed version < registry version)
for name in sorted(installed & registry_plugins):
    local_meta = os.path.join(plugins_dir, name, 'plugin.json')
    if os.path.isfile(local_meta):
        try:
            with open(local_meta, 'r', encoding='utf-8') as f:
                local_plugin = json.load(f)
            local_ver = local_plugin.get('version', '0.0.0')
            reg_ver = registry['plugins'][name].get('version', '0.0.0')
            if local_ver != reg_ver:
                findings.append({
                    'type': 'outdated_plugin',
                    'detail': f'Plugin \"{name}\" installed v{local_ver}, registry has v{reg_ver}',
                    'severity': 'warning',
                    'plugin': name,
                    'local_version': local_ver,
                    'registry_version': reg_ver
                })
                status = 'warning'
        except Exception:
            pass

result = {'status': status, 'findings': findings}
print(json.dumps(result))
" "$reg_py" "$root_py" 2>/dev/null)"

  if [[ -n "$result" ]]; then
    _MKT_INSTALLED_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin).get('status','ok'))")"
    _MKT_INSTALLED_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin).get('findings',[])))")"
  fi
}

# ---------------------------------------------------------------------------
# Scanner: Quality
# ---------------------------------------------------------------------------
_mkt_scan_quality() {
  local reg
  reg="$(_mkt_ensure_registry)"
  local reg_py; reg_py="$(_mkt_native_path "$reg")"

  local result
  result="$(python3 -c "
import json, sys, os

registry_path = sys.argv[1]

with open(registry_path, 'r', encoding='utf-8') as f:
    registry = json.load(f)

plugins = registry.get('plugins', {})
findings = []
status = 'ok'

for name, p in sorted(plugins.items()):
    source = p.get('source_path', '')
    issues = []

    # Check has README
    if source and os.path.isdir(source):
        has_readme = any(f.lower().startswith('readme') for f in os.listdir(source))
        if not has_readme:
            issues.append('no README')

        # Check has tests
        has_tests = os.path.isdir(os.path.join(source, 'tests')) or \
                    any('test' in f.lower() for f in os.listdir(source))
        if not has_tests:
            issues.append('no tests')
    else:
        issues.append('source_path not accessible')

    # Check version > 0.x
    ver = p.get('version', '0.0.0')
    if ver.startswith('0.'):
        issues.append(f'pre-release version ({ver})')

    # Check has description
    if not p.get('description'):
        issues.append('no description')

    if issues:
        severity = 'warning' if len(issues) >= 2 else 'info'
        if severity == 'warning':
            status = 'warning'
        findings.append({
            'type': 'quality_issue',
            'detail': f'Plugin \"{name}\": {', '.join(issues)}',
            'severity': severity,
            'plugin': name,
            'issues': issues
        })

result = {'status': status, 'findings': findings}
print(json.dumps(result))
" "$reg_py" 2>/dev/null)"

  if [[ -n "$result" ]]; then
    _MKT_QUALITY_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin).get('status','ok'))")"
    _MKT_QUALITY_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin).get('findings',[])))")"
  fi
}

# ---------------------------------------------------------------------------
# Scanner: Adoption
# ---------------------------------------------------------------------------
_mkt_scan_adoption() {
  local reg
  reg="$(_mkt_ensure_registry)"
  local reg_py; reg_py="$(_mkt_native_path "$reg")"

  local result
  result="$(python3 -c "
import json, sys

registry_path = sys.argv[1]
min_quality = float(sys.argv[2]) if len(sys.argv) > 2 else 3.0

with open(registry_path, 'r', encoding='utf-8') as f:
    registry = json.load(f)

plugins = registry.get('plugins', {})
findings = []
status = 'ok'

total_installs = 0
rating_dist = {1: 0, 2: 0, 3: 0, 4: 0, 5: 0}

for name, p in plugins.items():
    total_installs += p.get('install_count', 0)
    for r in p.get('ratings', []):
        if r in rating_dist:
            rating_dist[r] += 1

    # Flag low-rated plugins
    avg = p.get('avg_rating', 0)
    num_ratings = len(p.get('ratings', []))
    if avg > 0 and avg < min_quality and num_ratings >= 2:
        findings.append({
            'type': 'low_rated',
            'detail': f'Plugin \"{name}\" has low rating: {avg:.1f}/5 ({num_ratings} ratings)',
            'severity': 'warning',
            'plugin': name,
            'avg_rating': avg
        })
        status = 'warning'

# Summary finding
dist_str = ', '.join(f'{k}star={v}' for k, v in sorted(rating_dist.items()))
findings.insert(0, {
    'type': 'adoption_stats',
    'detail': f'Adoption: {total_installs} total installs, rating distribution: {dist_str}',
    'severity': 'info',
    'total_installs': total_installs,
    'rating_distribution': rating_dist
})

result = {'status': status, 'findings': findings}
print(json.dumps(result))
" "$reg_py" "$(_mkt_config_value "marketplace.min_quality_score" "3.0")" 2>/dev/null)"

  if [[ -n "$result" ]]; then
    _MKT_ADOPTION_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin).get('status','ok'))")"
    _MKT_ADOPTION_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin).get('findings',[])))")"
  fi
}

# ---------------------------------------------------------------------------
# Report generation
# ---------------------------------------------------------------------------
mkt_generate_report() {
  local root; root="$(_mkt_project_root)"
  local out_dir="$root/logs/agents"
  mkdir -p "$out_dir"

  local ts; ts="$(_mkt_timestamp_id)"
  local report_file="$out_dir/marketplace-report-$ts.json"
  local overall; overall="$(_mkt_worst_status "$_MKT_REGISTRY_STATUS" "$_MKT_INSTALLED_STATUS" "$_MKT_QUALITY_STATUS" "$_MKT_ADOPTION_STATUS")"

  python3 -c "
import json, sys
from datetime import datetime, timezone

report = {
    'type': 'marketplace_report',
    'generated_at': datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ'),
    'overall_status': sys.argv[1],
    'scanners': {
        'registry': {
            'status': sys.argv[2],
            'findings': json.loads(sys.argv[3])
        },
        'installed': {
            'status': sys.argv[4],
            'findings': json.loads(sys.argv[5])
        },
        'quality': {
            'status': sys.argv[6],
            'findings': json.loads(sys.argv[7])
        },
        'adoption': {
            'status': sys.argv[8],
            'findings': json.loads(sys.argv[9])
        }
    }
}

with open(sys.argv[10], 'w', encoding='utf-8') as f:
    json.dump(report, f, indent=2)

print(sys.argv[10])
" "$overall" \
  "$_MKT_REGISTRY_STATUS" "$_MKT_REGISTRY_FINDINGS" \
  "$_MKT_INSTALLED_STATUS" "$_MKT_INSTALLED_FINDINGS" \
  "$_MKT_QUALITY_STATUS" "$_MKT_QUALITY_FINDINGS" \
  "$_MKT_ADOPTION_STATUS" "$_MKT_ADOPTION_FINDINGS" \
  "$report_file"
}

mkt_generate_catalog() {
  local reg
  reg="$(_mkt_ensure_registry)"
  local reg_py; reg_py="$(_mkt_native_path "$reg")"
  local root; root="$(_mkt_project_root)"
  local out_dir="$root/logs/agents"
  mkdir -p "$out_dir"

  local ts; ts="$(_mkt_timestamp_id)"
  local catalog_file="$out_dir/marketplace-catalog-$ts.md"

  python3 -c "
import json, sys
from datetime import datetime, timezone

registry_path = sys.argv[1]
output_file = sys.argv[2]

with open(registry_path, 'r', encoding='utf-8') as f:
    registry = json.load(f)

plugins = registry.get('plugins', {})
now = datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')

lines = [
    '# Marketplace Catalog',
    f'Generated: {now}',
    f'Total plugins: {len(plugins)}',
    '',
    '| Name | Version | Author | Rating | Installs | Tags |',
    '|------|---------|--------|--------|----------|------|'
]

for name, p in sorted(plugins.items()):
    avg = p.get('avg_rating', 0)
    rating_str = f'{avg:.1f}' if avg > 0 else 'n/a'
    tags = ', '.join(p.get('tags', [])) or '-'
    lines.append(f'| {name} | {p.get(\"version\",\"?\")} | {p.get(\"author\",\"?\")} | {rating_str} | {p.get(\"install_count\",0)} | {tags} |')

lines.append('')

with open(output_file, 'w', encoding='utf-8') as f:
    f.write('\n'.join(lines))

print(output_file)
" "$reg_py" "$catalog_file"
}

# ---------------------------------------------------------------------------
# Card creation (War Room integration)
# ---------------------------------------------------------------------------
_mkt_create_card() {
  local title="$1"
  local body="${2:-}"
  local root; root="$(_mkt_project_root)"
  local cards_dir="$root/logs/warroom/cards"
  mkdir -p "$cards_dir"

  # Dedup: skip if card with same title already exists
  if command -v python3 &>/dev/null; then
    local exists
    exists="$(python3 -c "
import os, json, sys
cards_dir = sys.argv[1]
title = sys.argv[2]
if os.path.isdir(cards_dir):
    for f in os.listdir(cards_dir):
        if f.endswith('.json'):
            try:
                with open(os.path.join(cards_dir, f)) as fh:
                    c = json.load(fh)
                if c.get('title') == title and c.get('status') not in ('archived', 'done'):
                    print('yes')
                    sys.exit(0)
            except: pass
print('no')
" "$cards_dir" "$title" 2>/dev/null)"
    [[ "$exists" == "yes" ]] && return 0
  fi

  local card_id="WR-MKT-$(_mkt_timestamp_id)-$$"
  cat > "$cards_dir/$card_id.json" <<JEOF
{
  "id": "$card_id",
  "title": "$title",
  "body": $(python3 -c "import json; print(json.dumps('''$body'''))" 2>/dev/null || echo '""'),
  "status": "incoming",
  "priority": "medium",
  "tags": ["marketplace"],
  "created_at": "$(_mkt_now_iso)",
  "source": "marketplace-scanner"
}
JEOF
}

# ---------------------------------------------------------------------------
# Main: mkt_scan_all [--dry-run]
# ---------------------------------------------------------------------------
mkt_scan_all() {
  local dry_run=false
  for arg in "$@"; do
    [[ "$arg" == "--dry-run" ]] && dry_run=true
  done

  echo "=== Marketplace Scanner ==="
  echo ""

  echo "[1/4] Registry scan..."
  _mkt_scan_registry
  echo "  Status: $_MKT_REGISTRY_STATUS"

  echo "[2/4] Installed scan..."
  _mkt_scan_installed
  echo "  Status: $_MKT_INSTALLED_STATUS"

  echo "[3/4] Quality scan..."
  _mkt_scan_quality
  echo "  Status: $_MKT_QUALITY_STATUS"

  echo "[4/4] Adoption scan..."
  _mkt_scan_adoption
  echo "  Status: $_MKT_ADOPTION_STATUS"

  local overall; overall="$(_mkt_worst_status "$_MKT_REGISTRY_STATUS" "$_MKT_INSTALLED_STATUS" "$_MKT_QUALITY_STATUS" "$_MKT_ADOPTION_STATUS")"
  echo ""
  echo "Overall: $overall"

  if [[ "$dry_run" == "true" ]]; then
    echo "(dry-run: skipping report write and card creation)"
    return 0
  fi

  # Write report
  local report_file
  report_file="$(mkt_generate_report)"
  echo "Report: $report_file"

  # Create War Room cards for warnings/critical
  if [[ "$overall" != "ok" ]]; then
    _mkt_create_card "[MKT] Marketplace health: $overall" "Marketplace scanners detected issues. See report: $report_file"
  fi
}
