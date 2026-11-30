#!/usr/bin/env bash
# kilo-documentation.sh -- Black Hawk Kilo documentation automation scanner library.
#
# Source this file (do NOT execute directly):
#   source "$DIDIO_HOME/lib/kilo-documentation.sh"
#
# Scanners:
#   _kilo_scan_freshness     Doc freshness: compare doc mtimes with source
#   _kilo_scan_apidoc        API doc: exported functions + command inventory
#   _kilo_scan_changelog     Changelog: group git/pipeline history by feature
#   _kilo_scan_doccov        Doc coverage: PRDs, diagrams, README mentions
#
# Main entry:
#   kilo_scan_all [--dry-run]        Run all scanners, write report, create cards
#   kilo_generate_changelog          Generate human-readable changelog
#   kilo_generate_api_reference      Generate human-readable API reference

# -- Resolve lib dir for didio_filelock --
_KILO_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export PYTHONPATH="${_KILO_LIB_DIR}${PYTHONPATH:+:$PYTHONPATH}"

_kilo_project_root() {
  if [[ -n "${DIDIO_PROJECT_ROOT:-}" ]]; then echo "$DIDIO_PROJECT_ROOT"
  elif [[ -n "${PROJECT_ROOT:-}" ]]; then echo "$PROJECT_ROOT"
  else echo "$PWD"; fi
}

_kilo_native_path() {
  if command -v cygpath &>/dev/null; then cygpath -m "$1"; else echo "$1"; fi
}

# Scanner result variables
_KILO_FRESHNESS_STATUS="ok";   _KILO_FRESHNESS_FINDINGS="[]"
_KILO_APIDOC_STATUS="ok";      _KILO_APIDOC_FINDINGS="[]"
_KILO_CHANGELOG_STATUS="ok";   _KILO_CHANGELOG_FINDINGS="[]"
_KILO_DOCCOV_STATUS="ok";      _KILO_DOCCOV_FINDINGS="[]"

_kilo_now_iso() { date -u +"%Y-%m-%dT%H:%M:%SZ"; }
_kilo_timestamp_id() { date -u +"%Y%m%d-%H%M%S"; }

_kilo_worst_status() {
  local worst="ok"
  for s in "$@"; do
    case "$s" in
      critical) echo "critical"; return 0 ;;
      warning)  worst="warning" ;;
    esac
  done
  echo "$worst"
}

# ---------------------------------------------------------------------------
# Thresholds
# ---------------------------------------------------------------------------
_KILO_FRESHNESS_THRESHOLD_DAYS=14
_KILO_CHANGELOG_MAX_ENTRIES=100

