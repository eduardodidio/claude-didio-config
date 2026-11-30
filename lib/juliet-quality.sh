#!/usr/bin/env bash
# juliet-quality.sh -- Black Hawk Juliet quality intelligence scanner library.
#
# Source this file (do NOT execute directly):
#   source "$DIDIO_HOME/lib/juliet-quality.sh"
#
# Scanners:
#   _juliet_scan_coverage     Test coverage analysis (test-to-source mapping)
#   _juliet_scan_flaky        Flaky test detection (inconsistent results)
#   _juliet_scan_gates        Quality gate checks (threshold validation)
#   _juliet_scan_regression   Regression prediction (changed modules at risk)
#
# Main entry:
#   juliet_scan_all [--dry-run]   Run all scanners, write report, create cards

# -- Resolve lib dir for didio_filelock --
_JULIET_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export PYTHONPATH="${_JULIET_LIB_DIR}${PYTHONPATH:+:$PYTHONPATH}"

_juliet_project_root() {
  if [[ -n "${DIDIO_PROJECT_ROOT:-}" ]]; then echo "$DIDIO_PROJECT_ROOT"
  elif [[ -n "${PROJECT_ROOT:-}" ]]; then echo "$PROJECT_ROOT"
  else echo "$PWD"; fi
}

_juliet_native_path() {
  if command -v cygpath &>/dev/null; then cygpath -m "$1"; else echo "$1"; fi
}

# Scanner result variables
_JULIET_COVERAGE_STATUS="ok";     _JULIET_COVERAGE_FINDINGS="[]"
_JULIET_FLAKY_STATUS="ok";        _JULIET_FLAKY_FINDINGS="[]"
_JULIET_GATES_STATUS="ok";        _JULIET_GATES_FINDINGS="[]"
_JULIET_REGRESSION_STATUS="ok";   _JULIET_REGRESSION_FINDINGS="[]"

_juliet_now_iso() { date -u +"%Y-%m-%dT%H:%M:%SZ"; }
_juliet_timestamp_id() { date -u +"%Y%m%d-%H%M%S"; }

