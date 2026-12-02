#!/usr/bin/env bash
# Agent Papa — Sync agent for didio-command-center
# Collects local project snapshot and pushes to remote Command Center.
# Also polls for pending actions and executes them locally.
#
# Usage:
#   didio papa sync          — one-shot sync
#   didio papa poll          — poll and execute pending actions
#   didio papa loop [--interval N]  — continuous sync+poll loop
#
# Config (in didio.config.json):
#   blackhawk.command_center.url      — Command Center base URL
#   blackhawk.command_center.api_key  — API key for authentication
#   blackhawk.command_center.slug     — project slug (default: dirname)
#   blackhawk.command_center.interval — sync interval in seconds (default: 300)
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_ROOT="${DIDIO_PROJECT_ROOT:-$(cd "$SCRIPT_DIR/.." && pwd)}"
CONFIG="$PROJECT_ROOT/didio.config.json"

# --- Config helpers ---
get_config() {
  local key="$1" default="${2:-}"
  if [[ -f "$CONFIG" ]] && command -v python3 &>/dev/null; then
    python3 -c "
import json, sys
try:
    c = json.load(open('$CONFIG'))
    keys = '$key'.split('.')
    v = c
    for k in keys:
        v = v[k]
    print(v)
except:
    print('$default')
" 2>/dev/null
  else
    echo "$default"
  fi
}

CC_URL="$(get_config 'blackhawk.command_center.url' '')"
CC_API_KEY="$(get_config 'blackhawk.command_center.api_key' '')"
CC_SLUG="$(get_config 'blackhawk.command_center.slug' "$(basename "$PROJECT_ROOT")")"
CC_INTERVAL="$(get_config 'blackhawk.command_center.interval' '300')"

# --- Validation ---
check_config() {
  if [[ -z "$CC_URL" ]]; then
    echo "[papa] ERROR: blackhawk.command_center.url not configured in didio.config.json" >&2
    echo "[papa] Set it to your Render URL, e.g.: https://didio-command-center.onrender.com" >&2
    return 1
  fi
  if [[ -z "$CC_API_KEY" ]]; then
    echo "[papa] ERROR: blackhawk.command_center.api_key not configured" >&2
    return 1
  fi
}

