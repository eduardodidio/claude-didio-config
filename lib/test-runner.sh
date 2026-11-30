#!/usr/bin/env bash
# test-runner.sh -- Full regression test runner library.
#
# Source this file (do NOT execute directly):
#   source "$DIDIO_HOME/lib/test-runner.sh"
#
# Scanners:
#   _test_scan_coverage    Which features have tests
#   _test_scan_history     Pass rate over time
#   _test_scan_flaky       Tests that flip
#   _test_scan_duration    Slow tests
#
# Main entries:
#   test_discover          Find all test files (tests/F*-*.sh)
#   test_run_one           Run single test file, capture results
#   test_run_all           Batch run all tests
#   test_generate_report   JSON + TAP + markdown report
#   test_compare_history   Compare with previous runs

# -- Resolve lib dir --
_TR_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export PYTHONPATH="${_TR_LIB_DIR}${PYTHONPATH:+:$PYTHONPATH}"

_tr_project_root() {
  if [[ -n "${DIDIO_PROJECT_ROOT:-}" ]]; then echo "$DIDIO_PROJECT_ROOT"
  elif [[ -n "${PROJECT_ROOT:-}" ]]; then echo "$PROJECT_ROOT"
  else echo "$PWD"; fi
}

_native_path() {
  if command -v cygpath &>/dev/null; then cygpath -m "$1"; else echo "$1"; fi
}

_tr_now_iso() { date -u +"%Y-%m-%dT%H:%M:%SZ"; }
_tr_timestamp_id() { date -u +"%Y%m%d-%H%M%S"; }

# ---------------------------------------------------------------------------
# Config helpers
# ---------------------------------------------------------------------------
_tr_config_get() {
  local root; root="$(_tr_project_root)"
  local config_file="$root/didio.config.json"
  local key="$1" default="$2"

  if [[ ! -f "$config_file" ]]; then echo "$default"; return 0; fi

  local config_py; config_py="$(_native_path "$config_file")"
  python3 -c "
import json, sys
try:
    with open(sys.argv[1], 'r') as f: d = json.load(f)
    val = d.get('test_runner', {}).get(sys.argv[2], sys.argv[3])
    print(val)
except: print(sys.argv[3])
" "$config_py" "$key" "$default" 2>/dev/null || echo "$default"
}

# ---------------------------------------------------------------------------
# test_discover -- Find all test files (tests/F*-*.sh)
# Returns JSON array of {file, feature, name}
# ---------------------------------------------------------------------------
test_discover() {
  local root; root="$(_tr_project_root)"
  local root_py; root_py="$(_native_path "$root")"

  python3 -c "
import json, glob, os, sys, re

root = sys.argv[1]
tests_dir = os.path.join(root, 'tests')
results = []

if os.path.isdir(tests_dir):
    for f in sorted(glob.glob(os.path.join(tests_dir, 'F*-*.sh'))):
        basename = os.path.basename(f)
        match = re.match(r'(F\d+)-(.+)\.sh', basename)
        if match:
            results.append({
                'file': f.replace('\\\\', '/'),
                'feature': match.group(1),
                'name': match.group(2)
            })

print(json.dumps(results))
" "$root_py" 2>/dev/null || echo "[]"
}