_juliet_worst_status() {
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
# Scanner: Test Coverage Analysis
# ---------------------------------------------------------------------------
_juliet_scan_coverage() {
  local root; root="$(_juliet_project_root)"
  local root_py; root_py="$(_juliet_native_path "$root")"

  local result
  result="$(python3 -c "
import json, glob, sys, os, re

root = sys.argv[1]
findings = []

# Collect source modules
source_files = []
for pattern in ['lib/*.sh', 'bin/*']:
    for f in sorted(glob.glob(os.path.join(root, pattern))):
        if os.path.isfile(f) and not f.endswith('.pyc'):
            source_files.append(os.path.relpath(f, root))

# Collect test files
test_files = sorted(glob.glob(os.path.join(root, 'tests', 'F*-*.sh')))

if not source_files:
    findings.append({
        'type': 'no_source_files',
        'detail': 'No source files found in lib/*.sh or bin/*',
        'severity': 'info'
    })
    print(json.dumps({'status': 'ok', 'findings': findings}))
    sys.exit(0)

# Read all test file contents for reference matching
test_contents = {}
for tf in test_files:
    try:
        with open(tf, 'r', errors='replace') as fh:
            test_contents[tf] = fh.read()
    except Exception:
        pass

# Map source files to whether they have tests
tested = []
untested = []

for src in source_files:
    src_basename = os.path.basename(src)
    src_name = os.path.splitext(src_basename)[0]  # e.g., 'echo-communications'

    has_test = False
    # Check 1: naming convention (test file contains source name)
    for tf in test_files:
        tf_basename = os.path.basename(tf).lower()
        if src_name.lower().replace('-', '') in tf_basename.replace('-', ''):
            has_test = True
            break

    # Check 2: grep test files for source file references
    if not has_test:
        for tf, content in test_contents.items():
            if src_basename in content or src in content:
                has_test = True
                break

    if has_test:
        tested.append(src)
    else:
        untested.append(src)

total = len(source_files)
tested_count = len(tested)
coverage_pct = round(tested_count / total * 100, 1) if total > 0 else 0

untested_str = ', '.join(untested[:10])
if len(untested) > 10:
    untested_str += f' (+{len(untested)-10} more)'

findings.append({
    'type': 'coverage_summary',
    'detail': f'Coverage: {coverage_pct}% ({tested_count}/{total} modules). Untested: {untested_str}' if untested else f'Coverage: {coverage_pct}% ({tested_count}/{total} modules). All modules have tests.',
    'severity': 'info',
    'metrics': {
        'total_source_files': total,
        'tested_files': tested_count,
        'untested_files': len(untested),
        'coverage_pct': coverage_pct,
        'test_file_count': len(test_files)
    },
    'untested': untested[:20]
})

worst = 'ok'
if coverage_pct < 50:
    worst = 'warning'
    findings.append({
        'type': 'low_coverage',
        'detail': f'Test coverage {coverage_pct}% is below 50% threshold',
        'severity': 'warning'
    })

print(json.dumps({'status': worst, 'findings': findings}))
" "$root_py" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _JULIET_COVERAGE_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _JULIET_COVERAGE_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Scanner: Flaky Test Detection
# ---------------------------------------------------------------------------
_juliet_scan_flaky() {
  local root; root="$(_juliet_project_root)"
  local root_py; root_py="$(_juliet_native_path "$root")"
  local state_dir="$root/logs/agents"
  local state_dir_py; state_dir_py="$(_juliet_native_path "$state_dir")"

  local result
  result="$(python3 -c "
import json, glob, sys, os

state_dir = sys.argv[1]
root = sys.argv[2]
findings = []

if not os.path.isdir(state_dir):
    findings.append({
        'type': 'insufficient_data',
        'detail': 'No pipeline state directory found -- insufficient data for flaky detection',
        'severity': 'info'
    })
    print(json.dumps({'status': 'ok', 'findings': findings}))
    sys.exit(0)

# Collect per-feature test results across pipeline runs
# Each pipeline state may have stages with test outcomes
feature_results = {}  # feature -> list of exit_codes

for f in sorted(glob.glob(os.path.join(state_dir, 'pipeline-*.state.json'))):
    try:
        with open(f, 'r') as fh:
            d = json.load(fh)
    except Exception:
        continue

    feature = d.get('feature', '')
    if not feature:
        continue

    exit_code = d.get('exit_code')
    status = d.get('status', '')

    # Track test results per feature
    if feature not in feature_results:
        feature_results[feature] = []

    # Look for QA stage results specifically
    stages = d.get('stages', {})
    qa_stage = stages.get('qa', {})
    if isinstance(qa_stage, dict) and qa_stage.get('status'):
        feature_results[feature].append({
            'pipeline_file': os.path.basename(f),
            'qa_status': qa_stage.get('status', 'unknown'),
            'exit_code': qa_stage.get('exit_code', exit_code),
            'overall_status': status
        })
    elif exit_code is not None:
        feature_results[feature].append({
            'pipeline_file': os.path.basename(f),
            'qa_status': 'inferred',
            'exit_code': exit_code,
            'overall_status': status
        })

# Detect flaky: features with inconsistent results
flaky_features = []
for feature, results in feature_results.items():
    if len(results) < 2:
        continue

    exit_codes = [r.get('exit_code') for r in results if r.get('exit_code') is not None]
    if not exit_codes:
        continue

    # Flaky = has both pass (0) and fail (non-0) results
    has_pass = any(ec == 0 for ec in exit_codes)
    has_fail = any(ec != 0 for ec in exit_codes)

    if has_pass and has_fail:
        flaky_features.append({
            'feature': feature,
            'runs': len(results),
            'pass_count': sum(1 for ec in exit_codes if ec == 0),
            'fail_count': sum(1 for ec in exit_codes if ec != 0)
        })

if flaky_features:
    flaky_names = ', '.join(ff['feature'] for ff in flaky_features[:5])
    findings.append({
        'type': 'flaky_tests',
        'detail': f'{len(flaky_features)} flaky test(s) detected: {flaky_names}',
        'severity': 'warning',
        'flaky': flaky_features
    })
elif not feature_results or all(len(v) < 2 for v in feature_results.values()):
    findings.append({
        'type': 'insufficient_data',
        'detail': f'Insufficient multi-run data for flaky detection ({len(feature_results)} features, all single-run)',
        'severity': 'info'
    })
else:
    findings.append({
        'type': 'no_flaky',
        'detail': f'No flaky tests detected across {len(feature_results)} features',
        'severity': 'info'
    })

worst = 'ok'
for f in findings:
    if f.get('severity') == 'critical': worst = 'critical'; break
    elif f.get('severity') == 'warning': worst = 'warning'
print(json.dumps({'status': worst, 'findings': findings}))
" "$state_dir_py" "$root_py" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _JULIET_FLAKY_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _JULIET_FLAKY_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Scanner: Quality Gates
# ---------------------------------------------------------------------------
_juliet_scan_gates() {
  local root; root="$(_juliet_project_root)"
  local root_py; root_py="$(_juliet_native_path "$root")"
  local config_file="$root/didio.config.json"
  local config_py; config_py="$(_juliet_native_path "$config_file")"
  local state_dir="$root/logs/agents"
  local state_dir_py; state_dir_py="$(_juliet_native_path "$state_dir")"
  local tests_dir="$root/tests"
  local tests_dir_py; tests_dir_py="$(_juliet_native_path "$tests_dir")"

  local result
  result="$(python3 -c "
import json, glob, sys, os
from datetime import datetime, timezone, timedelta

config_file = sys.argv[1]
state_dir = sys.argv[2]
tests_dir = sys.argv[3]
root = sys.argv[4]

findings = []
gates = {}

# Read gate thresholds from config
try:
    with open(config_file, 'r') as f:
        cfg = json.load(f)
    gates = cfg.get('meta_agents', {}).get('blackhawk_juliet', {}).get('gates', {})
except Exception:
    pass

min_coverage = gates.get('min_coverage_pct', 70)
max_flaky = gates.get('max_flaky_pct', 5)
max_cycle_time = gates.get('max_cycle_time_minutes', 60)
min_test_count = gates.get('min_test_count', 100)

# Measure actual coverage
source_files = []
for pattern in ['lib/*.sh', 'bin/*']:
    for f in sorted(glob.glob(os.path.join(root, pattern))):
        if os.path.isfile(f) and not f.endswith('.pyc'):
            source_files.append(os.path.relpath(f, root))

test_files = sorted(glob.glob(os.path.join(tests_dir, 'F*-*.sh')))
test_contents = {}
for tf in test_files:
    try:
        with open(tf, 'r', errors='replace') as fh:
            test_contents[tf] = fh.read()
    except Exception:
        pass

tested_count = 0
for src in source_files:
    src_basename = os.path.basename(src)
    src_name = os.path.splitext(src_basename)[0]
    for tf in test_files:
        tf_basename = os.path.basename(tf).lower()
        if src_name.lower().replace('-', '') in tf_basename.replace('-', ''):
            tested_count += 1
            break
    else:
        for tf, content in test_contents.items():
            if src_basename in content or src in content:
                tested_count += 1
                break

actual_coverage = round(tested_count / len(source_files) * 100, 1) if source_files else 0

# Measure flaky rate (from pipeline states)
feature_results = {}
cycle_times = []

for f in sorted(glob.glob(os.path.join(state_dir, 'pipeline-*.state.json'))):
    try:
        with open(f, 'r') as fh:
            d = json.load(fh)
    except Exception:
        continue

    feature = d.get('feature', '')
    exit_code = d.get('exit_code')
    if feature and exit_code is not None:
        feature_results.setdefault(feature, []).append(exit_code)

    # Compute cycle time
    created = d.get('created_at', '')
    updated = d.get('updated_at', '')
    if created and updated:
        try:
            c = datetime.fromisoformat(created.replace('Z', '+00:00'))
            u = datetime.fromisoformat(updated.replace('Z', '+00:00'))
            cycle_min = (u - c).total_seconds() / 60
            if cycle_min > 0:
                cycle_times.append(cycle_min)
        except Exception:
            pass

flaky_count = sum(1 for codes in feature_results.values()
                  if len(codes) >= 2 and any(c == 0 for c in codes) and any(c != 0 for c in codes))
total_multi_run = sum(1 for codes in feature_results.values() if len(codes) >= 2)
actual_flaky_pct = round(flaky_count / total_multi_run * 100, 1) if total_multi_run > 0 else 0

actual_cycle_time = round(sum(cycle_times) / len(cycle_times), 1) if cycle_times else 0
actual_test_count = len(test_files)

# Check each gate
gate_results = []

# Gate 1: Coverage
coverage_pass = actual_coverage >= min_coverage
gate_results.append({
    'gate': 'min_coverage_pct',
    'threshold': min_coverage,
    'actual': actual_coverage,
    'pass': coverage_pass,
    'unit': '%'
})

# Gate 2: Flaky rate
flaky_pass = actual_flaky_pct <= max_flaky
gate_results.append({
    'gate': 'max_flaky_pct',
    'threshold': max_flaky,
    'actual': actual_flaky_pct,
    'pass': flaky_pass,
    'unit': '%'
})

# Gate 3: Cycle time
cycle_pass = actual_cycle_time <= max_cycle_time if actual_cycle_time > 0 else True
gate_results.append({
    'gate': 'max_cycle_time_minutes',
    'threshold': max_cycle_time,
    'actual': actual_cycle_time,
    'pass': cycle_pass,
    'unit': 'min'
})

# Gate 4: Test count
count_pass = actual_test_count >= min_test_count
gate_results.append({
    'gate': 'min_test_count',
    'threshold': min_test_count,
    'actual': actual_test_count,
    'pass': count_pass,
    'unit': 'tests'
})

passed = sum(1 for g in gate_results if g['pass'])
failed = len(gate_results) - passed
failed_names = ', '.join(g['gate'] for g in gate_results if not g['pass'])

findings.append({
    'type': 'gates_summary',
    'detail': f'Quality gates: {passed}/{len(gate_results)} passed' + (f'. Failed: {failed_names}' if failed_names else ''),
    'severity': 'warning' if failed > 0 else 'info',
    'gates': gate_results,
    'passed': passed,
    'failed': failed
})

for g in gate_results:
    if not g['pass']:
        findings.append({
            'type': 'gate_failure',
            'detail': f'Gate {g[\"gate\"]} failed: actual={g[\"actual\"]}{g[\"unit\"]}, threshold={g[\"threshold\"]}{g[\"unit\"]}',
            'severity': 'warning',
            'gate': g['gate'],
            'threshold': g['threshold'],
            'actual': g['actual']
        })

worst = 'ok'
for f in findings:
    if f.get('severity') == 'critical': worst = 'critical'; break
    elif f.get('severity') == 'warning': worst = 'warning'
print(json.dumps({'status': worst, 'findings': findings}))
" "$config_py" "$state_dir_py" "$tests_dir_py" "$root_py" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _JULIET_GATES_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _JULIET_GATES_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Scanner: Regression Prediction
# ---------------------------------------------------------------------------
_juliet_scan_regression() {
  local root; root="$(_juliet_project_root)"
  local root_py; root_py="$(_juliet_native_path "$root")"
  local config_file="$root/didio.config.json"
  local config_py; config_py="$(_juliet_native_path "$config_file")"
  local state_dir="$root/logs/agents"
  local state_dir_py; state_dir_py="$(_juliet_native_path "$state_dir")"

  local result
  result="$(python3 -c "
import json, glob, sys, os

root = sys.argv[1]
config_file = sys.argv[2]
state_dir = sys.argv[3]

findings = []

# Read lookback config
lookback = 5
try:
    with open(config_file, 'r') as f:
        cfg = json.load(f)
    lookback = cfg.get('meta_agents', {}).get('blackhawk_juliet', {}).get('regression_lookback_features', 5)
except Exception:
    pass

if not os.path.isdir(state_dir):
    findings.append({
        'type': 'no_change_data',
        'detail': 'No pipeline state directory -- cannot predict regressions',
        'severity': 'info'
    })
    print(json.dumps({'status': 'ok', 'findings': findings}))
    sys.exit(0)

# Collect recent pipeline states
pipelines = []
for f in sorted(glob.glob(os.path.join(state_dir, 'pipeline-*.state.json'))):
    try:
        with open(f, 'r') as fh:
            d = json.load(fh)
        d['_file'] = f
        pipelines.append(d)
    except Exception:
        continue

if not pipelines:
    findings.append({
        'type': 'no_change_data',
        'detail': 'No pipeline state files found -- cannot predict regressions',
        'severity': 'info'
    })
    print(json.dumps({'status': 'ok', 'findings': findings}))
    sys.exit(0)

# Sort by updated_at descending, take last N features
def sort_key(p):
    try:
        return p.get('updated_at', '')
    except:
        return ''

pipelines.sort(key=sort_key, reverse=True)
recent = pipelines[:lookback]

# Collect test files for reference
test_files = sorted(glob.glob(os.path.join(root, 'tests', 'F*-*.sh')))
test_basenames = [os.path.basename(tf).lower() for tf in test_files]

# Analyze recent features for regression risks
risks = []
for p in recent:
    feature = p.get('feature', '')
    exit_code = p.get('exit_code')
    status = p.get('status', '')
    changed_files = p.get('changed_files', [])

    if not feature:
        continue

    # Check if feature has associated test
    feature_lower = feature.lower()
    has_test = any(feature_lower in tb for tb in test_basenames)

    # Risk: changed module without tests
    if changed_files:
        untested_changes = []
        for cf in changed_files:
            cf_base = os.path.basename(cf)
            cf_name = os.path.splitext(cf_base)[0].lower()
            tested = any(cf_name.replace('-', '') in tb.replace('-', '') for tb in test_basenames)
            if not tested and (cf.startswith('lib/') or cf.startswith('bin/')):
                untested_changes.append(cf)

        if untested_changes:
            risks.append({
                'feature': feature,
                'type': 'untested_change',
                'detail': f'{feature}: changed {len(untested_changes)} module(s) without tests: {', '.join(untested_changes[:3])}',
                'files': untested_changes[:5]
            })

    # Risk: recently failed feature
    if status == 'failed' or (exit_code is not None and exit_code != 0 and exit_code != 2):
        risks.append({
            'feature': feature,
            'type': 'recent_failure',
            'detail': f'{feature} failed in last run (exit_code={exit_code}) -- regression risk',
            'files': changed_files[:5] if changed_files else []
        })

    # Risk: feature without test file
    if not has_test:
        risks.append({
            'feature': feature,
            'type': 'no_feature_test',
            'detail': f'{feature} has no corresponding test file (tests/{feature}-*.sh)',
            'files': []
        })

if risks:
    risk_names = ', '.join(set(r['feature'] for r in risks[:5]))
    findings.append({
        'type': 'regression_risks',
        'detail': f'{len(risks)} regression risk(s) in recent features: {risk_names}',
        'severity': 'warning',
        'risks': risks[:10]
    })
else:
    findings.append({
        'type': 'no_regression_risk',
        'detail': f'No regression risks detected in last {len(recent)} features',
        'severity': 'info'
    })

worst = 'ok'
for f in findings:
    if f.get('severity') == 'critical': worst = 'critical'; break
    elif f.get('severity') == 'warning': worst = 'warning'
print(json.dumps({'status': worst, 'findings': findings}))
" "$root_py" "$config_py" "$state_dir_py" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _JULIET_REGRESSION_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _JULIET_REGRESSION_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Report writer
# ---------------------------------------------------------------------------
_juliet_write_report() {
  local root; root="$(_juliet_project_root)"
  local report_dir="$root/logs/agents"
  local report_dir_py; report_dir_py="$(_juliet_native_path "$report_dir")"
  local ts; ts="$(_juliet_timestamp_id)"
  local report_file="$report_dir/juliet-report-${ts}.json"
  local report_file_py; report_file_py="$(_juliet_native_path "$report_file")"
  local overall="$1"

  mkdir -p "$report_dir"

  python3 -c "
import json, sys, glob, os
from datetime import datetime, timezone

report_file = sys.argv[1]; report_dir = sys.argv[2]; overall = sys.argv[3]
coverage_s = sys.argv[4]; coverage_f = sys.argv[5]
flaky_s = sys.argv[6]; flaky_f = sys.argv[7]
gates_s = sys.argv[8]; gates_f = sys.argv[9]
regression_s = sys.argv[10]; regression_f = sys.argv[11]

now = datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')
all_f = json.loads(coverage_f) + json.loads(flaky_f) + json.loads(gates_f) + json.loads(regression_f)

report = {
    'agent': 'juliet',
    'report_id': 'JL-' + os.path.basename(report_file).replace('juliet-report-','').replace('.json',''),
    'timestamp': now,
    'scanners': {
        'coverage': {'status': coverage_s, 'findings': json.loads(coverage_f)},
        'flaky': {'status': flaky_s, 'findings': json.loads(flaky_f)},
        'gates': {'status': gates_s, 'findings': json.loads(gates_f)},
        'regression': {'status': regression_s, 'findings': json.loads(regression_f)}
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

reports = sorted(glob.glob(os.path.join(report_dir, 'juliet-report-*.json')))
while len(reports) > 50: os.remove(reports.pop(0))

print(report_file)
" "$report_file_py" "$report_dir_py" "$overall" \
  "$_JULIET_COVERAGE_STATUS" "$_JULIET_COVERAGE_FINDINGS" \
  "$_JULIET_FLAKY_STATUS" "$_JULIET_FLAKY_FINDINGS" \
  "$_JULIET_GATES_STATUS" "$_JULIET_GATES_FINDINGS" \
  "$_JULIET_REGRESSION_STATUS" "$_JULIET_REGRESSION_FINDINGS"
}

# ---------------------------------------------------------------------------
# Card creator
# ---------------------------------------------------------------------------
_juliet_create_cards() {
  local root; root="$(_juliet_project_root)"
  local cards_dir="$root/logs/warroom/cards"
  local cards_dir_py; cards_dir_py="$(_juliet_native_path "$cards_dir")"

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
    title = f'[Juliet] {ft.replace(\"_\",\" \").title()}'
    if title in existing_titles: continue
    worst_sev = 'critical' if any(f.get('severity')=='critical' for f in findings) else 'warning'
    priority = 'high' if worst_sev == 'critical' else 'medium'
    lines = [f'Juliet quality scanner detected {len(findings)} finding(s):','']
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
        'tags': ['juliet','quality',ft], 'source_agent': 'blackhawk-juliet',
        'source_feature': None
    }
    atomic_write_json(filepath, card)
    created.append(card_id)

if created: print(f'[juliet] Created {len(created)} War Room card(s): {\" \".join(created)}')
else: print('[juliet] No new cards created')
" "$cards_dir_py" \
  "$_JULIET_COVERAGE_FINDINGS" "$_JULIET_FLAKY_FINDINGS" \
  "$_JULIET_GATES_FINDINGS" "$_JULIET_REGRESSION_FINDINGS"
}

# ---------------------------------------------------------------------------
# Human-readable coverage report
# ---------------------------------------------------------------------------
juliet_generate_coverage_report() {
  local root; root="$(_juliet_project_root)"

  _juliet_scan_coverage

  python3 -c "
import json, sys

findings = json.loads(sys.argv[1])

print('=' * 60)
print('  TEST COVERAGE REPORT')
print('=' * 60)
print()

for f in findings:
    if f.get('type') == 'coverage_summary':
        m = f.get('metrics', {})
        print(f'Total source modules: {m.get(\"total_source_files\", 0)}')
        print(f'Tested modules:       {m.get(\"tested_files\", 0)}')
        print(f'Coverage:             {m.get(\"coverage_pct\", 0)}%')
        print(f'Test files:           {m.get(\"test_file_count\", 0)}')
        print()
        untested = f.get('untested', [])
        if untested:
            print('Untested modules:')
            for u in untested:
                print(f'  - {u}')
            print()
    elif f.get('type') == 'low_coverage':
        print(f'WARNING: {f.get(\"detail\",\"\")}')
        print()
    elif f.get('type') == 'no_source_files':
        print('  No source files found.')
        print()

print('=' * 60)
" "$_JULIET_COVERAGE_FINDINGS"
}

# ---------------------------------------------------------------------------
# Human-readable gates report
# ---------------------------------------------------------------------------
juliet_generate_gates_report() {
  local root; root="$(_juliet_project_root)"

  _juliet_scan_gates

  python3 -c "
import json, sys

findings = json.loads(sys.argv[1])

print('=' * 60)
print('  QUALITY GATES REPORT')
print('=' * 60)
print()

for f in findings:
    if f.get('type') == 'gates_summary':
        gates = f.get('gates', [])
        print(f'{\"GATE\":<30} {\"THRESHOLD\":>10} {\"ACTUAL\":>10} {\"RESULT\":>8}')
        print('-' * 60)
        for g in gates:
            result = 'PASS' if g['pass'] else 'FAIL'
            print(f'{g[\"gate\"]:<30} {str(g[\"threshold\"])+g[\"unit\"]:>10} {str(g[\"actual\"])+g[\"unit\"]:>10} {result:>8}')
        print()
        print(f'Passed: {f.get(\"passed\",0)}/{len(gates)}')
        if f.get('failed', 0) > 0:
            print(f'FAILED GATES: {f.get(\"failed\",0)}')
        print()
    elif f.get('type') == 'gate_failure':
        print(f'  FAIL: {f.get(\"detail\",\"\")}')

print('=' * 60)
" "$_JULIET_GATES_FINDINGS"
}

# ---------------------------------------------------------------------------
# Main entry point
# ---------------------------------------------------------------------------
juliet_scan_all() {
  local dry_run=0
  [[ "${1:-}" == "--dry-run" || "${1:-}" == "1" ]] && dry_run=1

  _juliet_scan_coverage
  _juliet_scan_flaky
  _juliet_scan_gates
  _juliet_scan_regression

  local overall
  overall="$(_juliet_worst_status "$_JULIET_COVERAGE_STATUS" "$_JULIET_FLAKY_STATUS" "$_JULIET_GATES_STATUS" "$_JULIET_REGRESSION_STATUS")"

  local report_file
  report_file="$(_juliet_write_report "$overall")"

  if [[ $dry_run -eq 0 ]]; then
    _juliet_create_cards
  fi

  local mode="Scan"
  [[ $dry_run -eq 1 ]] && mode="DRY RUN"
  echo "[juliet] ${mode} complete: coverage=${_JULIET_COVERAGE_STATUS} flaky=${_JULIET_FLAKY_STATUS} gates=${_JULIET_GATES_STATUS} regression=${_JULIET_REGRESSION_STATUS} overall=${overall}"
  if [[ -n "${report_file:-}" ]]; then
    echo "[juliet] Report: ${report_file}"
  fi
}
