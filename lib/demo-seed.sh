#!/usr/bin/env bash
# lib/demo-seed.sh -- Demo data seeding library for F72
#
# All demo data uses DEMO- prefix on IDs for safe teardown.
# Source this file, then call individual seed functions.
#
# Dependencies:
#   - python3
#   - DIDIO_PROJECT_ROOT must be set before sourcing

# Guard: only source once
[[ -n "${_DEMO_SEED_LOADED:-}" ]] && return 0
_DEMO_SEED_LOADED=1

_DS_PROJECT_ROOT="${DIDIO_PROJECT_ROOT:-$PWD}"
_DS_CARDS_DIR="$_DS_PROJECT_ROOT/logs/warroom/cards"
_DS_ALERTS_DIR="$_DS_PROJECT_ROOT/logs/warroom/alerts"
_DS_AGENTS_DIR="$_DS_PROJECT_ROOT/logs/agents"

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

_ds_now_iso() {
  date -u +"%Y-%m-%dT%H:%M:%SZ"
}

_ds_today() {
  date -u +"%Y%m%d"
}

_ds_ensure_dirs() {
  mkdir -p "$_DS_CARDS_DIR" "$_DS_ALERTS_DIR" "$_DS_AGENTS_DIR" 2>/dev/null || true
}

# Write a JSON file atomically via python3 (portable across MINGW)
_ds_write_json() {
  local filepath="$1"
  local json_content="$2"
  python3 -c "
import json, sys, os, tempfile

filepath = sys.argv[1]
data = json.loads(sys.argv[2])
dirpath = os.path.dirname(filepath)
os.makedirs(dirpath, exist_ok=True)

fd, tmp = tempfile.mkstemp(dir=dirpath, suffix='.tmp')
try:
    with os.fdopen(fd, 'w', encoding='utf-8') as f:
        json.dump(data, f, indent=2, ensure_ascii=False)
        f.write('\n')
    os.replace(tmp, filepath)
except:
    os.unlink(tmp)
    raise
" "$filepath" "$json_content"
}

