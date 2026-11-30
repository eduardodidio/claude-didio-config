#!/usr/bin/env bash
# smart-routing.sh -- F85 Smart Routing: AI task routing by agent performance.
#
# Source this file (do NOT execute directly):
#   source "$DIDIO_HOME/lib/smart-routing.sh"
#
# Scanners:
#   _routing_scan_scores       Read and report per-agent performance scores
#   _routing_scan_patterns     Analyze routing history for patterns
#   _routing_scan_efficiency   Compare routed vs non-routed pipelines
#   _routing_scan_fairness     Check work distribution balance across agents
#
# Main entry:
#   routing_scan_all [--dry-run]   Run all scanners, write report, create cards

[[ -n "${_SMART_ROUTING_LOADED:-}" ]] && return 0
_SMART_ROUTING_LOADED=1

# -- Resolve lib dir for didio_filelock --
_ROUTING_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export PYTHONPATH="${_ROUTING_LIB_DIR}${PYTHONPATH:+:$PYTHONPATH}"

_routing_project_root() {
  if [[ -n "${DIDIO_PROJECT_ROOT:-}" ]]; then echo "$DIDIO_PROJECT_ROOT"
  elif [[ -n "${PROJECT_ROOT:-}" ]]; then echo "$PROJECT_ROOT"
  else echo "$PWD"; fi
}

_routing_native_path() {
  if command -v cygpath &>/dev/null; then cygpath -m "$1"; else echo "$1"; fi
}

_routing_now_iso() { date -u +"%Y-%m-%dT%H:%M:%SZ"; }
_routing_timestamp_id() { date -u +"%Y%m%d-%H%M%S"; }

