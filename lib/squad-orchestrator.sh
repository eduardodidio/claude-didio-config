#!/usr/bin/env bash
# squad-orchestrator.sh -- Coordinated Bravo+Charlie+Delta+Echo+Foxtrot+Golf+Hotel+India+Juliet+Kilo scanning.
#
# Source this file (do NOT execute directly):
#   source "$DIDIO_HOME/lib/squad-orchestrator.sh"
#
# Functions:
#   squad_scan_all [--dry-run]   Run all enabled squad scanners, correlate, report

# -- Resolve lib dir for didio_filelock --
_SQUAD_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export PYTHONPATH="${_SQUAD_LIB_DIR}${PYTHONPATH:+:$PYTHONPATH}"

_squad_project_root() {
  if [[ -n "${DIDIO_PROJECT_ROOT:-}" ]]; then echo "$DIDIO_PROJECT_ROOT"
  elif [[ -n "${PROJECT_ROOT:-}" ]]; then echo "$PROJECT_ROOT"
  else echo "$PWD"; fi
}

_squad_native_path() {
  if command -v cygpath &>/dev/null; then cygpath -m "$1"; else echo "$1"; fi
}

_squad_now_iso() { date -u +"%Y-%m-%dT%H:%M:%SZ"; }
_squad_timestamp_id() { date -u +"%Y%m%d-%H%M%S"; }