# ---------------------------------------------------------------------------
# Scanner: Doc Freshness
# ---------------------------------------------------------------------------
_kilo_scan_freshness() {
  local root; root="$(_kilo_project_root)"
  local root_py; root_py="$(_kilo_native_path "$root")"

  local result
  result="$(python3 -c "
import json, sys, os, glob, re

root = sys.argv[1]
threshold_days = int(sys.argv[2])
findings = []

prd_dir = os.path.join(root, 'docs', 'prd')
lib_dir = os.path.join(root, 'lib')
bin_dir = os.path.join(root, 'bin')

if not os.path.isdir(prd_dir):
    print(json.dumps({'status': 'ok', 'findings': []}))
    sys.exit(0)

import time
now = time.time()
threshold_secs = threshold_days * 86400

stale_count = 0
for prd_file in sorted(glob.glob(os.path.join(prd_dir, 'F*.md'))):
    basename = os.path.basename(prd_file)
    # Extract feature number: F78-something.md -> F78
    match = re.match(r'(F\d+)', basename)
    if not match:
        continue
    feature = match.group(1)
    prd_mtime = os.path.getmtime(prd_file)

    # Find corresponding source files
    source_files = []
    if os.path.isdir(lib_dir):
        for lf in glob.glob(os.path.join(lib_dir, '*.sh')):
            try:
                with open(lf, 'r', errors='replace') as fh:
                    content = fh.read(2000)
                if feature.lower() in content.lower() or feature in content:
                    source_files.append(lf)
            except Exception:
                pass

    if os.path.isdir(bin_dir):
        for bf in glob.glob(os.path.join(bin_dir, '*')):
            if os.path.isfile(bf):
                try:
                    with open(bf, 'r', errors='replace') as fh:
                        content = fh.read(2000)
                    if feature.lower() in content.lower() or feature in content:
                        source_files.append(bf)
                except Exception:
                    pass

    # Check if any source file is newer than the PRD
    for sf in source_files:
        sf_mtime = os.path.getmtime(sf)
        if sf_mtime > prd_mtime:
            age_days = int((now - prd_mtime) / 86400)
            findings.append({
                'type': 'stale_doc',
                'detail': f'PRD {basename} is older than source {os.path.relpath(sf, root)} (doc age: {age_days}d)',
                'severity': 'warning' if age_days > threshold_days else 'info',
                'feature': feature,
                'doc_file': os.path.relpath(prd_file, root),
                'source_file': os.path.relpath(sf, root),
                'age_days': age_days
            })
            stale_count += 1
            break  # One finding per PRD is enough

# Check README.md staleness
readme_path = os.path.join(root, 'README.md')
if os.path.isfile(readme_path):
    readme_mtime = os.path.getmtime(readme_path)
    readme_age = int((now - readme_mtime) / 86400)
    if readme_age > threshold_days:
        findings.append({
            'type': 'stale_readme',
            'detail': f'README.md not updated in {readme_age} days (threshold: {threshold_days}d)',
            'severity': 'warning',
            'age_days': readme_age
        })

worst = 'ok'
for f in findings:
    if f.get('severity') == 'critical': worst = 'critical'; break
    elif f.get('severity') == 'warning': worst = 'warning'
print(json.dumps({'status': worst, 'findings': findings}))
" "$root_py" "$_KILO_FRESHNESS_THRESHOLD_DAYS" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _KILO_FRESHNESS_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _KILO_FRESHNESS_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Scanner: API Doc Generation
# ---------------------------------------------------------------------------
_kilo_scan_apidoc() {
  local root; root="$(_kilo_project_root)"
  local root_py; root_py="$(_kilo_native_path "$root")"

  local result
  result="$(python3 -c "
import json, sys, os, glob, re

root = sys.argv[1]
findings = []

lib_dir = os.path.join(root, 'lib')
bin_path = os.path.join(root, 'bin', 'didio')

exported_functions = []
undocumented = []

# Scan lib/*.sh for exported functions (non-underscore-prefixed)
if os.path.isdir(lib_dir):
    for sh_file in sorted(glob.glob(os.path.join(lib_dir, '*.sh'))):
        try:
            with open(sh_file, 'r', errors='replace') as fh:
                lines = fh.readlines()
        except Exception:
            continue

        for i, line in enumerate(lines):
            # Match function definitions: funcname() { or function funcname {
            m = re.match(r'^(\w[\w_]*)(?:\s*)\(\)\s*\{', line.strip())
            if not m:
                m = re.match(r'^function\s+(\w[\w_]*)\s*[\({]', line.strip())
            if m:
                fname = m.group(1)
                # Skip private functions (underscore-prefixed)
                if fname.startswith('_'):
                    continue
                # Check if there's a documentation comment above
                has_doc = False
                if i > 0:
                    prev = lines[i-1].strip()
                    if prev.startswith('#'):
                        has_doc = True
                exported_functions.append({
                    'name': fname,
                    'file': os.path.relpath(sh_file, root),
                    'line': i + 1,
                    'documented': has_doc
                })
                if not has_doc:
                    undocumented.append(fname)

# Scan bin/didio for registered commands
commands = []
if os.path.isfile(bin_path):
    try:
        with open(bin_path, 'r', errors='replace') as fh:
            content = fh.read()
        # Find case patterns in the main dispatch
        for m in re.finditer(r'^\s+(\w[\w|-]*)\)', content, re.MULTILINE):
            cmd = m.group(1)
            if cmd not in ('help', '--help', '-h', 'version', 'menu', '\"\"', '*'):
                commands.append(cmd)
    except Exception:
        pass

# Summary finding
findings.append({
    'type': 'api_inventory',
    'detail': f'{len(exported_functions)} exported functions, {len(commands)} CLI commands, {len(undocumented)} undocumented',
    'severity': 'info',
    'exported_functions': len(exported_functions),
    'cli_commands': len(commands),
    'undocumented_count': len(undocumented),
    'functions': exported_functions[:50],
    'commands': commands[:50]
})

if undocumented:
    findings.append({
        'type': 'undocumented_functions',
        'detail': f'{len(undocumented)} exported function(s) lack doc comments: {', '.join(undocumented[:10])}',
        'severity': 'warning',
        'functions': undocumented
    })

worst = 'ok'
for f in findings:
    if f.get('severity') == 'critical': worst = 'critical'; break
    elif f.get('severity') == 'warning': worst = 'warning'
print(json.dumps({'status': worst, 'findings': findings}))
" "$root_py" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _KILO_APIDOC_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _KILO_APIDOC_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Scanner: Changelog Generation
# ---------------------------------------------------------------------------
_kilo_scan_changelog() {
  local root; root="$(_kilo_project_root)"
  local root_py; root_py="$(_kilo_native_path "$root")"
  local state_dir="$root/logs/agents"
  local state_dir_py; state_dir_py="$(_kilo_native_path "$state_dir")"

  local result
  result="$(python3 -c "
import json, sys, os, glob, re, subprocess

root = sys.argv[1]
state_dir = sys.argv[2]
max_entries = int(sys.argv[3])
findings = []

changelog_entries = []

# Method 1: Scan pipeline state files for feature info
if os.path.isdir(state_dir):
    for f in sorted(glob.glob(os.path.join(state_dir, 'pipeline-*.state.json'))):
        try:
            with open(f, 'r') as fh:
                d = json.load(fh)
        except Exception:
            continue

        feature = d.get('feature', '')
        status = d.get('status', '')
        updated_at = d.get('updated_at', '')
        brief = d.get('brief', '')
        exit_code = d.get('exit_code')

        if feature and status == 'done' and (exit_code is None or exit_code == 0):
            changelog_entries.append({
                'feature': feature,
                'description': brief or f'Feature {feature}',
                'date': updated_at,
                'status': 'delivered',
                'source': 'pipeline'
            })

# Method 2: Try git log for additional info
try:
    result = subprocess.run(
        ['git', 'log', '--oneline', '-50', '--format=%H|%s|%ai'],
        capture_output=True, text=True, cwd=root, timeout=10
    )
    if result.returncode == 0:
        seen_features = {e['feature'] for e in changelog_entries}
        for line in result.stdout.strip().split('\n'):
            if not line:
                continue
            parts = line.split('|', 2)
            if len(parts) < 3:
                continue
            commit_hash, subject, date = parts
            # Extract feature number from commit message
            m = re.search(r'\b(F\d+)\b', subject)
            if m:
                feat = m.group(1)
                if feat not in seen_features:
                    changelog_entries.append({
                        'feature': feat,
                        'description': subject.strip(),
                        'date': date.strip(),
                        'status': 'committed',
                        'source': 'git'
                    })
                    seen_features.add(feat)
except Exception:
    pass

# Sort by feature number descending
def feat_num(e):
    m = re.match(r'F(\d+)', e.get('feature', 'F0'))
    return int(m.group(1)) if m else 0
changelog_entries.sort(key=feat_num, reverse=True)
changelog_entries = changelog_entries[:max_entries]

findings.append({
    'type': 'changelog_entries',
    'detail': f'{len(changelog_entries)} changelog entries generated',
    'severity': 'info',
    'entries': changelog_entries
})

worst = 'ok'
for f in findings:
    if f.get('severity') == 'critical': worst = 'critical'; break
    elif f.get('severity') == 'warning': worst = 'warning'
print(json.dumps({'status': worst, 'findings': findings}))
" "$root_py" "$state_dir_py" "$_KILO_CHANGELOG_MAX_ENTRIES" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _KILO_CHANGELOG_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _KILO_CHANGELOG_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Scanner: Doc Coverage
# ---------------------------------------------------------------------------
_kilo_scan_doccov() {
  local root; root="$(_kilo_project_root)"
  local root_py; root_py="$(_kilo_native_path "$root")"

  local result
  result="$(python3 -c "
import json, sys, os, glob, re

root = sys.argv[1]
findings = []

prd_dir = os.path.join(root, 'docs', 'prd')
diagrams_dir = os.path.join(root, 'docs', 'diagrams')
readme_path = os.path.join(root, 'README.md')

# Read README content for mention checking
readme_content = ''
if os.path.isfile(readme_path):
    try:
        with open(readme_path, 'r', errors='replace') as fh:
            readme_content = fh.read()
    except Exception:
        pass

# Collect all known features from various sources
known_features = set()

# From PRDs
if os.path.isdir(prd_dir):
    for f in glob.glob(os.path.join(prd_dir, 'F*.md')):
        m = re.match(r'(F\d+)', os.path.basename(f))
        if m:
            known_features.add(m.group(1))

# From diagrams
if os.path.isdir(diagrams_dir):
    for f in glob.glob(os.path.join(diagrams_dir, 'F*-*.mmd')):
        m = re.match(r'(F\d+)', os.path.basename(f))
        if m:
            known_features.add(m.group(1))

# From pipeline states
state_dir = os.path.join(root, 'logs', 'agents')
if os.path.isdir(state_dir):
    for f in glob.glob(os.path.join(state_dir, 'pipeline-F*.state.json')):
        m = re.search(r'(F\d+)', os.path.basename(f))
        if m:
            known_features.add(m.group(1))

# From test files
test_dir = os.path.join(root, 'tests')
if os.path.isdir(test_dir):
    for f in glob.glob(os.path.join(test_dir, 'F*-*.sh')):
        m = re.match(r'(F\d+)', os.path.basename(f))
        if m:
            known_features.add(m.group(1))

if not known_features:
    print(json.dumps({'status': 'ok', 'findings': []}))
    sys.exit(0)

# Check coverage per feature
total = 0
covered = 0
missing_docs = []

for feature in sorted(known_features, key=lambda x: int(re.search(r'\d+', x).group())):
    fnum = int(re.search(r'\d+', feature).group())
    # Only check features F25+ (earlier ones predate the convention)
    if fnum < 25:
        continue
    total += 1

    has_prd = any(os.path.isfile(os.path.join(prd_dir, f'{feature}{suffix}'))
                  for suffix in ['.md', '-*.md']
                  ) if os.path.isdir(prd_dir) else False
    # More flexible PRD check
    if not has_prd and os.path.isdir(prd_dir):
        has_prd = len(glob.glob(os.path.join(prd_dir, f'{feature}*.md'))) > 0

    has_arch = len(glob.glob(os.path.join(diagrams_dir, f'{feature}-architecture.mmd'))) > 0 if os.path.isdir(diagrams_dir) else False
    has_journey = len(glob.glob(os.path.join(diagrams_dir, f'{feature}-journey.mmd'))) > 0 if os.path.isdir(diagrams_dir) else False
    has_readme = feature in readme_content

    checks = [has_prd, has_arch, has_journey, has_readme]
    if all(checks):
        covered += 1
    else:
        missing = []
        if not has_prd: missing.append('PRD')
        if not has_arch: missing.append('architecture diagram')
        if not has_journey: missing.append('journey diagram')
        if not has_readme: missing.append('README mention')
        missing_docs.append({
            'feature': feature,
            'missing': missing
        })

coverage_pct = (covered / total * 100) if total > 0 else 100

findings.append({
    'type': 'doc_coverage_summary',
    'detail': f'Doc coverage: {covered}/{total} features fully documented ({coverage_pct:.0f}%)',
    'severity': 'warning' if coverage_pct < 80 else 'info',
    'metrics': {
        'total_features': total,
        'fully_documented': covered,
        'coverage_pct': round(coverage_pct, 1)
    }
})

# Report features missing diagrams specifically
missing_diagrams = [m for m in missing_docs if 'architecture diagram' in m['missing'] or 'journey diagram' in m['missing']]
if missing_diagrams:
    findings.append({
        'type': 'missing_diagrams',
        'detail': f'{len(missing_diagrams)} feature(s) missing diagrams: {', '.join(m[\"feature\"] for m in missing_diagrams[:10])}',
        'severity': 'warning',
        'features': missing_diagrams[:20]
    })

# Report features missing PRDs
missing_prds = [m for m in missing_docs if 'PRD' in m['missing']]
if missing_prds:
    findings.append({
        'type': 'missing_prds',
        'detail': f'{len(missing_prds)} feature(s) missing PRDs',
        'severity': 'warning',
        'features': [m['feature'] for m in missing_prds[:20]]
    })

worst = 'ok'
for f in findings:
    if f.get('severity') == 'critical': worst = 'critical'; break
    elif f.get('severity') == 'warning': worst = 'warning'
print(json.dumps({'status': worst, 'findings': findings}))
" "$root_py" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _KILO_DOCCOV_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _KILO_DOCCOV_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Report writer
# ---------------------------------------------------------------------------
_kilo_write_report() {
  local root; root="$(_kilo_project_root)"
  local report_dir="$root/logs/agents"
  local report_dir_py; report_dir_py="$(_kilo_native_path "$report_dir")"
  local ts; ts="$(_kilo_timestamp_id)"
  local report_file="$report_dir/kilo-report-${ts}.json"
  local report_file_py; report_file_py="$(_kilo_native_path "$report_file")"
  local overall="$1"

  mkdir -p "$report_dir"

  python3 -c "
import json, sys, glob, os
from datetime import datetime, timezone

report_file = sys.argv[1]; report_dir = sys.argv[2]; overall = sys.argv[3]
freshness_s = sys.argv[4]; freshness_f = sys.argv[5]
apidoc_s = sys.argv[6]; apidoc_f = sys.argv[7]
changelog_s = sys.argv[8]; changelog_f = sys.argv[9]
doccov_s = sys.argv[10]; doccov_f = sys.argv[11]

now = datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')
all_f = json.loads(freshness_f) + json.loads(apidoc_f) + json.loads(changelog_f) + json.loads(doccov_f)

report = {
    'agent': 'kilo',
    'report_id': 'KL-' + os.path.basename(report_file).replace('kilo-report-','').replace('.json',''),
    'timestamp': now,
    'scanners': {
        'doc_freshness': {'status': freshness_s, 'findings': json.loads(freshness_f)},
        'api_doc': {'status': apidoc_s, 'findings': json.loads(apidoc_f)},
        'changelog': {'status': changelog_s, 'findings': json.loads(changelog_f)},
        'doc_coverage': {'status': doccov_s, 'findings': json.loads(doccov_f)}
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

reports = sorted(glob.glob(os.path.join(report_dir, 'kilo-report-*.json')))
while len(reports) > 50: os.remove(reports.pop(0))

print(report_file)
" "$report_file_py" "$report_dir_py" "$overall" \
  "$_KILO_FRESHNESS_STATUS" "$_KILO_FRESHNESS_FINDINGS" \
  "$_KILO_APIDOC_STATUS" "$_KILO_APIDOC_FINDINGS" \
  "$_KILO_CHANGELOG_STATUS" "$_KILO_CHANGELOG_FINDINGS" \
  "$_KILO_DOCCOV_STATUS" "$_KILO_DOCCOV_FINDINGS"
}

# ---------------------------------------------------------------------------
# Card creator
# ---------------------------------------------------------------------------
_kilo_create_cards() {
  local root; root="$(_kilo_project_root)"
  local cards_dir="$root/logs/warroom/cards"
  local cards_dir_py; cards_dir_py="$(_kilo_native_path "$cards_dir")"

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
    title = f'[Kilo] {ft.replace(\"_\",\" \").title()}'
    if title in existing_titles: continue
    worst_sev = 'critical' if any(f.get('severity')=='critical' for f in findings) else 'warning'
    priority = 'high' if worst_sev == 'critical' else 'medium'
    lines = [f'Kilo documentation scanner detected {len(findings)} finding(s):','']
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
        'tags': ['kilo','documentation',ft], 'source_agent': 'blackhawk-kilo',
        'source_feature': None
    }
    atomic_write_json(filepath, card)
    created.append(card_id)

if created: print(f'[kilo] Created {len(created)} War Room card(s): {\" \".join(created)}')
else: print('[kilo] No new cards created')
" "$cards_dir_py" \
  "$_KILO_FRESHNESS_FINDINGS" "$_KILO_APIDOC_FINDINGS" \
  "$_KILO_CHANGELOG_FINDINGS" "$_KILO_DOCCOV_FINDINGS"
}

# ---------------------------------------------------------------------------
# Human-readable changelog generator
# ---------------------------------------------------------------------------
kilo_generate_changelog() {
  local root; root="$(_kilo_project_root)"

  _kilo_scan_changelog

  python3 -c "
import json, sys

findings = json.loads(sys.argv[1])

print('=' * 60)
print('  CHANGELOG')
print('=' * 60)
print()

for f in findings:
    if f.get('type') == 'changelog_entries':
        entries = f.get('entries', [])
        if entries:
            for e in entries:
                feat = e.get('feature', '?')
                desc = e.get('description', '')
                date = e.get('date', '')[:10]
                status = e.get('status', '')
                print(f'  [{feat}] {desc}')
                if date:
                    print(f'         Date: {date}  Status: {status}')
                print()
        else:
            print('  No changelog entries found.')
            print()

print('=' * 60)
" "$_KILO_CHANGELOG_FINDINGS"
}

# ---------------------------------------------------------------------------
# Human-readable API reference generator
# ---------------------------------------------------------------------------
kilo_generate_api_reference() {
  local root; root="$(_kilo_project_root)"

  _kilo_scan_apidoc

  python3 -c "
import json, sys

findings = json.loads(sys.argv[1])

print('=' * 60)
print('  API REFERENCE')
print('=' * 60)
print()

for f in findings:
    if f.get('type') == 'api_inventory':
        funcs = f.get('functions', [])
        cmds = f.get('commands', [])
        print(f'Exported Functions: {f.get(\"exported_functions\", 0)}')
        print(f'CLI Commands: {f.get(\"cli_commands\", 0)}')
        print(f'Undocumented: {f.get(\"undocumented_count\", 0)}')
        print()
        if funcs:
            print('Functions:')
            for fn in funcs:
                doc_mark = '[doc]' if fn.get('documented') else '[NO DOC]'
                print(f'  {fn.get(\"name\",\"?\")} ({fn.get(\"file\",\"?\")}:{fn.get(\"line\",0)}) {doc_mark}')
            print()
        if cmds:
            print('CLI Commands:')
            for cmd in cmds:
                print(f'  didio {cmd}')
            print()

print('=' * 60)
" "$_KILO_APIDOC_FINDINGS"
}

# ---------------------------------------------------------------------------
# Main entry point
# ---------------------------------------------------------------------------
kilo_scan_all() {
  local dry_run=0
  [[ "${1:-}" == "--dry-run" || "${1:-}" == "1" ]] && dry_run=1

  _kilo_scan_freshness
  _kilo_scan_apidoc
  _kilo_scan_changelog
  _kilo_scan_doccov

  local overall
  overall="$(_kilo_worst_status "$_KILO_FRESHNESS_STATUS" "$_KILO_APIDOC_STATUS" "$_KILO_CHANGELOG_STATUS" "$_KILO_DOCCOV_STATUS")"

  local report_file
  report_file="$(_kilo_write_report "$overall")"

  if [[ $dry_run -eq 0 ]]; then
    _kilo_create_cards
  fi

  local mode="Scan"
  [[ $dry_run -eq 1 ]] && mode="DRY RUN"
  echo "[kilo] ${mode} complete: freshness=${_KILO_FRESHNESS_STATUS} apidoc=${_KILO_APIDOC_STATUS} changelog=${_KILO_CHANGELOG_STATUS} doccov=${_KILO_DOCCOV_STATUS} overall=${overall}"
  if [[ -n "${report_file:-}" ]]; then
    echo "[kilo] Report: ${report_file}"
  fi
}
