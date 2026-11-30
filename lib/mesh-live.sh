#!/usr/bin/env bash
# mesh-live.sh -- Knowledge Mesh Live: real-time cross-project sync + pattern detection.
#
# Source this file (do NOT execute directly):
#   source "$DIDIO_HOME/lib/mesh-live.sh"
#
# Scanners:
#   _mesh_live_scan_sync          Detect out-of-sync projects (stale learnings)
#   _mesh_live_scan_patterns      Detect common patterns across projects
#   _mesh_live_scan_drift         Detect practice drift between projects
#   _mesh_live_scan_recommendations  Generate actionable recommendations
#
# Main entry:
#   mesh_live_scan_all [--dry-run]   Run all scanners, write report, create cards
#   mesh_live_sync_now               Perform live sync (copy new learnings)

# -- Resolve lib dir for didio_filelock --
_MESH_LIVE_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export PYTHONPATH="${_MESH_LIVE_LIB_DIR}${PYTHONPATH:+:$PYTHONPATH}"

_mesh_live_project_root() {
  if [[ -n "${DIDIO_PROJECT_ROOT:-}" ]]; then echo "$DIDIO_PROJECT_ROOT"
  elif [[ -n "${PROJECT_ROOT:-}" ]]; then echo "$PROJECT_ROOT"
  else echo "$PWD"; fi
}

_mesh_live_native_path() {
  if command -v cygpath &>/dev/null; then cygpath -m "$1"; else echo "$1"; fi
}

# Scanner result variables
_MESH_SYNC_STATUS="ok";       _MESH_SYNC_FINDINGS="[]"
_MESH_PATTERNS_STATUS="ok";   _MESH_PATTERNS_FINDINGS="[]"
_MESH_DRIFT_STATUS="ok";      _MESH_DRIFT_FINDINGS="[]"
_MESH_RECOMMEND_STATUS="ok";  _MESH_RECOMMEND_FINDINGS="[]"

_mesh_live_now_iso() { date -u +"%Y-%m-%dT%H:%M:%SZ"; }
_mesh_live_timestamp_id() { date -u +"%Y%m%d-%H%M%S"; }

