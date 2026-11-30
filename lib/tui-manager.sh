#!/usr/bin/env bash
# tui-manager.sh -- TUI dashboard scanner library.
#
# Source this file (do NOT execute directly):
#   source "$DIDIO_HOME/lib/tui-manager.sh"
#
# Scanners:
#   _tui_scan_environment   Check python3, curses, terminal size
#   _tui_scan_data_sources  Check freshness of data sources
#   _tui_scan_config        Validate TUI config
#   _tui_scan_sessions      Track TUI usage statistics
#
# Main entry:
#   tui_scan_all [--dry-run]   Run all scanners, write report, create cards
#   tui_launch                 Start the Python TUI dashboard

# -- Resolve lib dir --
_TUI_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export PYTHONPATH="${_TUI_LIB_DIR}${PYTHONPATH:+:$PYTHONPATH}"

_tui_project_root() {
  if [[ -n "${DIDIO_PROJECT_ROOT:-}" ]]; then echo "$DIDIO_PROJECT_ROOT"
  elif [[ -n "${PROJECT_ROOT:-}" ]]; then echo "$PROJECT_ROOT"
  else echo "$PWD"; fi
}

_tui_native_path() {
  if command -v cygpath &>/dev/null; then cygpath -m "$1"; else echo "$1"; fi
}

# Scanner result variables
_TUI_ENV_STATUS="ok";       _TUI_ENV_FINDINGS="[]"
_TUI_DATA_STATUS="ok";      _TUI_DATA_FINDINGS="[]"
_TUI_CONFIG_STATUS="ok";    _TUI_CONFIG_FINDINGS="[]"
_TUI_SESSIONS_STATUS="ok";  _TUI_SESSIONS_FINDINGS="[]"

_tui_now_iso() { date -u +"%Y-%m-%dT%H:%M:%SZ"; }
_tui_timestamp_id() { date -u +"%Y%m%d-%H%M%S"; }

