#!/usr/bin/env bash
# oscar-health.sh -- System health dashboard aggregator library.
#
# Source this file (do NOT execute directly):
#   source "$DIDIO_HOME/lib/oscar-health.sh"
#
# Scanners:
#   _oscar_scan_pipelines     Check pipeline state files for active/stuck/failed
#   _oscar_scan_agents        Check if agent configs are enabled
#   _oscar_scan_integrations  Check MCP connector configs (enabled, have required fields)
#   _oscar_scan_subsystems    Check SLA, telemetry, healing, scheduler, audit configs
#
# Main entry:
#   oscar_collect_health      Poll all subsystems, store results in module-level vars
#   oscar_compute_score       Weighted 0-100 score from subsystem health (JSON output)
#   oscar_generate_report     Write JSON report to logs/agents/oscar-report-YYYYMMDD-HHMMSS.json
#   oscar_generate_text       Human-readable terminal output with colored status

[[ -n "${_OSCAR_HEALTH_LOADED:-}" ]] && return 0; _OSCAR_HEALTH_LOADED=1

# -- Resolve lib dir --
_OSCAR_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export PYTHONPATH="${_OSCAR_LIB_DIR}${PYTHONPATH:+:$PYTHONPATH}"

_oscar_project_root() {
  if [[ -n "${DIDIO_PROJECT_ROOT:-}" ]]; then echo "$DIDIO_PROJECT_ROOT"
  elif [[ -n "${PROJECT_ROOT:-}" ]]; then echo "$PROJECT_ROOT"
  else echo "$PWD"; fi
}

_oscar_native_path() {
  if command -v cygpath &>/dev/null; then cygpath -m "$1"; else echo "$1"; fi
}

# Scanner result variables
_OSCAR_PIPELINES_STATUS="ok";      _OSCAR_PIPELINES_FINDINGS="[]"
_OSCAR_AGENTS_STATUS="ok";         _OSCAR_AGENTS_FINDINGS="[]"
_OSCAR_INTEGRATIONS_STATUS="ok";   _OSCAR_INTEGRATIONS_FINDINGS="[]"
_OSCAR_SUBSYSTEMS_STATUS="ok";     _OSCAR_SUBSYSTEMS_FINDINGS="[]"
_OSCAR_CONFIG_STATUS="ok";         _OSCAR_CONFIG_FINDINGS="[]"

_oscar_now_iso() { date -u +"%Y-%m-%dT%H:%M:%SZ"; }
_oscar_timestamp_id() { date -u +"%Y%m%d-%H%M%S"; }