# ---------------------------------------------------------------------------
# test_run_one <test_file> -- Run a single test, capture results
# Returns JSON: {file, feature, passed, failed, total, duration_s, output, tap_line, status}
# ---------------------------------------------------------------------------
test_run_one() {
  local test_file="$1"
  local timeout; timeout="$(_tr_config_get timeout_per_test 120)"
  local test_py; test_py="$(_native_path "$test_file")"
  local bash_bin; bash_bin="$(_native_path "$(command -v bash)")"

  python3 -c "
import json, subprocess, sys, os, re, time

test_file = sys.argv[1]
timeout = int(sys.argv[2])
bash_bin = sys.argv[3]

start = time.time()
try:
    result = subprocess.run(
        [bash_bin, test_file],
        capture_output=True, text=True, timeout=timeout,
        env={**os.environ, 'TERM': 'dumb'}
    )
    output = result.stdout + result.stderr
    exit_code = result.returncode
except subprocess.TimeoutExpired:
    output = 'TIMEOUT after ' + str(timeout) + 's'
    exit_code = 124
except Exception as e:
    output = 'ERROR: ' + str(e)
    exit_code = 1

duration = round(time.time() - start, 2)

# Extract TAP line: 'TAP: X/Y passed, Z failed'
passed = 0
failed = 0
total = 0
tap_line = ''
for line in output.splitlines():
    m = re.search(r'TAP:\s*(\d+)/(\d+)\s*passed,\s*(\d+)\s*failed', line)
    if m:
        passed = int(m.group(1))
        total = int(m.group(2))
        failed = int(m.group(3))
        tap_line = line.strip()
        break

# Fallback: count PASS/FAIL lines
if total == 0:
    for line in output.splitlines():
        stripped = line.strip()
        if stripped.startswith('PASS:'):
            passed += 1
            total += 1
        elif stripped.startswith('FAIL:'):
            failed += 1
            total += 1

basename = os.path.basename(test_file)
feature_match = re.match(r'(F\d+)', basename)
feature = feature_match.group(1) if feature_match else 'unknown'

status = 'pass' if failed == 0 and exit_code == 0 else 'fail'

print(json.dumps({
    'file': basename,
    'feature': feature,
    'passed': passed,
    'failed': failed,
    'total': total,
    'duration_s': duration,
    'exit_code': exit_code,
    'tap_line': tap_line,
    'status': status,
    'output': output[-2000:] if len(output) > 2000 else output
}))
" "$test_py" "$timeout" "$bash_bin" 2>/dev/null || echo '{"file":"unknown","feature":"unknown","passed":0,"failed":0,"total":0,"duration_s":0,"exit_code":1,"tap_line":"","status":"fail","output":"runner error"}'
}

# ---------------------------------------------------------------------------
# test_run_all [--parallel] [--fail-fast] -- Batch run all tests
# Sets _TR_RESULTS (JSON array) and _TR_SUMMARY (JSON object)
# ---------------------------------------------------------------------------
_TR_RESULTS="[]"
_TR_SUMMARY="{}"

test_run_all() {
  local parallel; parallel="$(_tr_config_get parallel false)"
  local fail_fast; fail_fast="$(_tr_config_get fail_fast false)"

  # CLI overrides
  for arg in "$@"; do
    case "$arg" in
      --parallel) parallel="true" ;;
      --fail-fast) fail_fast="true" ;;
    esac
  done

  local root; root="$(_tr_project_root)"
  local discovered; discovered="$(test_discover)"
  local test_files
  test_files="$(echo "$discovered" | python3 -c "import json,sys; [print(t['file']) for t in json.load(sys.stdin)]" 2>/dev/null)"

  if [[ -z "$test_files" ]]; then
    _TR_RESULTS="[]"
    _TR_SUMMARY='{"total_files":0,"total_tests":0,"total_passed":0,"total_failed":0,"total_duration_s":0,"status":"pass"}'
    return 0
  fi

  local results="[]"
  local overall_start
  overall_start="$(date +%s)"

  while IFS= read -r tf; do
    tf="${tf%$'\r'}"
    [[ -z "$tf" ]] && continue

    echo "[test-runner] Running: $(basename "$tf")" >&2

    local one_result
    one_result="$(test_run_one "$tf")"

    results="$(python3 -c "
import json, sys
arr = json.loads(sys.argv[1])
arr.append(json.loads(sys.argv[2]))
print(json.dumps(arr))
" "$results" "$one_result" 2>/dev/null)"

    # Check fail-fast
    if [[ "$fail_fast" == "true" ]]; then
      local this_failed
      this_failed="$(echo "$one_result" | python3 -c "import json,sys; print(json.load(sys.stdin).get('failed',0))" 2>/dev/null)"
      if [[ "$this_failed" -gt 0 ]]; then
        echo "[test-runner] Fail-fast: stopping after failure in $(basename "$tf")" >&2
        break
      fi
    fi
  done <<< "$test_files"

  local overall_end
  overall_end="$(date +%s)"
  local overall_duration=$(( overall_end - overall_start ))

  _TR_RESULTS="$results"
  _TR_SUMMARY="$(python3 -c "