# ---------------------------------------------------------------------------
# demo_seed_cards -- Create 8 War Room cards with varied statuses
# ---------------------------------------------------------------------------
demo_seed_cards() {
  _ds_ensure_dirs
  local now
  now="$(_ds_now_iso)"
  local today
  today="$(_ds_today)"

  python3 -c "
import json, sys, os, tempfile
from datetime import datetime, timezone, timedelta

now_str = sys.argv[1]
cards_dir = sys.argv[2]
os.makedirs(cards_dir, exist_ok=True)

now = datetime.now(timezone.utc)

cards = [
    {
        'card_id': 'DEMO-WR-001',
        'title': 'Implement SSO integration for auth module',
        'body': 'Session handling needs rework for SAML integration with corporate IdP. Need to support both SAML 2.0 and OIDC flows.',
        'source': 'operator',
        'status': 'incoming',
        'priority_suggestion': 'high',
        'tags': ['auth', 'sso', 'security'],
        'created_at': (now - timedelta(hours=2)).strftime('%Y-%m-%dT%H:%M:%SZ'),
        'updated_at': None,
        'overlord_assessment': None,
        'promoted_to': None
    },
    {
        'card_id': 'DEMO-WR-002',
        'title': 'Add Prometheus metrics endpoint',
        'body': 'Expose /metrics for Grafana dashboards. Need request latency, error rate, and agent spawn counts.',
        'source': 'operator',
        'status': 'incoming',
        'priority_suggestion': 'medium',
        'tags': ['monitoring', 'observability'],
        'created_at': (now - timedelta(hours=1)).strftime('%Y-%m-%dT%H:%M:%SZ'),
        'updated_at': None,
        'overlord_assessment': None,
        'promoted_to': None
    },
    {
        'card_id': 'DEMO-WR-003',
        'title': 'Optimize token usage in architect prompts',
        'body': 'Architect prompts use ~15k tokens per invocation. Can we compress context with RTK?',
        'source': 'agent',
        'status': 'triaging',
        'priority_suggestion': 'medium',
        'tags': ['optimization', 'tokens'],
        'created_at': (now - timedelta(hours=4)).strftime('%Y-%m-%dT%H:%M:%SZ'),
        'updated_at': (now - timedelta(hours=1)).strftime('%Y-%m-%dT%H:%M:%SZ'),
        'overlord_assessment': {
            'recommendation': 'promote',
            'priority': 'medium',
            'confidence': 0.72,
            'rationale': 'Token optimization is valuable but needs more analysis on RTK integration path.'
        },
        'promoted_to': None
    },
    {
        'card_id': 'DEMO-WR-004',
        'title': '[Bravo] Pipeline timeout on F67 Wave 2',
        'body': 'Developer agent exceeded 15-minute timeout on F67-T08. Wave 2 had 6 parallel tasks -- possible resource contention.',
        'source': 'agent',
        'status': 'triaging',
        'priority_suggestion': 'high',
        'tags': ['pipeline', 'performance', 'bravo'],
        'created_at': (now - timedelta(hours=3)).strftime('%Y-%m-%dT%H:%M:%SZ'),
        'updated_at': (now - timedelta(minutes=30)).strftime('%Y-%m-%dT%H:%M:%SZ'),
        'overlord_assessment': {
            'recommendation': 'promote',
            'priority': 'high',
            'confidence': 0.91,
            'rationale': 'Pipeline reliability issue. High confidence -- clear signal from Bravo scanner.'
        },
        'promoted_to': None
    },
    {
        'card_id': 'DEMO-WR-005',
        'title': 'Add drag-and-drop reordering within columns',
        'body': 'Cards within a column should be reorderable by drag. Currently only cross-column moves are supported.',
        'source': 'operator',
        'status': 'promoted',
        'priority_suggestion': 'medium',
        'tags': ['ui', 'board'],
        'created_at': (now - timedelta(days=2)).strftime('%Y-%m-%dT%H:%M:%SZ'),
        'updated_at': (now - timedelta(days=1)).strftime('%Y-%m-%dT%H:%M:%SZ'),
        'overlord_assessment': {
            'recommendation': 'promote',
            'priority': 'medium',
            'confidence': 0.95,
            'rationale': 'Clear UI improvement with well-defined scope. Assigned F-DEMO-04.'
        },
        'promoted_to': 'F-DEMO-04'
    },
    {
        'card_id': 'DEMO-WR-006',
        'title': 'Implement Slack notification connector',
        'body': 'Send alert notifications to a Slack channel via webhook. Support configurable channel per severity level.',
        'source': 'operator',
        'status': 'promoted',
        'priority_suggestion': 'high',
        'tags': ['integration', 'slack', 'notifications'],
        'created_at': (now - timedelta(days=3)).strftime('%Y-%m-%dT%H:%M:%SZ'),
        'updated_at': (now - timedelta(days=2)).strftime('%Y-%m-%dT%H:%M:%SZ'),
        'overlord_assessment': {
            'recommendation': 'promote',
            'priority': 'high',
            'confidence': 0.88,
            'rationale': 'High-value corporate integration. Well-defined webhook pattern.'
        },
        'promoted_to': 'F-DEMO-05'
    },
    {
        'card_id': 'DEMO-WR-007',
        'title': 'Support custom agent personas via config',
        'body': 'Allow per-agent persona themes (Gandalf, T-800, etc.) configurable in didio.config.json.',
        'source': 'operator',
        'status': 'deferred',
        'priority_suggestion': 'low',
        'tags': ['ux', 'persona', 'easter-egg'],
        'created_at': (now - timedelta(days=5)).strftime('%Y-%m-%dT%H:%M:%SZ'),
        'updated_at': (now - timedelta(days=4)).strftime('%Y-%m-%dT%H:%M:%SZ'),
        'overlord_assessment': {
            'recommendation': 'defer',
            'priority': 'low',
            'confidence': 0.85,
            'rationale': 'Nice-to-have but not aligned with current corporate integration priorities. Defer to post-launch.'
        },
        'promoted_to': None
    },
    {
        'card_id': 'DEMO-WR-008',
        'title': 'Add config validation for nested provider blocks',
        'body': 'Validate that every provider referenced in models.* has a matching entry in providers.*.',
        'source': 'agent',
        'status': 'archived',
        'priority_suggestion': 'medium',
        'tags': ['validation', 'config'],
        'created_at': (now - timedelta(days=7)).strftime('%Y-%m-%dT%H:%M:%SZ'),
        'updated_at': (now - timedelta(days=5)).strftime('%Y-%m-%dT%H:%M:%SZ'),
        'overlord_assessment': {
            'recommendation': 'promote',
            'priority': 'medium',
            'confidence': 0.93,
            'rationale': 'Shipped as part of F49 config validation.'
        },
        'promoted_to': 'F49'
    }
]

for card in cards:
    filepath = os.path.join(cards_dir, card['card_id'] + '.json')
    fd, tmp = tempfile.mkstemp(dir=cards_dir, suffix='.tmp')
    with os.fdopen(fd, 'w', encoding='utf-8') as f:
        json.dump(card, f, indent=2, ensure_ascii=False)
        f.write('\n')
    os.replace(tmp, filepath)

print(f'Seeded {len(cards)} demo War Room cards')
" "$now" "$_DS_CARDS_DIR"
}