_squad_worst_status() {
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
# Cross-scanner correlation
# ---------------------------------------------------------------------------
_squad_correlate() {
  # Reads all scanner findings and detects compound risk patterns
  local root; root="$(_squad_project_root)"
  local root_py; root_py="$(_squad_native_path "$root")"

  # Combine all findings per squad member
  local all_bravo="[]" all_charlie="[]" all_delta="[]" all_echo="[]" all_foxtrot="[]" all_golf="[]" all_hotel="[]" all_india="[]" all_juliet="[]" all_kilo="[]"
  if type _bravo_scan_pipelines &>/dev/null 2>&1; then
    all_bravo="$(python3 -c "
import json,sys
a = json.loads(sys.argv[1]) + json.loads(sys.argv[2]) + json.loads(sys.argv[3]) + json.loads(sys.argv[4])
print(json.dumps(a))
" "${_BRAVO_PIPELINE_FINDINGS:-[]}" "${_BRAVO_FLAGS_FINDINGS:-[]}" "${_BRAVO_TOKEN_FINDINGS:-[]}" "${_BRAVO_DECISIONS_FINDINGS:-[]}" 2>/dev/null || echo "[]")"
  fi
  if type _charlie_scan_agents &>/dev/null 2>&1; then
    all_charlie="$(python3 -c "
import json,sys
a = json.loads(sys.argv[1]) + json.loads(sys.argv[2]) + json.loads(sys.argv[3]) + json.loads(sys.argv[4])
print(json.dumps(a))
" "${_CHARLIE_AGENTS_FINDINGS:-[]}" "${_CHARLIE_VELOCITY_FINDINGS:-[]}" "${_CHARLIE_LEARNINGS_FINDINGS:-[]}" "${_CHARLIE_WATCHER_FINDINGS:-[]}" 2>/dev/null || echo "[]")"
  fi
  if type _delta_scan_secrets &>/dev/null 2>&1; then
    all_delta="$(python3 -c "
import json,sys
a = json.loads(sys.argv[1]) + json.loads(sys.argv[2]) + json.loads(sys.argv[3]) + json.loads(sys.argv[4])
print(json.dumps(a))
" "${_DELTA_SECRETS_FINDINGS:-[]}" "${_DELTA_SHELL_FINDINGS:-[]}" "${_DELTA_GUARDRAILS_FINDINGS:-[]}" "${_DELTA_PERMS_FINDINGS:-[]}" 2>/dev/null || echo "[]")"
  fi

  if type _echo_scan_delivery &>/dev/null 2>&1; then
    all_echo="$(python3 -c "
import json,sys
a = json.loads(sys.argv[1]) + json.loads(sys.argv[2]) + json.loads(sys.argv[3]) + json.loads(sys.argv[4])
print(json.dumps(a))
" "${_ECHO_DELIVERY_FINDINGS:-[]}" "${_ECHO_SPRINT_FINDINGS:-[]}" "${_ECHO_LEARNINGS_FINDINGS:-[]}" "${_ECHO_STALE_CARDS_FINDINGS:-[]}" 2>/dev/null || echo "[]")"
  fi

  if type _foxtrot_scan_quickfix &>/dev/null 2>&1; then
    all_foxtrot="$(python3 -c "
import json,sys
a = json.loads(sys.argv[1]) + json.loads(sys.argv[2]) + json.loads(sys.argv[3]) + json.loads(sys.argv[4])
print(json.dumps(a))
" "${_FOXTROT_QUICKFIX_FINDINGS:-[]}" "${_FOXTROT_CODEHEALTH_FINDINGS:-[]}" "${_FOXTROT_PLANVAL_FINDINGS:-[]}" "${_FOXTROT_IMPLREADY_FINDINGS:-[]}" 2>/dev/null || echo "[]")"
  fi

  if type _golf_scan_token_budget &>/dev/null 2>&1; then
    all_golf="$(python3 -c "
import json,sys
a = json.loads(sys.argv[1]) + json.loads(sys.argv[2]) + json.loads(sys.argv[3]) + json.loads(sys.argv[4])
print(json.dumps(a))
" "${_GOLF_TOKEN_FINDINGS:-[]}" "${_GOLF_RESOURCE_FINDINGS:-[]}" "${_GOLF_COST_FINDINGS:-[]}" "${_GOLF_SCHEDULE_FINDINGS:-[]}" 2>/dev/null || echo "[]")"
  fi

  if type _hotel_scan_owasp &>/dev/null 2>&1; then
    all_hotel="$(python3 -c "
import json,sys
a = json.loads(sys.argv[1]) + json.loads(sys.argv[2]) + json.loads(sys.argv[3]) + json.loads(sys.argv[4])
print(json.dumps(a))
" "${_HOTEL_OWASP_FINDINGS:-[]}" "${_HOTEL_DEPS_FINDINGS:-[]}" "${_HOTEL_POSTURE_FINDINGS:-[]}" "${_HOTEL_REMEDIATION_FINDINGS:-[]}" 2>/dev/null || echo "[]")"
  fi

  if type _india_scan_velocity &>/dev/null 2>&1; then
    all_india="$(python3 -c "
import json,sys
a = json.loads(sys.argv[1]) + json.loads(sys.argv[2]) + json.loads(sys.argv[3]) + json.loads(sys.argv[4])
print(json.dumps(a))
" "${_INDIA_VELOCITY_FINDINGS:-[]}" "${_INDIA_BOTTLENECK_FINDINGS:-[]}" "${_INDIA_TREND_FINDINGS:-[]}" "${_INDIA_FORECAST_FINDINGS:-[]}" 2>/dev/null || echo "[]")"
  fi

  if type _juliet_scan_coverage &>/dev/null 2>&1; then
    all_juliet="$(python3 -c "
import json,sys
a = json.loads(sys.argv[1]) + json.loads(sys.argv[2]) + json.loads(sys.argv[3]) + json.loads(sys.argv[4])
print(json.dumps(a))
" "${_JULIET_COVERAGE_FINDINGS:-[]}" "${_JULIET_FLAKY_FINDINGS:-[]}" "${_JULIET_GATES_FINDINGS:-[]}" "${_JULIET_REGRESSION_FINDINGS:-[]}" 2>/dev/null || echo "[]")"
  fi
  if type _kilo_scan_freshness &>/dev/null 2>&1; then
    all_kilo="$(python3 -c "
import json,sys
a = json.loads(sys.argv[1]) + json.loads(sys.argv[2]) + json.loads(sys.argv[3]) + json.loads(sys.argv[4])
print(json.dumps(a))
" "${_KILO_FRESHNESS_FINDINGS:-[]}" "${_KILO_APIDOC_FINDINGS:-[]}" "${_KILO_CHANGELOG_FINDINGS:-[]}" "${_KILO_DOCCOV_FINDINGS:-[]}" 2>/dev/null || echo "[]")"
  fi

  python3 -c "
import json, sys

bravo_f = json.loads(sys.argv[1])
charlie_f = json.loads(sys.argv[2])
delta_f = json.loads(sys.argv[3])

correlations = []

# Extract finding types for fast lookup
bravo_types = {f.get('type','') for f in bravo_f}
charlie_types = {f.get('type','') for f in charlie_f}
delta_types = {f.get('type','') for f in delta_f}

# Pattern 1: Failed pipeline + dangerous shell = code quality risk
if ('failed_pipeline' in bravo_types or 'stuck_pipeline' in bravo_types) and 'dangerous_shell' in delta_types:
    correlations.append({
        'type': 'pipeline_security_compound',
        'detail': 'Failed/stuck pipeline combined with dangerous shell patterns — elevated code quality risk',
        'severity': 'critical',
        'scanners': ['bravo', 'delta']
    })

# Pattern 2: Low spawn success + stale state = framework degradation
if 'low_spawn_success' in charlie_types and ('stale_state' in charlie_types or 'missing_state' in charlie_types):
    correlations.append({
        'type': 'framework_degradation',
        'detail': 'Low agent success rate combined with stale/missing watcher — framework may be degraded',
        'severity': 'critical',
        'scanners': ['charlie']
    })

# Pattern 3: Secrets found + auto permissions = high exposure
if ('secret_file' in delta_types or 'embedded_secret' in delta_types) and 'auto_mode' in delta_types:
    correlations.append({
        'type': 'secret_exposure',
        'detail': 'Secrets in codebase combined with auto-approve permissions — high exposure risk',
        'severity': 'critical',
        'scanners': ['delta']
    })

# Pattern 4: Token critical + multiple scanners warning = operational stress
if 'token_critical' in bravo_types and (charlie_types or delta_types):
    correlations.append({
        'type': 'operational_stress',
        'detail': 'Token budget critical while other scanners report issues — system under stress',
        'severity': 'critical',
        'scanners': ['bravo', 'charlie', 'delta']
    })

# Pattern 5: Missing guardrails + dangerous shell = unprotected
if 'missing_claude_md' in delta_types or 'missing_guardrails' in delta_types:
    if 'dangerous_shell' in delta_types:
        correlations.append({
            'type': 'unprotected_operations',
            'detail': 'Missing guardrails combined with dangerous shell patterns — no safety net',
            'severity': 'critical',
            'scanners': ['delta']
        })

# Pattern 6: Quick fix items + code health issues = tech debt accumulating
foxtrot_f = json.loads(sys.argv[4])
foxtrot_types = {f.get('type','') for f in foxtrot_f}
if 'quickfix_card' in foxtrot_types and 'codehealth_summary' in foxtrot_types:
    correlations.append({
        'type': 'tech_debt_accumulating',
        'detail': 'Quick fix items combined with code health issues -- tech debt is accumulating',
        'severity': 'warning',
        'scanners': ['foxtrot']
    })

# Pattern 7: Token budget critical + multiple active pipelines = cost overrun risk
golf_f = json.loads(sys.argv[5])
golf_types = {f.get('type','') for f in golf_f}
if 'token_budget_critical' in golf_types:
    # Check if there are active pipelines (from resource scanner)
    active = any(f.get('type') == 'resource_summary' and f.get('metrics',{}).get('active_pipelines',0) > 1 for f in golf_f)
    if active:
        correlations.append({
            'type': 'cost_overrun_risk',
            'detail': 'Token budget critical combined with multiple active pipelines -- cost overrun risk',
            'severity': 'critical',
            'scanners': ['golf']
        })

# Pattern 8: OWASP findings + Delta secrets = critical security posture
hotel_f = json.loads(sys.argv[6])
hotel_types = {f.get('type','') for f in hotel_f}
if 'owasp_finding' in hotel_types and ('secret_file' in delta_types or 'embedded_secret' in delta_types):
    correlations.append({
        'type': 'critical_security_posture',
        'detail': 'OWASP vulnerability patterns combined with secrets in codebase -- critical security posture',
        'severity': 'critical',
        'scanners': ['hotel', 'delta']
    })

# Pattern 9: Dependency vulnerabilities + failed pipelines = supply chain risk
if 'known_vulnerable_package' in hotel_types and ('failed_pipeline' in bravo_types or 'stuck_pipeline' in bravo_types):
    correlations.append({
        'type': 'supply_chain_risk',
        'detail': 'Known vulnerable dependencies combined with failed pipelines -- supply chain risk',
        'severity': 'critical',
        'scanners': ['hotel', 'bravo']
    })

# Pattern 10: Velocity decreasing + bottleneck detected = delivery risk
india_f = json.loads(sys.argv[7])
india_types = {f.get('type','') for f in india_f}
if 'velocity_deceleration' in india_types and 'bottleneck_detected' in india_types:
    correlations.append({
        'type': 'delivery_risk',
        'detail': 'Velocity decreasing combined with pipeline bottleneck detected -- delivery risk',
        'severity': 'warning',
        'scanners': ['india']
    })

# Pattern 11: Scope creep + cost overrun = project risk
if 'scope_creep_warning' in india_types and 'cost_overrun_risk' in {c.get('type','') for c in correlations}:
    correlations.append({
        'type': 'project_risk_compound',
        'detail': 'Scope creep combined with cost overrun risk -- compound project risk',
        'severity': 'critical',
        'scanners': ['india', 'golf']
    })

# Pattern 12: Quality gate failure + decreasing velocity = quality-induced slowdown
juliet_f = json.loads(sys.argv[8])
juliet_types = {f.get('type','') for f in juliet_f}
if 'gate_failure' in juliet_types and 'velocity_deceleration' in india_types:
    correlations.append({
        'type': 'quality_induced_slowdown',
        'detail': 'Quality gate failure combined with decreasing velocity -- quality-induced slowdown',
        'severity': 'warning',
        'scanners': ['juliet', 'india']
    })

# Pattern 13: Stale docs + new features = documentation debt
kilo_f = json.loads(sys.argv[9]) if len(sys.argv) > 9 else []
kilo_types = {f.get('type','') for f in kilo_f}
if 'stale_doc' in kilo_types:
    # Check if there are recently delivered features (from echo or pipeline)
    has_new_features = 'delivered_feature' in {f.get('type','') for f in json.loads(sys.argv[1])} if sys.argv[1] != '[]' else False
    if has_new_features or len([f for f in kilo_f if f.get('type') == 'stale_doc']) > 3:
        correlations.append({
            'type': 'documentation_debt',
            'detail': 'Stale documentation combined with new feature delivery -- documentation debt accumulating',
            'severity': 'warning',
            'scanners': ['kilo']
        })

print(json.dumps(correlations))
" "$all_bravo" "$all_charlie" "$all_delta" "$all_foxtrot" "$all_golf" "$all_hotel" "$all_india" "$all_juliet" "$all_kilo"
}

# ---------------------------------------------------------------------------
# Report writer
# ---------------------------------------------------------------------------
_squad_write_report() {
  local root; root="$(_squad_project_root)"
  local report_dir="$root/logs/agents"
  local report_dir_py; report_dir_py="$(_squad_native_path "$report_dir")"
  local ts; ts="$(_squad_timestamp_id)"
  local report_file="$report_dir/squad-report-${ts}.json"
  local report_file_py; report_file_py="$(_squad_native_path "$report_file")"

  local overall="$1"
  local correlations="$2"
  local bravo_status="$3"
  local charlie_status="$4"
  local delta_status="$5"
  local echo_status="${6:-disabled}"
  local foxtrot_status="${7:-disabled}"
  local golf_status="${8:-disabled}"
  local hotel_status="${9:-disabled}"
  local india_status="${10:-disabled}"
  local juliet_status="${11:-disabled}"
  local kilo_status="${12:-disabled}"

  mkdir -p "$report_dir"

  python3 -c "
import json, sys, glob, os
from datetime import datetime, timezone

report_file = sys.argv[1]; report_dir = sys.argv[2]
overall = sys.argv[3]; correlations = json.loads(sys.argv[4])
bravo_s = sys.argv[5]; charlie_s = sys.argv[6]; delta_s = sys.argv[7]
echo_s = sys.argv[8]; foxtrot_s = sys.argv[9]; golf_s = sys.argv[10]
hotel_s = sys.argv[11] if len(sys.argv) > 11 else 'disabled'
india_s = sys.argv[12] if len(sys.argv) > 12 else 'disabled'
juliet_s = sys.argv[13] if len(sys.argv) > 13 else 'disabled'
kilo_s = sys.argv[14] if len(sys.argv) > 14 else 'disabled'

now = datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')

report = {
    'report_id': 'SQ-' + os.path.basename(report_file).replace('squad-report-','').replace('.json',''),
    'timestamp': now,
    'squad_status': {
        'bravo': bravo_s,
        'charlie': charlie_s,
        'delta': delta_s,
        'echo': echo_s,
        'foxtrot': foxtrot_s,
        'golf': golf_s,
        'hotel': hotel_s,
        'india': india_s,
        'juliet': juliet_s,
        'kilo': kilo_s
    },
    'correlations': correlations,
    'overall_status': overall,
    'cards_created': []
}

with open(report_file, 'w') as f:
    json.dump(report, f, indent=2); f.write('\n')

reports = sorted(glob.glob(os.path.join(report_dir, 'squad-report-*.json')))
while len(reports) > 50: os.remove(reports.pop(0))

print(report_file)
" "$report_file_py" "$report_dir_py" "$overall" "$correlations" \
  "$bravo_status" "$charlie_status" "$delta_status" "$echo_status" "$foxtrot_status" "$golf_status" "$hotel_status" "$india_status" "$juliet_status" "$kilo_status"
}

# ---------------------------------------------------------------------------
# Card creator for correlations
# ---------------------------------------------------------------------------
_squad_create_cards() {
  local root; root="$(_squad_project_root)"
  local cards_dir="$root/logs/warroom/cards"
  local cards_dir_py; cards_dir_py="$(_squad_native_path "$cards_dir")"
  local correlations="$1"

  python3 -c "
import json, sys, glob, os
from didio_filelock import next_seq_id, atomic_write_json
from datetime import datetime, timezone

cards_dir = sys.argv[1]
correlations = json.loads(sys.argv[2])
now = datetime.now(timezone.utc)

actionable = [c for c in correlations if c.get('severity') in ('warning','critical')]
if not actionable: sys.exit(0)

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
for c in actionable:
    title = f'[Squad] {c[\"type\"].replace(\"_\",\" \").title()}'
    if title in existing_titles: continue

    priority = 'high' if c.get('severity') == 'critical' else 'medium'
    body = f'Squad correlation detected:\\n\\n- **{c.get(\"severity\",\"?\").upper()}**: {c.get(\"detail\",\"\")}\\n- Scanners involved: {\", \".join(c.get(\"scanners\",[]))}'

    date_str = now.strftime('%Y%m%d')
    prefix = f'WR-{date_str}-'
    card_id, filepath = next_seq_id(cards_dir, prefix)

    card = {
        'card_id': card_id, 'title': title, 'body': body,
        'source': 'agent', 'created_at': now.strftime('%Y-%m-%dT%H:%M:%SZ'),
        'updated_at': None, 'status': 'incoming', 'priority_suggestion': priority,
        'overlord_assessment': None, 'promoted_to': None,
        'tags': ['squad','correlation',c['type']], 'source_agent': 'blackhawk-squad',
        'source_feature': None
    }
    atomic_write_json(filepath, card)
    created.append(card_id)

if created: print(f'[squad] Created {len(created)} correlation card(s): {\" \".join(created)}')
else: print('[squad] No new correlation cards')
" "$cards_dir_py" "$correlations"
}

# ---------------------------------------------------------------------------
# Main entry point
# ---------------------------------------------------------------------------
squad_scan_all() {
  local dry_run=0
  [[ "${1:-}" == "--dry-run" || "${1:-}" == "1" ]] && dry_run=1

  local root; root="$(_squad_project_root)"
  local config_file="$root/didio.config.json"

  # Check which scanners are enabled
  local bravo_enabled charlie_enabled delta_enabled echo_enabled foxtrot_enabled golf_enabled hotel_enabled india_enabled juliet_enabled kilo_enabled
  bravo_enabled="$(python3 -c "
import json,sys
try:
    with open(sys.argv[1],'r') as f: d=json.load(f)
    print(str(d.get('meta_agents',{}).get('blackhawk_bravo',{}).get('enabled',False)).lower())
except: print('false')
" "$(_squad_native_path "$config_file")" 2>/dev/null || echo "false")"

  charlie_enabled="$(python3 -c "
import json,sys
try:
    with open(sys.argv[1],'r') as f: d=json.load(f)
    print(str(d.get('meta_agents',{}).get('blackhawk_charlie',{}).get('enabled',False)).lower())
except: print('false')
" "$(_squad_native_path "$config_file")" 2>/dev/null || echo "false")"

  delta_enabled="$(python3 -c "
import json,sys
try:
    with open(sys.argv[1],'r') as f: d=json.load(f)
    print(str(d.get('meta_agents',{}).get('blackhawk_delta',{}).get('enabled',False)).lower())
except: print('false')
" "$(_squad_native_path "$config_file")" 2>/dev/null || echo "false")"

  echo_enabled="$(python3 -c "
import json,sys
try:
    with open(sys.argv[1],'r') as f: d=json.load(f)
    print(str(d.get('meta_agents',{}).get('blackhawk_echo',{}).get('enabled',False)).lower())
except: print('false')
" "$(_squad_native_path "$config_file")" 2>/dev/null || echo "false")"

  foxtrot_enabled="$(python3 -c "
import json,sys
try:
    with open(sys.argv[1],'r') as f: d=json.load(f)
    print(str(d.get('meta_agents',{}).get('blackhawk_foxtrot',{}).get('enabled',False)).lower())
except: print('false')
" "$(_squad_native_path "$config_file")" 2>/dev/null || echo "false")"

  golf_enabled="$(python3 -c "
import json,sys
try:
    with open(sys.argv[1],'r') as f: d=json.load(f)
    print(str(d.get('meta_agents',{}).get('blackhawk_golf',{}).get('enabled',False)).lower())
except: print('false')
" "$(_squad_native_path "$config_file")" 2>/dev/null || echo "false")"

  hotel_enabled="$(python3 -c "
import json,sys
try:
    with open(sys.argv[1],'r') as f: d=json.load(f)
    print(str(d.get('meta_agents',{}).get('blackhawk_hotel',{}).get('enabled',False)).lower())
except: print('false')
" "$(_squad_native_path "$config_file")" 2>/dev/null || echo "false")"

  india_enabled="$(python3 -c "
import json,sys
try:
    with open(sys.argv[1],'r') as f: d=json.load(f)
    print(str(d.get('meta_agents',{}).get('blackhawk_india',{}).get('enabled',False)).lower())
except: print('false')
" "$(_squad_native_path "$config_file")" 2>/dev/null || echo "false")"

  juliet_enabled="$(python3 -c "
import json,sys
try:
    with open(sys.argv[1],'r') as f: d=json.load(f)
    print(str(d.get('meta_agents',{}).get('blackhawk_juliet',{}).get('enabled',False)).lower())
except: print('false')
" "$(_squad_native_path "$config_file")" 2>/dev/null || echo "false")"

  kilo_enabled="$(python3 -c "
import json,sys
try:
    with open(sys.argv[1],'r') as f: d=json.load(f)
    print(str(d.get('meta_agents',{}).get('blackhawk_kilo',{}).get('enabled',False)).lower())
except: print('false')
" "$(_squad_native_path "$config_file")" 2>/dev/null || echo "false")"

  local bravo_status="disabled" charlie_status="disabled" delta_status="disabled" echo_status="disabled" foxtrot_status="disabled" golf_status="disabled" hotel_status="disabled" india_status="disabled" juliet_status="disabled" kilo_status="disabled"

  # Run enabled scanners
  if [[ "$bravo_enabled" == "true" ]] && type _bravo_scan_pipelines &>/dev/null; then
    _bravo_scan_pipelines
    _bravo_scan_flags
    _bravo_scan_token
    _bravo_scan_decisions
    bravo_status="$(_squad_worst_status "$_BRAVO_PIPELINE_STATUS" "$_BRAVO_FLAGS_STATUS" "$_BRAVO_TOKEN_STATUS" "$_BRAVO_DECISIONS_STATUS")"
    echo "[squad] Bravo: $bravo_status"
  else
    echo "[squad] Bravo: disabled/unavailable"
  fi

  if [[ "$charlie_enabled" == "true" ]] && type _charlie_scan_agents &>/dev/null; then
    _charlie_scan_agents
    _charlie_scan_velocity
    _charlie_scan_learnings
    _charlie_scan_watcher
    charlie_status="$(_squad_worst_status "$_CHARLIE_AGENTS_STATUS" "$_CHARLIE_VELOCITY_STATUS" "$_CHARLIE_LEARNINGS_STATUS" "$_CHARLIE_WATCHER_STATUS")"
    echo "[squad] Charlie: $charlie_status"
  else
    echo "[squad] Charlie: disabled/unavailable"
  fi

  if [[ "$delta_enabled" == "true" ]] && type _delta_scan_secrets &>/dev/null; then
    _delta_scan_secrets
    _delta_scan_shell
    _delta_scan_guardrails
    _delta_scan_permissions
    delta_status="$(_squad_worst_status "$_DELTA_SECRETS_STATUS" "$_DELTA_SHELL_STATUS" "$_DELTA_GUARDRAILS_STATUS" "$_DELTA_PERMS_STATUS")"
    echo "[squad] Delta: $delta_status"
  else
    echo "[squad] Delta: disabled/unavailable"
  fi

  if [[ "$echo_enabled" == "true" ]] && type _echo_scan_delivery &>/dev/null; then
    _echo_scan_delivery
    _echo_scan_sprint
    _echo_scan_learnings
    _echo_scan_stale_cards
    echo_status="$(_squad_worst_status "$_ECHO_DELIVERY_STATUS" "$_ECHO_SPRINT_STATUS" "$_ECHO_LEARNINGS_STATUS" "$_ECHO_STALE_CARDS_STATUS")"
    echo "[squad] Echo: $echo_status"
  else
    echo "[squad] Echo: disabled/unavailable"
  fi

  if [[ "$foxtrot_enabled" == "true" ]] && type _foxtrot_scan_quickfix &>/dev/null; then
    _foxtrot_scan_quickfix
    _foxtrot_scan_codehealth
    _foxtrot_scan_plans
    _foxtrot_scan_readiness
    foxtrot_status="$(_squad_worst_status "$_FOXTROT_QUICKFIX_STATUS" "$_FOXTROT_CODEHEALTH_STATUS" "$_FOXTROT_PLANVAL_STATUS" "$_FOXTROT_IMPLREADY_STATUS")"
    echo "[squad] Foxtrot: $foxtrot_status"
  else
    echo "[squad] Foxtrot: disabled/unavailable"
  fi

  if [[ "$golf_enabled" == "true" ]] && type _golf_scan_token_budget &>/dev/null; then
    _golf_scan_token_budget
    _golf_scan_resources
    _golf_scan_cost_projection
    _golf_scan_schedule
    golf_status="$(_squad_worst_status "$_GOLF_TOKEN_STATUS" "$_GOLF_RESOURCE_STATUS" "$_GOLF_COST_STATUS" "$_GOLF_SCHEDULE_STATUS")"
    echo "[squad] Golf: $golf_status"
  else
    echo "[squad] Golf: disabled/unavailable"
  fi

  if [[ "$hotel_enabled" == "true" ]] && type _hotel_scan_owasp &>/dev/null; then
    _hotel_scan_owasp
    _hotel_scan_dependencies
    _hotel_scan_posture
    _hotel_scan_remediation
    hotel_status="$(_hotel_worst_status "$_HOTEL_OWASP_STATUS" "$_HOTEL_DEPS_STATUS" "$_HOTEL_POSTURE_STATUS" "$_HOTEL_REMEDIATION_STATUS")"
    echo "[squad] Hotel: $hotel_status"
  else
    echo "[squad] Hotel: disabled/unavailable"
  fi

  if [[ "$india_enabled" == "true" ]] && type _india_scan_velocity &>/dev/null; then
    _india_scan_velocity
    _india_scan_bottlenecks
    _india_scan_trends
    _india_scan_forecast
    india_status="$(_squad_worst_status "$_INDIA_VELOCITY_STATUS" "$_INDIA_BOTTLENECK_STATUS" "$_INDIA_TREND_STATUS" "$_INDIA_FORECAST_STATUS")"
    echo "[squad] India: $india_status"
  else
    echo "[squad] India: disabled/unavailable"
  fi

  if [[ "$juliet_enabled" == "true" ]] && type _juliet_scan_coverage &>/dev/null; then
    _juliet_scan_coverage
    _juliet_scan_flaky
    _juliet_scan_gates
    _juliet_scan_regression
    juliet_status="$(_juliet_worst_status "$_JULIET_COVERAGE_STATUS" "$_JULIET_FLAKY_STATUS" "$_JULIET_GATES_STATUS" "$_JULIET_REGRESSION_STATUS")"
    echo "[squad] Juliet: $juliet_status"
  else
    echo "[squad] Juliet: disabled/unavailable"
  fi

  if [[ "$kilo_enabled" == "true" ]] && type _kilo_scan_freshness &>/dev/null; then
    _kilo_scan_freshness
    _kilo_scan_apidoc
    _kilo_scan_changelog
    _kilo_scan_doccov
    kilo_status="$(_squad_worst_status "$_KILO_FRESHNESS_STATUS" "$_KILO_APIDOC_STATUS" "$_KILO_CHANGELOG_STATUS" "$_KILO_DOCCOV_STATUS")"
    echo "[squad] Kilo: $kilo_status"
  else
    echo "[squad] Kilo: disabled/unavailable"
  fi

  # Auto-healing post-scan step (F67)
  local heal_status="disabled"
  local heal_enabled
  heal_enabled="$(python3 -c "
import json,sys
try:
    with open(sys.argv[1],'r') as f: d=json.load(f)
    print(str(d.get('auto_healing',{}).get('enabled',False)).lower())
except: print('false')
" "$(_squad_native_path "$config_file")" 2>/dev/null || echo "false")"

  if [[ "$heal_enabled" == "true" ]] && type _heal_scan_stuck &>/dev/null; then
    _heal_scan_stuck
    _heal_scan_health
    heal_status="$(_squad_worst_status "$_HEAL_STUCK_STATUS" "$_HEAL_HEALTH_STATUS")"
    echo "[squad] AutoHeal: $heal_status"

    # If findings exist and not dry-run, attempt recovery
    local heal_has_findings
    heal_has_findings="$(python3 -c "
import json,sys
stuck = json.loads(sys.argv[1])
health = json.loads(sys.argv[2])
actionable = [f for f in stuck + health if f.get('severity') in ('warning','critical')]
print('yes' if actionable else 'no')
" "$_HEAL_STUCK_FINDINGS" "$_HEAL_HEALTH_FINDINGS" 2>/dev/null || echo "no")"

    if [[ $dry_run -eq 0 && "$heal_has_findings" == "yes" ]]; then
      _heal_attempt_recovery
      _heal_verify_recovery
      heal_status="$(_squad_worst_status "$_HEAL_STUCK_STATUS" "$_HEAL_HEALTH_STATUS" "$_HEAL_RECOVERY_STATUS" "$_HEAL_VERIFY_STATUS")"
    fi

    # Correlation: stuck pipelines + agent health critical = system degradation
    if [[ "$_HEAL_STUCK_STATUS" != "ok" && "$_HEAL_HEALTH_STATUS" == "critical" ]]; then
      echo "[squad] AutoHeal CORRELATION: stuck pipelines + critical agent health = system degradation"
    fi
  else
    echo "[squad] AutoHeal: disabled/unavailable"
  fi

  # Correlate across scanners
  local correlations="[]"
  if [[ "$bravo_status" != "disabled" || "$charlie_status" != "disabled" || "$delta_status" != "disabled" || "$echo_status" != "disabled" || "$foxtrot_status" != "disabled" || "$golf_status" != "disabled" || "$hotel_status" != "disabled" || "$india_status" != "disabled" || "$juliet_status" != "disabled" || "$kilo_status" != "disabled" ]]; then
    correlations="$(_squad_correlate)"
  fi

  local correlation_status="ok"
  if echo "$correlations" | python3 -c "import json,sys; c=json.load(sys.stdin); sys.exit(0 if any(x.get('severity')=='critical' for x in c) else 1)" 2>/dev/null; then
    correlation_status="critical"
  elif echo "$correlations" | python3 -c "import json,sys; c=json.load(sys.stdin); sys.exit(0 if len(c)>0 else 1)" 2>/dev/null; then
    correlation_status="warning"
  fi

  # Overall = worst of all statuses + correlations
  local overall
  overall="$(_squad_worst_status "$bravo_status" "$charlie_status" "$delta_status" "$echo_status" "$foxtrot_status" "$golf_status" "$hotel_status" "$india_status" "$juliet_status" "$kilo_status" "$heal_status" "$correlation_status")"

  # Write report
  local report_file
  report_file="$(_squad_write_report "$overall" "$correlations" "$bravo_status" "$charlie_status" "$delta_status" "$echo_status" "$foxtrot_status" "$golf_status" "$hotel_status" "$india_status" "$juliet_status" "$kilo_status")"

  # Create correlation cards (unless dry-run)
  local correlation_count
  correlation_count="$(echo "$correlations" | python3 -c "import json,sys; print(len(json.load(sys.stdin)))" 2>/dev/null || echo "0")"

  if [[ $dry_run -eq 0 && "$correlation_count" -gt 0 ]]; then
    _squad_create_cards "$correlations"
  fi

  local mode="Scan"
  [[ $dry_run -eq 1 ]] && mode="DRY RUN"
  echo "[squad] ${mode} complete: bravo=${bravo_status} charlie=${charlie_status} delta=${delta_status} echo=${echo_status} foxtrot=${foxtrot_status} golf=${golf_status} hotel=${hotel_status} india=${india_status} juliet=${juliet_status} kilo=${kilo_status} heal=${heal_status} correlations=${correlation_count} overall=${overall}"
  if [[ -n "${report_file:-}" ]]; then
    echo "[squad] Report: ${report_file}"
  fi
}