_oscar_worst_status() {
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
# Scanner: Pipelines
# ---------------------------------------------------------------------------
_oscar_scan_pipelines() {
  local root; root="$(_oscar_project_root)"
  local root_py; root_py="$(_oscar_native_path "$root")"
  local state_dir="$root/logs/agents"
  local state_dir_py; state_dir_py="$(_oscar_native_path "$state_dir")"

  local result
  result="$(python3 -c "
import json, glob, sys, os
from datetime import datetime, timezone, timedelta

state_dir = sys.argv[1]
root = sys.argv[2]
findings = []
now = datetime.now(timezone.utc)

active = 0; done_ok = 0; failed = 0; stuck = 0
stale_minutes = 30

for f in sorted(glob.glob(os.path.join(state_dir, 'pipeline-*.state.json'))):
    try:
        with open(f, 'r') as fh:
            d = json.load(fh)
    except Exception:
        continue

    feature = d.get('feature', os.path.basename(f))
    status = d.get('status', '')
    exit_code = d.get('exit_code')
    updated_at = d.get('updated_at', '')

    if status == 'done' and (exit_code is None or exit_code == 0):
        done_ok += 1
    elif status == 'failed' or (exit_code is not None and exit_code != 0):
        failed += 1
        findings.append({
            'type': 'failed_pipeline',
            'detail': f'Pipeline {feature} failed (exit_code={exit_code})',
            'severity': 'warning'
        })
    elif status in ('running', 'active'):
        active += 1
        # Check if stuck
        try:
            up = datetime.fromisoformat(updated_at.replace('Z', '+00:00'))
            if (now - up).total_seconds() > stale_minutes * 60:
                stuck += 1
                findings.append({
                    'type': 'stuck_pipeline',
                    'detail': f'Pipeline {feature} appears stuck (no update in {stale_minutes}m)',
                    'severity': 'warning'
                })
        except Exception:
            pass
    else:
        active += 1

total = active + done_ok + failed
summary = f'{done_ok} ok, {active} active, {failed} failed, {stuck} stuck out of {total} pipelines'
findings.insert(0, {
    'type': 'pipeline_summary',
    'detail': summary,
    'severity': 'info',
    'metrics': {'done_ok': done_ok, 'active': active, 'failed': failed, 'stuck': stuck, 'total': total}
})

worst = 'ok'
if stuck > 0 or failed > 0: worst = 'warning'
if failed > 2 or stuck > 2: worst = 'critical'
print(json.dumps({'status': worst, 'findings': findings}))
" "$state_dir_py" "$root_py" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _OSCAR_PIPELINES_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _OSCAR_PIPELINES_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Scanner: Agents
# ---------------------------------------------------------------------------
_oscar_scan_agents() {
  local root; root="$(_oscar_project_root)"
  local config_file="$root/didio.config.json"
  local config_py; config_py="$(_oscar_native_path "$config_file")"

  local result
  result="$(python3 -c "
import json, sys

config_file = sys.argv[1]
findings = []

try:
    with open(config_file, 'r') as f:
        d = json.load(f)
except Exception:
    print(json.dumps({'status': 'warning', 'findings': [{'type': 'config_missing', 'detail': 'Could not read didio.config.json', 'severity': 'warning'}]}))
    sys.exit(0)

meta = d.get('meta_agents', {})
enabled = 0; disabled = 0; total = 0

for name, cfg in meta.items():
    total += 1
    if cfg.get('enabled', False):
        enabled += 1
    else:
        disabled += 1

findings.append({
    'type': 'agent_summary',
    'detail': f'{enabled} enabled, {disabled} disabled out of {total} meta agents',
    'severity': 'info',
    'metrics': {'enabled': enabled, 'disabled': disabled, 'total': total}
})

# Check core agents
core_agents = ['handler', 'gatekeeper', 'blackhawk_alpha']
for agent in core_agents:
    cfg = meta.get(agent, {})
    if not cfg.get('enabled', False):
        findings.append({
            'type': 'core_agent_disabled',
            'detail': f'Core agent {agent} is disabled',
            'severity': 'warning'
        })

worst = 'ok'
for f in findings:
    if f.get('severity') == 'critical': worst = 'critical'; break
    elif f.get('severity') == 'warning': worst = 'warning'
print(json.dumps({'status': worst, 'findings': findings}))
" "$config_py" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _OSCAR_AGENTS_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _OSCAR_AGENTS_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Scanner: Integrations
# ---------------------------------------------------------------------------
_oscar_scan_integrations() {
  local root; root="$(_oscar_project_root)"
  local config_file="$root/didio.config.json"
  local config_py; config_py="$(_oscar_native_path "$config_file")"

  local result
  result="$(python3 -c "
import json, sys

config_file = sys.argv[1]
findings = []

try:
    with open(config_file, 'r') as f:
        d = json.load(f)
except Exception:
    print(json.dumps({'status': 'ok', 'findings': []}))
    sys.exit(0)

integrations = d.get('integrations', {})
connectors = ['slack', 'jira', 'confluence', 'teams']
enabled_count = 0; disabled_count = 0; misconfigured = 0

required_fields = {
    'slack': ['webhook_url', 'bot_token'],
    'jira': ['base_url', 'project_key'],
    'confluence': ['base_url', 'space_key'],
    'teams': ['webhook_url', 'bot_token']
}

for conn_name in connectors:
    cfg = integrations.get(conn_name, {})
    is_enabled = cfg.get('enabled', False)

    if not is_enabled:
        disabled_count += 1
        findings.append({
            'type': 'integration_disabled',
            'detail': f'{conn_name} integration is disabled',
            'severity': 'info',
            'connector': conn_name,
            'status_label': 'disabled'
        })
        continue

    enabled_count += 1
    # Check required fields have non-empty values
    reqs = required_fields.get(conn_name, [])
    missing = [r for r in reqs if not cfg.get(r, '')]
    if missing:
        misconfigured += 1
        findings.append({
            'type': 'integration_misconfigured',
            'detail': f'{conn_name} enabled but missing: {', '.join(missing)}',
            'severity': 'warning',
            'connector': conn_name,
            'status_label': 'misconfigured'
        })
    else:
        findings.append({
            'type': 'integration_ok',
            'detail': f'{conn_name} integration configured and enabled',
            'severity': 'info',
            'connector': conn_name,
            'status_label': 'ok'
        })

findings.insert(0, {
    'type': 'integration_summary',
    'detail': f'{enabled_count} enabled, {disabled_count} disabled, {misconfigured} misconfigured MCP connectors',
    'severity': 'info',
    'metrics': {'enabled': enabled_count, 'disabled': disabled_count, 'misconfigured': misconfigured}
})

worst = 'ok'
if misconfigured > 0: worst = 'warning'
print(json.dumps({'status': worst, 'findings': findings}))
" "$config_py" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _OSCAR_INTEGRATIONS_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _OSCAR_INTEGRATIONS_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Scanner: Subsystems (SLA, telemetry, healing, scheduler, audit, plugins, etc.)
# ---------------------------------------------------------------------------
_oscar_scan_subsystems() {
  local root; root="$(_oscar_project_root)"
  local root_py; root_py="$(_oscar_native_path "$root")"
  local config_file="$root/didio.config.json"
  local config_py; config_py="$(_oscar_native_path "$config_file")"

  local result
  result="$(python3 -c "
import json, sys, os, glob
from datetime import datetime, timezone, timedelta

config_file = sys.argv[1]
root = sys.argv[2]
findings = []

try:
    with open(config_file, 'r') as f:
        d = json.load(f)
except Exception:
    print(json.dumps({'status': 'warning', 'findings': [{'type': 'config_missing', 'detail': 'Could not read didio.config.json', 'severity': 'warning'}]}))
    sys.exit(0)

subsystems = {
    'sla': d.get('sla', {}),
    'telemetry': d.get('telemetry', {}),
    'auto_healing': d.get('auto_healing', {}),
    'predictive_scheduler': d.get('predictive_scheduler', {}),
    'audit': d.get('audit', {}),
    'plugins': d.get('plugins', {}),
    'rollback': d.get('rollback', {}),
    'experiments': d.get('experiments', {}),
}

enabled_count = 0; disabled_count = 0; issues = 0

for name, cfg in subsystems.items():
    is_enabled = cfg.get('enabled', False)

    if not is_enabled:
        disabled_count += 1
        findings.append({
            'type': 'subsystem_disabled',
            'detail': f'{name} subsystem is disabled',
            'severity': 'info',
            'subsystem': name,
            'status_label': 'disabled'
        })
        continue

    enabled_count += 1
    status_label = 'ok'
    detail = f'{name} subsystem enabled and configured'

    # Subsystem-specific health checks
    if name == 'sla':
        targets = cfg.get('targets_minutes', {})
        if not targets:
            status_label = 'warning'
            detail = f'{name} enabled but no SLA targets defined'
            issues += 1

    elif name == 'audit':
        trail_file = cfg.get('trail_file', '')
        trail_path = os.path.join(root, trail_file) if trail_file else ''
        if trail_file and os.path.isfile(trail_path):
            detail = f'{name} enabled, trail file exists'
        elif trail_file:
            detail = f'{name} enabled, trail file not yet created'

    elif name == 'auto_healing':
        max_recoveries = cfg.get('max_auto_recoveries_per_hour', 0)
        if max_recoveries <= 0:
            status_label = 'warning'
            detail = f'{name} enabled but max_auto_recoveries_per_hour=0'
            issues += 1

    findings.append({
        'type': f'subsystem_{status_label}',
        'detail': detail,
        'severity': 'info' if status_label == 'ok' else 'warning',
        'subsystem': name,
        'status_label': status_label
    })

# Check token budget
session = d.get('session_guard', {})
if session.get('enabled', False):
    findings.append({
        'type': 'subsystem_ok',
        'detail': 'session_guard (token budget) enabled',
        'severity': 'info',
        'subsystem': 'token_budget',
        'status_label': 'ok'
    })
else:
    findings.append({
        'type': 'subsystem_disabled',
        'detail': 'session_guard (token budget) disabled',
        'severity': 'info',
        'subsystem': 'token_budget',
        'status_label': 'disabled'
    })

# Check scheduler (proactive)
proactive = d.get('blackhawk', {}).get('proactive', {})
if proactive.get('enabled', False):
    findings.append({
        'type': 'subsystem_ok',
        'detail': 'proactive scheduler enabled',
        'severity': 'info',
        'subsystem': 'scheduler',
        'status_label': 'ok'
    })
else:
    findings.append({
        'type': 'subsystem_disabled',
        'detail': 'proactive scheduler disabled',
        'severity': 'info',
        'subsystem': 'scheduler',
        'status_label': 'disabled'
    })

findings.insert(0, {
    'type': 'subsystem_summary',
    'detail': f'{enabled_count} enabled, {disabled_count} disabled subsystems, {issues} issue(s)',
    'severity': 'info',
    'metrics': {'enabled': enabled_count, 'disabled': disabled_count, 'issues': issues}
})

worst = 'ok'
if issues > 0: worst = 'warning'
if issues > 3: worst = 'critical'
print(json.dumps({'status': worst, 'findings': findings}))
" "$config_py" "$root_py" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _OSCAR_SUBSYSTEMS_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _OSCAR_SUBSYSTEMS_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Config health check (validates config structure)
# ---------------------------------------------------------------------------
_oscar_scan_config() {
  local root; root="$(_oscar_project_root)"
  local config_file="$root/didio.config.json"
  local config_py; config_py="$(_oscar_native_path "$config_file")"

  local result
  result="$(python3 -c "
import json, sys

config_file = sys.argv[1]
findings = []

if not __import__('os').path.isfile(config_file):
    print(json.dumps({'status': 'critical', 'findings': [{'type': 'config_missing', 'detail': 'didio.config.json not found', 'severity': 'critical'}]}))
    sys.exit(0)

try:
    with open(config_file, 'r') as f:
        d = json.load(f)
except json.JSONDecodeError as e:
    print(json.dumps({'status': 'critical', 'findings': [{'type': 'config_invalid_json', 'detail': f'Invalid JSON: {e}', 'severity': 'critical'}]}))
    sys.exit(0)
except Exception as e:
    print(json.dumps({'status': 'critical', 'findings': [{'type': 'config_unreadable', 'detail': f'Cannot read config: {e}', 'severity': 'critical'}]}))
    sys.exit(0)

# Check required keys
required = ['models', 'providers']
for key in required:
    if key not in d:
        findings.append({
            'type': 'config_missing_key',
            'detail': f'Required config key \"{key}\" is missing',
            'severity': 'critical'
        })
    else:
        findings.append({
            'type': 'config_key_ok',
            'detail': f'Required config key \"{key}\" present',
            'severity': 'info'
        })

# Check models.architect
models = d.get('models', {})
if isinstance(models, dict) and 'architect' in models:
    findings.append({
        'type': 'config_key_ok',
        'detail': 'models.architect configured',
        'severity': 'info'
    })
else:
    findings.append({
        'type': 'config_missing_key',
        'detail': 'models.architect is missing',
        'severity': 'warning'
    })

# Check at least one provider enabled
providers = d.get('providers', {})
if isinstance(providers, dict):
    enabled_providers = [k for k,v in providers.items() if isinstance(v, dict) and v.get('enabled', False)]
    if enabled_providers:
        findings.append({
            'type': 'config_key_ok',
            'detail': f'Providers enabled: {', '.join(enabled_providers)}',
            'severity': 'info'
        })
    else:
        findings.append({
            'type': 'config_no_provider',
            'detail': 'No providers are enabled',
            'severity': 'warning'
        })

total_keys = len(d.keys())
findings.insert(0, {
    'type': 'config_summary',
    'detail': f'Config has {total_keys} top-level keys',
    'severity': 'info',
    'metrics': {'total_keys': total_keys}
})

worst = 'ok'
for f in findings:
    if f.get('severity') == 'critical': worst = 'critical'; break
    elif f.get('severity') == 'warning': worst = 'warning'
print(json.dumps({'status': worst, 'findings': findings}))
" "$config_py" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _OSCAR_CONFIG_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _OSCAR_CONFIG_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Collect all health data
# ---------------------------------------------------------------------------
oscar_collect_health() {
  _oscar_scan_pipelines
  _oscar_scan_agents
  _oscar_scan_integrations
  _oscar_scan_subsystems
  _oscar_scan_config
}

# ---------------------------------------------------------------------------
# Compute weighted score (0-100)
# ---------------------------------------------------------------------------
oscar_compute_score() {
  local root; root="$(_oscar_project_root)"
  local config_file="$root/didio.config.json"
  local config_py; config_py="$(_oscar_native_path "$config_file")"

  python3 -c "
import json, sys

config_file = sys.argv[1]
pipelines_s = sys.argv[2]; pipelines_f = sys.argv[3]
agents_s = sys.argv[4]; agents_f = sys.argv[5]
integrations_s = sys.argv[6]; integrations_f = sys.argv[7]
subsystems_s = sys.argv[8]; subsystems_f = sys.argv[9]
config_s = sys.argv[10]; config_f = sys.argv[11]

# Read weights from config
default_weights = {'pipelines': 25, 'agents': 20, 'integrations': 15, 'subsystems': 20, 'config': 20}
try:
    with open(config_file, 'r') as f:
        d = json.load(f)
    weights = d.get('health', {}).get('subsystem_weights', default_weights)
except Exception:
    weights = default_weights

# Read thresholds
try:
    with open(config_file, 'r') as f:
        d = json.load(f)
    warning_threshold = d.get('health', {}).get('warning_threshold', 70)
    critical_threshold = d.get('health', {}).get('critical_threshold', 40)
except Exception:
    warning_threshold = 70
    critical_threshold = 40

# Status -> score mapping
status_score = {'ok': 100, 'warning': 50, 'critical': 0}

subsystem_data = [
    ('pipelines', pipelines_s, json.loads(pipelines_f)),
    ('agents', agents_s, json.loads(agents_f)),
    ('integrations', integrations_s, json.loads(integrations_f)),
    ('subsystems', subsystems_s, json.loads(subsystems_f)),
    ('config', config_s, json.loads(config_f)),
]

total_weight = sum(weights.get(name, 0) for name, _, _ in subsystem_data)
if total_weight == 0: total_weight = 100

weighted_score = 0
subsystems_out = []

for name, status, findings in subsystem_data:
    w = weights.get(name, 0)
    s = status_score.get(status, 50)
    weighted_score += (s * w)

    # Find detail from first summary finding
    detail = status
    for f in findings:
        if f.get('type', '').endswith('_summary'):
            detail = f.get('detail', status)
            break

    subsystems_out.append({
        'name': name,
        'status': status,
        'detail': detail,
        'weight': w,
        'score': s
    })

score = round(weighted_score / total_weight) if total_weight > 0 else 0

# Determine grade
if score >= 90: grade = 'A'
elif score >= 80: grade = 'B'
elif score >= 70: grade = 'C'
elif score >= 50: grade = 'D'
else: grade = 'F'

result = {
    'score': score,
    'grade': grade,
    'warning_threshold': warning_threshold,
    'critical_threshold': critical_threshold,
    'subsystems': subsystems_out
}

print(json.dumps(result))
" "$config_py" \
  "$_OSCAR_PIPELINES_STATUS" "$_OSCAR_PIPELINES_FINDINGS" \
  "$_OSCAR_AGENTS_STATUS" "$_OSCAR_AGENTS_FINDINGS" \
  "$_OSCAR_INTEGRATIONS_STATUS" "$_OSCAR_INTEGRATIONS_FINDINGS" \
  "$_OSCAR_SUBSYSTEMS_STATUS" "$_OSCAR_SUBSYSTEMS_FINDINGS" \
  "$_OSCAR_CONFIG_STATUS" "$_OSCAR_CONFIG_FINDINGS"
}

# ---------------------------------------------------------------------------
# Generate JSON report
# ---------------------------------------------------------------------------
oscar_generate_report() {
  local root; root="$(_oscar_project_root)"
  local report_dir="$root/logs/agents"
  local report_dir_py; report_dir_py="$(_oscar_native_path "$report_dir")"
  local ts; ts="$(_oscar_timestamp_id)"
  local report_file="$report_dir/oscar-report-${ts}.json"
  local report_file_py; report_file_py="$(_oscar_native_path "$report_file")"

  local score_json
  score_json="$(oscar_compute_score)"

  mkdir -p "$report_dir"

  python3 -c "
import json, sys, glob, os
from datetime import datetime, timezone

report_file = sys.argv[1]; report_dir = sys.argv[2]
score_json = json.loads(sys.argv[3])
pipelines_s = sys.argv[4]; pipelines_f = sys.argv[5]
agents_s = sys.argv[6]; agents_f = sys.argv[7]
integrations_s = sys.argv[8]; integrations_f = sys.argv[9]
subsystems_s = sys.argv[10]; subsystems_f = sys.argv[11]
config_s = sys.argv[12]; config_f = sys.argv[13]

now = datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')

report = {
    'agent': 'oscar',
    'report_id': 'OS-' + os.path.basename(report_file).replace('oscar-report-','').replace('.json',''),
    'timestamp': now,
    'score': score_json['score'],
    'grade': score_json['grade'],
    'scanners': {
        'pipelines': {'status': pipelines_s, 'findings': json.loads(pipelines_f)},
        'agents': {'status': agents_s, 'findings': json.loads(agents_f)},
        'integrations': {'status': integrations_s, 'findings': json.loads(integrations_f)},
        'subsystems': {'status': subsystems_s, 'findings': json.loads(subsystems_f)},
        'config': {'status': config_s, 'findings': json.loads(config_f)}
    },
    'subsystems': score_json['subsystems'],
    'overall_status': 'critical' if score_json['score'] < score_json['critical_threshold'] else ('warning' if score_json['score'] < score_json['warning_threshold'] else 'ok')
}

with open(report_file, 'w') as f:
    json.dump(report, f, indent=2); f.write('\n')

# Rotate old reports
reports = sorted(glob.glob(os.path.join(report_dir, 'oscar-report-*.json')))
while len(reports) > 50: os.remove(reports.pop(0))

print(report_file)
" "$report_file_py" "$report_dir_py" "$score_json" \
  "$_OSCAR_PIPELINES_STATUS" "$_OSCAR_PIPELINES_FINDINGS" \
  "$_OSCAR_AGENTS_STATUS" "$_OSCAR_AGENTS_FINDINGS" \
  "$_OSCAR_INTEGRATIONS_STATUS" "$_OSCAR_INTEGRATIONS_FINDINGS" \
  "$_OSCAR_SUBSYSTEMS_STATUS" "$_OSCAR_SUBSYSTEMS_FINDINGS" \
  "$_OSCAR_CONFIG_STATUS" "$_OSCAR_CONFIG_FINDINGS"
}

# ---------------------------------------------------------------------------
# Human-readable terminal output with colored status
# ---------------------------------------------------------------------------
oscar_generate_text() {
  local score_json
  score_json="$(oscar_compute_score)"

  python3 -c "
import json, sys

score_data = json.loads(sys.argv[1])
pipelines_f = json.loads(sys.argv[2])
agents_f = json.loads(sys.argv[3])
integrations_f = json.loads(sys.argv[4])
subsystems_f = json.loads(sys.argv[5])
config_f = json.loads(sys.argv[6])

# ANSI colors
GREEN = '\033[32m'
YELLOW = '\033[33m'
RED = '\033[31m'
BOLD = '\033[1m'
RESET = '\033[0m'
CYAN = '\033[36m'

def color_status(status):
    if status == 'ok': return f'{GREEN}OK{RESET}'
    elif status == 'warning': return f'{YELLOW}WARNING{RESET}'
    elif status == 'critical': return f'{RED}CRITICAL{RESET}'
    elif status == 'disabled': return f'{CYAN}DISABLED{RESET}'
    return status.upper()

score = score_data['score']
grade = score_data['grade']

# Grade color
if score >= 70: grade_color = GREEN
elif score >= 40: grade_color = YELLOW
else: grade_color = RED

print()
print(f'{BOLD}{'=' * 60}{RESET}')
print(f'{BOLD}  SYSTEM HEALTH DASHBOARD (Oscar Oversight){RESET}')
print(f'{BOLD}{'=' * 60}{RESET}')
print()
print(f'  Overall Score: {grade_color}{BOLD}{score}/100{RESET}  Grade: {grade_color}{BOLD}{grade}{RESET}')
print()
print(f'{BOLD}  Subsystem Status:{RESET}')
print(f'  {'-' * 50}')

for sub in score_data.get('subsystems', []):
    name = sub['name'].upper()
    status = sub['status']
    detail = sub.get('detail', '')
    weight = sub.get('weight', 0)
    icon = color_status(status)
    print(f'  [{icon}] {name:<16} (weight: {weight:>2}) {detail}')

print(f'  {'-' * 50}')

# Show scanner details for non-ok items
all_findings = pipelines_f + agents_f + integrations_f + subsystems_f + config_f
warnings = [f for f in all_findings if f.get('severity') == 'warning']
criticals = [f for f in all_findings if f.get('severity') == 'critical']

if criticals:
    print()
    print(f'  {RED}{BOLD}CRITICAL Issues:{RESET}')
    for f in criticals:
        print(f'    {RED}!{RESET} {f.get(\"detail\", \"\")}')

if warnings:
    print()
    print(f'  {YELLOW}{BOLD}Warnings:{RESET}')
    for f in warnings[:10]:
        print(f'    {YELLOW}*{RESET} {f.get(\"detail\", \"\")}')
    if len(warnings) > 10:
        print(f'    ... and {len(warnings) - 10} more')

if not warnings and not criticals:
    print()
    print(f'  {GREEN}All systems nominal.{RESET}')

print()
print(f'{BOLD}{'=' * 60}{RESET}')
print()
" "$score_json" \
  "$_OSCAR_PIPELINES_FINDINGS" \
  "$_OSCAR_AGENTS_FINDINGS" \
  "$_OSCAR_INTEGRATIONS_FINDINGS" \
  "$_OSCAR_SUBSYSTEMS_FINDINGS" \
  "$_OSCAR_CONFIG_FINDINGS"
}