import json, sys
results = json.loads(sys.argv[1])
dur = int(sys.argv[2])
total_files = len(results)
total_tests = sum(r.get('total', 0) for r in results)
total_passed = sum(r.get('passed', 0) for r in results)
total_failed = sum(r.get('failed', 0) for r in results)
status = 'pass' if total_failed == 0 and all(r.get('exit_code', 1) == 0 for r in results) else 'fail'
print(json.dumps({
    'total_files': total_files,
    'total_tests': total_tests,
    'total_passed': total_passed,
    'total_failed': total_failed,
    'total_duration_s': dur,
    'status': status
}))
" "$results" "$overall_duration" 2>/dev/null)"
}

# ---------------------------------------------------------------------------
# test_generate_report -- Produce JSON report + TAP summary on stdout
# ---------------------------------------------------------------------------
test_generate_report() {
  local root; root="$(_tr_project_root)"
  local results_dir="$root/logs/test-results"
  local results_dir_py; results_dir_py="$(_native_path "$results_dir")"
  local ts; ts="$(_tr_timestamp_id)"
  local retention; retention="$(_tr_config_get history_retention 50)"

  mkdir -p "$results_dir"

  local report_file
  report_file="$(python3 -c "
import json, sys, os, glob
from datetime import datetime, timezone

results_dir = sys.argv[1]
ts = sys.argv[2]
results = json.loads(sys.argv[3])
summary = json.loads(sys.argv[4])
retention = int(sys.argv[5])

now = datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')
report_file = os.path.join(results_dir, f'run-{ts}.json')

report = {
    'run_id': f'run-{ts}',
    'timestamp': now,
    'summary': summary,
    'results': results
}

with open(report_file, 'w') as f:
    json.dump(report, f, indent=2)
    f.write('\n')

# Rotate old reports
existing = sorted(glob.glob(os.path.join(results_dir, 'run-*.json')))
while len(existing) > retention:
    os.remove(existing.pop(0))

print(report_file)
" "$results_dir_py" "$ts" "$_TR_RESULTS" "$_TR_SUMMARY" "$retention" 2>/dev/null)"

  # Print TAP summary to stdout
  python3 -c "
import json, sys

results = json.loads(sys.argv[1])
summary = json.loads(sys.argv[2])
report_file = sys.argv[3]

print('=' * 60)
print('  REGRESSION TEST REPORT')
print('=' * 60)
print()

for r in results:
    icon = 'PASS' if r.get('status') == 'pass' else 'FAIL'
    print(f'  [{icon}] {r.get(\"file\",\"?\")} -- {r.get(\"passed\",0)}/{r.get(\"total\",0)} passed ({r.get(\"duration_s\",0)}s)')

print()
print('-' * 60)
total_f = summary.get('total_files', 0)
total_t = summary.get('total_tests', 0)
total_p = summary.get('total_passed', 0)
total_fail = summary.get('total_failed', 0)
dur = summary.get('total_duration_s', 0)
status = summary.get('status', 'unknown')

print(f'  Files: {total_f}  Tests: {total_t}  Passed: {total_p}  Failed: {total_fail}  Duration: {dur}s')
print(f'  Status: {status.upper()}')
print()
print(f'TAP: {total_p}/{total_t} passed, {total_fail} failed')
print()
print(f'Report: {report_file}')
print('=' * 60)
" "$_TR_RESULTS" "$_TR_SUMMARY" "${report_file:-none}" 2>/dev/null

  echo "${report_file:-}"
}