# ---------------------------------------------------------------------------
# demo_seed_pipelines -- Create 3 pipeline state files
# ---------------------------------------------------------------------------
demo_seed_pipelines() {
  _ds_ensure_dirs
  local now
  now="$(_ds_now_iso)"

  python3 -c "
import json, sys, os, tempfile
from datetime import datetime, timezone, timedelta

now = datetime.now(timezone.utc)
agents_dir = sys.argv[1]
os.makedirs(agents_dir, exist_ok=True)

pipelines = [
    {
        'feature_id': 'DEMO-F01',
        'feature_name': 'SSO Integration',
        'status': 'done',
        'current_stage': 'qa',
        'current_wave': 3,
        'total_waves': 3,
        'started_at': (now - timedelta(days=2)).strftime('%Y-%m-%dT%H:%M:%SZ'),
        'completed_at': (now - timedelta(hours=6)).strftime('%Y-%m-%dT%H:%M:%SZ'),
        'stages': {
            'handler': 'done',
            'architect': 'done',
            'readiness': 'done',
            'tea': 'done',
            'wave_1': 'done',
            'wave_2': 'done',
            'wave_3': 'done',
            'techlead': 'done',
            'qa': 'done'
        }
    },
    {
        'feature_id': 'DEMO-F02',
        'feature_name': 'Prometheus Metrics',
        'status': 'running',
        'current_stage': 'wave_2',
        'current_wave': 2,
        'total_waves': 3,
        'started_at': (now - timedelta(hours=4)).strftime('%Y-%m-%dT%H:%M:%SZ'),
        'completed_at': None,
        'stages': {
            'handler': 'done',
            'architect': 'done',
            'readiness': 'done',
            'tea': 'done',
            'wave_1': 'done',
            'wave_2': 'running',
            'wave_3': 'planned',
            'techlead': 'planned',
            'qa': 'planned'
        }
    },
    {
        'feature_id': 'DEMO-F03',
        'feature_name': 'Slack Notifications',
        'status': 'planning',
        'current_stage': 'architect',
        'current_wave': 0,
        'total_waves': 0,
        'started_at': (now - timedelta(minutes=30)).strftime('%Y-%m-%dT%H:%M:%SZ'),
        'completed_at': None,
        'stages': {
            'handler': 'done',
            'architect': 'running',
            'readiness': 'planned',
            'tea': 'planned'
        }
    }
]

for p in pipelines:
    filepath = os.path.join(agents_dir, f'pipeline-{p[\"feature_id\"]}.state.json')
    fd, tmp = tempfile.mkstemp(dir=agents_dir, suffix='.tmp')
    with os.fdopen(fd, 'w', encoding='utf-8') as f:
        json.dump(p, f, indent=2, ensure_ascii=False)
        f.write('\n')
    os.replace(tmp, filepath)

print(f'Seeded {len(pipelines)} demo pipeline states')
" "$_DS_AGENTS_DIR"
}

# ---------------------------------------------------------------------------
# demo_seed_alerts -- Create 3 alerts with varied statuses
# ---------------------------------------------------------------------------
demo_seed_alerts() {
  _ds_ensure_dirs
  local now
  now="$(_ds_now_iso)"

  python3 -c "
import json, sys, os, tempfile
from datetime import datetime, timezone, timedelta

now = datetime.now(timezone.utc)
alerts_dir = sys.argv[1]
os.makedirs(alerts_dir, exist_ok=True)

alerts = [
    {
        'alert_id': 'DEMO-ALT-001',
        'type': 'low_confidence',
        'card_id': 'DEMO-WR-003',
        'title': 'Low confidence triage: Token optimization',
        'description': 'Alpha confidence 0.72 is below threshold 0.80. Card requires operator review before promotion.',
        'suggestion': 'didio blackhawk promote DEMO-WR-003',
        'confidence': 0.72,
        'created_at': (now - timedelta(hours=1)).strftime('%Y-%m-%dT%H:%M:%SZ'),
        'status': 'pending'
    },
    {
        'alert_id': 'DEMO-ALT-002',
        'type': 'needs_approval',
        'card_id': 'DEMO-WR-004',
        'title': 'Pipeline timeout requires investigation',
        'description': 'Bravo detected pipeline timeout on F67 Wave 2. Recommend creating a dedicated fix feature.',
        'suggestion': 'didio warroom move DEMO-WR-004 promoted',
        'confidence': 0.91,
        'created_at': (now - timedelta(minutes=30)).strftime('%Y-%m-%dT%H:%M:%SZ'),
        'status': 'pending'
    },
    {
        'alert_id': 'DEMO-ALT-003',
        'type': 'needs_approval',
        'card_id': 'DEMO-WR-005',
        'title': 'Drag-and-drop feature approved',
        'description': 'Alpha auto-promoted DEMO-WR-005 to F-DEMO-04 (confidence 0.95 >= 0.80 threshold).',
        'suggestion': '',
        'confidence': 0.95,
        'created_at': (now - timedelta(days=1)).strftime('%Y-%m-%dT%H:%M:%SZ'),
        'status': 'approved',
        'resolved_at': (now - timedelta(days=1, hours=-1)).strftime('%Y-%m-%dT%H:%M:%SZ')
    }
]

for alert in alerts:
    filepath = os.path.join(alerts_dir, alert['alert_id'] + '.json')
    fd, tmp = tempfile.mkstemp(dir=alerts_dir, suffix='.tmp')
    with os.fdopen(fd, 'w', encoding='utf-8') as f:
        json.dump(alert, f, indent=2, ensure_ascii=False)
        f.write('\n')
    os.replace(tmp, filepath)

print(f'Seeded {len(alerts)} demo alerts')
" "$_DS_ALERTS_DIR"
}

