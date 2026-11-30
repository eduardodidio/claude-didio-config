#!/usr/bin/env bash
# prompt-experiment.sh -- Prompt A/B testing experiment library.
#
# Source this file (do NOT execute directly):
#   source "$DIDIO_HOME/lib/prompt-experiment.sh"
#
# Core functions:
#   experiment_create <role> <variant_b_path>  Register an A/B experiment
#   experiment_select <role>                   Pick variant for this run
#   experiment_record <role> <outcome_json>    Record a run result
#   experiment_report <experiment_id>          Comparison report
#   experiment_conclude <experiment_id> [winner]  Mark experiment done
#   experiment_list                            List all experiments
#   experiment_status                          Active experiments summary
#
# Scanners:
#   _pex_scan_active    Active experiments count and details
#   _pex_scan_results   Completed experiment results
#   _pex_scan_stale     Experiments running too long without concluding
#   _pex_scan_impact    Improvements from concluded experiments
#
# Main entry:
#   pex_scan_all [--dry-run]   Run all scanners, write report

[[ -n "${_PROMPT_EXPERIMENT_LOADED:-}" ]] && return 0
_PROMPT_EXPERIMENT_LOADED=1

# -- Resolve lib dir --
_PEX_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export PYTHONPATH="${_PEX_LIB_DIR}${PYTHONPATH:+:$PYTHONPATH}"

_pex_project_root() {
  if [[ -n "${DIDIO_PROJECT_ROOT:-}" ]]; then echo "$DIDIO_PROJECT_ROOT"
  elif [[ -n "${PROJECT_ROOT:-}" ]]; then echo "$PROJECT_ROOT"
  else echo "$PWD"; fi
}

_pex_native_path() {
  if command -v cygpath &>/dev/null; then cygpath -m "$1"; else echo "$1"; fi
}

# Scanner result variables
_PEX_ACTIVE_STATUS="ok";   _PEX_ACTIVE_FINDINGS="[]"
_PEX_RESULTS_STATUS="ok";  _PEX_RESULTS_FINDINGS="[]"
_PEX_STALE_STATUS="ok";    _PEX_STALE_FINDINGS="[]"
_PEX_IMPACT_STATUS="ok";   _PEX_IMPACT_FINDINGS="[]"

_pex_now_iso() { date -u +"%Y-%m-%dT%H:%M:%SZ"; }
_pex_timestamp_id() { date -u +"%Y%m%d-%H%M%S"; }