# --- Collect snapshot ---
collect_snapshot() {
  python3 - "$PROJECT_ROOT" "$CC_SLUG" <<'PYEOF'
import json, sys, os, glob, datetime

root = sys.argv[1]
slug = sys.argv[2]

def read_json(path):
    try:
        with open(path, 'r', encoding='utf-8') as f:
            return json.load(f)
    except:
        return None

def read_json_files(pattern):
    results = []
    for p in sorted(glob.glob(pattern)):
        d = read_json(p)
        if d: results.append(d)
    return results

# Config
config = read_json(os.path.join(root, 'didio.config.json')) or {}

# Pipelines
agents_dir = os.path.join(root, 'logs', 'agents')
pipelines = read_json_files(os.path.join(agents_dir, 'pipeline-*.state.json'))
p_counts = {}
for p in pipelines:
    s = p.get('status', 'planned')
    p_counts[s] = p_counts.get(s, 0) + 1

# Warroom
cards_dir = os.path.join(root, 'logs', 'warroom', 'cards')
cards = read_json_files(os.path.join(cards_dir, '*.json'))
w_counts = {}
for c in cards:
    s = c.get('status', 'incoming')
    w_counts[s] = w_counts.get(s, 0) + 1

# Alerts
alerts_dir = os.path.join(root, 'logs', 'warroom', 'alerts')
alerts = read_json_files(os.path.join(alerts_dir, '*.json'))
pending = sum(1 for a in alerts if a.get('status') == 'pending')

# Health (simplified)
meta = config.get('meta_agents', {})
enabled_agents = sum(1 for v in meta.values() if isinstance(v, dict) and v.get('enabled'))
failed_p = p_counts.get('failed', 0)
score = max(0, 100 - failed_p * 15 - max(0, 5 - enabled_agents) * 5)
grade = 'A' if score >= 90 else 'B' if score >= 80 else 'C' if score >= 70 else 'D' if score >= 50 else 'F'
status = 'ok' if score >= 70 else 'warning' if score >= 40 else 'critical'

subsystems = [
    {'name': 'Pipelines', 'status': 'critical' if failed_p > 2 else 'warning' if failed_p > 0 else 'ok', 'detail': f'{len(pipelines)} total, {failed_p} failed'},
    {'name': 'Agents', 'status': 'ok' if enabled_agents > 5 else 'warning', 'detail': f'{enabled_agents} enabled'},
    {'name': 'War Room', 'status': 'ok', 'detail': f'{len(cards)} cards'},
    {'name': 'Alerts', 'status': 'warning' if pending > 0 else 'ok', 'detail': f'{pending} pending'},
]

# Squad
agent_names = ['alpha','bravo','charlie','delta','echo','foxtrot','golf','hotel','india','juliet','kilo','lima','mike','november','oscar']
squad_agents = []
for name in agent_names:
    cfg_key = f'blackhawk_{name}'
    enabled = meta.get(cfg_key, {}).get('enabled', False) if cfg_key in meta else (name == 'alpha')
    reports = sorted(glob.glob(os.path.join(agents_dir, f'{name}-report-*.json')), reverse=True)
    last_scan = None
    findings = 0
    if reports:
        rpt = read_json(reports[0])
        if rpt:
            last_scan = rpt.get('timestamp')
            findings = rpt.get('summary', {}).get('total_findings', 0)
    squad_agents.append({'name': name, 'enabled': enabled, 'last_scan': last_scan, 'findings': findings})

# Scheduler
sched = read_json(os.path.join(agents_dir, 'scheduler-state.json')) or {}

# Cost
mike_reports = sorted(glob.glob(os.path.join(agents_dir, 'mike-report-*.json')), reverse=True)
cost = read_json(mike_reports[0]) if mike_reports else {}

# Approvals
approvals_dir = os.path.join(root, 'logs', 'approvals')
approvals = read_json_files(os.path.join(approvals_dir, 'AC-*.json'))

snapshot = {
    'project_name': config.get('project_name', slug),
    'timestamp': datetime.datetime.now(datetime.timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ'),
    'version': config.get('version', '0.9.0'),
    'health': {'score': score, 'grade': grade, 'status': status, 'subsystems': subsystems},
    'pipelines': {'pipelines': pipelines, 'counts': p_counts},
    'warroom': {'cards': cards, 'counts': w_counts, 'total': len(cards)},
    'squad': {'agents': squad_agents},
    'alerts': {'alerts': alerts, 'pending_count': pending},
    'cost': cost,
    'approvals': {'chains': approvals, 'active_count': sum(1 for c in approvals if c.get('status') == 'active')},
    'scheduler': sched,
}

print(json.dumps(snapshot, ensure_ascii=False))
PYEOF
}

# --- Sync ---
cmd_sync() {
  check_config
  echo "[papa] Collecting snapshot for $CC_SLUG..." >&2
  local snapshot
  snapshot="$(collect_snapshot)"

  echo "[papa] Pushing to $CC_URL/api/projects/$CC_SLUG/sync ..." >&2
  local response
  response="$(curl -s -w "\n%{http_code}" -X POST \
    "$CC_URL/api/projects/$CC_SLUG/sync" \
    -H "Content-Type: application/json" \
    -H "X-API-Key: $CC_API_KEY" \
    -d "$snapshot")"

  local body http_code
  body="$(echo "$response" | head -n -1)"
  http_code="$(echo "$response" | tail -1)"

  if [[ "$http_code" == "200" ]]; then
    echo "[papa] Sync OK — $body" >&2
  else
    echo "[papa] Sync FAILED (HTTP $http_code): $body" >&2
    return 1
  fi
}

# --- Poll actions ---
cmd_poll() {
  check_config
  echo "[papa] Polling actions from $CC_URL..." >&2
  local response
  response="$(curl -s -w "\n%{http_code}" \
    "$CC_URL/api/actions/$CC_SLUG?status=pending" \
    -H "X-API-Key: $CC_API_KEY")"

  local body http_code
  body="$(echo "$response" | head -n -1)"
  http_code="$(echo "$response" | tail -1)"

  if [[ "$http_code" != "200" ]]; then
    echo "[papa] Poll failed (HTTP $http_code)" >&2
    return 1
  fi

  local count
  count="$(echo "$body" | python3 -c "import json,sys; d=json.load(sys.stdin); print(len(d.get('actions',[])))" 2>/dev/null || echo "0")"

  if [[ "$count" == "0" ]]; then
    echo "[papa] No pending actions" >&2
    return 0
  fi

  echo "[papa] Found $count pending action(s)" >&2

  # Execute each action
  echo "$body" | python3 -c "
import json, sys
data = json.load(sys.stdin)
for a in data.get('actions', []):
    print(json.dumps(a))
" | while IFS= read -r action_json; do
    local action_id cmd
    action_id="$(echo "$action_json" | python3 -c "import json,sys; print(json.load(sys.stdin)['id'])")"
    cmd="$(echo "$action_json" | python3 -c "import json,sys; print(json.load(sys.stdin)['command'])")"

    echo "[papa] Executing: didio $cmd" >&2
    local result="ok"
    if bash "$SCRIPT_DIR/../bin/didio" $cmd 2>&1; then
      result="ok"
    else
      result="failed"
    fi

    # Mark as executed
    curl -s -X PATCH \
      "$CC_URL/api/actions/$CC_SLUG" \
      -H "Content-Type: application/json" \
      -H "X-API-Key: $CC_API_KEY" \
      -d "{\"action_id\":\"$action_id\",\"status\":\"executed\",\"result\":\"$result\"}" \
      >/dev/null 2>&1

    echo "[papa] Action $action_id: $result" >&2
  done
}

# --- Continuous loop ---
cmd_loop() {
  local interval="${1:-$CC_INTERVAL}"
  check_config
  echo "[papa] Starting sync loop (interval: ${interval}s, slug: $CC_SLUG)" >&2
  echo "[papa] Press Ctrl+C to stop" >&2

  while true; do
    cmd_sync || true
    cmd_poll || true
    echo "[papa] Sleeping ${interval}s..." >&2
    sleep "$interval"
  done
}

# --- F116: Personal use guard ---
_CC_GUARD="${DIDIO_HOME:-$HOME/.claude-didio-config}/lib/command-center-guard.sh"
[[ ! -f "$_CC_GUARD" ]] && _CC_GUARD="${DIDIO_PROJECT_ROOT:-$(pwd)}/lib/command-center-guard.sh"
if [[ -f "$_CC_GUARD" ]]; then
  source "$_CC_GUARD"
  if ! cc_guard_check; then
    echo "[agent-papa] Sync blocked: Command Center guard check failed." >&2
    exit 1
  fi
fi

# --- Main ---
case "${1:-help}" in
  sync)  cmd_sync ;;
  poll)  cmd_poll ;;
  loop)  shift; cmd_loop "$@" ;;
  help|--help|-h)
    echo "Usage: didio papa {sync|poll|loop [--interval N]}"
    echo ""
    echo "Commands:"
    echo "  sync   — push current project snapshot to Command Center"
    echo "  poll   — fetch and execute pending actions from Command Center"
    echo "  loop   — continuous sync + poll loop"
    ;;
  *)
    echo "[papa] Unknown command: $1" >&2
    echo "Usage: didio papa {sync|poll|loop}" >&2
    exit 1
    ;;
esac
