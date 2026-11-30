#!/usr/bin/env bash
# self-tuning.sh -- Self-Tuning Agents: prompt optimization from outcomes.
#
# Source this file (do NOT execute directly):
#   source "$DIDIO_HOME/lib/self-tuning.sh"
#
# Core functions:
#   tune_analyze_outcomes <role>   Analyze pipeline outcomes for a role
#   tune_suggest <role>            Generate prompt adjustment suggestions
#   tune_apply <suggestion_id>     Mark suggestion as applied
#   tune_reject <suggestion_id>    Mark suggestion as rejected
#   tune_history [role]            Show suggestion history
#
# Scanners:
#   _tune_scan_outcomes        Role performance analysis (declining detection)
#   _tune_scan_suggestions     Pending suggestions status
#   _tune_scan_effectiveness   Before/after comparison for applied suggestions
#   _tune_scan_prompts         Prompt staleness check
#
# Main entry:
#   tune_scan_all [--dry-run]   Run all scanners, write report, create cards

# -- Resolve lib dir --
_TUNE_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export PYTHONPATH="${_TUNE_LIB_DIR}${PYTHONPATH:+:$PYTHONPATH}"

_tune_project_root() {
  if [[ -n "${DIDIO_PROJECT_ROOT:-}" ]]; then echo "$DIDIO_PROJECT_ROOT"
  elif [[ -n "${PROJECT_ROOT:-}" ]]; then echo "$PROJECT_ROOT"
  else echo "$PWD"; fi
}

_tune_native_path() {
  if command -v cygpath &>/dev/null; then cygpath -m "$1"; else echo "$1"; fi
}

# Scanner result variables
_TUNE_OUTCOMES_STATUS="ok";       _TUNE_OUTCOMES_FINDINGS="[]"
_TUNE_SUGGESTIONS_STATUS="ok";    _TUNE_SUGGESTIONS_FINDINGS="[]"
_TUNE_EFFECTIVENESS_STATUS="ok";  _TUNE_EFFECTIVENESS_FINDINGS="[]"
_TUNE_PROMPTS_STATUS="ok";        _TUNE_PROMPTS_FINDINGS="[]"

_tune_now_iso() { date -u +"%Y-%m-%dT%H:%M:%SZ"; }
_tune_timestamp_id() { date -u +"%Y%m%d-%H%M%S"; }