_routing_worst_status() {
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
_ROUTING_SCORES_STATUS="ok";      _ROUTING_SCORES_FINDINGS="[]"
_ROUTING_PATTERNS_STATUS="ok";    _ROUTING_PATTERNS_FINDINGS="[]"
_ROUTING_EFFICIENCY_STATUS="ok";  _ROUTING_EFFICIENCY_FINDINGS="[]"
_ROUTING_FAIRNESS_STATUS="ok";    _ROUTING_FAIRNESS_FINDINGS="[]"

# ---------------------------------------------------------------------------
# Config reader
# ---------------------------------------------------------------------------
_routing_read_config() {
  local root; root="$(_routing_project_root)"
  local config_file="$root/didio.config.json"
  local config_py; config_py="$(_routing_native_path "$config_file")"
  python3 -c "
import json, sys
try:
    with open(sys.argv[1], 'r') as f: d = json.load(f)
    r = d.get('routing', {})
    print(json.dumps(r))
except: print('{}')
" "$config_py" 2>/dev/null || echo '{}'
}

# ---------------------------------------------------------------------------
# Core: routing_score_agent <agent_role> [feature_type]
# ---------------------------------------------------------------------------
routing_score_agent() {
  local agent_role="${1:?routing_score_agent requires agent_role}"
  local feature_type="${2:-}"
  local root; root="$(_routing_project_root)"
  local state_dir="$root/logs/agents"
  local state_dir_py; state_dir_py="$(_routing_native_path "$state_dir")"
  local config_json; config_json="$(_routing_read_config)"

  python3 -c "
import json, glob, sys, os
from datetime import datetime, timezone

state_dir = sys.argv[1]
agent_role = sys.argv[2]
feature_type = sys.argv[3] if len(sys.argv) > 3 and sys.argv[3] else None
config = json.loads(sys.argv[4])

weights = config.get('score_weights', {'success_rate': 40, 'speed': 30, 'no_rework': 30})
w_success = weights.get('success_rate', 40)
w_speed = weights.get('speed', 30)
w_rework = weights.get('no_rework', 30)
min_datapoints = config.get('min_datapoints', 3)

# Target minutes per stage (defaults)
target_minutes = {
    'architect': 10, 'developer': 30, 'techlead': 15,
    'qa': 15, 'readiness': 5, 'tea': 10,
    'handler': 10, 'gatekeeper': 10
}

total = 0
completed_ok = 0
rework_count = 0
durations = []

for f in sorted(glob.glob(os.path.join(state_dir, 'pipeline-*.state.json'))):
    try:
        with open(f, 'r') as fh:
            d = json.load(fh)
    except Exception:
        continue

    stages = d.get('stages', {})
    stages_completed = d.get('stages_completed', [])
    status = d.get('status', '')
    exit_code = d.get('exit_code')

    # Check if this agent was involved
    involved = False

    # Simple role matching: check stages_completed or stage field
    if agent_role in stages_completed:
        involved = True
    elif agent_role == d.get('stage', ''):
        involved = True
    # Also check pipeline roles (architect, developer, etc.)
    for sc in stages_completed:
        if agent_role in sc:
            involved = True
            break

    if not involved:
        continue

    total += 1

    if status in ('done', 'completed') and (exit_code is None or exit_code == 0):
        completed_ok += 1
    elif status == 'failed' and exit_code is not None and exit_code != 0:
        # Check if this was a rework (re-run of same feature)
        feature = d.get('feature', '')
        # Count pipelines with same feature as rework indicator
        pass

    # Try to extract duration from timestamps
    started = d.get('started_at', '')
    updated = d.get('updated_at', '')
    if started and updated:
        try:
            s = datetime.fromisoformat(started.replace('Z', '+00:00'))
            u = datetime.fromisoformat(updated.replace('Z', '+00:00'))
            dur = (u - s).total_seconds() / 60.0
            if dur > 0:
                durations.append(dur)
        except Exception:
            pass

# Count reworks: features that appear more than once
feature_counts = {}
for f in sorted(glob.glob(os.path.join(state_dir, 'pipeline-*.state.json'))):
    try:
        with open(f, 'r') as fh:
            d = json.load(fh)
        feature = d.get('feature', '')
        if feature:
            feature_counts[feature] = feature_counts.get(feature, 0) + 1
    except Exception:
        continue
rework_count = sum(1 for c in feature_counts.values() if c > 1)
total_features = len(feature_counts) if feature_counts else 1

if total < min_datapoints:
    # Not enough data - return a default score with low confidence
    result = {'score': 50, 'confidence': 0.1, 'agent': agent_role,
              'datapoints': total, 'detail': 'insufficient data'}
    print(json.dumps(result))
    sys.exit(0)

# Compute sub-scores
success_rate = (completed_ok / total * 100) if total > 0 else 0

target = target_minutes.get(agent_role, 20)
avg_duration = sum(durations) / len(durations) if durations else target
speed_score = max(0, min(100, 100 - (avg_duration / target * 100 - 100)))
if avg_duration <= target:
    speed_score = 100

rework_rate = rework_count / total_features if total_features > 0 else 0
no_rework_score = (1 - rework_rate) * 100

# Final score
score = (success_rate * w_success / 100) + (speed_score * w_speed / 100) + (no_rework_score * w_rework / 100)
score = max(0, min(100, round(score, 1)))

confidence = min(1.0, total / 10.0)

result = {
    'score': score,
    'confidence': round(confidence, 2),
    'agent': agent_role,
    'datapoints': total,
    'success_rate': round(success_rate, 1),
    'avg_duration_minutes': round(avg_duration, 1),
    'speed_score': round(speed_score, 1),
    'rework_rate': round(rework_rate, 3),
    'no_rework_score': round(no_rework_score, 1),
    'feature_type': feature_type
}
print(json.dumps(result))
" "$state_dir_py" "$agent_role" "${feature_type:-}" "$config_json" 2>/dev/null || echo '{"score":50,"confidence":0,"agent":"'"$agent_role"'","datapoints":0,"detail":"error computing score"}'
}

# ---------------------------------------------------------------------------
# Core: routing_recommend <task_type>
# ---------------------------------------------------------------------------
routing_recommend() {
  local task_type="${1:?routing_recommend requires task_type}"
  local root; root="$(_routing_project_root)"
  local scores_file="$root/logs/agents/routing-scores.json"
  local scores_py; scores_py="$(_routing_native_path "$scores_file")"
  local config_json; config_json="$(_routing_read_config)"

  python3 -c "
import json, sys, os

scores_file = sys.argv[1]
task_type = sys.argv[2]
config = json.loads(sys.argv[3])

fallback = config.get('fallback', 'round-robin')
threshold = config.get('underperformer_threshold', 50)

# Load scores
scores = {}
if os.path.isfile(scores_file):
    try:
        with open(scores_file, 'r') as f:
            data = json.load(f)
        scores = data.get('agents', {})
    except Exception:
        pass

if not scores:
    # No scores available - use fallback
    result = {
        'recommended_agent': task_type,
        'confidence': 0.1,
        'reasoning': f'No performance data available. Using fallback strategy: {fallback}.',
        'fallback_used': True
    }
    print(json.dumps(result))
    sys.exit(0)

# Task type maps to pipeline stage roles
task_role_map = {
    'architect': ['architect'],
    'developer': ['developer'],
    'techlead': ['techlead'],
    'qa': ['qa'],
    'readiness': ['readiness'],
    'tea': ['tea'],
    'small': ['architect', 'developer', 'techlead', 'qa'],
    'medium': ['architect', 'developer', 'techlead', 'qa'],
    'large': ['architect', 'developer', 'techlead', 'qa'],
    'pipeline': ['architect', 'developer', 'techlead', 'qa'],
}

candidate_roles = task_role_map.get(task_type, [task_type])

best_agent = None
best_score = -1
reasoning_parts = []

for role in candidate_roles:
    agent_data = scores.get(role, {})
    score = agent_data.get('score', 50)
    confidence = agent_data.get('confidence', 0)

    if score > best_score:
        best_score = score
        best_agent = role

    if score < threshold:
        reasoning_parts.append(f'{role} underperforming (score={score})')
    else:
        reasoning_parts.append(f'{role} score={score} confidence={confidence}')

if best_agent is None:
    best_agent = task_type
    reasoning = f'No candidates found. Falling back to {fallback}.'
    confidence = 0.1
else:
    agent_data = scores.get(best_agent, {})
    confidence = agent_data.get('confidence', 0.5)
    reasoning = f'Best performer for {task_type}: {best_agent} (score={best_score}). ' + '; '.join(reasoning_parts)

result = {
    'recommended_agent': best_agent,
    'confidence': confidence,
    'reasoning': reasoning,
    'score': best_score,
    'fallback_used': False
}
print(json.dumps(result))
" "$scores_py" "$task_type" "$config_json" 2>/dev/null || echo '{"recommended_agent":"'"$task_type"'","confidence":0,"reasoning":"error computing recommendation","fallback_used":true}'
}

# ---------------------------------------------------------------------------
# Core: routing_update_scores
# ---------------------------------------------------------------------------
routing_update_scores() {
  local root; root="$(_routing_project_root)"
  local state_dir="$root/logs/agents"
  local state_dir_py; state_dir_py="$(_routing_native_path "$state_dir")"
  local scores_file="$root/logs/agents/routing-scores.json"
  local scores_py; scores_py="$(_routing_native_path "$scores_file")"
  local config_json; config_json="$(_routing_read_config)"

  mkdir -p "$state_dir"

  python3 -c "
import json, glob, sys, os
from datetime import datetime, timezone

state_dir = sys.argv[1]
scores_file = sys.argv[2]
config = json.loads(sys.argv[3])

weights = config.get('score_weights', {'success_rate': 40, 'speed': 30, 'no_rework': 30})
w_success = weights.get('success_rate', 40)
w_speed = weights.get('speed', 30)
w_rework = weights.get('no_rework', 30)
min_datapoints = config.get('min_datapoints', 3)

target_minutes = {
    'architect': 10, 'developer': 30, 'techlead': 15,
    'qa': 15, 'readiness': 5, 'tea': 10,
    'handler': 10, 'gatekeeper': 10, 'handler_gate': 10,
    'waves': 60, 'post_review': 10
}

# Collect per-role stats
role_stats = {}
feature_counts = {}
all_roles = set()

for f in sorted(glob.glob(os.path.join(state_dir, 'pipeline-*.state.json'))):
    try:
        with open(f, 'r') as fh:
            d = json.load(fh)
    except Exception:
        continue

    feature = d.get('feature', '')
    status = d.get('status', '')
    exit_code = d.get('exit_code')
    started = d.get('started_at', '')
    updated = d.get('updated_at', '')

    if feature:
        feature_counts[feature] = feature_counts.get(feature, 0) + 1

    stages_completed = d.get('stages_completed', [])
    is_success = status in ('done', 'completed') and (exit_code is None or exit_code == 0)

    for role in stages_completed:
        all_roles.add(role)
        if role not in role_stats:
            role_stats[role] = {'total': 0, 'ok': 0, 'durations': []}
        role_stats[role]['total'] += 1
        if is_success:
            role_stats[role]['ok'] += 1

    # Duration
    if started and updated:
        try:
            s = datetime.fromisoformat(started.replace('Z', '+00:00'))
            u = datetime.fromisoformat(updated.replace('Z', '+00:00'))
            dur = (u - s).total_seconds() / 60.0
            if dur > 0:
                for role in stages_completed:
                    # Approximate per-stage duration by dividing equally
                    per_stage = dur / max(len(stages_completed), 1)
                    role_stats[role]['durations'].append(per_stage)
        except Exception:
            pass

# Count reworks
total_features = len(feature_counts) if feature_counts else 1
rework_count = sum(1 for c in feature_counts.values() if c > 1)
rework_rate = rework_count / total_features

# Compute scores
agents = {}
now = datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')

for role in sorted(all_roles):
    stats = role_stats.get(role, {'total': 0, 'ok': 0, 'durations': []})
    total = stats['total']
    ok = stats['ok']
    durations = stats['durations']

    success_rate = (ok / total * 100) if total > 0 else 0
    target = target_minutes.get(role, 20)
    avg_duration = sum(durations) / len(durations) if durations else target

    if avg_duration <= target:
        speed_score = 100
    else:
        speed_score = max(0, min(100, 100 - (avg_duration / target * 100 - 100)))

    no_rework_score = (1 - rework_rate) * 100

    score = (success_rate * w_success / 100) + (speed_score * w_speed / 100) + (no_rework_score * w_rework / 100)
    score = max(0, min(100, round(score, 1)))
    confidence = min(1.0, total / 10.0)

    agents[role] = {
        'score': score,
        'confidence': round(confidence, 2),
        'datapoints': total,
        'success_rate': round(success_rate, 1),
        'avg_duration_minutes': round(avg_duration, 1),
        'speed_score': round(speed_score, 1),
        'rework_rate': round(rework_rate, 3),
        'no_rework_score': round(no_rework_score, 1),
        'updated_at': now
    }

result = {
    'updated_at': now,
    'total_pipelines': sum(r['total'] for r in role_stats.values()) if role_stats else 0,
    'total_features': total_features,
    'rework_rate': round(rework_rate, 3),
    'agents': agents
}

with open(scores_file, 'w') as f:
    json.dump(result, f, indent=2)
    f.write('\n')

print(f'[routing] Updated scores for {len(agents)} agent roles -> {scores_file}')
" "$state_dir_py" "$scores_py" "$config_json" 2>/dev/null || echo '[routing] Error computing scores'
}

# ---------------------------------------------------------------------------
# Core: routing_history
# ---------------------------------------------------------------------------
routing_history() {
  local root; root="$(_routing_project_root)"
  local history_file="$root/logs/agents/routing-history.json"
  local history_py; history_py="$(_routing_native_path "$history_file")"

  python3 -c "
import json, sys, os

history_file = sys.argv[1]
if not os.path.isfile(history_file):
    print('No routing history found.')
    sys.exit(0)

try:
    with open(history_file, 'r') as f:
        data = json.load(f)
except Exception as e:
    print(f'Error reading history: {e}')
    sys.exit(0)

entries = data.get('entries', [])
if not entries:
    print('Routing history is empty.')
    sys.exit(0)

print(f'Routing History ({len(entries)} entries):')
print(f'{\"TIMESTAMP\":<22} {\"TASK\":<15} {\"AGENT\":<12} {\"SCORE\":<8} {\"CONF\":<6}')
print('-' * 65)
for e in entries[-20:]:  # Show last 20
    ts = e.get('timestamp', '?')[:19]
    task = e.get('task_type', '?')[:14]
    agent = e.get('agent', '?')[:11]
    score = str(e.get('score', '?'))[:7]
    conf = str(e.get('confidence', '?'))[:5]
    print(f'{ts:<22} {task:<15} {agent:<12} {score:<8} {conf:<6}')
" "$history_py" 2>/dev/null || echo 'No routing history available.'
}

# ---------------------------------------------------------------------------
# Scanner: Scores
# ---------------------------------------------------------------------------
_routing_scan_scores() {
  local root; root="$(_routing_project_root)"
  local scores_file="$root/logs/agents/routing-scores.json"
  local scores_py; scores_py="$(_routing_native_path "$scores_file")"
  local config_json; config_json="$(_routing_read_config)"

  local result
  result="$(python3 -c "
import json, sys, os

scores_file = sys.argv[1]
config = json.loads(sys.argv[2])
threshold = config.get('underperformer_threshold', 50)

findings = []

if not os.path.isfile(scores_file):
    findings.append({
        'type': 'no_scores',
        'detail': 'No routing scores file found. Run routing_update_scores first.',
        'severity': 'info'
    })
    print(json.dumps({'status': 'ok', 'findings': findings}))
    sys.exit(0)

try:
    with open(scores_file, 'r') as f:
        data = json.load(f)
except Exception as e:
    findings.append({
        'type': 'scores_error',
        'detail': f'Error reading scores: {e}',
        'severity': 'warning'
    })
    print(json.dumps({'status': 'warning', 'findings': findings}))
    sys.exit(0)

agents = data.get('agents', {})
if not agents:
    findings.append({
        'type': 'empty_scores',
        'detail': 'Scores file exists but has no agent data.',
        'severity': 'info'
    })
    print(json.dumps({'status': 'ok', 'findings': findings}))
    sys.exit(0)

# Rank agents
ranked = sorted(agents.items(), key=lambda x: x[1].get('score', 0), reverse=True)
rank_detail = ', '.join([f'{r[0]}={r[1].get(\"score\",0)}' for r in ranked])
findings.append({
    'type': 'agent_rankings',
    'detail': f'Agent rankings: {rank_detail}',
    'severity': 'info',
    'rankings': [{
        'agent': r[0],
        'score': r[1].get('score', 0),
        'confidence': r[1].get('confidence', 0),
        'datapoints': r[1].get('datapoints', 0)
    } for r in ranked]
})

# Flag underperformers
underperformers = [(name, data) for name, data in agents.items() if data.get('score', 0) < threshold]
if underperformers:
    for name, udata in underperformers:
        findings.append({
            'type': 'underperformer',
            'detail': f'Agent {name} underperforming: score={udata.get(\"score\",0)} (threshold={threshold})',
            'severity': 'warning',
            'agent': name,
            'score': udata.get('score', 0)
        })

worst = 'ok'
for f in findings:
    if f.get('severity') == 'critical': worst = 'critical'; break
    elif f.get('severity') == 'warning': worst = 'warning'
print(json.dumps({'status': worst, 'findings': findings}))
" "$scores_py" "$config_json" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _ROUTING_SCORES_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _ROUTING_SCORES_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Scanner: Patterns
# ---------------------------------------------------------------------------
_routing_scan_patterns() {
  local root; root="$(_routing_project_root)"
  local history_file="$root/logs/agents/routing-history.json"
  local history_py; history_py="$(_routing_native_path "$history_file")"

  local result
  result="$(python3 -c "
import json, sys, os
from collections import Counter

history_file = sys.argv[1]
findings = []

if not os.path.isfile(history_file):
    findings.append({
        'type': 'no_history',
        'detail': 'No routing history file found.',
        'severity': 'info'
    })
    print(json.dumps({'status': 'ok', 'findings': findings}))
    sys.exit(0)

try:
    with open(history_file, 'r') as f:
        data = json.load(f)
except Exception:
    print(json.dumps({'status': 'ok', 'findings': []}))
    sys.exit(0)

entries = data.get('entries', [])
if not entries:
    findings.append({
        'type': 'empty_history',
        'detail': 'Routing history is empty.',
        'severity': 'info'
    })
    print(json.dumps({'status': 'ok', 'findings': findings}))
    sys.exit(0)

# Detect pattern: same task type always goes to same agent
task_agent_map = {}
for e in entries:
    task = e.get('task_type', '?')
    agent = e.get('agent', '?')
    task_agent_map.setdefault(task, []).append(agent)

for task, agents in task_agent_map.items():
    counter = Counter(agents)
    total = len(agents)
    if total >= 3:
        most_common_agent, count = counter.most_common(1)[0]
        pct = count / total * 100
        if pct >= 80:
            findings.append({
                'type': 'repeated_routing',
                'detail': f'Task type \"{task}\" routed to {most_common_agent} {pct:.0f}% of the time ({count}/{total})',
                'severity': 'info',
                'task_type': task,
                'agent': most_common_agent,
                'pct': round(pct, 1)
            })

# Detect pattern: agent always fails specific task types
for task, agents in task_agent_map.items():
    # Check failure entries
    failures = [e for e in entries if e.get('task_type') == task and e.get('outcome') == 'failed']
    if len(failures) >= 2:
        fail_agents = Counter([e.get('agent', '?') for e in failures])
        for agent, fcount in fail_agents.items():
            if fcount >= 2:
                findings.append({
                    'type': 'recurring_failure',
                    'detail': f'Agent {agent} failed task type \"{task}\" {fcount} times',
                    'severity': 'warning',
                    'agent': agent,
                    'task_type': task,
                    'failure_count': fcount
                })

worst = 'ok'
for f in findings:
    if f.get('severity') == 'critical': worst = 'critical'; break
    elif f.get('severity') == 'warning': worst = 'warning'
print(json.dumps({'status': worst, 'findings': findings}))
" "$history_py" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _ROUTING_PATTERNS_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _ROUTING_PATTERNS_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Scanner: Efficiency
# ---------------------------------------------------------------------------
_routing_scan_efficiency() {
  local root; root="$(_routing_project_root)"
  local state_dir="$root/logs/agents"
  local state_dir_py; state_dir_py="$(_routing_native_path "$state_dir")"
  local history_file="$root/logs/agents/routing-history.json"
  local history_py; history_py="$(_routing_native_path "$history_file")"

  local result
  result="$(python3 -c "
import json, glob, sys, os
from datetime import datetime, timezone

state_dir = sys.argv[1]
history_file = sys.argv[2]
findings = []

# Get features that were routed
routed_features = set()
if os.path.isfile(history_file):
    try:
        with open(history_file, 'r') as f:
            data = json.load(f)
        for e in data.get('entries', []):
            feat = e.get('feature', '')
            if feat:
                routed_features.add(feat)
    except Exception:
        pass

routed_durations = []
unrouted_durations = []

for f in sorted(glob.glob(os.path.join(state_dir, 'pipeline-*.state.json'))):
    try:
        with open(f, 'r') as fh:
            d = json.load(fh)
    except Exception:
        continue

    feature = d.get('feature', '')
    started = d.get('started_at', '')
    updated = d.get('updated_at', '')

    if not started or not updated:
        continue

    try:
        s = datetime.fromisoformat(started.replace('Z', '+00:00'))
        u = datetime.fromisoformat(updated.replace('Z', '+00:00'))
        dur = (u - s).total_seconds() / 60.0
        if dur <= 0:
            continue
    except Exception:
        continue

    if feature in routed_features:
        routed_durations.append(dur)
    else:
        unrouted_durations.append(dur)

avg_routed = sum(routed_durations) / len(routed_durations) if routed_durations else 0
avg_unrouted = sum(unrouted_durations) / len(unrouted_durations) if unrouted_durations else 0

findings.append({
    'type': 'efficiency_comparison',
    'detail': f'Avg cycle time: routed={avg_routed:.1f}min ({len(routed_durations)} pipelines), unrouted={avg_unrouted:.1f}min ({len(unrouted_durations)} pipelines)',
    'severity': 'info',
    'avg_routed_minutes': round(avg_routed, 1),
    'avg_unrouted_minutes': round(avg_unrouted, 1),
    'routed_count': len(routed_durations),
    'unrouted_count': len(unrouted_durations)
})

# Flag if routing isn't improving outcomes
if routed_durations and unrouted_durations and avg_routed > avg_unrouted * 1.1:
    findings.append({
        'type': 'routing_not_improving',
        'detail': f'Routed pipelines are slower ({avg_routed:.1f}min) than unrouted ({avg_unrouted:.1f}min). Consider reviewing routing strategy.',
        'severity': 'warning'
    })

worst = 'ok'
for f in findings:
    if f.get('severity') == 'critical': worst = 'critical'; break
    elif f.get('severity') == 'warning': worst = 'warning'
print(json.dumps({'status': worst, 'findings': findings}))
" "$state_dir_py" "$history_py" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _ROUTING_EFFICIENCY_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _ROUTING_EFFICIENCY_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Scanner: Fairness
# ---------------------------------------------------------------------------
_routing_scan_fairness() {
  local root; root="$(_routing_project_root)"
  local state_dir="$root/logs/agents"
  local state_dir_py; state_dir_py="$(_routing_native_path "$state_dir")"
  local config_json; config_json="$(_routing_read_config)"

  local result
  result="$(python3 -c "
import json, glob, sys, os
from collections import Counter

state_dir = sys.argv[1]
config = json.loads(sys.argv[2])
max_pct = config.get('fairness_max_pct', 60)

findings = []

# Count tasks per stage/role
role_counts = Counter()
total_tasks = 0

for f in sorted(glob.glob(os.path.join(state_dir, 'pipeline-*.state.json'))):
    try:
        with open(f, 'r') as fh:
            d = json.load(fh)
    except Exception:
        continue

    stages_completed = d.get('stages_completed', [])
    for role in stages_completed:
        role_counts[role] += 1
        total_tasks += 1

if total_tasks == 0:
    findings.append({
        'type': 'no_data',
        'detail': 'No pipeline data available for fairness analysis.',
        'severity': 'info'
    })
    print(json.dumps({'status': 'ok', 'findings': findings}))
    sys.exit(0)

# Check distribution
distribution = {}
imbalanced = []
for role, count in role_counts.most_common():
    pct = count / total_tasks * 100
    distribution[role] = {'count': count, 'pct': round(pct, 1)}
    if pct > max_pct:
        imbalanced.append((role, pct, count))

dist_detail = ', '.join([f'{r}={d[\"count\"]} ({d[\"pct\"]}%)' for r, d in sorted(distribution.items())])
findings.append({
    'type': 'work_distribution',
    'detail': f'Work distribution ({total_tasks} total tasks): {dist_detail}',
    'severity': 'info',
    'distribution': distribution,
    'total_tasks': total_tasks
})

for role, pct, count in imbalanced:
    findings.append({
        'type': 'imbalanced_distribution',
        'detail': f'Agent {role} handles {pct:.0f}% of tasks ({count}/{total_tasks}) -- exceeds {max_pct}% threshold',
        'severity': 'warning',
        'agent': role,
        'pct': round(pct, 1),
        'threshold': max_pct
    })

worst = 'ok'
for f in findings:
    if f.get('severity') == 'critical': worst = 'critical'; break
    elif f.get('severity') == 'warning': worst = 'warning'
print(json.dumps({'status': worst, 'findings': findings}))
" "$state_dir_py" "$config_json" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _ROUTING_FAIRNESS_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _ROUTING_FAIRNESS_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Report writer
# ---------------------------------------------------------------------------
_routing_write_report() {
  local root; root="$(_routing_project_root)"
  local report_dir="$root/logs/agents"
  local report_dir_py; report_dir_py="$(_routing_native_path "$report_dir")"
  local ts; ts="$(_routing_timestamp_id)"
  local report_file="$report_dir/routing-report-${ts}.json"
  local report_file_py; report_file_py="$(_routing_native_path "$report_file")"
  local overall="$1"

  mkdir -p "$report_dir"

  python3 -c "
import json, sys, glob, os
from datetime import datetime, timezone

report_file = sys.argv[1]; report_dir = sys.argv[2]; overall = sys.argv[3]
scores_s = sys.argv[4]; scores_f = sys.argv[5]
patterns_s = sys.argv[6]; patterns_f = sys.argv[7]
efficiency_s = sys.argv[8]; efficiency_f = sys.argv[9]
fairness_s = sys.argv[10]; fairness_f = sys.argv[11]

now = datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')
all_f = json.loads(scores_f) + json.loads(patterns_f) + json.loads(efficiency_f) + json.loads(fairness_f)

report = {
    'agent': 'routing',
    'report_id': 'RT-' + os.path.basename(report_file).replace('routing-report-','').replace('.json',''),
    'timestamp': now,
    'scanners': {
        'scores': {'status': scores_s, 'findings': json.loads(scores_f)},
        'patterns': {'status': patterns_s, 'findings': json.loads(patterns_f)},
        'efficiency': {'status': efficiency_s, 'findings': json.loads(efficiency_f)},
        'fairness': {'status': fairness_s, 'findings': json.loads(fairness_f)}
    },
    'overall_status': overall,
    'summary': {
        'total_findings': len(all_f),
        'critical': sum(1 for f in all_f if f.get('severity') == 'critical'),
        'warnings': sum(1 for f in all_f if f.get('severity') == 'warning')
    },
    'cards_created': []
}

with open(report_file, 'w') as f:
    json.dump(report, f, indent=2); f.write('\n')

# Cap old reports
reports = sorted(glob.glob(os.path.join(report_dir, 'routing-report-*.json')))
while len(reports) > 50: os.remove(reports.pop(0))

print(report_file)
" "$report_file_py" "$report_dir_py" "$overall" \
  "$_ROUTING_SCORES_STATUS" "$_ROUTING_SCORES_FINDINGS" \
  "$_ROUTING_PATTERNS_STATUS" "$_ROUTING_PATTERNS_FINDINGS" \
  "$_ROUTING_EFFICIENCY_STATUS" "$_ROUTING_EFFICIENCY_FINDINGS" \
  "$_ROUTING_FAIRNESS_STATUS" "$_ROUTING_FAIRNESS_FINDINGS"
}

# ---------------------------------------------------------------------------
# Card creator (dedup by title)
# ---------------------------------------------------------------------------
_routing_create_cards() {
  local root; root="$(_routing_project_root)"
  local cards_dir="$root/logs/warroom/cards"
  local cards_dir_py; cards_dir_py="$(_routing_native_path "$cards_dir")"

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
    title = f'[Routing] {ft.replace(\"_\",\" \").title()}'
    if title in existing_titles: continue
    worst_sev = 'critical' if any(f.get('severity')=='critical' for f in findings) else 'warning'
    priority = 'high' if worst_sev == 'critical' else 'medium'
    lines = [f'Smart routing scanner detected {len(findings)} finding(s):','']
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
        'tags': ['routing','smart-routing',ft], 'source_agent': 'smart-routing',
        'source_feature': None
    }
    atomic_write_json(filepath, card)
    created.append(card_id)

if created: print(f'[routing] Created {len(created)} War Room card(s): {\" \".join(created)}')
else: print('[routing] No new cards created')
" "$cards_dir_py" \
  "$_ROUTING_SCORES_FINDINGS" "$_ROUTING_PATTERNS_FINDINGS" \
  "$_ROUTING_EFFICIENCY_FINDINGS" "$_ROUTING_FAIRNESS_FINDINGS"
}

# ---------------------------------------------------------------------------
# Human-readable generators
# ---------------------------------------------------------------------------
routing_generate_scoreboard() {
  local root; root="$(_routing_project_root)"
  local scores_file="$root/logs/agents/routing-scores.json"
  local scores_py; scores_py="$(_routing_native_path "$scores_file")"

  python3 -c "
import json, sys, os

scores_file = sys.argv[1]
if not os.path.isfile(scores_file):
    print('No scores available. Run: didio routing update')
    sys.exit(0)

try:
    with open(scores_file, 'r') as f:
        data = json.load(f)
except Exception as e:
    print(f'Error reading scores: {e}')
    sys.exit(0)

agents = data.get('agents', {})
if not agents:
    print('No agent scores available.')
    sys.exit(0)

print('=' * 70)
print('  AGENT PERFORMANCE SCOREBOARD')
print('=' * 70)
print(f'  Updated: {data.get(\"updated_at\", \"?\")}')
print(f'  Pipelines analyzed: {data.get(\"total_pipelines\", 0)}')
print(f'  Features: {data.get(\"total_features\", 0)}')
print(f'  Rework rate: {data.get(\"rework_rate\", 0)*100:.1f}%')
print()
print(f'{\"AGENT\":<18} {\"SCORE\":<8} {\"CONF\":<6} {\"SUCCESS%\":<10} {\"AVG DUR\":<10} {\"SPEED\":<8} {\"DATA\":<6}')
print('-' * 70)

ranked = sorted(agents.items(), key=lambda x: x[1].get('score', 0), reverse=True)
for name, a in ranked:
    score = a.get('score', 0)
    conf = a.get('confidence', 0)
    success = a.get('success_rate', 0)
    dur = a.get('avg_duration_minutes', 0)
    speed = a.get('speed_score', 0)
    dp = a.get('datapoints', 0)
    marker = ' *' if score < 50 else ''
    print(f'{name:<18} {score:<8.1f} {conf:<6.2f} {success:<10.1f} {dur:<10.1f} {speed:<8.1f} {dp:<6}{marker}')

print()
print('  * = underperformer (score < 50)')
print('=' * 70)
" "$scores_py" 2>/dev/null || echo 'Error generating scoreboard.'
}

routing_generate_recommendations() {
  local root; root="$(_routing_project_root)"
  local scores_file="$root/logs/agents/routing-scores.json"
  local scores_py; scores_py="$(_routing_native_path "$scores_file")"
  local config_json; config_json="$(_routing_read_config)"

  python3 -c "
import json, sys, os

scores_file = sys.argv[1]
config = json.loads(sys.argv[2])

if not os.path.isfile(scores_file):
    print('No scores available. Run: didio routing update')
    sys.exit(0)

try:
    with open(scores_file, 'r') as f:
        data = json.load(f)
except Exception:
    print('Error reading scores.')
    sys.exit(0)

agents = data.get('agents', {})
threshold = config.get('underperformer_threshold', 50)

print('=' * 60)
print('  ROUTING RECOMMENDATIONS')
print('=' * 60)
print()

task_types = ['architect', 'developer', 'techlead', 'qa']
for task in task_types:
    agent_data = agents.get(task, {})
    score = agent_data.get('score', 50)
    conf = agent_data.get('confidence', 0)
    if score < threshold:
        print(f'  [{task}] WARN: score={score} -- consider retraining or investigation')
    else:
        print(f'  [{task}] OK: score={score}, confidence={conf:.2f}')

print()

# Overall recommendation
underperformers = [name for name, d in agents.items() if d.get('score', 100) < threshold]
if underperformers:
    print(f'  Underperformers: {\", \".join(underperformers)}')
    print(f'  Strategy: {config.get(\"strategy\", \"performance-weighted\")}')
    print(f'  Fallback: {config.get(\"fallback\", \"round-robin\")}')
else:
    print('  All agents performing within acceptable range.')

print()
print('=' * 60)
" "$scores_py" "$config_json" 2>/dev/null || echo 'Error generating recommendations.'
}

# ---------------------------------------------------------------------------
# Main entry point
# ---------------------------------------------------------------------------
routing_scan_all() {
  local dry_run=0
  [[ "${1:-}" == "--dry-run" || "${1:-}" == "1" ]] && dry_run=1

  _routing_scan_scores
  _routing_scan_patterns
  _routing_scan_efficiency
  _routing_scan_fairness

  local overall
  overall="$(_routing_worst_status "$_ROUTING_SCORES_STATUS" "$_ROUTING_PATTERNS_STATUS" "$_ROUTING_EFFICIENCY_STATUS" "$_ROUTING_FAIRNESS_STATUS")"

  local report_file
  report_file="$(_routing_write_report "$overall")"

  if [[ $dry_run -eq 0 ]]; then
    _routing_create_cards
  fi

  local mode="Scan"
  [[ $dry_run -eq 1 ]] && mode="DRY RUN"
  echo "[routing] ${mode} complete: scores=${_ROUTING_SCORES_STATUS} patterns=${_ROUTING_PATTERNS_STATUS} efficiency=${_ROUTING_EFFICIENCY_STATUS} fairness=${_ROUTING_FAIRNESS_STATUS} overall=${overall}"
  if [[ -n "${report_file:-}" ]]; then
    echo "[routing] Report: ${report_file}"
  fi
}