# ---------------------------------------------------------------------------
# test_compare_history -- Compare latest run with previous, detect new failures
# ---------------------------------------------------------------------------
test_compare_history() {
  local root; root="$(_tr_project_root)"
  local results_dir="$root/logs/test-results"
  local results_dir_py; results_dir_py="$(_native_path "$results_dir")"

  python3 -c "
import json, glob, os, sys

results_dir = sys.argv[1]

reports = sorted(glob.glob(os.path.join(results_dir, 'run-*.json')))
if len(reports) < 2:
    print(json.dumps({'comparison': 'insufficient_data', 'new_failures': [], 'fixed': [], 'message': 'Need at least 2 runs for comparison'}))
    sys.exit(0)

with open(reports[-1]) as f:
    latest = json.load(f)
with open(reports[-2]) as f:
    previous = json.load(f)

latest_failed = set()
latest_passed = set()
for r in latest.get('results', []):
    if r.get('status') == 'fail':
        latest_failed.add(r.get('file', ''))
    else:
        latest_passed.add(r.get('file', ''))

prev_failed = set()
prev_passed = set()
for r in previous.get('results', []):
    if r.get('status') == 'fail':
        prev_failed.add(r.get('file', ''))
    else:
        prev_passed.add(r.get('file', ''))

new_failures = sorted(latest_failed - prev_failed)
fixed = sorted(prev_failed - latest_failed)

ls = latest.get('summary', {})
ps = previous.get('summary', {})

comparison = {
    'comparison': 'done',
    'latest_run': latest.get('run_id', ''),
    'previous_run': previous.get('run_id', ''),
    'new_failures': new_failures,
    'fixed': fixed,
    'latest_summary': ls,
    'previous_summary': ps,
    'trend': 'improving' if len(new_failures) == 0 and len(fixed) > 0 else
             'degrading' if len(new_failures) > 0 else 'stable'
}

print(json.dumps(comparison, indent=2))
" "$results_dir_py" 2>/dev/null || echo '{"comparison":"error","new_failures":[],"fixed":[]}'
}

# ---------------------------------------------------------------------------
# Scanner: _test_scan_coverage -- Which features have tests
# ---------------------------------------------------------------------------
_test_scan_coverage() {
  local root; root="$(_tr_project_root)"
  local root_py; root_py="$(_native_path "$root")"

  python3 -c "
import json, glob, os, sys, re

root = sys.argv[1]
tests_dir = os.path.join(root, 'tests')
tasks_dir = os.path.join(root, 'tasks', 'features')

# Find features that have tests
tested_features = set()
if os.path.isdir(tests_dir):
    for f in glob.glob(os.path.join(tests_dir, 'F*-*.sh')):
        m = re.match(r'(F\d+)', os.path.basename(f))
        if m:
            tested_features.add(m.group(1))

# Find features that have task dirs
all_features = set()
if os.path.isdir(tasks_dir):
    for d in os.listdir(tasks_dir):
        if re.match(r'F\d+', d):
            all_features.add(d)

# Also count test files themselves as features
all_features.update(tested_features)

untested = sorted(all_features - tested_features)
coverage_pct = (len(tested_features) / len(all_features) * 100) if all_features else 100

result = {
    'total_features': len(all_features),
    'tested_features': len(tested_features),
    'untested_features': len(untested),
    'coverage_pct': round(coverage_pct, 1),
    'tested': sorted(tested_features),
    'untested': untested
}

print(json.dumps(result, indent=2))
" "$root_py" 2>/dev/null || echo '{"total_features":0,"tested_features":0,"untested_features":0,"coverage_pct":0,"tested":[],"untested":[]}'
}

# ---------------------------------------------------------------------------
# Scanner: _test_scan_history -- Pass rate over time
# ---------------------------------------------------------------------------
_test_scan_history() {
  local root; root="$(_tr_project_root)"
  local results_dir="$root/logs/test-results"
  local results_dir_py; results_dir_py="$(_native_path "$results_dir")"

  python3 -c "
import json, glob, os, sys

results_dir = sys.argv[1]
reports = sorted(glob.glob(os.path.join(results_dir, 'run-*.json')))

history = []
for rp in reports[-20:]:
    try:
        with open(rp) as f:
            data = json.load(f)
        s = data.get('summary', {})
        total = s.get('total_tests', 0)
        passed = s.get('total_passed', 0)
        rate = round(passed / total * 100, 1) if total > 0 else 0
        history.append({
            'run_id': data.get('run_id', os.path.basename(rp)),
            'timestamp': data.get('timestamp', ''),
            'total_tests': total,
            'total_passed': passed,
            'total_failed': s.get('total_failed', 0),
            'pass_rate_pct': rate,
            'duration_s': s.get('total_duration_s', 0),
            'status': s.get('status', 'unknown')
        })
    except Exception:
        continue

avg_rate = round(sum(h['pass_rate_pct'] for h in history) / len(history), 1) if history else 0
trend = 'stable'
if len(history) >= 3:
    recent = history[-3:]
    if all(h['pass_rate_pct'] >= 100 for h in recent):
        trend = 'perfect'
    elif recent[-1]['pass_rate_pct'] > recent[0]['pass_rate_pct']:
        trend = 'improving'
    elif recent[-1]['pass_rate_pct'] < recent[0]['pass_rate_pct']:
        trend = 'degrading'

result = {
    'total_runs': len(history),
    'average_pass_rate_pct': avg_rate,
    'trend': trend,
    'runs': history
}

print(json.dumps(result, indent=2))
" "$results_dir_py" 2>/dev/null || echo '{"total_runs":0,"average_pass_rate_pct":0,"trend":"unknown","runs":[]}'
}

