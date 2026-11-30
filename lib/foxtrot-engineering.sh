#!/usr/bin/env bash
# foxtrot-engineering.sh -- Black Hawk Foxtrot engineering scanner library.
#
# Source this file (do NOT execute directly):
#   source "$DIDIO_HOME/lib/foxtrot-engineering.sh"
#
# Scanners:
#   _foxtrot_scan_quickfix     Quick fix detection (War Room cards + backlog)
#   _foxtrot_scan_codehealth   Code health (TODO/FIXME/HACK patterns)
#   _foxtrot_scan_plans        Plan validation (architect plans consistency)
#   _foxtrot_scan_readiness    Implementation readiness (prerequisites check)
#
# Main entry:
#   foxtrot_scan_all [--dry-run]   Run all scanners, write report, create cards

# -- Resolve lib dir for didio_filelock --
_FOXTROT_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export PYTHONPATH="${_FOXTROT_LIB_DIR}${PYTHONPATH:+:$PYTHONPATH}"

_foxtrot_project_root() {
  if [[ -n "${DIDIO_PROJECT_ROOT:-}" ]]; then echo "$DIDIO_PROJECT_ROOT"
  elif [[ -n "${PROJECT_ROOT:-}" ]]; then echo "$PROJECT_ROOT"
  else echo "$PWD"; fi
}

_foxtrot_native_path() {
  if command -v cygpath &>/dev/null; then cygpath -m "$1"; else echo "$1"; fi
}

# Scanner result variables
_FOXTROT_QUICKFIX_STATUS="ok";    _FOXTROT_QUICKFIX_FINDINGS="[]"
_FOXTROT_CODEHEALTH_STATUS="ok";  _FOXTROT_CODEHEALTH_FINDINGS="[]"
_FOXTROT_PLANVAL_STATUS="ok";     _FOXTROT_PLANVAL_FINDINGS="[]"
_FOXTROT_IMPLREADY_STATUS="ok";   _FOXTROT_IMPLREADY_FINDINGS="[]"

_foxtrot_now_iso() { date -u +"%Y-%m-%dT%H:%M:%SZ"; }
_foxtrot_timestamp_id() { date -u +"%Y%m%d-%H%M%S"; }

