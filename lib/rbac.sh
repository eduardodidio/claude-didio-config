#!/usr/bin/env bash
# rbac.sh -- Role-Based Access Control library for didio framework.
#
# Source this file (do NOT execute directly):
#   source "$DIDIO_HOME/lib/rbac.sh"
#
# Scanners:
#   _rbac_scan_assignments    Report current user-role assignments
#   _rbac_scan_permissions    Analyze permission usage, flag overly permissive setups
#   _rbac_scan_violations     Check for actions by users without proper roles
#   _rbac_scan_hygiene        Check for stale users, missing role definitions
#
# Main entry:
#   rbac_scan_all [--dry-run]   Run all scanners, write report, create cards

# -- Resolve lib dir for didio_filelock --
_RBAC_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export PYTHONPATH="${_RBAC_LIB_DIR}${PYTHONPATH:+:$PYTHONPATH}"

_rbac_project_root() {
  if [[ -n "${DIDIO_PROJECT_ROOT:-}" ]]; then echo "$DIDIO_PROJECT_ROOT"
  elif [[ -n "${PROJECT_ROOT:-}" ]]; then echo "$PROJECT_ROOT"
  else echo "$PWD"; fi
}

_rbac_native_path() {
  if command -v cygpath &>/dev/null; then cygpath -m "$1"; else echo "$1"; fi
}

# Scanner result variables
_RBAC_ASSIGN_STATUS="ok";      _RBAC_ASSIGN_FINDINGS="[]"
_RBAC_PERMS_STATUS="ok";       _RBAC_PERMS_FINDINGS="[]"
_RBAC_VIOLATIONS_STATUS="ok";  _RBAC_VIOLATIONS_FINDINGS="[]"
_RBAC_HYGIENE_STATUS="ok";     _RBAC_HYGIENE_FINDINGS="[]"

_rbac_now_iso() { date -u +"%Y-%m-%dT%H:%M:%SZ"; }
_rbac_timestamp_id() { date -u +"%Y%m%d-%H%M%S"; }

