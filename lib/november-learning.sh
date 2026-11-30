#!/usr/bin/env bash
# november-learning.sh -- Cross-project learning intelligence library.
#
# Source this file (do NOT execute directly):
#   source "$DIDIO_HOME/lib/november-learning.sh"
#
# Scanners:
#   _november_scan_patterns       Recurring patterns across projects
#   _november_scan_effectiveness  Correlate learnings with pipeline outcomes
#   _november_scan_gaps           Learnings present elsewhere but missing here
#   _november_scan_seed           Generate seed data for a target project
#
# Main entry:
#   november_scan_all [--dry-run]   Run all scanners, write report

[[ -n "${_NOVEMBER_LEARNING_LOADED:-}" ]] && return 0
_NOVEMBER_LEARNING_LOADED=1

# -- Resolve lib dir --
_NOV_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export PYTHONPATH="${_NOV_LIB_DIR}${PYTHONPATH:+:$PYTHONPATH}"

_nov_project_root() {
  if [[ -n "${DIDIO_PROJECT_ROOT:-}" ]]; then echo "$DIDIO_PROJECT_ROOT"
  elif [[ -n "${PROJECT_ROOT:-}" ]]; then echo "$PROJECT_ROOT"
  else echo "$PWD"; fi
}

_nov_native_path() {
  if command -v cygpath &>/dev/null; then cygpath -m "$1"; else echo "$1"; fi
}

# Scanner result variables
_NOV_PATTERNS_STATUS="ok";       _NOV_PATTERNS_FINDINGS="[]"
_NOV_EFFECTIVENESS_STATUS="ok";  _NOV_EFFECTIVENESS_FINDINGS="[]"
_NOV_GAPS_STATUS="ok";           _NOV_GAPS_FINDINGS="[]"
_NOV_SEED_STATUS="ok";           _NOV_SEED_FINDINGS="[]"

_nov_now_iso() { date -u +"%Y-%m-%dT%H:%M:%SZ"; }
_nov_timestamp_id() { date -u +"%Y%m%d-%H%M%S"; }