_tui_worst_status() {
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
# Thresholds
# ---------------------------------------------------------------------------
_TUI_STALE_DATA_HOURS=1
_TUI_MIN_WIDTH=80
_TUI_MIN_HEIGHT=24

# ---------------------------------------------------------------------------
# Scanner: Environment
# ---------------------------------------------------------------------------
_tui_scan_environment() {
  local root; root="$(_tui_project_root)"
  local root_py; root_py="$(_tui_native_path "$root")"

  local result
  result="$(python3 -c "
import json, sys, os, shutil

findings = []
root = sys.argv[1]
min_w = int(sys.argv[2])
min_h = int(sys.argv[3])

# Check python3
findings.append({
    'type': 'python3_available',
    'detail': 'python3 is available',
    'severity': 'info'
})

# Check curses
try:
    import curses
    findings.append({
        'type': 'curses_available',
        'detail': 'curses module is importable',
        'severity': 'info'
    })
except ImportError:
    findings.append({
        'type': 'curses_missing',
        'detail': 'curses module not available -- TUI cannot run',
        'severity': 'critical'
    })

# Check terminal size
try:
    cols, lines = shutil.get_terminal_size(fallback=(0, 0))
    if cols >= min_w and lines >= min_h:
        findings.append({
            'type': 'terminal_size_ok',
            'detail': f'Terminal size {cols}x{lines} meets minimum {min_w}x{min_h}',
            'severity': 'info'
        })
    else:
        findings.append({
            'type': 'terminal_too_small',
            'detail': f'Terminal size {cols}x{lines} below minimum {min_w}x{min_h}',
            'severity': 'warning'
        })
except Exception:
    findings.append({
        'type': 'terminal_size_unknown',
        'detail': 'Could not determine terminal size',
        'severity': 'warning'
    })

# Check TUI script exists
tui_script = os.path.join(root, 'lib', 'tui-dashboard.py')
if not os.path.isfile(tui_script):
    # Try DIDIO_HOME
    didio_home = os.environ.get('DIDIO_HOME', '')
    tui_script = os.path.join(didio_home, 'lib', 'tui-dashboard.py') if didio_home else ''
if tui_script and os.path.isfile(tui_script):
    findings.append({
        'type': 'tui_script_found',
        'detail': f'TUI script found at {tui_script}',
        'severity': 'info'
    })
else:
    findings.append({
        'type': 'tui_script_missing',
        'detail': 'tui-dashboard.py not found',
        'severity': 'critical'
    })

worst = 'ok'
for f in findings:
    if f.get('severity') == 'critical': worst = 'critical'; break
    elif f.get('severity') == 'warning': worst = 'warning'
print(json.dumps({'status': worst, 'findings': findings}))
" "$root_py" "$_TUI_MIN_WIDTH" "$_TUI_MIN_HEIGHT" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _TUI_ENV_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _TUI_ENV_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Scanner: Data Sources
# ---------------------------------------------------------------------------
_tui_scan_data_sources() {
  local root; root="$(_tui_project_root)"
  local root_py; root_py="$(_tui_native_path "$root")"

  local result
  result="$(python3 -c "
import json, glob, sys, os
from datetime import datetime, timezone, timedelta

root = sys.argv[1]
stale_hours = int(sys.argv[2])
findings = []
now = datetime.now(timezone.utc)
stale_threshold = now - timedelta(hours=stale_hours)

# Check pipeline states
pipeline_dir = os.path.join(root, 'logs', 'agents')
pipeline_files = glob.glob(os.path.join(pipeline_dir, 'pipeline-*.state.json'))
if pipeline_files:
    # Check freshness of newest
    newest = max(pipeline_files, key=os.path.getmtime)
    mtime = datetime.fromtimestamp(os.path.getmtime(newest), tz=timezone.utc)
    if mtime < stale_threshold:
        findings.append({
            'type': 'stale_pipeline_data',
            'detail': f'Pipeline states are stale (newest: {mtime.isoformat()})',
            'severity': 'warning'
        })
    else:
        findings.append({
            'type': 'pipeline_data_fresh',
            'detail': f'{len(pipeline_files)} pipeline state file(s) found, newest is fresh',
            'severity': 'info'
        })
else:
    findings.append({
        'type': 'no_pipeline_data',
        'detail': 'No pipeline state files found in logs/agents/',
        'severity': 'warning'
    })

# Check War Room cards
cards_dir = os.path.join(root, 'logs', 'warroom', 'cards')
if os.path.isdir(cards_dir):
    card_files = glob.glob(os.path.join(cards_dir, '*.json'))
    findings.append({
        'type': 'warroom_data',
        'detail': f'{len(card_files)} War Room card(s) found',
        'severity': 'info'
    })
else:
    findings.append({
        'type': 'no_warroom_data',
        'detail': 'War Room cards directory not found',
        'severity': 'warning'
    })

# Check squad reports
squad_files = glob.glob(os.path.join(pipeline_dir, 'squad-report-*.json'))
if squad_files:
    findings.append({
        'type': 'squad_data',
        'detail': f'{len(squad_files)} squad report(s) found',
        'severity': 'info'
    })
else:
    findings.append({
        'type': 'no_squad_data',
        'detail': 'No squad reports found',
        'severity': 'warning'
    })

# Check scheduler state
sched_path = os.path.join(pipeline_dir, 'scheduler-state.json')
if os.path.isfile(sched_path):
    findings.append({
        'type': 'scheduler_data',
        'detail': 'Scheduler state file found',
        'severity': 'info'
    })
else:
    findings.append({
        'type': 'no_scheduler_data',
        'detail': 'No scheduler state file found',
        'severity': 'info'
    })

worst = 'ok'
for f in findings:
    if f.get('severity') == 'critical': worst = 'critical'; break
    elif f.get('severity') == 'warning': worst = 'warning'
print(json.dumps({'status': worst, 'findings': findings}))
" "$root_py" "$_TUI_STALE_DATA_HOURS" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _TUI_DATA_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _TUI_DATA_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Scanner: Config
# ---------------------------------------------------------------------------
_tui_scan_config() {
  local root; root="$(_tui_project_root)"
  local config_file="$root/didio.config.json"
  local config_py; config_py="$(_tui_native_path "$config_file")"

  local result
  result="$(python3 -c "
import json, sys

config_file = sys.argv[1]
findings = []

try:
    with open(config_file, 'r') as f:
        cfg = json.load(f)
except Exception:
    findings.append({
        'type': 'config_missing',
        'detail': 'didio.config.json not found or invalid',
        'severity': 'warning'
    })
    print(json.dumps({'status': 'warning', 'findings': findings}))
    sys.exit(0)

tui_cfg = cfg.get('tui', {})

if not tui_cfg:
    findings.append({
        'type': 'tui_config_missing',
        'detail': 'No tui section in didio.config.json',
        'severity': 'warning'
    })
else:
    # Validate refresh interval
    interval = tui_cfg.get('refresh_interval_seconds', 5)
    if isinstance(interval, (int, float)) and 1 <= interval <= 300:
        findings.append({
            'type': 'config_refresh_ok',
            'detail': f'Refresh interval: {interval}s',
            'severity': 'info'
        })
    else:
        findings.append({
            'type': 'config_refresh_invalid',
            'detail': f'Invalid refresh interval: {interval} (must be 1-300)',
            'severity': 'warning'
        })

    # Validate theme
    theme = tui_cfg.get('theme', 'dark')
    if theme in ('dark', 'light'):
        findings.append({
            'type': 'config_theme_ok',
            'detail': f'Theme: {theme}',
            'severity': 'info'
        })
    else:
        findings.append({
            'type': 'config_theme_invalid',
            'detail': f'Invalid theme: {theme} (must be dark or light)',
            'severity': 'warning'
        })

    # Validate enabled
    enabled = tui_cfg.get('enabled', True)
    if not enabled:
        findings.append({
            'type': 'tui_disabled',
            'detail': 'TUI is disabled in config',
            'severity': 'warning'
        })
    else:
        findings.append({
            'type': 'tui_enabled',
            'detail': 'TUI is enabled in config',
            'severity': 'info'
        })

worst = 'ok'
for f in findings:
    if f.get('severity') == 'critical': worst = 'critical'; break
    elif f.get('severity') == 'warning': worst = 'warning'
print(json.dumps({'status': worst, 'findings': findings}))
" "$config_py" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _TUI_CONFIG_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _TUI_CONFIG_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Scanner: Sessions
# ---------------------------------------------------------------------------
_tui_scan_sessions() {
  local root; root="$(_tui_project_root)"
  local root_py; root_py="$(_tui_native_path "$root")"

  local result
  result="$(python3 -c "
import json, glob, sys, os

root = sys.argv[1]
findings = []

# Count TUI reports as proxy for sessions
report_dir = os.path.join(root, 'logs', 'agents')
reports = glob.glob(os.path.join(report_dir, 'tui-report-*.json'))
session_count = len(reports)

findings.append({
    'type': 'tui_sessions',
    'detail': f'{session_count} TUI scan report(s) found',
    'severity': 'info',
    'session_count': session_count
})

print(json.dumps({'status': 'ok', 'findings': findings}))
" "$root_py" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _TUI_SESSIONS_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _TUI_SESSIONS_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Report writer
# ---------------------------------------------------------------------------
_tui_write_report() {
  local root; root="$(_tui_project_root)"
  local report_dir="$root/logs/agents"
  local report_dir_py; report_dir_py="$(_tui_native_path "$report_dir")"
  local ts; ts="$(_tui_timestamp_id)"
  local report_file="$report_dir/tui-report-${ts}.json"
  local report_file_py; report_file_py="$(_tui_native_path "$report_file")"
  local overall="$1"

  mkdir -p "$report_dir"

  python3 -c "
import json, sys, glob, os
from datetime import datetime, timezone

report_file = sys.argv[1]; report_dir = sys.argv[2]; overall = sys.argv[3]
env_s = sys.argv[4]; env_f = sys.argv[5]
data_s = sys.argv[6]; data_f = sys.argv[7]
config_s = sys.argv[8]; config_f = sys.argv[9]
sessions_s = sys.argv[10]; sessions_f = sys.argv[11]

now = datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')
all_f = json.loads(env_f) + json.loads(data_f) + json.loads(config_f) + json.loads(sessions_f)

report = {
    'agent': 'tui',
    'report_id': 'TUI-' + os.path.basename(report_file).replace('tui-report-','').replace('.json',''),
    'timestamp': now,
    'scanners': {
        'environment': {'status': env_s, 'findings': json.loads(env_f)},
        'data_sources': {'status': data_s, 'findings': json.loads(data_f)},
        'config': {'status': config_s, 'findings': json.loads(config_f)},
        'sessions': {'status': sessions_s, 'findings': json.loads(sessions_f)}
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

# Keep max 50 reports
reports = sorted(glob.glob(os.path.join(report_dir, 'tui-report-*.json')))
while len(reports) > 50: os.remove(reports.pop(0))

print(report_file)
" "$report_file_py" "$report_dir_py" "$overall" \
  "$_TUI_ENV_STATUS" "$_TUI_ENV_FINDINGS" \
  "$_TUI_DATA_STATUS" "$_TUI_DATA_FINDINGS" \
  "$_TUI_CONFIG_STATUS" "$_TUI_CONFIG_FINDINGS" \
  "$_TUI_SESSIONS_STATUS" "$_TUI_SESSIONS_FINDINGS"
}

# ---------------------------------------------------------------------------
# Card creator
# ---------------------------------------------------------------------------
_tui_create_cards() {
  local root; root="$(_tui_project_root)"
  local cards_dir="$root/logs/warroom/cards"
  local cards_dir_py; cards_dir_py="$(_tui_native_path "$cards_dir")"

  python3 -c "
import json, sys, glob, os
from datetime import datetime, timezone

try:
    from didio_filelock import next_seq_id, atomic_write_json
except ImportError:
    # Graceful fallback: manual card write
    import hashlib
    def next_seq_id(d, prefix):
        os.makedirs(d, exist_ok=True)
        existing = glob.glob(os.path.join(d, prefix + '*.json'))
        seq = len(existing) + 1
        cid = f'{prefix}{seq:03d}'
        return cid, os.path.join(d, cid + '.json')
    def atomic_write_json(path, data):
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, 'w') as f:
            json.dump(data, f, indent=2)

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
    title = f'[TUI] {ft.replace(\"_\",\" \").title()}'
    if title in existing_titles: continue
    worst_sev = 'critical' if any(f.get('severity')=='critical' for f in findings) else 'warning'
    priority = 'high' if worst_sev == 'critical' else 'medium'
    lines = [f'TUI environment scanner detected {len(findings)} finding(s):','']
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
        'tags': ['tui','dashboard',ft], 'source_agent': 'tui-manager',
        'source_feature': None
    }
    atomic_write_json(filepath, card)
    created.append(card_id)

if created: print(f'[tui] Created {len(created)} War Room card(s): {\" \".join(created)}')
else: print('[tui] No new cards created')
" "$cards_dir_py" \
  "$_TUI_ENV_FINDINGS" "$_TUI_DATA_FINDINGS" \
  "$_TUI_CONFIG_FINDINGS" "$_TUI_SESSIONS_FINDINGS"
}

# ---------------------------------------------------------------------------
# Main: tui_scan_all
# ---------------------------------------------------------------------------
tui_scan_all() {
  local dry_run=0
  for arg in "$@"; do
    [[ "$arg" == "--dry-run" ]] && dry_run=1
  done

  echo "[tui] Running TUI environment scanners..."

  _tui_scan_environment
  echo "[tui]   environment: $_TUI_ENV_STATUS"

  _tui_scan_data_sources
  echo "[tui]   data_sources: $_TUI_DATA_STATUS"

  _tui_scan_config
  echo "[tui]   config: $_TUI_CONFIG_STATUS"

  _tui_scan_sessions
  echo "[tui]   sessions: $_TUI_SESSIONS_STATUS"

  local overall
  overall="$(_tui_worst_status "$_TUI_ENV_STATUS" "$_TUI_DATA_STATUS" "$_TUI_CONFIG_STATUS" "$_TUI_SESSIONS_STATUS")"
  echo "[tui] Overall: $overall"

  _tui_write_report "$overall"

  if [[ $dry_run -eq 0 ]]; then
    _tui_create_cards
  else
    echo "[tui] --dry-run: skipping card creation"
  fi
}

# ---------------------------------------------------------------------------
# Launch
# ---------------------------------------------------------------------------
tui_launch() {
  local root; root="$(_tui_project_root)"
  local tui_script=""

  # Resolve TUI script
  if [[ -f "$root/lib/tui-dashboard.py" ]]; then
    tui_script="$root/lib/tui-dashboard.py"
  elif [[ -n "${DIDIO_HOME:-}" && -f "$DIDIO_HOME/lib/tui-dashboard.py" ]]; then
    tui_script="$DIDIO_HOME/lib/tui-dashboard.py"
  fi

  if [[ -z "$tui_script" ]]; then
    echo "[tui] ERROR: tui-dashboard.py not found" >&2
    return 2
  fi

  export DIDIO_PROJECT_ROOT="$root"
  exec python3 "$tui_script" "$@"
}