# ---------------------------------------------------------------------------
# Scanner: _test_scan_flaky -- Tests that flip pass/fail across runs
# ---------------------------------------------------------------------------
_test_scan_flaky() {
  local root; root="$(_tr_project_root)"
  local results_dir="$root/logs/test-results"
  local results_dir_py; results_dir_py="$(_native_path "$results_dir")"

  python3 -c "
import json, glob, os, sys

results_dir = sys.argv[1]
reports = sorted(glob.glob(os.path.join(results_dir, 'run-*.json')))

# Track status of each test file across runs
file_statuses = {}
for rp in reports[-20:]:
    try:
        with open(rp) as f:
            data = json.load(f)
        for r in data.get('results', []):
            fname = r.get('file', '')
            status = r.get('status', 'unknown')
            file_statuses.setdefault(fname, []).append(status)
    except Exception:
        continue

flaky = []
for fname, statuses in file_statuses.items():
    if len(statuses) < 2:
        continue
    flips = sum(1 for i in range(1, len(statuses)) if statuses[i] != statuses[i-1])
    if flips > 0:
        flaky.append({
            'file': fname,
            'flips': flips,
            'total_runs': len(statuses),
            'flaky_rate_pct': round(flips / (len(statuses) - 1) * 100, 1),
            'recent_statuses': statuses[-5:]
        })

flaky.sort(key=lambda x: x['flips'], reverse=True)

print(json.dumps({
    'total_flaky': len(flaky),
    'flaky_tests': flaky
}, indent=2))
" "$results_dir_py" 2>/dev/null || echo '{"total_flaky":0,"flaky_tests":[]}'
}

# ---------------------------------------------------------------------------
# Scanner: _test_scan_duration -- Slow tests
# ---------------------------------------------------------------------------
_test_scan_duration() {
  local root; root="$(_tr_project_root)"
  local results_dir="$root/logs/test-results"
  local results_dir_py; results_dir_py="$(_native_path "$results_dir")"

  python3 -c "
import json, glob, os, sys

results_dir = sys.argv[1]
reports = sorted(glob.glob(os.path.join(results_dir, 'run-*.json')))

# Average duration per test file from latest runs
file_durations = {}
for rp in reports[-10:]:
    try:
        with open(rp) as f:
            data = json.load(f)
        for r in data.get('results', []):
            fname = r.get('file', '')
            dur = r.get('duration_s', 0)
            file_durations.setdefault(fname, []).append(dur)
    except Exception:
        continue

durations = []
for fname, durs in file_durations.items():
    avg = round(sum(durs) / len(durs), 2)
    durations.append({
        'file': fname,
        'avg_duration_s': avg,
        'min_duration_s': round(min(durs), 2),
        'max_duration_s': round(max(durs), 2),
        'runs': len(durs)
    })

durations.sort(key=lambda x: x['avg_duration_s'], reverse=True)

total_avg = round(sum(d['avg_duration_s'] for d in durations), 2) if durations else 0

print(json.dumps({
    'total_test_files': len(durations),
    'estimated_total_duration_s': total_avg,
    'slowest_tests': durations[:10],
    'all_durations': durations
}, indent=2))
" "$results_dir_py" 2>/dev/null || echo '{"total_test_files":0,"estimated_total_duration_s":0,"slowest_tests":[],"all_durations":[]}'
}