# ---------------------------------------------------------------------------
# demo_seed_reports -- Create sample agent reports
# ---------------------------------------------------------------------------
demo_seed_reports() {
  _ds_ensure_dirs
  local now
  now="$(_ds_now_iso)"

  python3 -c "
import json, sys, os, tempfile
from datetime import datetime, timezone, timedelta

now = datetime.now(timezone.utc)
agents_dir = sys.argv[1]
os.makedirs(agents_dir, exist_ok=True)

ts = now.strftime('%Y%m%d-%H%M%S')

reports = {
    f'DEMO-bravo-report-{ts}.json': {
        'agent': 'bravo',
        'scan_type': 'ci_cd_intelligence',
        'scanned_at': now.strftime('%Y-%m-%dT%H:%M:%SZ'),
        'findings': [
            {'type': 'pipeline_timeout', 'severity': 'high', 'feature': 'F67', 'wave': 2, 'details': 'Developer exceeded 15-min timeout on F67-T08'},
            {'type': 'token_budget_warning', 'severity': 'medium', 'details': 'Session at 78% token budget after 3 features'}
        ],
        'health': {'pipelines_active': 2, 'pipelines_stale': 0, 'flags_unresolved': 1}
    },
    f'DEMO-charlie-report-{ts}.json': {
        'agent': 'charlie',
        'scan_type': 'framework_monitoring',
        'scanned_at': now.strftime('%Y-%m-%dT%H:%M:%SZ'),
        'findings': [
            {'type': 'spawn_rate_anomaly', 'severity': 'low', 'details': 'Spawn rate 2.3x above baseline (expected during bulk session)'}
        ],
        'health': {'spawn_rate_per_hour': 14, 'velocity_features_per_day': 5, 'learnings_lines': 596}
    },
    f'DEMO-delta-report-{ts}.json': {
        'agent': 'delta',
        'scan_type': 'security_scan',
        'scanned_at': now.strftime('%Y-%m-%dT%H:%M:%SZ'),
        'findings': [],
        'health': {'secrets_found': 0, 'dangerous_patterns': 0, 'guardrails_compliant': True}
    },
    f'DEMO-squad-report-{ts}.json': {
        'agent': 'squad-orchestrator',
        'scan_type': 'coordinated_scan',
        'scanned_at': now.strftime('%Y-%m-%dT%H:%M:%SZ'),
        'scanners_run': ['bravo', 'charlie', 'delta'],
        'total_findings': 3,
        'compound_risks': [
            {
                'pattern': 'pipeline_timeout + spawn_rate_anomaly',
                'severity': 'medium',
                'description': 'Pipeline timeout during high spawn rate may indicate resource contention',
                'scanners': ['bravo', 'charlie']
            }
        ],
        'summary': 'No critical compound risks. 1 medium compound pattern detected: pipeline+spawn correlation.'
    }
}

for filename, data in reports.items():
    filepath = os.path.join(agents_dir, filename)
    fd, tmp = tempfile.mkstemp(dir=agents_dir, suffix='.tmp')
    with os.fdopen(fd, 'w', encoding='utf-8') as f:
        json.dump(data, f, indent=2, ensure_ascii=False)
        f.write('\n')
    os.replace(tmp, filepath)

print(f'Seeded {len(reports)} demo agent reports')
" "$_DS_AGENTS_DIR"
}

# ---------------------------------------------------------------------------
# demo_seed_all -- Seed everything
# ---------------------------------------------------------------------------
demo_seed_all() {
  demo_seed_cards
  demo_seed_pipelines
  demo_seed_alerts
  demo_seed_reports
}