_foxtrot_worst_status() {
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
# Scanner: Quick Fix Detection
# ---------------------------------------------------------------------------
_foxtrot_scan_quickfix() {
  local root; root="$(_foxtrot_project_root)"
  local root_py; root_py="$(_foxtrot_native_path "$root")"
  local cards_dir="$root/logs/warroom/cards"
  local cards_dir_py; cards_dir_py="$(_foxtrot_native_path "$cards_dir")"
  local tasks_dir="$root/tasks/features"
  local tasks_dir_py; tasks_dir_py="$(_foxtrot_native_path "$tasks_dir")"

  local result
  result="$(python3 -c "
import json, glob, sys, os

cards_dir = sys.argv[1]
tasks_dir = sys.argv[2]
root = sys.argv[3]

findings = []
quickfix_keywords = ['quick-fix', 'quickfix', 'refactor', 'small', 'small-effort', 'trivial']

# Scan War Room cards
if os.path.isdir(cards_dir):
    for card_file in sorted(glob.glob(os.path.join(cards_dir, '*.json'))):
        try:
            with open(card_file, 'r') as f:
                card = json.load(f)
        except Exception:
            continue

        if card.get('status') not in ('incoming', 'triaging'):
            continue

        tags = [t.lower() for t in card.get('tags', [])]
        title = card.get('title', '').lower()
        body = card.get('body', '').lower()

        is_quickfix = False
        for kw in quickfix_keywords:
            if kw in tags or kw in title or kw in body:
                is_quickfix = True
                break

        if is_quickfix:
            findings.append({
                'type': 'quickfix_card',
                'detail': f'War Room card \"{card.get(\"title\",\"?\")}\" ({card.get(\"card_id\",\"?\")}) tagged as quick-fix candidate',
                'severity': 'info',
                'card_id': card.get('card_id', ''),
                'file': os.path.relpath(card_file, root)
            })

# Scan task briefs
if os.path.isdir(tasks_dir):
    for brief_file in sorted(glob.glob(os.path.join(tasks_dir, '*/brief.md'))):
        try:
            with open(brief_file, 'r', errors='replace') as f:
                content = f.read().lower()
        except Exception:
            continue

        for kw in quickfix_keywords:
            if kw in content:
                feature = os.path.basename(os.path.dirname(brief_file))
                findings.append({
                    'type': 'quickfix_brief',
                    'detail': f'Feature {feature} brief mentions \"{kw}\" -- quick fix candidate',
                    'severity': 'info',
                    'feature': feature,
                    'file': os.path.relpath(brief_file, root)
                })
                break

worst = 'ok'
for f in findings:
    if f.get('severity') == 'critical': worst = 'critical'; break
    elif f.get('severity') == 'warning': worst = 'warning'
print(json.dumps({'status': worst, 'findings': findings}))
" "$cards_dir_py" "$tasks_dir_py" "$root_py" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _FOXTROT_QUICKFIX_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _FOXTROT_QUICKFIX_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Scanner: Code Health
# ---------------------------------------------------------------------------
_foxtrot_scan_codehealth() {
  local root; root="$(_foxtrot_project_root)"
  local root_py; root_py="$(_foxtrot_native_path "$root")"

  # Read patterns from config
  local config_file="$root/didio.config.json"
  local config_py; config_py="$(_foxtrot_native_path "$config_file")"

  local result
  result="$(python3 -c "
import json, glob, sys, os, re

root = sys.argv[1]
config_file = sys.argv[2]

# Read patterns from config
patterns = ['TODO', 'FIXME', 'HACK', 'XXX']
try:
    with open(config_file, 'r') as f:
        cfg = json.load(f)
    custom = cfg.get('meta_agents', {}).get('blackhawk_foxtrot', {}).get('codehealth_patterns', None)
    if custom:
        patterns = custom
except Exception:
    pass

findings = []
pattern_re = re.compile(r'\b(' + '|'.join(re.escape(p) for p in patterns) + r')\b', re.IGNORECASE)

scan_globs = [
    os.path.join(root, 'lib', '*.sh'),
    os.path.join(root, 'bin', '*'),
    os.path.join(root, 'agents', 'prompts', '*.md'),
]

counts_by_pattern = {p: 0 for p in patterns}
files_with_issues = []

for g in scan_globs:
    for filepath in sorted(glob.glob(g)):
        if os.path.isdir(filepath):
            continue
        try:
            with open(filepath, 'r', errors='replace') as f:
                lines = f.readlines()
        except Exception:
            continue

        file_hits = []
        for lineno, line in enumerate(lines, 1):
            matches = pattern_re.findall(line)
            for m in matches:
                mu = m.upper()
                if mu in counts_by_pattern:
                    counts_by_pattern[mu] += 1
                file_hits.append({'line': lineno, 'pattern': mu, 'text': line.strip()[:120]})

        if file_hits:
            files_with_issues.append({
                'file': os.path.relpath(filepath, root),
                'count': len(file_hits),
                'hits': file_hits[:5]  # limit to first 5 per file
            })

total = sum(counts_by_pattern.values())
if total > 0:
    detail_parts = [f'{p}={c}' for p, c in counts_by_pattern.items() if c > 0]
    severity = 'warning' if total > 10 else 'info'
    findings.append({
        'type': 'codehealth_summary',
        'detail': f'{total} code health markers found: {\" \".join(detail_parts)} across {len(files_with_issues)} file(s)',
        'severity': severity,
        'total': total,
        'by_pattern': counts_by_pattern,
        'file_count': len(files_with_issues),
        'files': files_with_issues[:20]  # limit to top 20 files
    })

worst = 'ok'
for f in findings:
    if f.get('severity') == 'critical': worst = 'critical'; break
    elif f.get('severity') == 'warning': worst = 'warning'
print(json.dumps({'status': worst, 'findings': findings}))
" "$root_py" "$config_py" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _FOXTROT_CODEHEALTH_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _FOXTROT_CODEHEALTH_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Scanner: Plan Validation
# ---------------------------------------------------------------------------
_foxtrot_scan_plans() {
  local root; root="$(_foxtrot_project_root)"
  local root_py; root_py="$(_foxtrot_native_path "$root")"
  local tasks_dir="$root/tasks/features"
  local tasks_dir_py; tasks_dir_py="$(_foxtrot_native_path "$tasks_dir")"

  local result
  result="$(python3 -c "
import json, glob, sys, os

tasks_dir = sys.argv[1]
root = sys.argv[2]

findings = []

if not os.path.isdir(tasks_dir):
    print(json.dumps({'status': 'ok', 'findings': []}))
    sys.exit(0)

for plan_file in sorted(glob.glob(os.path.join(tasks_dir, '*/plan.json'))):
    try:
        with open(plan_file, 'r') as f:
            plan = json.load(f)
    except Exception as e:
        findings.append({
            'type': 'invalid_plan',
            'detail': f'Plan file {os.path.relpath(plan_file, root)} is not valid JSON: {str(e)[:80]}',
            'severity': 'warning',
            'file': os.path.relpath(plan_file, root)
        })
        continue

    feature_dir = os.path.dirname(plan_file)
    feature = os.path.basename(feature_dir)

    # Check wave structure
    waves = plan.get('waves', [])
    tasks = plan.get('tasks', [])

    if not waves and not tasks:
        findings.append({
            'type': 'empty_plan',
            'detail': f'Plan for {feature} has no waves or tasks',
            'severity': 'warning',
            'file': os.path.relpath(plan_file, root)
        })
        continue

    # Check for referenced files
    for task in tasks:
        ref_files = task.get('files', []) + task.get('referenced_files', [])
        for rf in ref_files:
            full_path = os.path.join(root, rf) if not os.path.isabs(rf) else rf
            if not os.path.exists(full_path):
                findings.append({
                    'type': 'missing_reference',
                    'detail': f'Plan {feature} references non-existent file: {rf}',
                    'severity': 'info',
                    'feature': feature,
                    'file': os.path.relpath(plan_file, root)
                })

    # Check task dependencies
    task_ids = {t.get('id', '') for t in tasks if t.get('id')}
    for task in tasks:
        deps = task.get('depends_on', [])
        for dep in deps:
            if dep not in task_ids:
                findings.append({
                    'type': 'orphan_dependency',
                    'detail': f'Task {task.get(\"id\",\"?\")} in {feature} depends on non-existent task: {dep}',
                    'severity': 'warning',
                    'feature': feature,
                    'file': os.path.relpath(plan_file, root)
                })

worst = 'ok'
for f in findings:
    if f.get('severity') == 'critical': worst = 'critical'; break
    elif f.get('severity') == 'warning': worst = 'warning'
print(json.dumps({'status': worst, 'findings': findings}))
" "$tasks_dir_py" "$root_py" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _FOXTROT_PLANVAL_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _FOXTROT_PLANVAL_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Scanner: Implementation Readiness
# ---------------------------------------------------------------------------
_foxtrot_scan_readiness() {
  local root; root="$(_foxtrot_project_root)"
  local root_py; root_py="$(_foxtrot_native_path "$root")"
  local tasks_dir="$root/tasks/features"
  local tasks_dir_py; tasks_dir_py="$(_foxtrot_native_path "$tasks_dir")"
  local state_dir="$root/logs/agents"
  local state_dir_py; state_dir_py="$(_foxtrot_native_path "$state_dir")"

  local result
  result="$(python3 -c "
import json, glob, sys, os

tasks_dir = sys.argv[1]
state_dir = sys.argv[2]
root = sys.argv[3]

findings = []

if not os.path.isdir(tasks_dir):
    print(json.dumps({'status': 'ok', 'findings': []}))
    sys.exit(0)

# Collect existing pipeline states
active_features = set()
if os.path.isdir(state_dir):
    for sf in glob.glob(os.path.join(state_dir, 'pipeline-*.state.json')):
        try:
            with open(sf, 'r') as f:
                d = json.load(f)
            feat = d.get('feature', '')
            if feat:
                active_features.add(feat)
        except Exception:
            continue

# Find features with plans but no pipeline state
ready_count = 0
not_ready_count = 0

for plan_file in sorted(glob.glob(os.path.join(tasks_dir, '*/plan.json'))):
    feature_dir = os.path.dirname(plan_file)
    feature = os.path.basename(feature_dir)

    if feature in active_features:
        continue  # Already started

    # Check if brief exists
    brief_exists = os.path.exists(os.path.join(feature_dir, 'brief.md'))

    # Check if plan is valid
    try:
        with open(plan_file, 'r') as f:
            plan = json.load(f)
        has_tasks = bool(plan.get('tasks', []) or plan.get('waves', []))
    except Exception:
        has_tasks = False

    if brief_exists and has_tasks:
        ready_count += 1
        findings.append({
            'type': 'ready_feature',
            'detail': f'Feature {feature} has plan + brief but no pipeline state -- ready to start',
            'severity': 'info',
            'feature': feature,
            'file': os.path.relpath(plan_file, root)
        })
    elif not brief_exists:
        not_ready_count += 1
        findings.append({
            'type': 'missing_brief',
            'detail': f'Feature {feature} has plan but no brief.md -- not ready',
            'severity': 'info',
            'feature': feature,
            'file': os.path.relpath(plan_file, root)
        })

if ready_count > 0:
    findings.insert(0, {
        'type': 'readiness_summary',
        'detail': f'{ready_count} feature(s) ready to start, {not_ready_count} missing prerequisites',
        'severity': 'info',
        'ready': ready_count,
        'not_ready': not_ready_count
    })

worst = 'ok'
for f in findings:
    if f.get('severity') == 'critical': worst = 'critical'; break
    elif f.get('severity') == 'warning': worst = 'warning'
print(json.dumps({'status': worst, 'findings': findings}))
" "$tasks_dir_py" "$state_dir_py" "$root_py" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _FOXTROT_IMPLREADY_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _FOXTROT_IMPLREADY_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Report writer
# ---------------------------------------------------------------------------
_foxtrot_write_report() {
  local root; root="$(_foxtrot_project_root)"
  local report_dir="$root/logs/agents"
  local report_dir_py; report_dir_py="$(_foxtrot_native_path "$report_dir")"
  local ts; ts="$(_foxtrot_timestamp_id)"
  local report_file="$report_dir/foxtrot-report-${ts}.json"
  local report_file_py; report_file_py="$(_foxtrot_native_path "$report_file")"
  local overall="$1"

  mkdir -p "$report_dir"

  python3 -c "
import json, sys, glob, os
from datetime import datetime, timezone

report_file = sys.argv[1]; report_dir = sys.argv[2]; overall = sys.argv[3]
quickfix_s = sys.argv[4]; quickfix_f = sys.argv[5]
codehealth_s = sys.argv[6]; codehealth_f = sys.argv[7]
planval_s = sys.argv[8]; planval_f = sys.argv[9]
implready_s = sys.argv[10]; implready_f = sys.argv[11]

now = datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')
all_f = json.loads(quickfix_f) + json.loads(codehealth_f) + json.loads(planval_f) + json.loads(implready_f)

report = {
    'agent': 'foxtrot',
    'report_id': 'FX-' + os.path.basename(report_file).replace('foxtrot-report-','').replace('.json',''),
    'timestamp': now,
    'scanners': {
        'quickfix_detection': {'status': quickfix_s, 'findings': json.loads(quickfix_f)},
        'code_health': {'status': codehealth_s, 'findings': json.loads(codehealth_f)},
        'plan_validation': {'status': planval_s, 'findings': json.loads(planval_f)},
        'implementation_readiness': {'status': implready_s, 'findings': json.loads(implready_f)}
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

reports = sorted(glob.glob(os.path.join(report_dir, 'foxtrot-report-*.json')))
while len(reports) > 50: os.remove(reports.pop(0))

print(report_file)
" "$report_file_py" "$report_dir_py" "$overall" \
  "$_FOXTROT_QUICKFIX_STATUS" "$_FOXTROT_QUICKFIX_FINDINGS" \
  "$_FOXTROT_CODEHEALTH_STATUS" "$_FOXTROT_CODEHEALTH_FINDINGS" \
  "$_FOXTROT_PLANVAL_STATUS" "$_FOXTROT_PLANVAL_FINDINGS" \
  "$_FOXTROT_IMPLREADY_STATUS" "$_FOXTROT_IMPLREADY_FINDINGS"
}

# ---------------------------------------------------------------------------
# Card creator
# ---------------------------------------------------------------------------
_foxtrot_create_cards() {
  local root; root="$(_foxtrot_project_root)"
  local cards_dir="$root/logs/warroom/cards"
  local cards_dir_py; cards_dir_py="$(_foxtrot_native_path "$cards_dir")"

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
    title = f'[Foxtrot] {ft.replace(\"_\",\" \").title()}'
    if title in existing_titles: continue
    worst_sev = 'critical' if any(f.get('severity')=='critical' for f in findings) else 'warning'
    priority = 'high' if worst_sev == 'critical' else 'medium'
    lines = [f'Foxtrot engineering scanner detected {len(findings)} finding(s):','']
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
        'tags': ['foxtrot','engineering',ft], 'source_agent': 'blackhawk-foxtrot',
        'source_feature': None
    }
    atomic_write_json(filepath, card)
    created.append(card_id)

if created: print(f'[foxtrot] Created {len(created)} War Room card(s): {\" \".join(created)}')
else: print('[foxtrot] No new cards created')
" "$cards_dir_py" \
  "$_FOXTROT_QUICKFIX_FINDINGS" "$_FOXTROT_CODEHEALTH_FINDINGS" \
  "$_FOXTROT_PLANVAL_FINDINGS" "$_FOXTROT_IMPLREADY_FINDINGS"
}

# ---------------------------------------------------------------------------
# Human-readable report: Code Health
# ---------------------------------------------------------------------------
foxtrot_generate_health_report() {
  local root; root="$(_foxtrot_project_root)"

  _foxtrot_scan_codehealth

  python3 -c "
import json, sys

findings = json.loads(sys.argv[1])

print('=' * 60)
print('  CODE HEALTH REPORT')
print('=' * 60)
print()

for f in findings:
    if f.get('type') == 'codehealth_summary':
        print(f'Total markers: {f.get(\"total\", 0)}')
        print(f'Files affected: {f.get(\"file_count\", 0)}')
        by_p = f.get('by_pattern', {})
        if by_p:
            print('By pattern:')
            for p, c in by_p.items():
                if c > 0:
                    print(f'  {p}: {c}')
        print()
        files = f.get('files', [])
        if files:
            print('Top files:')
            for fi in files[:10]:
                print(f'  {fi.get(\"file\",\"?\")} ({fi.get(\"count\",0)} hits)')
                for h in fi.get('hits', [])[:3]:
                    print(f'    L{h.get(\"line\",\"?\")}: [{h.get(\"pattern\",\"?\")}] {h.get(\"text\",\"\")}')
            print()

if not findings:
    print('  No code health issues found.')
    print()

print('=' * 60)
" "$_FOXTROT_CODEHEALTH_FINDINGS"
}

# ---------------------------------------------------------------------------
# Human-readable report: Implementation Readiness
# ---------------------------------------------------------------------------
foxtrot_generate_readiness_report() {
  local root; root="$(_foxtrot_project_root)"

  _foxtrot_scan_readiness

  python3 -c "
import json, sys

findings = json.loads(sys.argv[1])

print('=' * 60)
print('  IMPLEMENTATION READINESS REPORT')
print('=' * 60)
print()

summary = [f for f in findings if f.get('type') == 'readiness_summary']
if summary:
    s = summary[0]
    print(f'Ready to start: {s.get(\"ready\", 0)}')
    print(f'Missing prerequisites: {s.get(\"not_ready\", 0)}')
    print()

ready = [f for f in findings if f.get('type') == 'ready_feature']
if ready:
    print('READY:')
    for f in ready:
        print(f'  [OK] {f.get(\"feature\",\"?\")} -- {f.get(\"detail\",\"\")}')
    print()

missing = [f for f in findings if f.get('type') == 'missing_brief']
if missing:
    print('NOT READY:')
    for f in missing:
        print(f'  [--] {f.get(\"feature\",\"?\")} -- {f.get(\"detail\",\"\")}')
    print()

if not findings:
    print('  No features with plans found.')
    print()

print('=' * 60)
" "$_FOXTROT_IMPLREADY_FINDINGS"
}

# ---------------------------------------------------------------------------
# Main entry point
# ---------------------------------------------------------------------------
foxtrot_scan_all() {
  local dry_run=0
  [[ "${1:-}" == "--dry-run" || "${1:-}" == "1" ]] && dry_run=1

  _foxtrot_scan_quickfix
  _foxtrot_scan_codehealth
  _foxtrot_scan_plans
  _foxtrot_scan_readiness

  local overall
  overall="$(_foxtrot_worst_status "$_FOXTROT_QUICKFIX_STATUS" "$_FOXTROT_CODEHEALTH_STATUS" "$_FOXTROT_PLANVAL_STATUS" "$_FOXTROT_IMPLREADY_STATUS")"

  local report_file
  report_file="$(_foxtrot_write_report "$overall")"

  if [[ $dry_run -eq 0 ]]; then
    _foxtrot_create_cards
  fi

  local mode="Scan"
  [[ $dry_run -eq 1 ]] && mode="DRY RUN"
  echo "[foxtrot] ${mode} complete: quickfix=${_FOXTROT_QUICKFIX_STATUS} codehealth=${_FOXTROT_CODEHEALTH_STATUS} plans=${_FOXTROT_PLANVAL_STATUS} readiness=${_FOXTROT_IMPLREADY_STATUS} overall=${overall}"
  if [[ -n "${report_file:-}" ]]; then
    echo "[foxtrot] Report: ${report_file}"
  fi
}