_pex_worst_status() {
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
_pex_config_val() {
  local root; root="$(_pex_project_root)"
  local config="$root/didio.config.json"
  local config_py; config_py="$(_pex_native_path "$config")"
  local key="$1" default="$2"
  python3 -c "
import json, sys
try:
    with open(sys.argv[1], 'r') as f: d = json.load(f)
    val = d.get('experiments', {}).get(sys.argv[2], sys.argv[3])
    print(str(val).lower() if isinstance(val, bool) else val)
except: print(sys.argv[3])
" "$config_py" "$key" "$default" 2>/dev/null || echo "$default"
}

# ---------------------------------------------------------------------------
# Core: Create experiment
# ---------------------------------------------------------------------------
experiment_create() {
  local role="${1:?experiment_create requires a role}"
  local variant_b="${2:?experiment_create requires a variant_b_path}"
  local root; root="$(_pex_project_root)"
  local root_py; root_py="$(_pex_native_path "$root")"
  local exp_dir="$root/logs/experiments"
  local exp_dir_py; exp_dir_py="$(_pex_native_path "$exp_dir")"
  local variant_b_py; variant_b_py="$(_pex_native_path "$variant_b")"

  mkdir -p "$exp_dir"

  python3 -c "
import json, sys, os, hashlib
from datetime import datetime, timezone

root = sys.argv[1]
exp_dir = sys.argv[2]
role = sys.argv[3]
variant_b = sys.argv[4]
trial_size = int(sys.argv[5])

now = datetime.now(timezone.utc)
exp_id = 'PEX-' + now.strftime('%Y%m%d-%H%M%S') + '-' + role

# Find current prompt (variant A)
variant_a = ''
for candidate in [
    os.path.join(root, 'agents', 'prompts', role + '.md'),
    os.path.join(root, 'agents', 'prompts', role + '.txt'),
]:
    if os.path.isfile(candidate):
        variant_a = candidate
        break

experiment = {
    'id': exp_id,
    'role': role,
    'variant_a': variant_a,
    'variant_b': variant_b,
    'status': 'active',
    'runs': [],
    'created_at': now.strftime('%Y-%m-%dT%H:%M:%SZ'),
    'concluded_at': None,
    'winner': None,
    'trial_size': trial_size
}

filepath = os.path.join(exp_dir, exp_id + '.json')
with open(filepath, 'w') as f:
    json.dump(experiment, f, indent=2)
    f.write('\n')

print(json.dumps({'ok': True, 'experiment_id': exp_id, 'file': filepath}))
" "$root_py" "$exp_dir_py" "$role" "$variant_b_py" \
  "$(_pex_config_val default_trial_size 6)" 2>/dev/null
}

# ---------------------------------------------------------------------------
# Core: Select variant for this run
# ---------------------------------------------------------------------------
experiment_select() {
  local role="${1:?experiment_select requires a role}"
  local root; root="$(_pex_project_root)"
  local exp_dir="$root/logs/experiments"
  local exp_dir_py; exp_dir_py="$(_pex_native_path "$exp_dir")"

  python3 -c "
import json, glob, sys, os

exp_dir = sys.argv[1]
role = sys.argv[2]

if not os.path.isdir(exp_dir):
    print(json.dumps({'variant': None, 'path': None, 'experiment_id': None}))
    sys.exit(0)

# Find active experiment for this role
active = None
for f in sorted(glob.glob(os.path.join(exp_dir, 'PEX-*.json'))):
    try:
        with open(f, 'r') as fh:
            exp = json.load(fh)
        if exp.get('role') == role and exp.get('status') == 'active':
            active = exp
            break
    except Exception:
        continue

if not active:
    print(json.dumps({'variant': None, 'path': None, 'experiment_id': None}))
    sys.exit(0)

# Alternate A/B based on number of runs
runs = active.get('runs', [])
run_count = len(runs)
if run_count % 2 == 0:
    variant = 'A'
    path = active.get('variant_a', '')
else:
    variant = 'B'
    path = active.get('variant_b', '')

print(json.dumps({
    'variant': variant,
    'path': path,
    'experiment_id': active['id']
}))
" "$exp_dir_py" "$role" 2>/dev/null
}

# ---------------------------------------------------------------------------
# Core: Record run result
# ---------------------------------------------------------------------------
experiment_record() {
  local role="${1:?experiment_record requires a role}"
  local outcome_json="${2:?experiment_record requires outcome_json}"
  local root; root="$(_pex_project_root)"
  local exp_dir="$root/logs/experiments"
  local exp_dir_py; exp_dir_py="$(_pex_native_path "$exp_dir")"
  local auto_conclude; auto_conclude="$(_pex_config_val auto_conclude false)"

  python3 -c "
import json, glob, sys, os
from datetime import datetime, timezone

exp_dir = sys.argv[1]
role = sys.argv[2]
outcome = json.loads(sys.argv[3])
auto_conclude = sys.argv[4] == 'true'

if not os.path.isdir(exp_dir):
    print(json.dumps({'ok': False, 'error': 'no experiments directory'}))
    sys.exit(0)

# Find active experiment for this role
active_file = None
active = None
for f in sorted(glob.glob(os.path.join(exp_dir, 'PEX-*.json'))):
    try:
        with open(f, 'r') as fh:
            exp = json.load(fh)
        if exp.get('role') == role and exp.get('status') == 'active':
            active = exp
            active_file = f
            break
    except Exception:
        continue

if not active:
    print(json.dumps({'ok': False, 'error': 'no active experiment for role'}))
    sys.exit(0)

now = datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')
outcome['recorded_at'] = now
active['runs'].append(outcome)

# Check if trial is complete and auto-conclude
trial_size = active.get('trial_size', 6)
if auto_conclude and len(active['runs']) >= trial_size:
    # Auto-conclude: pick winner by success rate
    a_runs = [r for r in active['runs'] if r.get('variant') == 'A']
    b_runs = [r for r in active['runs'] if r.get('variant') == 'B']
    a_rate = sum(1 for r in a_runs if r.get('success')) / max(len(a_runs), 1)
    b_rate = sum(1 for r in b_runs if r.get('success')) / max(len(b_runs), 1)
    active['status'] = 'concluded'
    active['concluded_at'] = now
    active['winner'] = 'B' if b_rate > a_rate else 'A'

with open(active_file, 'w') as f:
    json.dump(active, f, indent=2)
    f.write('\n')

print(json.dumps({'ok': True, 'experiment_id': active['id'], 'run_count': len(active['runs']), 'status': active['status']}))
" "$exp_dir_py" "$role" "$outcome_json" "$auto_conclude" 2>/dev/null
}

# ---------------------------------------------------------------------------
# Core: Report
# ---------------------------------------------------------------------------
experiment_report() {
  local experiment_id="${1:?experiment_report requires an experiment_id}"
  local root; root="$(_pex_project_root)"
  local exp_dir="$root/logs/experiments"
  local exp_dir_py; exp_dir_py="$(_pex_native_path "$exp_dir")"
  local min_runs; min_runs="$(_pex_config_val min_runs_per_variant 3)"

  python3 -c "
import json, sys, os

exp_dir = sys.argv[1]
experiment_id = sys.argv[2]
min_runs = int(sys.argv[3])

filepath = os.path.join(exp_dir, experiment_id + '.json')
if not os.path.isfile(filepath):
    print(json.dumps({'ok': False, 'error': 'experiment not found'}))
    sys.exit(0)

with open(filepath, 'r') as f:
    exp = json.load(f)

runs = exp.get('runs', [])
a_runs = [r for r in runs if r.get('variant') == 'A']
b_runs = [r for r in runs if r.get('variant') == 'B']

def compute_stats(variant_runs):
    if not variant_runs:
        return {'count': 0, 'success_rate': 0.0, 'avg_duration': 0.0}
    successes = sum(1 for r in variant_runs if r.get('success'))
    durations = [r.get('duration_seconds', 0) for r in variant_runs if r.get('duration_seconds') is not None]
    return {
        'count': len(variant_runs),
        'success_rate': round(successes / len(variant_runs) * 100, 1),
        'avg_duration': round(sum(durations) / max(len(durations), 1), 1)
    }

a_stats = compute_stats(a_runs)
b_stats = compute_stats(b_runs)

recommendation = None
if a_stats['count'] >= min_runs and b_stats['count'] >= min_runs:
    if b_stats['success_rate'] > a_stats['success_rate']:
        recommendation = 'B'
    elif a_stats['success_rate'] > b_stats['success_rate']:
        recommendation = 'A'
    else:
        # Tie on success rate: pick faster
        recommendation = 'B' if b_stats['avg_duration'] < a_stats['avg_duration'] else 'A'

report = {
    'experiment_id': exp.get('id'),
    'role': exp.get('role'),
    'status': exp.get('status'),
    'variant_a': {'path': exp.get('variant_a'), **a_stats},
    'variant_b': {'path': exp.get('variant_b'), **b_stats},
    'total_runs': len(runs),
    'recommendation': recommendation,
    'min_runs_met': a_stats['count'] >= min_runs and b_stats['count'] >= min_runs,
    'winner': exp.get('winner')
}

print(json.dumps(report, indent=2))
" "$exp_dir_py" "$experiment_id" "$min_runs" 2>/dev/null
}

# ---------------------------------------------------------------------------
# Core: Conclude experiment
# ---------------------------------------------------------------------------
experiment_conclude() {
  local experiment_id="${1:?experiment_conclude requires an experiment_id}"
  local winner="${2:-}"
  local root; root="$(_pex_project_root)"
  local exp_dir="$root/logs/experiments"
  local exp_dir_py; exp_dir_py="$(_pex_native_path "$exp_dir")"

  python3 -c "
import json, sys, os
from datetime import datetime, timezone

exp_dir = sys.argv[1]
experiment_id = sys.argv[2]
winner = sys.argv[3] if len(sys.argv) > 3 and sys.argv[3] else None

filepath = os.path.join(exp_dir, experiment_id + '.json')
if not os.path.isfile(filepath):
    print(json.dumps({'ok': False, 'error': 'experiment not found'}))
    sys.exit(0)

with open(filepath, 'r') as f:
    exp = json.load(f)

if exp.get('status') == 'concluded':
    print(json.dumps({'ok': True, 'already_concluded': True, 'winner': exp.get('winner')}))
    sys.exit(0)

now = datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')

if not winner:
    # Auto-pick based on success rate
    runs = exp.get('runs', [])
    a_runs = [r for r in runs if r.get('variant') == 'A']
    b_runs = [r for r in runs if r.get('variant') == 'B']
    a_rate = sum(1 for r in a_runs if r.get('success')) / max(len(a_runs), 1)
    b_rate = sum(1 for r in b_runs if r.get('success')) / max(len(b_runs), 1)
    winner = 'B' if b_rate > a_rate else 'A'

exp['status'] = 'concluded'
exp['concluded_at'] = now
exp['winner'] = winner

with open(filepath, 'w') as f:
    json.dump(exp, f, indent=2)
    f.write('\n')

print(json.dumps({'ok': True, 'experiment_id': experiment_id, 'winner': winner, 'status': 'concluded'}))
" "$exp_dir_py" "$experiment_id" "${winner}" 2>/dev/null
}

# ---------------------------------------------------------------------------
# Core: List all experiments
# ---------------------------------------------------------------------------
experiment_list() {
  local root; root="$(_pex_project_root)"
  local exp_dir="$root/logs/experiments"
  local exp_dir_py; exp_dir_py="$(_pex_native_path "$exp_dir")"

  python3 -c "
import json, glob, sys, os

exp_dir = sys.argv[1]
experiments = []

if not os.path.isdir(exp_dir):
    print(json.dumps(experiments))
    sys.exit(0)

for f in sorted(glob.glob(os.path.join(exp_dir, 'PEX-*.json'))):
    try:
        with open(f, 'r') as fh:
            exp = json.load(fh)
        experiments.append({
            'id': exp.get('id'),
            'role': exp.get('role'),
            'status': exp.get('status'),
            'run_count': len(exp.get('runs', [])),
            'winner': exp.get('winner'),
            'created_at': exp.get('created_at')
        })
    except Exception:
        continue

print(json.dumps(experiments, indent=2))
" "$exp_dir_py" 2>/dev/null
}

# ---------------------------------------------------------------------------
# Core: Status summary (active only)
# ---------------------------------------------------------------------------
experiment_status() {
  local root; root="$(_pex_project_root)"
  local exp_dir="$root/logs/experiments"
  local exp_dir_py; exp_dir_py="$(_pex_native_path "$exp_dir")"

  python3 -c "
import json, glob, sys, os

exp_dir = sys.argv[1]
active = []

if not os.path.isdir(exp_dir):
    print(json.dumps({'active_count': 0, 'experiments': []}))
    sys.exit(0)

for f in sorted(glob.glob(os.path.join(exp_dir, 'PEX-*.json'))):
    try:
        with open(f, 'r') as fh:
            exp = json.load(fh)
        if exp.get('status') == 'active':
            runs = exp.get('runs', [])
            a_runs = len([r for r in runs if r.get('variant') == 'A'])
            b_runs = len([r for r in runs if r.get('variant') == 'B'])
            active.append({
                'id': exp.get('id'),
                'role': exp.get('role'),
                'runs_a': a_runs,
                'runs_b': b_runs,
                'total_runs': len(runs),
                'trial_size': exp.get('trial_size', 6),
                'created_at': exp.get('created_at')
            })
    except Exception:
        continue

print(json.dumps({'active_count': len(active), 'experiments': active}, indent=2))
" "$exp_dir_py" 2>/dev/null
}

# ---------------------------------------------------------------------------
# Scanner: Active experiments
# ---------------------------------------------------------------------------
_pex_scan_active() {
  local root; root="$(_pex_project_root)"
  local exp_dir="$root/logs/experiments"
  local exp_dir_py; exp_dir_py="$(_pex_native_path "$exp_dir")"

  local result
  result="$(python3 -c "
import json, glob, sys, os

exp_dir = sys.argv[1]
findings = []

if not os.path.isdir(exp_dir):
    print(json.dumps({'status': 'ok', 'findings': []}))
    sys.exit(0)

active_count = 0
for f in sorted(glob.glob(os.path.join(exp_dir, 'PEX-*.json'))):
    try:
        with open(f, 'r') as fh:
            exp = json.load(fh)
        if exp.get('status') == 'active':
            active_count += 1
            runs = exp.get('runs', [])
            findings.append({
                'type': 'active_experiment',
                'experiment_id': exp.get('id'),
                'role': exp.get('role'),
                'run_count': len(runs),
                'trial_size': exp.get('trial_size', 6),
                'detail': f'Experiment {exp.get(\"id\")} for role {exp.get(\"role\")}: {len(runs)}/{exp.get(\"trial_size\",6)} runs',
                'severity': 'info'
            })
    except Exception:
        continue

if active_count > 0:
    findings.insert(0, {
        'type': 'active_summary',
        'detail': f'{active_count} active experiment(s)',
        'severity': 'info',
        'active_count': active_count
    })

print(json.dumps({'status': 'ok', 'findings': findings}))
" "$exp_dir_py" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _PEX_ACTIVE_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _PEX_ACTIVE_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Scanner: Completed results
# ---------------------------------------------------------------------------
_pex_scan_results() {
  local root; root="$(_pex_project_root)"
  local exp_dir="$root/logs/experiments"
  local exp_dir_py; exp_dir_py="$(_pex_native_path "$exp_dir")"

  local result
  result="$(python3 -c "
import json, glob, sys, os

exp_dir = sys.argv[1]
findings = []

if not os.path.isdir(exp_dir):
    print(json.dumps({'status': 'ok', 'findings': []}))
    sys.exit(0)

concluded = 0
for f in sorted(glob.glob(os.path.join(exp_dir, 'PEX-*.json'))):
    try:
        with open(f, 'r') as fh:
            exp = json.load(fh)
        if exp.get('status') == 'concluded':
            concluded += 1
            findings.append({
                'type': 'concluded_experiment',
                'experiment_id': exp.get('id'),
                'role': exp.get('role'),
                'winner': exp.get('winner'),
                'run_count': len(exp.get('runs', [])),
                'detail': f'Experiment {exp.get(\"id\")} concluded: winner={exp.get(\"winner\")}',
                'severity': 'info'
            })
    except Exception:
        continue

if concluded > 0:
    findings.insert(0, {
        'type': 'results_summary',
        'detail': f'{concluded} concluded experiment(s)',
        'severity': 'info',
        'concluded_count': concluded
    })

print(json.dumps({'status': 'ok', 'findings': findings}))
" "$exp_dir_py" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _PEX_RESULTS_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _PEX_RESULTS_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Scanner: Stale experiments
# ---------------------------------------------------------------------------
_pex_scan_stale() {
  local root; root="$(_pex_project_root)"
  local exp_dir="$root/logs/experiments"
  local exp_dir_py; exp_dir_py="$(_pex_native_path "$exp_dir")"

  local result
  result="$(python3 -c "
import json, glob, sys, os
from datetime import datetime, timezone, timedelta

exp_dir = sys.argv[1]
findings = []
now = datetime.now(timezone.utc)
stale_threshold = now - timedelta(days=7)

if not os.path.isdir(exp_dir):
    print(json.dumps({'status': 'ok', 'findings': []}))
    sys.exit(0)

stale_count = 0
for f in sorted(glob.glob(os.path.join(exp_dir, 'PEX-*.json'))):
    try:
        with open(f, 'r') as fh:
            exp = json.load(fh)
        if exp.get('status') != 'active':
            continue
        created = datetime.fromisoformat(exp.get('created_at', '').replace('Z', '+00:00'))
        if created < stale_threshold:
            stale_count += 1
            days_old = (now - created).days
            findings.append({
                'type': 'stale_experiment',
                'experiment_id': exp.get('id'),
                'role': exp.get('role'),
                'days_old': days_old,
                'run_count': len(exp.get('runs', [])),
                'detail': f'Experiment {exp.get(\"id\")} active for {days_old} days without concluding',
                'severity': 'warning'
            })
    except Exception:
        continue

worst = 'warning' if stale_count > 0 else 'ok'
print(json.dumps({'status': worst, 'findings': findings}))
" "$exp_dir_py" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _PEX_STALE_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _PEX_STALE_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Scanner: Impact from concluded experiments
# ---------------------------------------------------------------------------
_pex_scan_impact() {
  local root; root="$(_pex_project_root)"
  local exp_dir="$root/logs/experiments"
  local exp_dir_py; exp_dir_py="$(_pex_native_path "$exp_dir")"

  local result
  result="$(python3 -c "
import json, glob, sys, os

exp_dir = sys.argv[1]
findings = []

if not os.path.isdir(exp_dir):
    print(json.dumps({'status': 'ok', 'findings': []}))
    sys.exit(0)

improvements = 0
for f in sorted(glob.glob(os.path.join(exp_dir, 'PEX-*.json'))):
    try:
        with open(f, 'r') as fh:
            exp = json.load(fh)
        if exp.get('status') != 'concluded':
            continue
        runs = exp.get('runs', [])
        a_runs = [r for r in runs if r.get('variant') == 'A']
        b_runs = [r for r in runs if r.get('variant') == 'B']
        a_rate = sum(1 for r in a_runs if r.get('success')) / max(len(a_runs), 1) * 100
        b_rate = sum(1 for r in b_runs if r.get('success')) / max(len(b_runs), 1) * 100
        winner = exp.get('winner', 'A')
        improvement = b_rate - a_rate if winner == 'B' else a_rate - b_rate
        if improvement > 0:
            improvements += 1
        findings.append({
            'type': 'experiment_impact',
            'experiment_id': exp.get('id'),
            'role': exp.get('role'),
            'winner': winner,
            'a_success_rate': round(a_rate, 1),
            'b_success_rate': round(b_rate, 1),
            'improvement_pct': round(improvement, 1),
            'detail': f'Experiment {exp.get(\"id\")}: winner={winner}, improvement={improvement:.1f}%',
            'severity': 'info'
        })
    except Exception:
        continue

print(json.dumps({'status': 'ok', 'findings': findings}))
" "$exp_dir_py" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _PEX_IMPACT_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _PEX_IMPACT_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Report writer
# ---------------------------------------------------------------------------
_pex_write_report() {
  local root; root="$(_pex_project_root)"
  local report_dir="$root/logs/agents"
  local report_dir_py; report_dir_py="$(_pex_native_path "$report_dir")"
  local ts; ts="$(_pex_timestamp_id)"
  local report_file="$report_dir/experiment-report-${ts}.json"
  local report_file_py; report_file_py="$(_pex_native_path "$report_file")"
  local overall="$1"

  mkdir -p "$report_dir"

  python3 -c "
import json, sys, glob, os
from datetime import datetime, timezone

report_file = sys.argv[1]; report_dir = sys.argv[2]; overall = sys.argv[3]
active_s = sys.argv[4]; active_f = sys.argv[5]
results_s = sys.argv[6]; results_f = sys.argv[7]
stale_s = sys.argv[8]; stale_f = sys.argv[9]
impact_s = sys.argv[10]; impact_f = sys.argv[11]

now = datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')
all_f = json.loads(active_f) + json.loads(results_f) + json.loads(stale_f) + json.loads(impact_f)

report = {
    'agent': 'prompt-experiment',
    'report_id': 'PEX-' + os.path.basename(report_file).replace('experiment-report-','').replace('.json',''),
    'timestamp': now,
    'scanners': {
        'active': {'status': active_s, 'findings': json.loads(active_f)},
        'results': {'status': results_s, 'findings': json.loads(results_f)},
        'stale': {'status': stale_s, 'findings': json.loads(stale_f)},
        'impact': {'status': impact_s, 'findings': json.loads(impact_f)}
    },
    'overall_status': overall,
    'summary': {
        'total_findings': len(all_f),
        'critical': sum(1 for f in all_f if f.get('severity') == 'critical')
    }
}

with open(report_file, 'w') as f:
    json.dump(report, f, indent=2); f.write('\n')

reports = sorted(glob.glob(os.path.join(report_dir, 'experiment-report-*.json')))
while len(reports) > 50: os.remove(reports.pop(0))

print(report_file)
" "$report_file_py" "$report_dir_py" "$overall" \
  "$_PEX_ACTIVE_STATUS" "$_PEX_ACTIVE_FINDINGS" \
  "$_PEX_RESULTS_STATUS" "$_PEX_RESULTS_FINDINGS" \
  "$_PEX_STALE_STATUS" "$_PEX_STALE_FINDINGS" \
  "$_PEX_IMPACT_STATUS" "$_PEX_IMPACT_FINDINGS"
}

# ---------------------------------------------------------------------------
# Main entry point
# ---------------------------------------------------------------------------
pex_scan_all() {
  local dry_run=0
  [[ "${1:-}" == "--dry-run" || "${1:-}" == "1" ]] && dry_run=1

  _pex_scan_active
  _pex_scan_results
  _pex_scan_stale
  _pex_scan_impact

  local overall
  overall="$(_pex_worst_status "$_PEX_ACTIVE_STATUS" "$_PEX_RESULTS_STATUS" "$_PEX_STALE_STATUS" "$_PEX_IMPACT_STATUS")"

  local report_file
  report_file="$(_pex_write_report "$overall")"

  local mode="Scan"
  [[ $dry_run -eq 1 ]] && mode="DRY RUN"
  echo "[experiment] ${mode} complete: active=${_PEX_ACTIVE_STATUS} results=${_PEX_RESULTS_STATUS} stale=${_PEX_STALE_STATUS} impact=${_PEX_IMPACT_STATUS} overall=${overall}"
  if [[ -n "${report_file:-}" ]]; then
    echo "[experiment] Report: ${report_file}"
  fi
}