_tune_worst_status() {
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
_tune_config_val() {
  local root; root="$(_tune_project_root)"
  local config="$root/didio.config.json"
  local config_py; config_py="$(_tune_native_path "$config")"
  local key="$1" default="$2"
  python3 -c "
import json, sys
try:
    with open(sys.argv[1], 'r') as f: d = json.load(f)
    val = d.get('tuning', {}).get(sys.argv[2], sys.argv[3])
    print(str(val).lower() if isinstance(val, bool) else val)
except: print(sys.argv[3])
" "$config_py" "$key" "$default" 2>/dev/null || echo "$default"
}

# ---------------------------------------------------------------------------
# Core: Analyze outcomes for a role
# ---------------------------------------------------------------------------
tune_analyze_outcomes() {
  local role="${1:?tune_analyze_outcomes requires a role}"
  local root; root="$(_tune_project_root)"
  local root_py; root_py="$(_tune_native_path "$root")"
  local state_dir="$root/logs/agents"
  local state_dir_py; state_dir_py="$(_tune_native_path "$state_dir")"
  local output_file="$state_dir/tuning-analysis-${role}.json"
  local output_py; output_py="$(_tune_native_path "$output_file")"

  mkdir -p "$state_dir"

  python3 -c "
import json, glob, sys, os
from datetime import datetime, timezone

state_dir = sys.argv[1]
root = sys.argv[2]
role = sys.argv[3]
output_file = sys.argv[4]

results = []
total = 0
success = 0
failed = 0
durations = []
failure_patterns = {}

for f in sorted(glob.glob(os.path.join(state_dir, 'pipeline-*.state.json'))):
    try:
        with open(f, 'r') as fh:
            d = json.load(fh)
    except Exception:
        continue

    stages = d.get('stages', {})
    if role not in stages:
        continue

    total += 1
    feature = d.get('feature', os.path.basename(f))
    stage = stages[role]
    if isinstance(stage, dict):
        s_status = stage.get('status', 'unknown')
        s_exit = stage.get('exit_code', d.get('exit_code'))
        s_duration = stage.get('duration_seconds')

        if s_status == 'done' or (s_exit is not None and s_exit == 0):
            success += 1
        else:
            failed += 1
            pattern = f'exit_{s_exit}' if s_exit is not None else f'status_{s_status}'
            failure_patterns[pattern] = failure_patterns.get(pattern, 0) + 1

        if s_duration is not None:
            try:
                durations.append(float(s_duration))
            except (ValueError, TypeError):
                pass

        results.append({
            'feature': feature,
            'status': s_status,
            'exit_code': s_exit,
            'duration_seconds': s_duration
        })

success_rate = (success / total * 100) if total > 0 else 0
avg_duration = (sum(durations) / len(durations)) if durations else None

# Detect declining performance over last 5 features
recent = results[-5:] if len(results) >= 5 else results
recent_success = sum(1 for r in recent if r.get('status') == 'done' or (r.get('exit_code') is not None and r.get('exit_code') == 0))
recent_rate = (recent_success / len(recent) * 100) if recent else 0
declining = recent_rate < success_rate - 10 if total >= 5 else False

analysis = {
    'role': role,
    'analyzed_at': datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ'),
    'total_participations': total,
    'success_count': success,
    'failed_count': failed,
    'success_rate_pct': round(success_rate, 1),
    'avg_duration_seconds': round(avg_duration, 1) if avg_duration else None,
    'failure_patterns': failure_patterns,
    'declining': declining,
    'recent_success_rate_pct': round(recent_rate, 1),
    'features': results
}

with open(output_file, 'w') as fh:
    json.dump(analysis, fh, indent=2)
    fh.write('\n')

print(json.dumps(analysis))
" "$state_dir_py" "$root_py" "$role" "$output_py" 2>/dev/null || echo '{"role":"'"$role"'","total_participations":0,"success_rate_pct":0,"features":[]}'
}

# ---------------------------------------------------------------------------
# Core: Generate suggestions for a role
# ---------------------------------------------------------------------------
tune_suggest() {
  local role="${1:?tune_suggest requires a role}"
  local root; root="$(_tune_project_root)"
  local root_py; root_py="$(_tune_native_path "$root")"
  local state_dir="$root/logs/agents"
  local state_dir_py; state_dir_py="$(_tune_native_path "$state_dir")"
  local analysis_file="$state_dir/tuning-analysis-${role}.json"
  local analysis_py; analysis_py="$(_tune_native_path "$analysis_file")"
  local suggestions_file="$state_dir/tuning-suggestions.json"
  local suggestions_py; suggestions_py="$(_tune_native_path "$suggestions_file")"

  # Run analysis first if not present
  if [[ ! -f "$analysis_file" ]]; then
    tune_analyze_outcomes "$role" >/dev/null 2>&1
  fi

  local min_features
  min_features="$(_tune_config_val min_features_for_analysis 3)"

  python3 -c "
import json, sys, os
from datetime import datetime, timezone

analysis_file = sys.argv[1]
suggestions_file = sys.argv[2]
role = sys.argv[3]
min_features = int(sys.argv[4])

# Load analysis
try:
    with open(analysis_file, 'r') as f:
        analysis = json.load(f)
except Exception:
    analysis = {'role': role, 'total_participations': 0, 'success_rate_pct': 0, 'failure_patterns': {}, 'declining': False}

# Load existing suggestions
existing = []
if os.path.isfile(suggestions_file):
    try:
        with open(suggestions_file, 'r') as f:
            existing = json.load(f)
    except Exception:
        existing = []

now = datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')
new_suggestions = []
total = analysis.get('total_participations', 0)
success_rate = analysis.get('success_rate_pct', 0)
failure_patterns = analysis.get('failure_patterns', {})
declining = analysis.get('declining', False)

if total < min_features:
    print(json.dumps({'message': f'Insufficient data for {role}: {total} features (min: {min_features})', 'suggestions': []}))
    sys.exit(0)

# Generate suggestion ID
max_id = 0
for s in existing:
    sid = s.get('id', '')
    if sid.startswith('TUNE-'):
        try:
            num = int(sid.split('-')[1])
            if num > max_id: max_id = num
        except (IndexError, ValueError):
            pass
next_id = max_id + 1

# Suggestion: declining performance
if declining:
    new_suggestions.append({
        'id': f'TUNE-{next_id:04d}',
        'role': role,
        'suggestion': f'Review and strengthen {role} prompt. Recent success rate ({analysis.get(\"recent_success_rate_pct\", 0):.0f}%) is declining compared to overall ({success_rate:.0f}%).',
        'reasoning': f'Performance trend analysis shows declining success rate over last 5 features.',
        'expected_impact': 'Restore success rate to historical average',
        'status': 'pending',
        'created_at': now
    })
    next_id += 1

# Suggestion: common failure patterns
for pattern, count in sorted(failure_patterns.items(), key=lambda x: -x[1]):
    if count >= 2:
        new_suggestions.append({
            'id': f'TUNE-{next_id:04d}',
            'role': role,
            'suggestion': f'Address recurring failure pattern \"{pattern}\" ({count} occurrences) in {role} prompt.',
            'reasoning': f'Failure pattern \"{pattern}\" appears in {count} of {total} pipeline runs.',
            'expected_impact': f'Reduce failure rate by addressing root cause of {pattern}',
            'status': 'pending',
            'created_at': now
        })
        next_id += 1
        break  # limit to top pattern

# Suggestion: low success rate
if success_rate < 70 and total >= min_features:
    new_suggestions.append({
        'id': f'TUNE-{next_id:04d}',
        'role': role,
        'suggestion': f'Rewrite {role} prompt for clarity. Success rate is {success_rate:.0f}% across {total} features.',
        'reasoning': f'Success rate below 70% indicates systemic prompt issues.',
        'expected_impact': 'Improve success rate above 70% threshold',
        'status': 'pending',
        'created_at': now
    })
    next_id += 1

# Append and save
all_suggestions = existing + new_suggestions
with open(suggestions_file, 'w') as f:
    json.dump(all_suggestions, f, indent=2)
    f.write('\n')

print(json.dumps({'message': f'Generated {len(new_suggestions)} suggestion(s) for {role}', 'suggestions': new_suggestions}))
" "$analysis_py" "$suggestions_py" "$role" "$min_features" 2>/dev/null || echo '{"message":"error","suggestions":[]}'
}

# ---------------------------------------------------------------------------
# Core: Apply a suggestion
# ---------------------------------------------------------------------------
tune_apply() {
  local suggestion_id="${1:?tune_apply requires a suggestion_id}"
  local root; root="$(_tune_project_root)"
  local suggestions_file="$root/logs/agents/tuning-suggestions.json"
  local suggestions_py; suggestions_py="$(_tune_native_path "$suggestions_file")"

  python3 -c "
import json, sys, os
from datetime import datetime, timezone

suggestions_file = sys.argv[1]
target_id = sys.argv[2]

if not os.path.isfile(suggestions_file):
    print(json.dumps({'ok': False, 'error': 'No suggestions file found'}))
    sys.exit(0)

with open(suggestions_file, 'r') as f:
    suggestions = json.load(f)

found = False
for s in suggestions:
    if s.get('id') == target_id:
        s['status'] = 'applied'
        s['applied_at'] = datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')
        found = True
        break

if not found:
    print(json.dumps({'ok': False, 'error': f'Suggestion {target_id} not found'}))
    sys.exit(0)

with open(suggestions_file, 'w') as f:
    json.dump(suggestions, f, indent=2)
    f.write('\n')

print(json.dumps({'ok': True, 'id': target_id, 'status': 'applied'}))
" "$suggestions_py" "$suggestion_id" 2>/dev/null || echo '{"ok":false,"error":"internal error"}'
}

# ---------------------------------------------------------------------------
# Core: Reject a suggestion
# ---------------------------------------------------------------------------
tune_reject() {
  local suggestion_id="${1:?tune_reject requires a suggestion_id}"
  local reason="${2:-}"
  local root; root="$(_tune_project_root)"
  local suggestions_file="$root/logs/agents/tuning-suggestions.json"
  local suggestions_py; suggestions_py="$(_tune_native_path "$suggestions_file")"

  python3 -c "
import json, sys, os
from datetime import datetime, timezone

suggestions_file = sys.argv[1]
target_id = sys.argv[2]
reason = sys.argv[3] if len(sys.argv) > 3 else ''

if not os.path.isfile(suggestions_file):
    print(json.dumps({'ok': False, 'error': 'No suggestions file found'}))
    sys.exit(0)

with open(suggestions_file, 'r') as f:
    suggestions = json.load(f)

found = False
for s in suggestions:
    if s.get('id') == target_id:
        s['status'] = 'rejected'
        s['rejected_at'] = datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')
        if reason:
            s['reject_reason'] = reason
        found = True
        break

if not found:
    print(json.dumps({'ok': False, 'error': f'Suggestion {target_id} not found'}))
    sys.exit(0)

with open(suggestions_file, 'w') as f:
    json.dump(suggestions, f, indent=2)
    f.write('\n')

print(json.dumps({'ok': True, 'id': target_id, 'status': 'rejected'}))
" "$suggestions_py" "$suggestion_id" "$reason" 2>/dev/null || echo '{"ok":false,"error":"internal error"}'
}

# ---------------------------------------------------------------------------
# Core: Show suggestion history
# ---------------------------------------------------------------------------
tune_history() {
  local role="${1:-}"
  local root; root="$(_tune_project_root)"
  local suggestions_file="$root/logs/agents/tuning-suggestions.json"
  local suggestions_py; suggestions_py="$(_tune_native_path "$suggestions_file")"

  python3 -c "
import json, sys, os

suggestions_file = sys.argv[1]
role_filter = sys.argv[2] if len(sys.argv) > 2 and sys.argv[2] else ''

if not os.path.isfile(suggestions_file):
    print('No suggestion history found.')
    sys.exit(0)

with open(suggestions_file, 'r') as f:
    suggestions = json.load(f)

if role_filter:
    suggestions = [s for s in suggestions if s.get('role') == role_filter]

if not suggestions:
    print(f'No suggestions found{\" for \" + role_filter if role_filter else \"\"}.')
    sys.exit(0)

print(f\"{'ID':12} {'ROLE':12} {'STATUS':10} {'CREATED':22} {'SUGGESTION'}\")
print('-' * 80)
for s in suggestions:
    sid = s.get('id', '?')
    role = s.get('role', '?')
    status = s.get('status', '?')
    created = s.get('created_at', '?')[:19]
    suggestion = s.get('suggestion', '')[:40]
    print(f'{sid:12} {role:12} {status:10} {created:22} {suggestion}')
" "$suggestions_py" "$role" 2>/dev/null
}

# ---------------------------------------------------------------------------
# Scanner: Outcomes per role (declining performance detection)
# ---------------------------------------------------------------------------
_tune_scan_outcomes() {
  local root; root="$(_tune_project_root)"
  local root_py; root_py="$(_tune_native_path "$root")"
  local state_dir="$root/logs/agents"
  local state_dir_py; state_dir_py="$(_tune_native_path "$state_dir")"
  local declining_threshold
  declining_threshold="$(_tune_config_val declining_threshold_pct 10)"

  local result
  result="$(python3 -c "
import json, glob, sys, os

state_dir = sys.argv[1]
root = sys.argv[2]
declining_threshold = float(sys.argv[3])

findings = []

# Collect per-role stats
role_data = {}  # role -> list of (feature, success_bool)
for f in sorted(glob.glob(os.path.join(state_dir, 'pipeline-*.state.json'))):
    try:
        with open(f, 'r') as fh:
            d = json.load(fh)
    except Exception:
        continue

    feature = d.get('feature', os.path.basename(f))
    stages = d.get('stages', {})
    for role, stage in stages.items():
        if not isinstance(stage, dict):
            continue
        s_status = stage.get('status', 'unknown')
        s_exit = stage.get('exit_code', d.get('exit_code'))
        success = (s_status == 'done') or (s_exit is not None and s_exit == 0)
        role_data.setdefault(role, []).append((feature, success))

for role, entries in sorted(role_data.items()):
    total = len(entries)
    success = sum(1 for _, s in entries if s)
    overall_rate = (success / total * 100) if total > 0 else 0

    # Recent 5
    recent = entries[-5:] if len(entries) >= 5 else entries
    recent_success = sum(1 for _, s in recent if s)
    recent_rate = (recent_success / len(recent) * 100) if recent else 0

    declining = (total >= 5) and (overall_rate - recent_rate > declining_threshold)

    finding = {
        'type': 'role_outcomes',
        'role': role,
        'total': total,
        'success_rate_pct': round(overall_rate, 1),
        'recent_success_rate_pct': round(recent_rate, 1),
        'declining': declining,
        'severity': 'warning' if declining else 'info',
        'detail': f'{role}: {overall_rate:.0f}% success ({total} features)'
    }
    if declining:
        finding['detail'] += f' -- DECLINING (recent: {recent_rate:.0f}%)'
    findings.append(finding)

worst = 'ok'
for f in findings:
    if f.get('severity') == 'critical': worst = 'critical'; break
    elif f.get('severity') == 'warning': worst = 'warning'
print(json.dumps({'status': worst, 'findings': findings}))
" "$state_dir_py" "$root_py" "$declining_threshold" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _TUNE_OUTCOMES_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _TUNE_OUTCOMES_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Scanner: Suggestions status
# ---------------------------------------------------------------------------
_tune_scan_suggestions() {
  local root; root="$(_tune_project_root)"
  local suggestions_file="$root/logs/agents/tuning-suggestions.json"
  local suggestions_py; suggestions_py="$(_tune_native_path "$suggestions_file")"
  local max_pending
  max_pending="$(_tune_config_val max_pending_suggestions 20)"

  local result
  result="$(python3 -c "
import json, sys, os

suggestions_file = sys.argv[1]
max_pending = int(sys.argv[2])

findings = []

if not os.path.isfile(suggestions_file):
    print(json.dumps({'status': 'ok', 'findings': [{'type': 'suggestions_status', 'detail': 'No suggestions file yet', 'severity': 'info', 'pending': 0, 'applied': 0, 'rejected': 0}]}))
    sys.exit(0)

try:
    with open(suggestions_file, 'r') as f:
        suggestions = json.load(f)
except Exception:
    suggestions = []

pending = sum(1 for s in suggestions if s.get('status') == 'pending')
applied = sum(1 for s in suggestions if s.get('status') == 'applied')
rejected = sum(1 for s in suggestions if s.get('status') == 'rejected')

severity = 'info'
detail = f'{pending} pending, {applied} applied, {rejected} rejected (total: {len(suggestions)})'
if pending > max_pending:
    severity = 'warning'
    detail += f' -- exceeds max pending ({max_pending})'

findings.append({
    'type': 'suggestions_status',
    'detail': detail,
    'severity': severity,
    'pending': pending,
    'applied': applied,
    'rejected': rejected,
    'total': len(suggestions)
})

worst = 'ok'
for f in findings:
    if f.get('severity') == 'warning': worst = 'warning'
    if f.get('severity') == 'critical': worst = 'critical'; break
print(json.dumps({'status': worst, 'findings': findings}))
" "$suggestions_py" "$max_pending" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _TUNE_SUGGESTIONS_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _TUNE_SUGGESTIONS_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Scanner: Effectiveness (before/after for applied suggestions)
# ---------------------------------------------------------------------------
_tune_scan_effectiveness() {
  local root; root="$(_tune_project_root)"
  local root_py; root_py="$(_tune_native_path "$root")"
  local state_dir="$root/logs/agents"
  local state_dir_py; state_dir_py="$(_tune_native_path "$state_dir")"
  local suggestions_file="$state_dir/tuning-suggestions.json"
  local suggestions_py; suggestions_py="$(_tune_native_path "$suggestions_file")"

  local result
  result="$(python3 -c "
import json, glob, sys, os

state_dir = sys.argv[1]
suggestions_file = sys.argv[2]

findings = []

if not os.path.isfile(suggestions_file):
    print(json.dumps({'status': 'ok', 'findings': [{'type': 'effectiveness_status', 'detail': 'No suggestions to evaluate', 'severity': 'info'}]}))
    sys.exit(0)

try:
    with open(suggestions_file, 'r') as f:
        suggestions = json.load(f)
except Exception:
    suggestions = []

applied = [s for s in suggestions if s.get('status') == 'applied']
if not applied:
    findings.append({
        'type': 'effectiveness_status',
        'detail': 'No applied suggestions to evaluate',
        'severity': 'info'
    })
    print(json.dumps({'status': 'ok', 'findings': findings}))
    sys.exit(0)

# Check if any applied suggestions made performance worse
# Load analysis files for the roles involved
for s in applied:
    role = s.get('role', '')
    analysis_file = os.path.join(state_dir, f'tuning-analysis-{role}.json')
    if not os.path.isfile(analysis_file):
        continue
    try:
        with open(analysis_file, 'r') as f:
            analysis = json.load(f)
    except Exception:
        continue

    if analysis.get('declining', False):
        findings.append({
            'type': 'effectiveness_regression',
            'detail': f'Applied suggestion {s.get(\"id\",\"?\")} for {role} but performance is still declining',
            'severity': 'warning',
            'suggestion_id': s.get('id'),
            'role': role
        })
    else:
        findings.append({
            'type': 'effectiveness_ok',
            'detail': f'Applied suggestion {s.get(\"id\",\"?\")} for {role}: performance stable or improving',
            'severity': 'info',
            'suggestion_id': s.get('id'),
            'role': role
        })

if not findings:
    findings.append({
        'type': 'effectiveness_status',
        'detail': f'{len(applied)} applied suggestion(s) -- no analysis data to compare',
        'severity': 'info'
    })

worst = 'ok'
for f in findings:
    if f.get('severity') == 'critical': worst = 'critical'; break
    elif f.get('severity') == 'warning': worst = 'warning'
print(json.dumps({'status': worst, 'findings': findings}))
" "$state_dir_py" "$suggestions_py" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _TUNE_EFFECTIVENESS_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _TUNE_EFFECTIVENESS_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Scanner: Prompt staleness
# ---------------------------------------------------------------------------
_tune_scan_prompts() {
  local root; root="$(_tune_project_root)"
  local root_py; root_py="$(_tune_native_path "$root")"
  local prompts_dir="$root/agents/prompts"
  local prompts_dir_py; prompts_dir_py="$(_tune_native_path "$prompts_dir")"
  local suggestions_file="$root/logs/agents/tuning-suggestions.json"
  local suggestions_py; suggestions_py="$(_tune_native_path "$suggestions_file")"
  local staleness_days
  staleness_days="$(_tune_config_val prompt_staleness_days 14)"

  local result
  result="$(python3 -c "
import json, glob, sys, os
from datetime import datetime, timezone, timedelta

prompts_dir = sys.argv[1]
root = sys.argv[2]
suggestions_file = sys.argv[3]
staleness_days = int(sys.argv[4])

findings = []
now = datetime.now(timezone.utc)
stale_threshold = now - timedelta(days=staleness_days)

# Load suggestions to check for pending per role
pending_by_role = {}
if os.path.isfile(suggestions_file):
    try:
        with open(suggestions_file, 'r') as f:
            suggestions = json.load(f)
        for s in suggestions:
            if s.get('status') == 'pending':
                role = s.get('role', '')
                pending_by_role[role] = pending_by_role.get(role, 0) + 1
    except Exception:
        pass

if not os.path.isdir(prompts_dir):
    findings.append({
        'type': 'prompts_missing',
        'detail': 'agents/prompts/ directory not found',
        'severity': 'info'
    })
    print(json.dumps({'status': 'ok', 'findings': findings}))
    sys.exit(0)

stale_count = 0
for prompt_file in sorted(glob.glob(os.path.join(prompts_dir, '*.md'))):
    role = os.path.splitext(os.path.basename(prompt_file))[0]
    mtime = datetime.fromtimestamp(os.path.getmtime(prompt_file), tz=timezone.utc)
    days_old = (now - mtime).days

    if mtime < stale_threshold:
        severity = 'info'
        detail = f'{role} prompt is {days_old} days old (threshold: {staleness_days}d)'
        if pending_by_role.get(role, 0) > 0:
            severity = 'warning'
            detail += f' -- has {pending_by_role[role]} pending suggestion(s)'
            stale_count += 1

        findings.append({
            'type': 'stale_prompt',
            'detail': detail,
            'severity': severity,
            'role': role,
            'days_old': days_old,
            'pending_suggestions': pending_by_role.get(role, 0),
            'file': os.path.relpath(prompt_file, root)
        })

if not findings:
    findings.append({
        'type': 'prompts_fresh',
        'detail': f'All prompts updated within {staleness_days} days',
        'severity': 'info'
    })

worst = 'ok'
for f in findings:
    if f.get('severity') == 'critical': worst = 'critical'; break
    elif f.get('severity') == 'warning': worst = 'warning'
print(json.dumps({'status': worst, 'findings': findings}))
" "$prompts_dir_py" "$root_py" "$suggestions_py" "$staleness_days" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _TUNE_PROMPTS_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _TUNE_PROMPTS_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Report writer
# ---------------------------------------------------------------------------
_tune_write_report() {
  local root; root="$(_tune_project_root)"
  local report_dir="$root/logs/agents"
  local report_dir_py; report_dir_py="$(_tune_native_path "$report_dir")"
  local ts; ts="$(_tune_timestamp_id)"
  local report_file="$report_dir/tuning-report-${ts}.json"
  local report_file_py; report_file_py="$(_tune_native_path "$report_file")"
  local overall="$1"

  mkdir -p "$report_dir"

  python3 -c "
import json, sys, glob, os
from datetime import datetime, timezone

report_file = sys.argv[1]; report_dir = sys.argv[2]; overall = sys.argv[3]
outcomes_s = sys.argv[4]; outcomes_f = sys.argv[5]
suggestions_s = sys.argv[6]; suggestions_f = sys.argv[7]
effectiveness_s = sys.argv[8]; effectiveness_f = sys.argv[9]
prompts_s = sys.argv[10]; prompts_f = sys.argv[11]

now = datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')
all_f = json.loads(outcomes_f) + json.loads(suggestions_f) + json.loads(effectiveness_f) + json.loads(prompts_f)

report = {
    'agent': 'self-tuning',
    'report_id': 'TN-' + os.path.basename(report_file).replace('tuning-report-','').replace('.json',''),
    'timestamp': now,
    'scanners': {
        'outcomes': {'status': outcomes_s, 'findings': json.loads(outcomes_f)},
        'suggestions': {'status': suggestions_s, 'findings': json.loads(suggestions_f)},
        'effectiveness': {'status': effectiveness_s, 'findings': json.loads(effectiveness_f)},
        'prompts': {'status': prompts_s, 'findings': json.loads(prompts_f)}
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

reports = sorted(glob.glob(os.path.join(report_dir, 'tuning-report-*.json')))
while len(reports) > 50: os.remove(reports.pop(0))

print(report_file)
" "$report_file_py" "$report_dir_py" "$overall" \
  "$_TUNE_OUTCOMES_STATUS" "$_TUNE_OUTCOMES_FINDINGS" \
  "$_TUNE_SUGGESTIONS_STATUS" "$_TUNE_SUGGESTIONS_FINDINGS" \
  "$_TUNE_EFFECTIVENESS_STATUS" "$_TUNE_EFFECTIVENESS_FINDINGS" \
  "$_TUNE_PROMPTS_STATUS" "$_TUNE_PROMPTS_FINDINGS"
}

# ---------------------------------------------------------------------------
# Card creator
# ---------------------------------------------------------------------------
_tune_create_cards() {
  local root; root="$(_tune_project_root)"
  local cards_dir="$root/logs/warroom/cards"
  local cards_dir_py; cards_dir_py="$(_tune_native_path "$cards_dir")"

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
    title = f'[Tuning] {ft.replace(\"_\",\" \").title()}'
    if title in existing_titles: continue
    worst_sev = 'critical' if any(f.get('severity')=='critical' for f in findings) else 'warning'
    priority = 'high' if worst_sev == 'critical' else 'medium'
    lines = [f'Self-tuning scanner detected {len(findings)} finding(s):','']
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
        'tags': ['tuning','self-tuning',ft], 'source_agent': 'self-tuning',
        'source_feature': None
    }
    atomic_write_json(filepath, card)
    created.append(card_id)

if created: print(f'[tuning] Created {len(created)} War Room card(s): {\" \".join(created)}')
else: print('[tuning] No new cards created')
" "$cards_dir_py" \
  "$_TUNE_OUTCOMES_FINDINGS" "$_TUNE_SUGGESTIONS_FINDINGS" \
  "$_TUNE_EFFECTIVENESS_FINDINGS" "$_TUNE_PROMPTS_FINDINGS"
}

# ---------------------------------------------------------------------------
# Human-readable report generators
# ---------------------------------------------------------------------------
tune_generate_suggestions_report() {
  local root; root="$(_tune_project_root)"
  local suggestions_file="$root/logs/agents/tuning-suggestions.json"
  local suggestions_py; suggestions_py="$(_tune_native_path "$suggestions_file")"

  python3 -c "
import json, sys, os

suggestions_file = sys.argv[1]

print('=' * 60)
print('  SELF-TUNING SUGGESTIONS REPORT')
print('=' * 60)
print()

if not os.path.isfile(suggestions_file):
    print('  No suggestions found.')
    print()
    print('=' * 60)
    sys.exit(0)

with open(suggestions_file, 'r') as f:
    suggestions = json.load(f)

pending = [s for s in suggestions if s.get('status') == 'pending']
applied = [s for s in suggestions if s.get('status') == 'applied']
rejected = [s for s in suggestions if s.get('status') == 'rejected']

print(f'Total: {len(suggestions)} | Pending: {len(pending)} | Applied: {len(applied)} | Rejected: {len(rejected)}')
print()

if pending:
    print('PENDING:')
    for s in pending:
        print(f'  [{s.get(\"id\",\"?\")}] {s.get(\"role\",\"?\")}')
        print(f'    {s.get(\"suggestion\",\"\")}')
        print(f'    Reasoning: {s.get(\"reasoning\",\"\")}')
        print()

if applied:
    print('APPLIED:')
    for s in applied:
        print(f'  [{s.get(\"id\",\"?\")}] {s.get(\"role\",\"?\")} (applied {s.get(\"applied_at\",\"?\")[:10]})')
        print(f'    {s.get(\"suggestion\",\"\")}')
        print()

if rejected:
    print('REJECTED:')
    for s in rejected:
        reason = s.get('reject_reason', '')
        print(f'  [{s.get(\"id\",\"?\")}] {s.get(\"role\",\"?\")} (rejected {s.get(\"rejected_at\",\"?\")[:10]})')
        print(f'    {s.get(\"suggestion\",\"\")}')
        if reason: print(f'    Reason: {reason}')
        print()

print('=' * 60)
" "$suggestions_py" 2>/dev/null
}

tune_generate_effectiveness_report() {
  _tune_scan_effectiveness

  python3 -c "
import json, sys

findings = json.loads(sys.argv[1])

print('=' * 60)
print('  SELF-TUNING EFFECTIVENESS REPORT')
print('=' * 60)
print()

for f in findings:
    ftype = f.get('type', '')
    if ftype == 'effectiveness_regression':
        print(f'  [REGRESS] {f.get(\"detail\",\"\")}')
    elif ftype == 'effectiveness_ok':
        print(f'  [OK] {f.get(\"detail\",\"\")}')
    else:
        print(f'  [INFO] {f.get(\"detail\",\"\")}')

print()
print('=' * 60)
" "$_TUNE_EFFECTIVENESS_FINDINGS" 2>/dev/null
}

# ---------------------------------------------------------------------------
# Main entry point
# ---------------------------------------------------------------------------
tune_scan_all() {
  local dry_run=0
  [[ "${1:-}" == "--dry-run" || "${1:-}" == "1" ]] && dry_run=1

  _tune_scan_outcomes
  _tune_scan_suggestions
  _tune_scan_effectiveness
  _tune_scan_prompts

  local overall
  overall="$(_tune_worst_status "$_TUNE_OUTCOMES_STATUS" "$_TUNE_SUGGESTIONS_STATUS" "$_TUNE_EFFECTIVENESS_STATUS" "$_TUNE_PROMPTS_STATUS")"

  local report_file
  report_file="$(_tune_write_report "$overall")"

  if [[ $dry_run -eq 0 ]]; then
    _tune_create_cards
  fi

  local mode="Scan"
  [[ $dry_run -eq 1 ]] && mode="DRY RUN"
  echo "[tuning] ${mode} complete: outcomes=${_TUNE_OUTCOMES_STATUS} suggestions=${_TUNE_SUGGESTIONS_STATUS} effectiveness=${_TUNE_EFFECTIVENESS_STATUS} prompts=${_TUNE_PROMPTS_STATUS} overall=${overall}"
  if [[ -n "${report_file:-}" ]]; then
    echo "[tuning] Report: ${report_file}"
  fi
}