_mesh_live_worst_status() {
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
# Registry path resolution
# ---------------------------------------------------------------------------
_mesh_live_registry_path() {
  local root; root="$(_mesh_live_project_root)"
  local config_file="$root/didio.config.json"
  local config_py; config_py="$(_mesh_live_native_path "$config_file")"

  python3 -c "
import json, sys, os
try:
    with open(sys.argv[1], 'r') as f: d = json.load(f)
    p = d.get('mesh',{}).get('registry_path', '~/.didio/mesh-registry.json')
    print(os.path.expanduser(p))
except: print(os.path.expanduser('~/.didio/mesh-registry.json'))
" "$config_py" 2>/dev/null || echo "$HOME/.didio/mesh-registry.json"
}

# ---------------------------------------------------------------------------
# Config reader
# ---------------------------------------------------------------------------
_mesh_live_config_value() {
  local root; root="$(_mesh_live_project_root)"
  local config_file="$root/didio.config.json"
  local config_py; config_py="$(_mesh_live_native_path "$config_file")"
  local key="$1" default="$2"

  python3 -c "
import json, sys
try:
    with open(sys.argv[1], 'r') as f: d = json.load(f)
    val = d.get('mesh',{}).get('live',{}).get(sys.argv[2], sys.argv[3])
    print(str(val).lower() if isinstance(val, bool) else val)
except: print(sys.argv[3])
" "$config_py" "$key" "$default" 2>/dev/null || echo "$default"
}

# ---------------------------------------------------------------------------
# Scanner: Sync Status (detect out-of-sync projects)
# ---------------------------------------------------------------------------
_mesh_live_scan_sync() {
  local root; root="$(_mesh_live_project_root)"
  local root_py; root_py="$(_mesh_live_native_path "$root")"
  local registry; registry="$(_mesh_live_registry_path)"
  local registry_py; registry_py="$(_mesh_live_native_path "$registry")"
  local state_file="$root/logs/agents/mesh-sync-state.json"
  local state_py; state_py="$(_mesh_live_native_path "$state_file")"
  local stale_days; stale_days="$(_mesh_live_config_value stale_sync_days 7)"

  local result
  result="$(python3 -c "
import json, sys, os, glob
from datetime import datetime, timezone, timedelta

registry_file = sys.argv[1]
state_file = sys.argv[2]
root = sys.argv[3]
stale_days = int(sys.argv[4])

findings = []
now = datetime.now(timezone.utc)
stale_threshold = now - timedelta(days=stale_days)

# Load registry
if not os.path.isfile(registry_file):
    print(json.dumps({'status': 'ok', 'findings': [{'type': 'no_registry', 'detail': 'Mesh registry not found', 'severity': 'info'}]}))
    sys.exit(0)

try:
    with open(registry_file, 'r') as f:
        reg = json.load(f)
except Exception:
    print(json.dumps({'status': 'ok', 'findings': [{'type': 'registry_error', 'detail': 'Could not read mesh registry', 'severity': 'warning'}]}))
    sys.exit(0)

# Load sync state
sync_state = {}
if os.path.isfile(state_file):
    try:
        with open(state_file, 'r') as f:
            sync_state = json.load(f)
    except Exception:
        pass

projects = reg.get('projects', [])
out_of_sync = []
stale_projects = []

for p in projects:
    name = p.get('name', '?')
    path = p.get('path', '')
    if not os.path.isdir(path):
        findings.append({
            'type': 'unreachable_project',
            'detail': f'Project {name} path not found: {path}',
            'severity': 'warning',
            'project': name
        })
        continue

    # Check learnings mtime
    learnings_dir = os.path.join(path, 'memory', 'agent-learnings')
    if not os.path.isdir(learnings_dir):
        continue

    latest_mtime = 0
    for md in glob.glob(os.path.join(learnings_dir, '*.md')):
        try:
            mt = os.path.getmtime(md)
            if mt > latest_mtime:
                latest_mtime = mt
        except Exception:
            pass

    if latest_mtime == 0:
        continue

    latest_dt = datetime.fromtimestamp(latest_mtime, tz=timezone.utc)
    last_sync_str = sync_state.get('projects', {}).get(name, {}).get('last_sync', '')

    if last_sync_str:
        try:
            last_sync_dt = datetime.fromisoformat(last_sync_str.replace('Z', '+00:00'))
        except Exception:
            last_sync_dt = datetime.min.replace(tzinfo=timezone.utc)
    else:
        last_sync_dt = datetime.min.replace(tzinfo=timezone.utc)

    if latest_dt > last_sync_dt:
        out_of_sync.append(name)
        findings.append({
            'type': 'out_of_sync',
            'detail': f'Project {name} has new learnings since last sync',
            'severity': 'warning',
            'project': name,
            'latest_learning': latest_dt.strftime('%Y-%m-%dT%H:%M:%SZ'),
            'last_sync': last_sync_str or 'never'
        })

    # Check staleness
    if last_sync_dt < stale_threshold and last_sync_str:
        stale_projects.append(name)

    if not last_sync_str:
        stale_projects.append(name)

if stale_projects:
    findings.append({
        'type': 'stale_sync',
        'detail': f'{len(stale_projects)} project(s) have not synced in >{stale_days} days: {', '.join(stale_projects)}',
        'severity': 'warning',
        'projects': stale_projects
    })

if out_of_sync:
    findings.insert(0, {
        'type': 'sync_summary',
        'detail': f'{len(out_of_sync)} of {len(projects)} project(s) have unsynced learnings',
        'severity': 'warning',
        'count': len(out_of_sync),
        'total': len(projects)
    })

worst = 'ok'
for f in findings:
    if f.get('severity') == 'critical': worst = 'critical'; break
    elif f.get('severity') == 'warning': worst = 'warning'
print(json.dumps({'status': worst, 'findings': findings}))
" "$registry_py" "$state_py" "$root_py" "$stale_days" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _MESH_SYNC_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _MESH_SYNC_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Scanner: Cross-Project Patterns
# ---------------------------------------------------------------------------
_mesh_live_scan_patterns() {
  local root; root="$(_mesh_live_project_root)"
  local registry; registry="$(_mesh_live_registry_path)"
  local registry_py; registry_py="$(_mesh_live_native_path "$registry")"
  local min_occ; min_occ="$(_mesh_live_config_value min_pattern_occurrences 2)"

  local result
  result="$(python3 -c "
import json, sys, os, re, glob
from collections import defaultdict

registry_file = sys.argv[1]
min_occurrences = int(sys.argv[2])

findings = []

if not os.path.isfile(registry_file):
    print(json.dumps({'status': 'ok', 'findings': []}))
    sys.exit(0)

try:
    with open(registry_file, 'r') as f:
        reg = json.load(f)
except Exception:
    print(json.dumps({'status': 'ok', 'findings': []}))
    sys.exit(0)

projects = reg.get('projects', [])

# Collect all learnings indexed by project
project_learnings = {}  # project -> list of (role, feature, text)
all_lessons = []        # (project, role, feature, text)

for p in projects:
    name = p.get('name', '?')
    path = p.get('path', '')
    learnings_dir = os.path.join(path, 'memory', 'agent-learnings')
    if not os.path.isdir(learnings_dir):
        continue

    entries = []
    for md_file in sorted(glob.glob(os.path.join(learnings_dir, '*.md'))):
        role = os.path.basename(md_file).replace('.md', '')
        try:
            with open(md_file, 'r', errors='replace') as f:
                content = f.read()
        except Exception:
            continue

        sections = re.split(r'^## (F\S+.*)', content, flags=re.MULTILINE)
        for i in range(1, len(sections) - 1, 2):
            feature = sections[i].strip()
            body = sections[i + 1].strip() if i + 1 < len(sections) else ''
            # Extract bullet points as individual lessons
            bullets = [line.strip().lstrip('- ').strip() for line in body.split('\n') if line.strip().startswith('-')]
            for bullet in bullets:
                if len(bullet) > 10:
                    entries.append((role, feature, bullet))
                    all_lessons.append((name, role, feature, bullet))

    project_learnings[name] = entries

# Detect common patterns: same lesson substring appears in 2+ projects
# Use normalized text for comparison
def normalize(text):
    return re.sub(r'\s+', ' ', text.lower().strip())

lesson_to_projects = defaultdict(set)
lesson_canonical = {}

for proj, role, feature, text in all_lessons:
    norm = normalize(text)
    lesson_to_projects[norm].add(proj)
    if norm not in lesson_canonical:
        lesson_canonical[norm] = text

# Find lessons in 2+ projects
common_patterns = []
for norm, projs in lesson_to_projects.items():
    if len(projs) >= min_occurrences:
        common_patterns.append({
            'lesson': lesson_canonical[norm],
            'projects': sorted(projs),
            'count': len(projs)
        })

if common_patterns:
    common_patterns.sort(key=lambda x: x['count'], reverse=True)
    findings.append({
        'type': 'common_patterns',
        'detail': f'{len(common_patterns)} lesson(s) appear across {min_occurrences}+ projects',
        'severity': 'info',
        'patterns': common_patterns[:20]
    })

# Detect recurring failure types
failure_keywords = ['race condition', 'deadlock', 'timeout', 'memory leak', 'flaky test',
                    'permission denied', 'encoding', 'path issue', 'file lock']
failure_hits = defaultdict(list)
for proj, role, feature, text in all_lessons:
    norm = text.lower()
    for kw in failure_keywords:
        if kw in norm:
            failure_hits[kw].append(proj)

recurring_failures = []
for kw, projs in failure_hits.items():
    unique_projs = sorted(set(projs))
    if len(unique_projs) >= min_occurrences:
        recurring_failures.append({
            'failure_type': kw,
            'projects': unique_projs,
            'total_mentions': len(projs)
        })

if recurring_failures:
    findings.append({
        'type': 'recurring_failures',
        'detail': f'{len(recurring_failures)} failure type(s) recur across {min_occurrences}+ projects',
        'severity': 'warning',
        'failures': recurring_failures
    })

# Detect common tool/technique recommendations
tool_keywords = ['file locking', 'atomic write', 'retry', 'backoff', 'cygpath',
                 'native path', 'tap format', 'json schema', 'dry-run']
tool_hits = defaultdict(list)
for proj, role, feature, text in all_lessons:
    norm = text.lower()
    for kw in tool_keywords:
        if kw in norm:
            tool_hits[kw].append(proj)

common_tools = []
for kw, projs in tool_hits.items():
    unique_projs = sorted(set(projs))
    if len(unique_projs) >= min_occurrences:
        common_tools.append({
            'technique': kw,
            'projects': unique_projs,
            'mentions': len(projs)
        })

if common_tools:
    findings.append({
        'type': 'common_techniques',
        'detail': f'{len(common_tools)} technique(s) commonly recommended across projects',
        'severity': 'info',
        'techniques': common_tools
    })

worst = 'ok'
for f in findings:
    if f.get('severity') == 'critical': worst = 'critical'; break
    elif f.get('severity') == 'warning': worst = 'warning'
print(json.dumps({'status': worst, 'findings': findings}))
" "$registry_py" "$min_occ" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _MESH_PATTERNS_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _MESH_PATTERNS_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Scanner: Practice Drift
# ---------------------------------------------------------------------------
_mesh_live_scan_drift() {
  local root; root="$(_mesh_live_project_root)"
  local registry; registry="$(_mesh_live_registry_path)"
  local registry_py; registry_py="$(_mesh_live_native_path "$registry")"

  local result
  result="$(python3 -c "
import json, sys, os, re, glob
from collections import defaultdict

registry_file = sys.argv[1]

findings = []

if not os.path.isfile(registry_file):
    print(json.dumps({'status': 'ok', 'findings': []}))
    sys.exit(0)

try:
    with open(registry_file, 'r') as f:
        reg = json.load(f)
except Exception:
    print(json.dumps({'status': 'ok', 'findings': []}))
    sys.exit(0)

projects = reg.get('projects', [])
if len(projects) < 2:
    print(json.dumps({'status': 'ok', 'findings': []}))
    sys.exit(0)

# Collect practices per project (normalized bullet points)
project_practices = {}  # project -> set of normalized practices

for p in projects:
    name = p.get('name', '?')
    path = p.get('path', '')
    learnings_dir = os.path.join(path, 'memory', 'agent-learnings')
    if not os.path.isdir(learnings_dir):
        project_practices[name] = set()
        continue

    practices = set()
    for md_file in glob.glob(os.path.join(learnings_dir, '*.md')):
        try:
            with open(md_file, 'r', errors='replace') as f:
                content = f.read()
        except Exception:
            continue

        for line in content.split('\n'):
            line = line.strip()
            if line.startswith('-') and len(line) > 15:
                practices.add(re.sub(r'\s+', ' ', line.lstrip('- ').strip().lower()))

    project_practices[name] = practices

# Find practices adopted by some projects but not others
all_practices = set()
for pracs in project_practices.values():
    all_practices.update(pracs)

drift_items = []
for practice in all_practices:
    has_it = [name for name, pracs in project_practices.items() if practice in pracs]
    missing = [name for name, pracs in project_practices.items() if practice not in pracs and pracs]  # only count projects with some practices

    # Only flag drift if at least 1 has it and at least 1 doesn't
    if len(has_it) >= 1 and len(missing) >= 1 and len(has_it) < len(project_practices):
        # Prioritize practices adopted by majority
        adoption_ratio = len(has_it) / max(len(project_practices), 1)
        if adoption_ratio >= 0.5:
            drift_items.append({
                'practice': practice[:120],
                'adopted_by': sorted(has_it),
                'missing_in': sorted(missing),
                'adoption_ratio': round(adoption_ratio, 2)
            })

drift_items.sort(key=lambda x: x['adoption_ratio'], reverse=True)
drift_items = drift_items[:20]  # limit

if drift_items:
    findings.append({
        'type': 'practice_drift',
        'detail': f'{len(drift_items)} practice(s) show drift across projects (adopted by some, missing in others)',
        'severity': 'warning',
        'drift_items': drift_items
    })

worst = 'ok'
for f in findings:
    if f.get('severity') == 'critical': worst = 'critical'; break
    elif f.get('severity') == 'warning': worst = 'warning'
print(json.dumps({'status': worst, 'findings': findings}))
" "$registry_py" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _MESH_DRIFT_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _MESH_DRIFT_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Scanner: Recommendations
# ---------------------------------------------------------------------------
_mesh_live_scan_recommendations() {
  local root; root="$(_mesh_live_project_root)"

  local result
  result="$(python3 -c "
import json, sys

sync_findings = json.loads(sys.argv[1])
pattern_findings = json.loads(sys.argv[2])
drift_findings = json.loads(sys.argv[3])

findings = []
recommendations = []

# Drift-based recommendations
for f in drift_findings:
    if f.get('type') == 'practice_drift':
        for item in f.get('drift_items', [])[:5]:
            practice = item.get('practice', '')
            adopted = item.get('adopted_by', [])
            missing = item.get('missing_in', [])
            source = adopted[0] if adopted else '?'
            for target in missing[:3]:
                recommendations.append({
                    'type': 'drift_adoption',
                    'detail': f'Project {target} should adopt practice from {source}: \"{practice[:80]}\"',
                    'severity': 'info',
                    'source_project': source,
                    'target_project': target,
                    'practice': practice
                })

# Pattern-based recommendations
for f in pattern_findings:
    if f.get('type') == 'common_patterns':
        for pat in f.get('patterns', [])[:5]:
            lesson = pat.get('lesson', '')
            projs = pat.get('projects', [])
            if len(projs) >= 3:
                recommendations.append({
                    'type': 'standardize_pattern',
                    'detail': f'Pattern common across {len(projs)} projects -- consider standardizing: \"{lesson[:80]}\"',
                    'severity': 'info',
                    'projects': projs,
                    'lesson': lesson
                })
    if f.get('type') == 'recurring_failures':
        for fail in f.get('failures', [])[:3]:
            ft = fail.get('failure_type', '')
            projs = fail.get('projects', [])
            recommendations.append({
                'type': 'address_failure',
                'detail': f'Recurring failure \"{ft}\" across {len(projs)} projects -- consider shared mitigation',
                'severity': 'warning',
                'failure_type': ft,
                'projects': projs
            })

# Staleness-based recommendations
for f in sync_findings:
    if f.get('type') == 'stale_sync':
        for proj in f.get('projects', [])[:5]:
            recommendations.append({
                'type': 'stale_project',
                'detail': f'Project {proj} has not synced recently -- run didio mesh sync',
                'severity': 'warning',
                'project': proj
            })

if recommendations:
    findings.append({
        'type': 'recommendations_summary',
        'detail': f'{len(recommendations)} recommendation(s) generated',
        'severity': 'info',
        'count': len(recommendations)
    })
    findings.extend(recommendations)

worst = 'ok'
for f in findings:
    if f.get('severity') == 'critical': worst = 'critical'; break
    elif f.get('severity') == 'warning': worst = 'warning'
print(json.dumps({'status': worst, 'findings': findings}))
" "$_MESH_SYNC_FINDINGS" "$_MESH_PATTERNS_FINDINGS" "$_MESH_DRIFT_FINDINGS" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _MESH_RECOMMEND_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _MESH_RECOMMEND_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Report writer
# ---------------------------------------------------------------------------
_mesh_live_write_report() {
  local root; root="$(_mesh_live_project_root)"
  local report_dir="$root/logs/agents"
  local report_dir_py; report_dir_py="$(_mesh_live_native_path "$report_dir")"
  local ts; ts="$(_mesh_live_timestamp_id)"
  local report_file="$report_dir/mesh-live-report-${ts}.json"
  local report_file_py; report_file_py="$(_mesh_live_native_path "$report_file")"
  local overall="$1"

  mkdir -p "$report_dir"

  python3 -c "
import json, sys, glob, os
from datetime import datetime, timezone

report_file = sys.argv[1]; report_dir = sys.argv[2]; overall = sys.argv[3]
sync_s = sys.argv[4]; sync_f = sys.argv[5]
patterns_s = sys.argv[6]; patterns_f = sys.argv[7]
drift_s = sys.argv[8]; drift_f = sys.argv[9]
recommend_s = sys.argv[10]; recommend_f = sys.argv[11]

now = datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')
all_f = json.loads(sync_f) + json.loads(patterns_f) + json.loads(drift_f) + json.loads(recommend_f)

report = {
    'agent': 'mesh-live',
    'report_id': 'ML-' + os.path.basename(report_file).replace('mesh-live-report-','').replace('.json',''),
    'timestamp': now,
    'scanners': {
        'sync_status': {'status': sync_s, 'findings': json.loads(sync_f)},
        'patterns': {'status': patterns_s, 'findings': json.loads(patterns_f)},
        'drift': {'status': drift_s, 'findings': json.loads(drift_f)},
        'recommendations': {'status': recommend_s, 'findings': json.loads(recommend_f)}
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

reports = sorted(glob.glob(os.path.join(report_dir, 'mesh-live-report-*.json')))
while len(reports) > 50: os.remove(reports.pop(0))

print(report_file)
" "$report_file_py" "$report_dir_py" "$overall" \
  "$_MESH_SYNC_STATUS" "$_MESH_SYNC_FINDINGS" \
  "$_MESH_PATTERNS_STATUS" "$_MESH_PATTERNS_FINDINGS" \
  "$_MESH_DRIFT_STATUS" "$_MESH_DRIFT_FINDINGS" \
  "$_MESH_RECOMMEND_STATUS" "$_MESH_RECOMMEND_FINDINGS"
}

# ---------------------------------------------------------------------------
# Card creator
# ---------------------------------------------------------------------------
_mesh_live_create_cards() {
  local root; root="$(_mesh_live_project_root)"
  local cards_dir="$root/logs/warroom/cards"
  local cards_dir_py; cards_dir_py="$(_mesh_live_native_path "$cards_dir")"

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
    title = f'[MeshLive] {ft.replace(\"_\",\" \").title()}'
    if title in existing_titles: continue
    worst_sev = 'critical' if any(f.get('severity')=='critical' for f in findings) else 'warning'
    priority = 'high' if worst_sev == 'critical' else 'medium'
    lines = [f'Mesh Live scanner detected {len(findings)} finding(s):','']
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
        'tags': ['mesh-live','knowledge-mesh',ft], 'source_agent': 'mesh-live',
        'source_feature': None
    }
    atomic_write_json(filepath, card)
    created.append(card_id)

if created: print(f'[mesh-live] Created {len(created)} War Room card(s): {\" \".join(created)}')
else: print('[mesh-live] No new cards created')
" "$cards_dir_py" \
  "$_MESH_SYNC_FINDINGS" "$_MESH_PATTERNS_FINDINGS" \
  "$_MESH_DRIFT_FINDINGS" "$_MESH_RECOMMEND_FINDINGS"
}

# ---------------------------------------------------------------------------
# Sync executor
# ---------------------------------------------------------------------------
mesh_live_sync_now() {
  local root; root="$(_mesh_live_project_root)"
  local root_py; root_py="$(_mesh_live_native_path "$root")"
  local registry; registry="$(_mesh_live_registry_path)"
  local registry_py; registry_py="$(_mesh_live_native_path "$registry")"
  local state_file="$root/logs/agents/mesh-sync-state.json"
  local state_py; state_py="$(_mesh_live_native_path "$state_file")"

  mkdir -p "$root/logs/agents"
  mkdir -p "$root/memory/agent-learnings"

  python3 -c "
import json, sys, os, glob, shutil, re
from datetime import datetime, timezone

registry_file = sys.argv[1]
state_file = sys.argv[2]
root = sys.argv[3]

now = datetime.now(timezone.utc)
now_str = now.strftime('%Y-%m-%dT%H:%M:%SZ')

if not os.path.isfile(registry_file):
    print('[mesh-live] No registry found. Nothing to sync.')
    sys.exit(0)

try:
    with open(registry_file, 'r') as f:
        reg = json.load(f)
except Exception:
    print('[mesh-live] Could not read registry.')
    sys.exit(1)

# Load sync state
sync_state = {'projects': {}, 'last_global_sync': ''}
if os.path.isfile(state_file):
    try:
        with open(state_file, 'r') as f:
            sync_state = json.load(f)
    except Exception:
        pass

projects = reg.get('projects', [])
local_learnings_dir = os.path.join(root, 'memory', 'agent-learnings')
synced_count = 0
imported_count = 0

for p in projects:
    name = p.get('name', '?')
    path = p.get('path', '')

    if not os.path.isdir(path):
        print(f'[mesh-live] WARN: {name} path not found: {path}')
        continue

    remote_learnings_dir = os.path.join(path, 'memory', 'agent-learnings')
    if not os.path.isdir(remote_learnings_dir):
        continue

    # Import learnings from this project to current project
    for md_file in glob.glob(os.path.join(remote_learnings_dir, '*.md')):
        role = os.path.basename(md_file)
        local_file = os.path.join(local_learnings_dir, role)

        try:
            with open(md_file, 'r', errors='replace') as f:
                remote_content = f.read()
        except Exception:
            continue

        # Extract sections from remote
        remote_sections = re.findall(r'^(## F\S+.*?)(?=^## F|\Z)', remote_content, re.MULTILINE | re.DOTALL)

        if not remote_sections:
            continue

        # Read local content
        local_content = ''
        if os.path.isfile(local_file):
            try:
                with open(local_file, 'r', errors='replace') as f:
                    local_content = f.read()
            except Exception:
                pass

        # Find sections not in local
        new_sections = []
        for section in remote_sections:
            header_match = re.match(r'^## (F\S+)', section)
            if header_match:
                feature_id = header_match.group(1)
                if f'## {feature_id}' not in local_content:
                    new_sections.append(section.strip())

        if new_sections:
            with open(local_file, 'a') as f:
                for section in new_sections:
                    f.write(f'\n\n{section}\n')
            imported_count += len(new_sections)

    synced_count += 1

    # Update sync state
    if 'projects' not in sync_state:
        sync_state['projects'] = {}
    sync_state['projects'][name] = {'last_sync': now_str}

sync_state['last_global_sync'] = now_str

# Write sync state
os.makedirs(os.path.dirname(state_file), exist_ok=True)
with open(state_file, 'w') as f:
    json.dump(sync_state, f, indent=2)
    f.write('\n')

print(f'[mesh-live] Sync complete: {synced_count} project(s) synced, {imported_count} new section(s) imported')
" "$registry_py" "$state_py" "$root_py"
}

# ---------------------------------------------------------------------------
# Human-readable: sync status
# ---------------------------------------------------------------------------
mesh_live_generate_status() {
  local root; root="$(_mesh_live_project_root)"

  _mesh_live_scan_sync

  python3 -c "
import json, sys

findings = json.loads(sys.argv[1])

print('=' * 60)
print('  MESH LIVE -- SYNC STATUS')
print('=' * 60)
print()

has_content = False
for f in findings:
    t = f.get('type', '')
    if t == 'sync_summary':
        print(f'  {f.get(\"detail\",\"\")}')
        print()
        has_content = True
    elif t == 'out_of_sync':
        print(f'  [OUT-OF-SYNC] {f.get(\"project\",\"?\")} -- latest: {f.get(\"latest_learning\",\"?\")} last sync: {f.get(\"last_sync\",\"?\")}')
        has_content = True
    elif t == 'stale_sync':
        print(f'  [STALE] {f.get(\"detail\",\"\")}')
        has_content = True
    elif t == 'unreachable_project':
        print(f'  [UNREACHABLE] {f.get(\"detail\",\"\")}')
        has_content = True
    elif t == 'no_registry':
        print(f'  {f.get(\"detail\",\"\")}')
        has_content = True

if not has_content:
    print('  All projects are in sync.')

print()
print('=' * 60)
" "$_MESH_SYNC_FINDINGS"
}

# ---------------------------------------------------------------------------
# Human-readable: patterns report
# ---------------------------------------------------------------------------
mesh_live_generate_patterns_report() {
  local root; root="$(_mesh_live_project_root)"

  _mesh_live_scan_sync
  _mesh_live_scan_patterns
  _mesh_live_scan_drift
  _mesh_live_scan_recommendations

  python3 -c "
import json, sys

pattern_findings = json.loads(sys.argv[1])
drift_findings = json.loads(sys.argv[2])
recommend_findings = json.loads(sys.argv[3])

print('=' * 60)
print('  MESH LIVE -- CROSS-PROJECT PATTERNS REPORT')
print('=' * 60)
print()

# Patterns
printed_something = False
for f in pattern_findings:
    t = f.get('type', '')
    if t == 'common_patterns':
        print('COMMON PATTERNS:')
        for pat in f.get('patterns', []):
            projs = ', '.join(pat.get('projects', []))
            print(f'  [{pat.get(\"count\",0)} projects] {pat.get(\"lesson\",\"\")[:80]}')
            print(f'    Projects: {projs}')
        print()
        printed_something = True
    elif t == 'recurring_failures':
        print('RECURRING FAILURES:')
        for fail in f.get('failures', []):
            projs = ', '.join(fail.get('projects', []))
            print(f'  [{fail.get(\"failure_type\",\"\")}] {fail.get(\"total_mentions\",0)} mentions across {projs}')
        print()
        printed_something = True
    elif t == 'common_techniques':
        print('COMMON TECHNIQUES:')
        for tech in f.get('techniques', []):
            projs = ', '.join(tech.get('projects', []))
            print(f'  [{tech.get(\"technique\",\"\")}] {tech.get(\"mentions\",0)} mentions across {projs}')
        print()
        printed_something = True

# Drift
for f in drift_findings:
    if f.get('type') == 'practice_drift':
        print('PRACTICE DRIFT:')
        for item in f.get('drift_items', [])[:10]:
            adopted = ', '.join(item.get('adopted_by', []))
            missing = ', '.join(item.get('missing_in', []))
            print(f'  Practice: {item.get(\"practice\",\"\")[:80]}')
            print(f'    Adopted by: {adopted}')
            print(f'    Missing in: {missing}')
        print()
        printed_something = True

# Recommendations
recs = [f for f in recommend_findings if f.get('type') not in ('recommendations_summary',)]
if recs:
    print('RECOMMENDATIONS:')
    for r in recs[:10]:
        print(f'  [{r.get(\"type\",\"\")}] {r.get(\"detail\",\"\")}')
    print()
    printed_something = True

if not printed_something:
    print('  No patterns detected. Register more projects with: didio mesh register <path>')
    print()

print('=' * 60)
" "$_MESH_PATTERNS_FINDINGS" "$_MESH_DRIFT_FINDINGS" "$_MESH_RECOMMEND_FINDINGS"
}

# ---------------------------------------------------------------------------
# Main entry point
# ---------------------------------------------------------------------------
mesh_live_scan_all() {
  local dry_run=0
  [[ "${1:-}" == "--dry-run" || "${1:-}" == "1" ]] && dry_run=1

  _mesh_live_scan_sync
  _mesh_live_scan_patterns
  _mesh_live_scan_drift
  _mesh_live_scan_recommendations

  local overall
  overall="$(_mesh_live_worst_status "$_MESH_SYNC_STATUS" "$_MESH_PATTERNS_STATUS" "$_MESH_DRIFT_STATUS" "$_MESH_RECOMMEND_STATUS")"

  local report_file
  report_file="$(_mesh_live_write_report "$overall")"

  if [[ $dry_run -eq 0 ]]; then
    _mesh_live_create_cards
  fi

  local mode="Scan"
  [[ $dry_run -eq 1 ]] && mode="DRY RUN"
  echo "[mesh-live] ${mode} complete: sync=${_MESH_SYNC_STATUS} patterns=${_MESH_PATTERNS_STATUS} drift=${_MESH_DRIFT_STATUS} recommendations=${_MESH_RECOMMEND_STATUS} overall=${overall}"
  if [[ -n "${report_file:-}" ]]; then
    echo "[mesh-live] Report: ${report_file}"
  fi
}