_nov_worst_status() {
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
# Config helpers
# ---------------------------------------------------------------------------
_nov_read_config() {
  local root; root="$(_nov_project_root)"
  local config_file="$root/didio.config.json"
  local config_py; config_py="$(_nov_native_path "$config_file")"
  local key="$1" default="$2"

  if [[ ! -f "$config_file" ]]; then echo "$default"; return 0; fi

  python3 -c "
import json, sys
try:
    with open(sys.argv[1], 'r') as f: d = json.load(f)
    cl = d.get('cross_learning', {})
    print(cl.get(sys.argv[2], sys.argv[3]))
except: print(sys.argv[3])
" "$config_py" "$key" "$default" 2>/dev/null || echo "$default"
}

_nov_global_store_path() {
  local raw; raw="$(_nov_read_config "global_store_path" "$HOME/.didio/global-learnings")"
  # Expand ~ to HOME
  echo "${raw/#\~/$HOME}"
}

_nov_mesh_registry_path() {
  local root; root="$(_nov_project_root)"
  local config_file="$root/didio.config.json"
  local config_py; config_py="$(_nov_native_path "$config_file")"

  if [[ ! -f "$config_file" ]]; then echo "$HOME/.didio/mesh-registry.json"; return 0; fi

  local raw
  raw="$(python3 -c "
import json, sys
try:
    with open(sys.argv[1], 'r') as f: d = json.load(f)
    print(d.get('mesh',{}).get('registry_path','~/.didio/mesh-registry.json'))
except: print('~/.didio/mesh-registry.json')
" "$config_py" 2>/dev/null || echo "~/.didio/mesh-registry.json")"
  echo "${raw/#\~/$HOME}"
}

# ---------------------------------------------------------------------------
# Scanner: Cross-Project Patterns
# ---------------------------------------------------------------------------
_november_scan_patterns() {
  local root; root="$(_nov_project_root)"
  local root_py; root_py="$(_nov_native_path "$root")"
  local registry; registry="$(_nov_mesh_registry_path)"
  local registry_py; registry_py="$(_nov_native_path "$registry")"
  local min_projects; min_projects="$(_nov_read_config "min_projects_for_patterns" "2")"

  local result
  result="$(python3 -c "
import json, sys, os, re, glob
from collections import Counter

registry_path = sys.argv[1]
root = sys.argv[2]
min_projects = int(sys.argv[3])

findings = []

# Gather all project paths from mesh registry
project_paths = []
if os.path.isfile(registry_path):
    try:
        with open(registry_path, 'r') as f:
            reg = json.load(f)
        projects = reg if isinstance(reg, list) else reg.get('projects', [])
        for p in projects:
            path = p.get('path', p) if isinstance(p, dict) else str(p)
            if os.path.isdir(path):
                project_paths.append(path)
    except Exception:
        pass

# Always include current project
if root not in project_paths:
    project_paths.append(root)

# Collect learnings per project
# Key: normalized keyword phrase -> list of project names
keyword_projects = {}
keyword_lines = {}

for proj_path in project_paths:
    learnings_dir = os.path.join(proj_path, 'memory', 'agent-learnings')
    if not os.path.isdir(learnings_dir):
        continue
    proj_name = os.path.basename(proj_path)
    for md_file in glob.glob(os.path.join(learnings_dir, '*.md')):
        try:
            with open(md_file, 'r', errors='replace') as f:
                content = f.read()
        except Exception:
            continue
        # Extract bullet-point learnings
        for line in content.split('\n'):
            line = line.strip()
            if not line.startswith('- ') and not line.startswith('* '):
                continue
            text = line.lstrip('-* ').strip()
            if len(text) < 10:
                continue
            # Normalize: lowercase, strip punctuation, collapse whitespace
            norm = re.sub(r'[^a-z0-9 ]', '', text.lower())
            norm = re.sub(r'\s+', ' ', norm).strip()
            if len(norm) < 8:
                continue
            # Use first 60 chars as key for grouping similar learnings
            key = norm[:60]
            if key not in keyword_projects:
                keyword_projects[key] = set()
                keyword_lines[key] = text
            keyword_projects[key].add(proj_name)

# Find patterns appearing in min_projects or more projects
patterns_found = []
for key, projs in keyword_projects.items():
    if len(projs) >= min_projects:
        patterns_found.append({
            'pattern': keyword_lines[key],
            'projects': sorted(projs),
            'count': len(projs)
        })

patterns_found.sort(key=lambda x: x['count'], reverse=True)

if patterns_found:
    for p in patterns_found[:20]:
        findings.append({
            'type': 'recurring_pattern',
            'detail': f'Pattern in {p[\"count\"]} projects: {p[\"pattern\"]}',
            'severity': 'info',
            'projects': p['projects'],
            'pattern': p['pattern']
        })

worst = 'ok'
print(json.dumps({'status': worst, 'findings': findings}))
" "$registry_py" "$root_py" "$min_projects" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _NOV_PATTERNS_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _NOV_PATTERNS_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Scanner: Effectiveness Correlation
# ---------------------------------------------------------------------------
_november_scan_effectiveness() {
  local root; root="$(_nov_project_root)"
  local root_py; root_py="$(_nov_native_path "$root")"
  local state_dir="$root/logs/agents"
  local state_dir_py; state_dir_py="$(_nov_native_path "$state_dir")"
  local learnings_dir="$root/memory/agent-learnings"
  local learnings_dir_py; learnings_dir_py="$(_nov_native_path "$learnings_dir")"

  local result
  result="$(python3 -c "
import json, sys, os, re, glob

state_dir = sys.argv[1]
learnings_dir = sys.argv[2]
root = sys.argv[3]

findings = []

if not os.path.isdir(learnings_dir) or not os.path.isdir(state_dir):
    print(json.dumps({'status': 'ok', 'findings': []}))
    sys.exit(0)

# Parse learnings by feature number
feature_learnings = {}
for md_file in glob.glob(os.path.join(learnings_dir, '*.md')):
    try:
        with open(md_file, 'r', errors='replace') as f:
            content = f.read()
    except Exception:
        continue
    role = os.path.splitext(os.path.basename(md_file))[0]
    current_feature = None
    for line in content.split('\n'):
        m = re.match(r'^## (F(\d+))', line)
        if m:
            current_feature = int(m.group(2))
            if current_feature not in feature_learnings:
                feature_learnings[current_feature] = []
        elif current_feature is not None and line.strip().startswith(('- ', '* ')):
            feature_learnings[current_feature].append({
                'role': role,
                'text': line.strip().lstrip('-* ').strip()
            })

# Parse pipeline outcomes
feature_outcomes = {}
for f in glob.glob(os.path.join(state_dir, 'pipeline-*.state.json')):
    try:
        with open(f, 'r') as fh:
            d = json.load(fh)
    except Exception:
        continue
    feat = d.get('feature', '')
    m = re.match(r'F(\d+)', feat)
    if not m:
        continue
    fnum = int(m.group(1))
    status = d.get('status', '')
    exit_code = d.get('exit_code')
    success = (status == 'done' and (exit_code is None or exit_code == 0))
    feature_outcomes[fnum] = success

# Correlate: features that had learnings from prior features
# Check if features after learnings were added tend to succeed more
features_with_prior_learnings = []
features_without_prior_learnings = []

sorted_features = sorted(feature_outcomes.keys())
for fnum in sorted_features:
    has_prior = any(k < fnum for k in feature_learnings.keys())
    if has_prior:
        features_with_prior_learnings.append(feature_outcomes[fnum])
    else:
        features_without_prior_learnings.append(feature_outcomes[fnum])

if features_with_prior_learnings:
    with_rate = sum(features_with_prior_learnings) / len(features_with_prior_learnings) * 100
    without_rate = (sum(features_without_prior_learnings) / len(features_without_prior_learnings) * 100) if features_without_prior_learnings else 0

    findings.append({
        'type': 'effectiveness_correlation',
        'detail': f'Features with prior learnings: {with_rate:.0f}% success ({len(features_with_prior_learnings)} features). Without: {without_rate:.0f}% ({len(features_without_prior_learnings)} features).',
        'severity': 'info',
        'with_learnings_pct': round(with_rate, 1),
        'without_learnings_pct': round(without_rate, 1),
        'with_count': len(features_with_prior_learnings),
        'without_count': len(features_without_prior_learnings)
    })

worst = 'ok'
print(json.dumps({'status': worst, 'findings': findings}))
" "$state_dir_py" "$learnings_dir_py" "$root_py" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _NOV_EFFECTIVENESS_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _NOV_EFFECTIVENESS_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Scanner: Learning Gaps
# ---------------------------------------------------------------------------
_november_scan_gaps() {
  local root; root="$(_nov_project_root)"
  local root_py; root_py="$(_nov_native_path "$root")"
  local global_store; global_store="$(_nov_global_store_path)"
  local global_store_py; global_store_py="$(_nov_native_path "$global_store")"
  local learnings_dir="$root/memory/agent-learnings"
  local learnings_dir_py; learnings_dir_py="$(_nov_native_path "$learnings_dir")"

  local result
  result="$(python3 -c "
import json, sys, os, re, glob

global_store = sys.argv[1]
learnings_dir = sys.argv[2]
root = sys.argv[3]

findings = []

if not os.path.isdir(global_store):
    print(json.dumps({'status': 'ok', 'findings': []}))
    sys.exit(0)

# Collect global learnings
global_entries = {}
for md_file in glob.glob(os.path.join(global_store, '*.md')):
    role = os.path.splitext(os.path.basename(md_file))[0]
    try:
        with open(md_file, 'r', errors='replace') as f:
            content = f.read()
    except Exception:
        continue
    for line in content.split('\n'):
        line = line.strip()
        if line.startswith(('- ', '* ')):
            text = line.lstrip('-* ').strip()
            if len(text) >= 10:
                norm = re.sub(r'[^a-z0-9 ]', '', text.lower())
                norm = re.sub(r'\s+', ' ', norm).strip()[:60]
                if norm:
                    global_entries[norm] = {'role': role, 'text': text}

# Collect local learnings
local_norms = set()
if os.path.isdir(learnings_dir):
    for md_file in glob.glob(os.path.join(learnings_dir, '*.md')):
        try:
            with open(md_file, 'r', errors='replace') as f:
                content = f.read()
        except Exception:
            continue
        for line in content.split('\n'):
            line = line.strip()
            if line.startswith(('- ', '* ')):
                text = line.lstrip('-* ').strip()
                if len(text) >= 10:
                    norm = re.sub(r'[^a-z0-9 ]', '', text.lower())
                    norm = re.sub(r'\s+', ' ', norm).strip()[:60]
                    if norm:
                        local_norms.add(norm)

# Find gaps: in global but not in local
gaps = []
for norm, entry in global_entries.items():
    if norm not in local_norms:
        gaps.append(entry)

if gaps:
    for g in gaps[:20]:
        findings.append({
            'type': 'learning_gap',
            'detail': f'Missing learning ({g[\"role\"]}): {g[\"text\"]}',
            'severity': 'info',
            'role': g['role'],
            'learning': g['text']
        })

worst = 'ok'
if len(gaps) > 10:
    worst = 'warning'
    findings.insert(0, {
        'type': 'gap_summary',
        'detail': f'{len(gaps)} learnings from global store are missing in this project',
        'severity': 'warning',
        'gap_count': len(gaps)
    })
print(json.dumps({'status': worst, 'findings': findings}))
" "$global_store_py" "$learnings_dir_py" "$root_py" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _NOV_GAPS_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _NOV_GAPS_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Scanner: Seed Generator
# ---------------------------------------------------------------------------
_november_scan_seed() {
  local root; root="$(_nov_project_root)"
  local root_py; root_py="$(_nov_native_path "$root")"
  local global_store; global_store="$(_nov_global_store_path)"
  local global_store_py; global_store_py="$(_nov_native_path "$global_store")"

  local result
  result="$(python3 -c "
import json, sys, os, re, glob

global_store = sys.argv[1]

findings = []

if not os.path.isdir(global_store):
    print(json.dumps({'status': 'ok', 'findings': []}))
    sys.exit(0)

# Collect all global learnings grouped by role
seed_data = {}
for md_file in glob.glob(os.path.join(global_store, '*.md')):
    role = os.path.splitext(os.path.basename(md_file))[0]
    entries = []
    try:
        with open(md_file, 'r', errors='replace') as f:
            content = f.read()
    except Exception:
        continue
    for line in content.split('\n'):
        line = line.strip()
        if line.startswith(('- ', '* ')):
            text = line.lstrip('-* ').strip()
            if len(text) >= 10:
                entries.append(text)
    if entries:
        seed_data[role] = entries

if seed_data:
    total = sum(len(v) for v in seed_data.values())
    findings.append({
        'type': 'seed_available',
        'detail': f'Seed data available: {total} learnings across {len(seed_data)} roles',
        'severity': 'info',
        'roles': list(seed_data.keys()),
        'total_entries': total,
        'seed_data': seed_data
    })

print(json.dumps({'status': 'ok', 'findings': findings}))
" "$global_store_py" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _NOV_SEED_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _NOV_SEED_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Export: current project learnings -> global store
# ---------------------------------------------------------------------------
november_export() {
  local root; root="$(_nov_project_root)"
  local root_py; root_py="$(_nov_native_path "$root")"
  local learnings_dir="$root/memory/agent-learnings"
  local learnings_dir_py; learnings_dir_py="$(_nov_native_path "$learnings_dir")"
  local global_store; global_store="$(_nov_global_store_path)"
  local global_store_py; global_store_py="$(_nov_native_path "$global_store")"
  local proj_name; proj_name="$(basename "$root")"

  mkdir -p "$global_store"

  python3 -c "
import json, sys, os, re, glob

learnings_dir = sys.argv[1]
global_store = sys.argv[2]
proj_name = sys.argv[3]

if not os.path.isdir(learnings_dir):
    print('[november] No learnings directory found')
    sys.exit(0)

exported = 0
for md_file in glob.glob(os.path.join(learnings_dir, '*.md')):
    role = os.path.splitext(os.path.basename(md_file))[0]
    try:
        with open(md_file, 'r', errors='replace') as f:
            content = f.read()
    except Exception:
        continue

    # Extract bullet learnings
    entries = []
    for line in content.split('\n'):
        line_s = line.strip()
        if line_s.startswith(('- ', '* ')):
            text = line_s.lstrip('-* ').strip()
            if len(text) >= 10:
                entries.append(text)

    if not entries:
        continue

    # Append to global store file
    global_file = os.path.join(global_store, f'{role}.md')
    existing = ''
    if os.path.isfile(global_file):
        with open(global_file, 'r', errors='replace') as f:
            existing = f.read()

    # Deduplicate
    existing_norms = set()
    for line in existing.split('\n'):
        line_s = line.strip()
        if line_s.startswith(('- ', '* ')):
            norm = re.sub(r'[^a-z0-9 ]', '', line_s.lstrip('-* ').strip().lower())
            norm = re.sub(r'\s+', ' ', norm).strip()[:60]
            if norm:
                existing_norms.add(norm)

    new_entries = []
    for text in entries:
        norm = re.sub(r'[^a-z0-9 ]', '', text.lower())
        norm = re.sub(r'\s+', ' ', norm).strip()[:60]
        if norm and norm not in existing_norms:
            new_entries.append(text)
            existing_norms.add(norm)

    if new_entries:
        with open(global_file, 'a') as f:
            if existing and not existing.endswith('\n'):
                f.write('\n')
            f.write(f'\n## From {proj_name}\n')
            for entry in new_entries:
                f.write(f'- {entry}\n')
        exported += len(new_entries)

print(f'[november] Exported {exported} new learning(s) to {global_store}')
" "$learnings_dir_py" "$global_store_py" "$proj_name"
}

# ---------------------------------------------------------------------------
# Seed: copy global learnings into target project
# ---------------------------------------------------------------------------
november_seed() {
  local target_path="${1:?november_seed requires a target project path}"
  local global_store; global_store="$(_nov_global_store_path)"
  local global_store_py; global_store_py="$(_nov_native_path "$global_store")"
  local target_py; target_py="$(_nov_native_path "$target_path")"

  python3 -c "
import json, sys, os, re, glob

global_store = sys.argv[1]
target_path = sys.argv[2]

if not os.path.isdir(global_store):
    print('[november] No global store found. Run \"didio learn export\" first.')
    sys.exit(0)

target_learnings = os.path.join(target_path, 'memory', 'agent-learnings')
os.makedirs(target_learnings, exist_ok=True)

seeded = 0
for md_file in glob.glob(os.path.join(global_store, '*.md')):
    role = os.path.splitext(os.path.basename(md_file))[0]
    try:
        with open(md_file, 'r', errors='replace') as f:
            content = f.read()
    except Exception:
        continue

    target_file = os.path.join(target_learnings, f'{role}.md')
    existing = ''
    if os.path.isfile(target_file):
        with open(target_file, 'r', errors='replace') as f:
            existing = f.read()

    # Deduplicate
    existing_norms = set()
    for line in existing.split('\n'):
        line_s = line.strip()
        if line_s.startswith(('- ', '* ')):
            norm = re.sub(r'[^a-z0-9 ]', '', line_s.lstrip('-* ').strip().lower())
            norm = re.sub(r'\s+', ' ', norm).strip()[:60]
            if norm:
                existing_norms.add(norm)

    new_entries = []
    for line in content.split('\n'):
        line_s = line.strip()
        if line_s.startswith(('- ', '* ')):
            text = line_s.lstrip('-* ').strip()
            if len(text) < 10:
                continue
            norm = re.sub(r'[^a-z0-9 ]', '', text.lower())
            norm = re.sub(r'\s+', ' ', norm).strip()[:60]
            if norm and norm not in existing_norms:
                new_entries.append(text)
                existing_norms.add(norm)

    if new_entries:
        with open(target_file, 'a') as f:
            if existing and not existing.endswith('\n'):
                f.write('\n')
            f.write('\n## Cross-Project Learnings (seeded)\n')
            for entry in new_entries:
                f.write(f'- {entry}\n')
        seeded += len(new_entries)

print(f'[november] Seeded {seeded} learning(s) into {target_path}')
" "$global_store_py" "$target_py"
}

# ---------------------------------------------------------------------------
# Patterns: human-readable output
# ---------------------------------------------------------------------------
november_patterns() {
  _november_scan_patterns

  python3 -c "
import json, sys

findings = json.loads(sys.argv[1])

print('=' * 60)
print('  CROSS-PROJECT LEARNING PATTERNS')
print('=' * 60)
print()

patterns = [f for f in findings if f.get('type') == 'recurring_pattern']
if patterns:
    for i, p in enumerate(patterns, 1):
        projs = ', '.join(p.get('projects', []))
        print(f'  {i}. [{p.get(\"count\",0)} projects] {p.get(\"pattern\",\"\")}')
        print(f'     Projects: {projs}')
        print()
else:
    print('  No recurring patterns detected across projects.')
    print()

print('=' * 60)
" "$_NOV_PATTERNS_FINDINGS"
}

# ---------------------------------------------------------------------------
# Report writer
# ---------------------------------------------------------------------------
_nov_write_report() {
  local root; root="$(_nov_project_root)"
  local report_dir="$root/logs/agents"
  local report_dir_py; report_dir_py="$(_nov_native_path "$report_dir")"
  local ts; ts="$(_nov_timestamp_id)"
  local report_file="$report_dir/november-report-${ts}.json"
  local report_file_py; report_file_py="$(_nov_native_path "$report_file")"
  local overall="$1"

  mkdir -p "$report_dir"

  python3 -c "
import json, sys, glob, os
from datetime import datetime, timezone

report_file = sys.argv[1]; report_dir = sys.argv[2]; overall = sys.argv[3]
patterns_s = sys.argv[4]; patterns_f = sys.argv[5]
effectiveness_s = sys.argv[6]; effectiveness_f = sys.argv[7]
gaps_s = sys.argv[8]; gaps_f = sys.argv[9]
seed_s = sys.argv[10]; seed_f = sys.argv[11]

now = datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')
all_f = json.loads(patterns_f) + json.loads(effectiveness_f) + json.loads(gaps_f) + json.loads(seed_f)

report = {
    'agent': 'november',
    'report_id': 'NV-' + os.path.basename(report_file).replace('november-report-','').replace('.json',''),
    'timestamp': now,
    'scanners': {
        'patterns': {'status': patterns_s, 'findings': json.loads(patterns_f)},
        'effectiveness': {'status': effectiveness_s, 'findings': json.loads(effectiveness_f)},
        'gaps': {'status': gaps_s, 'findings': json.loads(gaps_f)},
        'seed': {'status': seed_s, 'findings': json.loads(seed_f)}
    },
    'overall_status': overall,
    'summary': {
        'total_findings': len(all_f),
        'patterns': sum(1 for f in all_f if f.get('type') == 'recurring_pattern'),
        'gaps': sum(1 for f in all_f if f.get('type') == 'learning_gap')
    }
}

with open(report_file, 'w') as f:
    json.dump(report, f, indent=2); f.write('\n')

reports = sorted(glob.glob(os.path.join(report_dir, 'november-report-*.json')))
while len(reports) > 50: os.remove(reports.pop(0))

print(report_file)
" "$report_file_py" "$report_dir_py" "$overall" \
  "$_NOV_PATTERNS_STATUS" "$_NOV_PATTERNS_FINDINGS" \
  "$_NOV_EFFECTIVENESS_STATUS" "$_NOV_EFFECTIVENESS_FINDINGS" \
  "$_NOV_GAPS_STATUS" "$_NOV_GAPS_FINDINGS" \
  "$_NOV_SEED_STATUS" "$_NOV_SEED_FINDINGS"
}

# ---------------------------------------------------------------------------
# Human-readable report
# ---------------------------------------------------------------------------
november_generate_report() {
  _november_scan_patterns
  _november_scan_effectiveness
  _november_scan_gaps
  _november_scan_seed

  python3 -c "
import json, sys

patterns = json.loads(sys.argv[1])
effectiveness = json.loads(sys.argv[2])
gaps = json.loads(sys.argv[3])
seed = json.loads(sys.argv[4])

print('=' * 60)
print('  CROSS-PROJECT LEARNING REPORT')
print('=' * 60)
print()

# Patterns
rp = [f for f in patterns if f.get('type') == 'recurring_pattern']
print(f'RECURRING PATTERNS: {len(rp)}')
for p in rp[:10]:
    print(f'  [{p.get(\"count\",0)} projects] {p.get(\"pattern\",\"\")}')
print()

# Effectiveness
for e in effectiveness:
    if e.get('type') == 'effectiveness_correlation':
        print(f'EFFECTIVENESS: {e.get(\"detail\",\"\")}')
        print()

# Gaps
gp = [f for f in gaps if f.get('type') == 'learning_gap']
print(f'LEARNING GAPS: {len(gp)}')
for g in gp[:10]:
    print(f'  [{g.get(\"role\",\"?\")}] {g.get(\"learning\",\"\")}')
print()

# Seed
for s in seed:
    if s.get('type') == 'seed_available':
        print(f'SEED DATA: {s.get(\"detail\",\"\")}')
        print()

print('=' * 60)
" "$_NOV_PATTERNS_FINDINGS" "$_NOV_EFFECTIVENESS_FINDINGS" "$_NOV_GAPS_FINDINGS" "$_NOV_SEED_FINDINGS"
}

# ---------------------------------------------------------------------------
# Main entry point
# ---------------------------------------------------------------------------
november_scan_all() {
  local dry_run=0
  [[ "${1:-}" == "--dry-run" || "${1:-}" == "1" ]] && dry_run=1

  _november_scan_patterns
  _november_scan_effectiveness
  _november_scan_gaps
  _november_scan_seed

  local overall
  overall="$(_nov_worst_status "$_NOV_PATTERNS_STATUS" "$_NOV_EFFECTIVENESS_STATUS" "$_NOV_GAPS_STATUS" "$_NOV_SEED_STATUS")"

  local report_file
  report_file="$(_nov_write_report "$overall")"

  local mode="Scan"
  [[ $dry_run -eq 1 ]] && mode="DRY RUN"
  echo "[november] ${mode} complete: patterns=${_NOV_PATTERNS_STATUS} effectiveness=${_NOV_EFFECTIVENESS_STATUS} gaps=${_NOV_GAPS_STATUS} seed=${_NOV_SEED_STATUS} overall=${overall}"
  if [[ -n "${report_file:-}" ]]; then
    echo "[november] Report: ${report_file}"
  fi
}