_rbac_worst_status() {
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
# Default permission matrix
# ---------------------------------------------------------------------------
_RBAC_DEFAULT_ROLES='{"operator":{"permissions":["*"]},"developer":{"permissions":["pipeline.start","pipeline.pause","pipeline.resume","card.create","card.view","board.view","squad.scan","agent.spawn"]},"viewer":{"permissions":["card.view","board.view","squad.scan","report.view"]},"auditor":{"permissions":["audit.*","report.view","card.view","board.view"]}}'

# ---------------------------------------------------------------------------
# Core: rbac_check <user> <action>
# Returns 0=allowed, 1=denied. When enforce=false, always returns 0 but logs.
# ---------------------------------------------------------------------------
rbac_check() {
  local user="${1:?rbac_check requires <user>}"
  local action="${2:?rbac_check requires <action>}"
  local root; root="$(_rbac_project_root)"
  local config="$root/didio.config.json"
  local config_py; config_py="$(_rbac_native_path "$config")"

  local result
  result="$(python3 -c "
import json, sys, fnmatch

config_path = sys.argv[1]
user = sys.argv[2]
action = sys.argv[3]

defaults = json.loads(sys.argv[4])

try:
    with open(config_path, 'r') as f:
        cfg = json.load(f)
except Exception:
    cfg = {}

rbac = cfg.get('rbac', {})
enabled = rbac.get('enabled', False)
enforce = rbac.get('enforce', False)
default_role = rbac.get('default_role', 'operator')
roles = rbac.get('roles', defaults)
users = rbac.get('users', {})

# Get user's role
user_role = users.get(user, default_role)

# Get permissions for role
role_def = roles.get(user_role, {})
permissions = role_def.get('permissions', [])

# Check permission
allowed = False
for perm in permissions:
    if perm == '*':
        allowed = True
        break
    if fnmatch.fnmatch(action, perm):
        allowed = True
        break

# Output: enabled,enforce,allowed
print(f'{str(enabled).lower()},{str(enforce).lower()},{str(allowed).lower()}')
" "$config_py" "$user" "$action" "$_RBAC_DEFAULT_ROLES" 2>/dev/null || echo "false,false,true")"

  local enabled enforce allowed
  IFS=',' read -r enabled enforce allowed <<< "$result"

  # When RBAC is not enabled, always allow
  if [[ "$enabled" != "true" ]]; then
    return 0
  fi

  # When enforce=false, always return 0 but log the would-be result
  if [[ "$enforce" != "true" ]]; then
    if [[ "$allowed" != "true" ]]; then
      echo "[rbac] ADVISORY: $user would be denied $action (enforce=false)" >&2
    fi
    return 0
  fi

  # Enforce mode
  if [[ "$allowed" == "true" ]]; then
    return 0
  else
    echo "[rbac] DENIED: $user is not authorized for $action" >&2
    return 1
  fi
}

# ---------------------------------------------------------------------------
# Core: rbac_assign <user> <role>
# ---------------------------------------------------------------------------
rbac_assign() {
  local user="${1:?rbac_assign requires <user>}"
  local role="${2:?rbac_assign requires <role>}"
  local root; root="$(_rbac_project_root)"
  local config="$root/didio.config.json"
  local config_py; config_py="$(_rbac_native_path "$config")"

  python3 -c "
import json, sys

config_path = sys.argv[1]
user = sys.argv[2]
role = sys.argv[3]
defaults = json.loads(sys.argv[4])

try:
    with open(config_path, 'r') as f:
        cfg = json.load(f)
except Exception:
    cfg = {}

if 'rbac' not in cfg:
    cfg['rbac'] = {}
if 'users' not in cfg['rbac']:
    cfg['rbac']['users'] = {}

# Validate role exists
roles = cfg['rbac'].get('roles', defaults)
if role not in roles:
    avail = ', '.join(roles.keys())
    print(f'ERROR: unknown role \"{role}\". Available: {avail}', file=sys.stderr)
    sys.exit(1)

cfg['rbac']['users'][user] = role

with open(config_path, 'w') as f:
    json.dump(cfg, f, indent=2)
    f.write('\n')

print(f'[rbac] Assigned {user} -> {role}')
" "$config_py" "$user" "$role" "$_RBAC_DEFAULT_ROLES"
}

# ---------------------------------------------------------------------------
# Core: rbac_current_user
# ---------------------------------------------------------------------------
rbac_current_user() {
  if [[ -n "${DIDIO_USER:-}" ]]; then
    echo "$DIDIO_USER"
  elif command -v whoami &>/dev/null; then
    whoami
  else
    echo "operator"
  fi
}

# ---------------------------------------------------------------------------
# Core: rbac_list_roles
# ---------------------------------------------------------------------------
rbac_list_roles() {
  local root; root="$(_rbac_project_root)"
  local config="$root/didio.config.json"
  local config_py; config_py="$(_rbac_native_path "$config")"

  python3 -c "
import json, sys

config_path = sys.argv[1]
defaults = json.loads(sys.argv[-1])

try:
    with open(config_path, 'r') as f:
        cfg = json.load(f)
except Exception:
    cfg = {}

roles = cfg.get('rbac', {}).get('roles', defaults)

print('Available roles:')
for name, defn in roles.items():
    perms = defn.get('permissions', [])
    plist = ', '.join(perms)
    print(f'  {name:12s} {plist}')
" "$config_py" "$_RBAC_DEFAULT_ROLES"
}

# ---------------------------------------------------------------------------
# Core: rbac_list_users
# ---------------------------------------------------------------------------
rbac_list_users() {
  local root; root="$(_rbac_project_root)"
  local config="$root/didio.config.json"
  local config_py; config_py="$(_rbac_native_path "$config")"

  python3 -c "
import json, sys

config_path = sys.argv[1]

try:
    with open(config_path, 'r') as f:
        cfg = json.load(f)
except Exception:
    cfg = {}

rbac = cfg.get('rbac', {})
users = rbac.get('users', {})
default_role = rbac.get('default_role', 'operator')

if not users:
    print('No explicit user-role assignments.')
    print(f'Default role: {default_role}')
else:
    print('User-role assignments:')
    for user, role in sorted(users.items()):
        print(f'  {user:20s} -> {role}')
    print(f'Default role (others): {default_role}')
" "$config_py"
}

# ---------------------------------------------------------------------------
# Scanner: Assignments
# ---------------------------------------------------------------------------
_rbac_scan_assignments() {
  local root; root="$(_rbac_project_root)"
  local config="$root/didio.config.json"
  local config_py; config_py="$(_rbac_native_path "$config")"

  local result
  result="$(python3 -c "
import json, sys

config_path = sys.argv[1]
defaults = json.loads(sys.argv[-1])

try:
    with open(config_path, 'r') as f:
        cfg = json.load(f)
except Exception:
    cfg = {}

rbac = cfg.get('rbac', {})
enabled = rbac.get('enabled', False)
enforce = rbac.get('enforce', False)
default_role = rbac.get('default_role', 'operator')
roles = rbac.get('roles', defaults)
users = rbac.get('users', {})

findings = []

# Report state
findings.append({
    'type': 'rbac_state',
    'detail': f'RBAC enabled={enabled}, enforce={enforce}, default_role={default_role}',
    'severity': 'info',
    'enabled': enabled,
    'enforce': enforce,
    'default_role': default_role,
    'user_count': len(users),
    'role_count': len(roles)
})

if users:
    # Check for users assigned to non-existent roles
    for user, role in users.items():
        if role not in roles:
            findings.append({
                'type': 'invalid_role_assignment',
                'detail': f'User \"{user}\" assigned to non-existent role \"{role}\"',
                'severity': 'warning',
                'user': user,
                'role': role
            })

    # Check for duplicate assignments (same user multiple times - shouldn't happen with dict)
    findings.append({
        'type': 'assignment_summary',
        'detail': f'{len(users)} user(s) with explicit role assignments across {len(set(users.values()))} distinct role(s)',
        'severity': 'info',
        'users': dict(users)
    })
else:
    findings.append({
        'type': 'no_assignments',
        'detail': 'No explicit user-role assignments. All users get default role.',
        'severity': 'info'
    })

worst = 'ok'
for f in findings:
    if f.get('severity') == 'critical': worst = 'critical'; break
    elif f.get('severity') == 'warning': worst = 'warning'
print(json.dumps({'status': worst, 'findings': findings}))
" "$config_py" "$_RBAC_DEFAULT_ROLES" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _RBAC_ASSIGN_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _RBAC_ASSIGN_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Scanner: Permissions
# ---------------------------------------------------------------------------
_rbac_scan_permissions() {
  local root; root="$(_rbac_project_root)"
  local config="$root/didio.config.json"
  local config_py; config_py="$(_rbac_native_path "$config")"

  local result
  result="$(python3 -c "
import json, sys

config_path = sys.argv[1]
defaults = json.loads(sys.argv[-1])

try:
    with open(config_path, 'r') as f:
        cfg = json.load(f)
except Exception:
    cfg = {}

rbac = cfg.get('rbac', {})
roles = rbac.get('roles', defaults)
users = rbac.get('users', {})
default_role = rbac.get('default_role', 'operator')

findings = []

# Flag: everyone is operator (overly permissive)
all_operator = True
if users:
    for user, role in users.items():
        if role != 'operator':
            all_operator = False
            break
else:
    # No explicit assignments; everyone gets default role
    all_operator = (default_role == 'operator')

if all_operator:
    findings.append({
        'type': 'overly_permissive',
        'detail': 'All users have operator (full) permissions. Consider assigning restrictive roles.',
        'severity': 'warning'
    })

# Check for defined actions that have no authorized users
known_actions = ['pipeline.start','pipeline.pause','pipeline.resume','card.create','card.view',
                 'board.view','squad.scan','agent.spawn','report.view','audit.scan','audit.report']

# Build set of roles actually in use
used_roles = set(users.values()) if users else set()
used_roles.add(default_role)

# Check which actions are covered
import fnmatch
uncovered = []
for action in known_actions:
    covered = False
    for role_name in used_roles:
        role_def = roles.get(role_name, {})
        for perm in role_def.get('permissions', []):
            if perm == '*' or fnmatch.fnmatch(action, perm):
                covered = True
                break
        if covered:
            break
    if not covered:
        uncovered.append(action)

if uncovered:
    findings.append({
        'type': 'uncovered_actions',
        'detail': '{} action(s) have no authorized users: {}'.format(len(uncovered), ', '.join(uncovered)),
        'severity': 'warning',
        'actions': uncovered
    })

# Permission matrix summary
all_perms = set()
for role_def in roles.values():
    all_perms.update(role_def.get('permissions', []))

findings.append({
    'type': 'permission_summary',
    'detail': f'{len(roles)} roles defined with {len(all_perms)} unique permission(s)',
    'severity': 'info',
    'role_count': len(roles),
    'permission_count': len(all_perms)
})

worst = 'ok'
for f in findings:
    if f.get('severity') == 'critical': worst = 'critical'; break
    elif f.get('severity') == 'warning': worst = 'warning'
print(json.dumps({'status': worst, 'findings': findings}))
" "$config_py" "$_RBAC_DEFAULT_ROLES" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _RBAC_PERMS_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _RBAC_PERMS_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Scanner: Violations
# ---------------------------------------------------------------------------
_rbac_scan_violations() {
  local root; root="$(_rbac_project_root)"
  local config="$root/didio.config.json"
  local config_py; config_py="$(_rbac_native_path "$config")"
  local trail_file="$root/logs/audit/audit-trail.jsonl"
  local trail_py; trail_py="$(_rbac_native_path "$trail_file")"

  local result
  result="$(python3 -c "
import json, sys, os, fnmatch

config_path = sys.argv[1]
trail_path = sys.argv[2]
defaults = json.loads(sys.argv[-1])

try:
    with open(config_path, 'r') as f:
        cfg = json.load(f)
except Exception:
    cfg = {}

rbac = cfg.get('rbac', {})
roles = rbac.get('roles', defaults)
users = rbac.get('users', {})
default_role = rbac.get('default_role', 'operator')

findings = []

if not os.path.isfile(trail_path):
    findings.append({
        'type': 'no_audit_trail',
        'detail': 'No audit trail found. Cannot check for violations.',
        'severity': 'info'
    })
    print(json.dumps({'status': 'ok', 'findings': findings}))
    sys.exit(0)

violations = []
total_checked = 0
try:
    with open(trail_path, 'r') as f:
        for line in f:
            line = line.strip()
            if not line:
                continue
            try:
                entry = json.loads(line)
            except Exception:
                continue

            actor = entry.get('actor', '')
            action = entry.get('action', '')
            if not actor or not action:
                continue

            total_checked += 1

            # Determine actor's role
            actor_role = users.get(actor, default_role)
            role_def = roles.get(actor_role, {})
            permissions = role_def.get('permissions', [])

            allowed = False
            for perm in permissions:
                if perm == '*' or fnmatch.fnmatch(action, perm):
                    allowed = True
                    break

            if not allowed:
                violations.append({
                    'type': 'rbac_violation',
                    'detail': f'Actor \"{actor}\" (role={actor_role}) performed \"{action}\" without permission',
                    'severity': 'warning',
                    'actor': actor,
                    'action': action,
                    'role': actor_role,
                    'timestamp': entry.get('timestamp', '')
                })
except Exception as e:
    findings.append({
        'type': 'trail_read_error',
        'detail': f'Error reading audit trail: {e}',
        'severity': 'warning'
    })

if violations:
    findings.append({
        'type': 'violations_summary',
        'detail': f'{len(violations)} violation(s) found in {total_checked} audit entries',
        'severity': 'warning',
        'count': len(violations)
    })
    findings.extend(violations[:20])  # Cap at 20 to avoid huge output
else:
    findings.append({
        'type': 'no_violations',
        'detail': f'No violations found in {total_checked} audit entries',
        'severity': 'info',
        'checked': total_checked
    })

worst = 'ok'
for f in findings:
    if f.get('severity') == 'critical': worst = 'critical'; break
    elif f.get('severity') == 'warning': worst = 'warning'
print(json.dumps({'status': worst, 'findings': findings}))
" "$config_py" "$trail_py" "$_RBAC_DEFAULT_ROLES" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _RBAC_VIOLATIONS_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _RBAC_VIOLATIONS_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Scanner: Hygiene
# ---------------------------------------------------------------------------
_rbac_scan_hygiene() {
  local root; root="$(_rbac_project_root)"
  local config="$root/didio.config.json"
  local config_py; config_py="$(_rbac_native_path "$config")"
  local trail_file="$root/logs/audit/audit-trail.jsonl"
  local trail_py; trail_py="$(_rbac_native_path "$trail_file")"

  local result
  result="$(python3 -c "
import json, sys, os

config_path = sys.argv[1]
trail_path = sys.argv[2]
defaults = json.loads(sys.argv[-1])

try:
    with open(config_path, 'r') as f:
        cfg = json.load(f)
except Exception:
    cfg = {}

rbac = cfg.get('rbac', {})
roles = rbac.get('roles', defaults)
users = rbac.get('users', {})

findings = []

# Check for missing role definitions referenced by users
for user, role in users.items():
    if role not in roles:
        findings.append({
            'type': 'missing_role_definition',
            'detail': f'User \"{user}\" references role \"{role}\" which is not defined',
            'severity': 'warning',
            'user': user,
            'role': role
        })

# Check for stale users (assigned but never seen in audit trail)
seen_actors = set()
if os.path.isfile(trail_path):
    try:
        with open(trail_path, 'r') as f:
            for line in f:
                line = line.strip()
                if not line:
                    continue
                try:
                    entry = json.loads(line)
                    actor = entry.get('actor', '')
                    if actor:
                        seen_actors.add(actor)
                except Exception:
                    continue
    except Exception:
        pass

stale_users = []
for user in users:
    if user not in seen_actors and seen_actors:
        stale_users.append(user)

if stale_users:
    findings.append({
        'type': 'stale_users',
        'detail': '{} user(s) assigned roles but never seen in audit trail: {}'.format(len(stale_users), ', '.join(stale_users)),
        'severity': 'info',
        'users': stale_users
    })

# Check for empty roles (no permissions)
empty_roles = [name for name, defn in roles.items() if not defn.get('permissions')]
if empty_roles:
    findings.append({
        'type': 'empty_roles',
        'detail': '{} role(s) have no permissions: {}'.format(len(empty_roles), ', '.join(empty_roles)),
        'severity': 'warning',
        'roles': empty_roles
    })

if not findings:
    findings.append({
        'type': 'hygiene_ok',
        'detail': 'RBAC configuration hygiene check passed',
        'severity': 'info'
    })

worst = 'ok'
for f in findings:
    if f.get('severity') == 'critical': worst = 'critical'; break
    elif f.get('severity') == 'warning': worst = 'warning'
print(json.dumps({'status': worst, 'findings': findings}))
" "$config_py" "$trail_py" "$_RBAC_DEFAULT_ROLES" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _RBAC_HYGIENE_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _RBAC_HYGIENE_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Report writer
# ---------------------------------------------------------------------------
_rbac_write_report() {
  local root; root="$(_rbac_project_root)"
  local report_dir="$root/logs/agents"
  local report_dir_py; report_dir_py="$(_rbac_native_path "$report_dir")"
  local ts; ts="$(_rbac_timestamp_id)"
  local report_file="$report_dir/rbac-report-${ts}.json"
  local report_file_py; report_file_py="$(_rbac_native_path "$report_file")"
  local overall="$1"

  mkdir -p "$report_dir"

  python3 -c "
import json, sys, glob, os
from datetime import datetime, timezone

report_file = sys.argv[1]; report_dir = sys.argv[2]; overall = sys.argv[3]
assign_s = sys.argv[4]; assign_f = sys.argv[5]
perms_s = sys.argv[6]; perms_f = sys.argv[7]
violations_s = sys.argv[8]; violations_f = sys.argv[9]
hygiene_s = sys.argv[10]; hygiene_f = sys.argv[11]

now = datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')
all_f = json.loads(assign_f) + json.loads(perms_f) + json.loads(violations_f) + json.loads(hygiene_f)

report = {
    'agent': 'rbac',
    'report_id': 'RBAC-' + os.path.basename(report_file).replace('rbac-report-','').replace('.json',''),
    'timestamp': now,
    'scanners': {
        'assignments': {'status': assign_s, 'findings': json.loads(assign_f)},
        'permissions': {'status': perms_s, 'findings': json.loads(perms_f)},
        'violations': {'status': violations_s, 'findings': json.loads(violations_f)},
        'hygiene': {'status': hygiene_s, 'findings': json.loads(hygiene_f)}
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

reports = sorted(glob.glob(os.path.join(report_dir, 'rbac-report-*.json')))
while len(reports) > 50: os.remove(reports.pop(0))

print(report_file)
" "$report_file_py" "$report_dir_py" "$overall" \
  "$_RBAC_ASSIGN_STATUS" "$_RBAC_ASSIGN_FINDINGS" \
  "$_RBAC_PERMS_STATUS" "$_RBAC_PERMS_FINDINGS" \
  "$_RBAC_VIOLATIONS_STATUS" "$_RBAC_VIOLATIONS_FINDINGS" \
  "$_RBAC_HYGIENE_STATUS" "$_RBAC_HYGIENE_FINDINGS"
}

# ---------------------------------------------------------------------------
# Card creator (dedup by title)
# ---------------------------------------------------------------------------
_rbac_create_cards() {
  local root; root="$(_rbac_project_root)"
  local cards_dir="$root/logs/warroom/cards"
  local cards_dir_py; cards_dir_py="$(_rbac_native_path "$cards_dir")"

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
    title = f'[RBAC] {ft.replace(\"_\",\" \").title()}'
    if title in existing_titles: continue
    worst_sev = 'critical' if any(f.get('severity')=='critical' for f in findings) else 'warning'
    priority = 'high' if worst_sev == 'critical' else 'medium'
    lines = [f'RBAC scanner detected {len(findings)} finding(s):','']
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
        'tags': ['rbac','security',ft], 'source_agent': 'rbac-scanner',
        'source_feature': None
    }
    atomic_write_json(filepath, card)
    created.append(card_id)

if created: print(f'[rbac] Created {len(created)} War Room card(s): {\" \".join(created)}')
else: print('[rbac] No new cards created')
" "$cards_dir_py" \
  "$_RBAC_ASSIGN_FINDINGS" "$_RBAC_PERMS_FINDINGS" \
  "$_RBAC_VIOLATIONS_FINDINGS" "$_RBAC_HYGIENE_FINDINGS"
}

# ---------------------------------------------------------------------------
# Human-readable reports
# ---------------------------------------------------------------------------
rbac_generate_matrix_report() {
  local root; root="$(_rbac_project_root)"
  local config="$root/didio.config.json"
  local config_py; config_py="$(_rbac_native_path "$config")"

  python3 -c "
import json, sys

config_path = sys.argv[1]
defaults = json.loads(sys.argv[-1])

try:
    with open(config_path, 'r') as f:
        cfg = json.load(f)
except Exception:
    cfg = {}

roles = cfg.get('rbac', {}).get('roles', defaults)

print('=' * 70)
print('  RBAC PERMISSION MATRIX')
print('=' * 70)
print()

for name, defn in roles.items():
    perms = defn.get('permissions', [])
    print(f'  {name.upper()}')
    for p in perms:
        print(f'    - {p}')
    print()

print('=' * 70)
" "$config_py" "$_RBAC_DEFAULT_ROLES"
}

rbac_generate_assignments_report() {
  local root; root="$(_rbac_project_root)"
  local config="$root/didio.config.json"
  local config_py; config_py="$(_rbac_native_path "$config")"

  python3 -c "
import json, sys

config_path = sys.argv[1]

try:
    with open(config_path, 'r') as f:
        cfg = json.load(f)
except Exception:
    cfg = {}

rbac = cfg.get('rbac', {})
users = rbac.get('users', {})
default_role = rbac.get('default_role', 'operator')
enabled = rbac.get('enabled', False)
enforce = rbac.get('enforce', False)

print('=' * 70)
print('  RBAC ASSIGNMENTS REPORT')
print('=' * 70)
print()
print(f'  Enabled:      {enabled}')
print(f'  Enforce:      {enforce}')
print(f'  Default role: {default_role}')
print()

if users:
    print(f'  Explicit assignments ({len(users)}):')
    for user, role in sorted(users.items()):
        print(f'    {user:20s} -> {role}')
else:
    print('  No explicit user-role assignments.')
    print('  All users receive the default role.')

print()
print('=' * 70)
" "$config_py"
}

# ---------------------------------------------------------------------------
# Main entry point
# ---------------------------------------------------------------------------
rbac_scan_all() {
  local dry_run=0
  [[ "${1:-}" == "--dry-run" || "${1:-}" == "1" ]] && dry_run=1

  _rbac_scan_assignments
  _rbac_scan_permissions
  _rbac_scan_violations
  _rbac_scan_hygiene

  local overall
  overall="$(_rbac_worst_status "$_RBAC_ASSIGN_STATUS" "$_RBAC_PERMS_STATUS" "$_RBAC_VIOLATIONS_STATUS" "$_RBAC_HYGIENE_STATUS")"

  local report_file
  report_file="$(_rbac_write_report "$overall")"

  if [[ $dry_run -eq 0 ]]; then
    _rbac_create_cards
  fi

  local mode="Scan"
  [[ $dry_run -eq 1 ]] && mode="DRY RUN"
  echo "[rbac] ${mode} complete: assignments=${_RBAC_ASSIGN_STATUS} permissions=${_RBAC_PERMS_STATUS} violations=${_RBAC_VIOLATIONS_STATUS} hygiene=${_RBAC_HYGIENE_STATUS} overall=${overall}"
  if [[ -n "${report_file:-}" ]]; then
    echo "[rbac] Report: ${report_file}"
  fi
}
