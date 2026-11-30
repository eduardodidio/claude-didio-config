#!/usr/bin/env bash
# hotel-security.sh -- Black Hawk Hotel advanced security scanner library.
#
# Source this file (do NOT execute directly):
#   source "$DIDIO_HOME/lib/hotel-security.sh"
#
# Scanners:
#   _hotel_scan_owasp          OWASP Top 10 vulnerability patterns
#   _hotel_scan_dependencies   Dependency vulnerability analysis
#   _hotel_scan_posture        Security posture scoring (Delta + Hotel)
#   _hotel_scan_remediation    Remediation recommendations for findings
#
# Main entry:
#   hotel_scan_all [--dry-run]   Run all scanners, write report, create cards

# -- Resolve lib dir for didio_filelock --
_HOTEL_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export PYTHONPATH="${_HOTEL_LIB_DIR}${PYTHONPATH:+:$PYTHONPATH}"

_hotel_project_root() {
  if [[ -n "${DIDIO_PROJECT_ROOT:-}" ]]; then echo "$DIDIO_PROJECT_ROOT"
  elif [[ -n "${PROJECT_ROOT:-}" ]]; then echo "$PROJECT_ROOT"
  else echo "$PWD"; fi
}

_hotel_native_path() {
  if command -v cygpath &>/dev/null; then cygpath -m "$1"; else echo "$1"; fi
}

# Scanner result variables
_HOTEL_OWASP_STATUS="ok";         _HOTEL_OWASP_FINDINGS="[]"
_HOTEL_DEPS_STATUS="ok";          _HOTEL_DEPS_FINDINGS="[]"
_HOTEL_POSTURE_STATUS="ok";       _HOTEL_POSTURE_FINDINGS="[]"
_HOTEL_REMEDIATION_STATUS="ok";   _HOTEL_REMEDIATION_FINDINGS="[]"

_hotel_now_iso() { date -u +"%Y-%m-%dT%H:%M:%SZ"; }
_hotel_timestamp_id() { date -u +"%Y%m%d-%H%M%S"; }

_hotel_worst_status() {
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
# Scanner: OWASP Top 10 Vulnerability Patterns
# ---------------------------------------------------------------------------
_hotel_scan_owasp() {
  local root; root="$(_hotel_project_root)"
  local root_py; root_py="$(_hotel_native_path "$root")"

  local result
  result="$(python3 -c "
import json, glob, sys, os, re

root = sys.argv[1]
findings = []

# File patterns to scan
patterns = []
for ext in ['lib/*.sh', 'bin/*', '*.py', '*.js', '*.ts']:
    patterns.extend(glob.glob(os.path.join(root, ext)))
    patterns.extend(glob.glob(os.path.join(root, '**', ext), recursive=True))

# Deduplicate
seen = set()
files_to_scan = []
for f in patterns:
    rp = os.path.realpath(f)
    if rp not in seen and os.path.isfile(rp):
        seen.add(rp)
        files_to_scan.append(rp)

# OWASP pattern definitions
owasp_patterns = {
    'A1-Injection': [
        (r'eval\s*\(', 'eval() call -- potential code injection'),
        (r'exec\s*\(', 'exec() call -- potential code injection'),
        (r'os\.system\s*\(', 'os.system() call -- potential command injection'),
        (r'subprocess\.call\s*\(.*shell\s*=\s*True', 'subprocess with shell=True -- command injection risk'),
        (r'innerHTML\s*=', 'innerHTML assignment -- potential XSS injection'),
        (r'document\.write\s*\(', 'document.write() -- potential injection'),
        (r'(?:SELECT|INSERT|UPDATE|DELETE).*\+\s*[\"\\']?\s*\+', 'String concatenation in SQL -- SQL injection risk'),
    ],
    'A2-Broken-Auth': [
        (r'password\s*=\s*[\"\\'][^\"\\']+[\"\\']', 'Hardcoded password in auth context'),
        (r'(?:auth|login|authenticate)\s*=\s*(?:false|False|0)', 'Auth explicitly disabled'),
    ],
    'A3-Sensitive-Data': [
        (r'http://(?!localhost|127\.0\.0\.1|0\.0\.0\.0)', 'HTTP URL in code -- unencrypted data transfer'),
    ],
    'A5-Broken-Access-Control': [
        (r'\.\./\.\./\.\./','Path traversal pattern (triple ../)'),
        (r'path\.join\s*\(.*\.\.\s*[\),]', 'Path join with .. -- potential directory traversal'),
    ],
    'A6-Security-Misconfig': [
        (r'debug\s*[:=]\s*(?:true|True|1)', 'Debug mode enabled -- security misconfiguration'),
        (r'(?:admin|root)\s*[:=]\s*[\"\\'](?:admin|root|password|123)', 'Default credentials detected'),
    ],
    'A7-XSS': [
        (r'dangerouslySetInnerHTML', 'dangerouslySetInnerHTML -- XSS risk in React'),
    ],
    'A9-Known-Vulnerable': [
        (r'(?:hashlib\.)?md5\s*\(', 'MD5 used for hashing -- cryptographically broken'),
        (r'(?:hashlib\.)?sha1\s*\(', 'SHA1 used for hashing -- cryptographically weak'),
    ],
    'A10-Insufficient-Logging': [
        (r'except\s*:\s*\n\s*pass', 'Bare except with pass -- swallowing errors silently'),
        (r'catch\s*\([^)]*\)\s*\{\s*\}', 'Empty catch block -- swallowing errors silently'),
    ],
}

counts = {}
for filepath in files_to_scan:
    try:
        with open(filepath, 'r', errors='replace') as f:
            lines = f.readlines()
    except Exception:
        continue

    relpath = os.path.relpath(filepath, root)
    for lineno, line in enumerate(lines, 1):
        for category, rules in owasp_patterns.items():
            for pattern, description in rules:
                if re.search(pattern, line):
                    counts.setdefault(category, 0)
                    counts[category] += 1
                    findings.append({
                        'type': 'owasp_finding',
                        'category': category,
                        'detail': f'{category}: {description}',
                        'file': relpath,
                        'line': lineno,
                        'severity': 'warning' if category in ('A1-Injection', 'A7-XSS') else 'info'
                    })

# Summary finding
if counts:
    summary_parts = [f'{cat}: {cnt}' for cat, cnt in sorted(counts.items())]
    total = sum(counts.values())
    sev = 'warning' if any(c in counts for c in ('A1-Injection', 'A7-XSS')) else 'info'
    findings.insert(0, {
        'type': 'owasp_summary',
        'detail': f'OWASP scan: {total} finding(s) across {len(counts)} categories: {', '.join(summary_parts)}',
        'severity': sev,
        'counts': counts
    })

worst = 'ok'
for f in findings:
    if f.get('severity') == 'critical': worst = 'critical'; break
    elif f.get('severity') == 'warning': worst = 'warning'
print(json.dumps({'status': worst, 'findings': findings}))
" "$root_py" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _HOTEL_OWASP_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _HOTEL_OWASP_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Scanner: Dependency Vulnerabilities
# ---------------------------------------------------------------------------
_hotel_scan_dependencies() {
  local root; root="$(_hotel_project_root)"
  local root_py; root_py="$(_hotel_native_path "$root")"

  local result
  result="$(python3 -c "
import json, sys, os, re

root = sys.argv[1]
findings = []

# Known vulnerable package name patterns
known_vulnerable = {
    'event-stream': 'CVE-2018-16396 -- malicious dependency injection',
    'ua-parser-js': 'CVE-2021-27292 -- supply chain attack',
    'colors': 'CVE-2022-1537 -- sabotaged by maintainer',
    'faker': 'CVE-2022-0235 -- sabotaged by maintainer',
    'node-ipc': 'CVE-2022-23812 -- protestware with destructive payload',
    'left-pad': 'Historical unpublish incident -- dependency risk',
    'flatmap-stream': 'CVE-2018-16396 -- Bitcoin wallet stealer',
    'lodash': 'CVE-2021-23337 -- prototype pollution (versions < 4.17.21)',
}

pkg_files_scanned = 0

# --- package.json ---
pkg_json = os.path.join(root, 'package.json')
if os.path.isfile(pkg_json):
    pkg_files_scanned += 1
    try:
        with open(pkg_json, 'r') as f:
            data = json.load(f)
        all_deps = {}
        all_deps.update(data.get('dependencies', {}))
        all_deps.update(data.get('devDependencies', {}))

        for name, version in all_deps.items():
            # Check known vulnerable
            for vuln_name, vuln_desc in known_vulnerable.items():
                if name == vuln_name:
                    findings.append({
                        'type': 'known_vulnerable_package',
                        'detail': f'Known vulnerable package: {name} -- {vuln_desc}',
                        'file': 'package.json',
                        'package': name,
                        'version': version,
                        'severity': 'warning'
                    })

        # Check if lock file exists
        lock_file = os.path.join(root, 'package-lock.json')
        if not os.path.isfile(lock_file):
            yarn_lock = os.path.join(root, 'yarn.lock')
            if not os.path.isfile(yarn_lock):
                findings.append({
                    'type': 'missing_lockfile',
                    'detail': 'No package-lock.json or yarn.lock found -- dependencies not pinned',
                    'file': 'package.json',
                    'severity': 'warning'
                })
    except Exception as e:
        findings.append({
            'type': 'parse_error',
            'detail': f'Failed to parse package.json: {str(e)}',
            'file': 'package.json',
            'severity': 'info'
        })

# --- requirements.txt ---
req_txt = os.path.join(root, 'requirements.txt')
if os.path.isfile(req_txt):
    pkg_files_scanned += 1
    try:
        with open(req_txt, 'r') as f:
            for lineno, line in enumerate(f, 1):
                line = line.strip()
                if not line or line.startswith('#'):
                    continue
                # Check unpinned (no == or >=)
                if '==' not in line and '>=' not in line and '<=' not in line:
                    name = re.split(r'[<>=!]', line)[0].strip()
                    if name:
                        findings.append({
                            'type': 'unpinned_dependency',
                            'detail': f'Unpinned dependency: {name} in requirements.txt line {lineno}',
                            'file': 'requirements.txt',
                            'line': lineno,
                            'package': name,
                            'severity': 'info'
                        })
    except Exception:
        pass

# --- Cargo.toml ---
cargo_toml = os.path.join(root, 'Cargo.toml')
if os.path.isfile(cargo_toml):
    pkg_files_scanned += 1
    try:
        with open(cargo_toml, 'r') as f:
            content = f.read()
        # Check for Cargo.lock
        cargo_lock = os.path.join(root, 'Cargo.lock')
        if not os.path.isfile(cargo_lock):
            findings.append({
                'type': 'missing_lockfile',
                'detail': 'No Cargo.lock found -- dependencies not pinned',
                'file': 'Cargo.toml',
                'severity': 'warning'
            })
    except Exception:
        pass

# Summary
if pkg_files_scanned == 0:
    findings.append({
        'type': 'no_package_files',
        'detail': 'No package manifest files found (package.json, requirements.txt, Cargo.toml)',
        'severity': 'info'
    })

vuln_count = sum(1 for f in findings if f.get('type') == 'known_vulnerable_package')
lock_count = sum(1 for f in findings if f.get('type') == 'missing_lockfile')
unpin_count = sum(1 for f in findings if f.get('type') == 'unpinned_dependency')

if findings:
    findings.insert(0, {
        'type': 'deps_summary',
        'detail': f'Dependency scan: {pkg_files_scanned} manifest(s) scanned, {vuln_count} known vulnerable, {lock_count} missing lockfile(s), {unpin_count} unpinned',
        'severity': 'warning' if vuln_count > 0 or lock_count > 0 else 'info',
        'metrics': {
            'files_scanned': pkg_files_scanned,
            'known_vulnerable': vuln_count,
            'missing_lockfiles': lock_count,
            'unpinned': unpin_count
        }
    })

worst = 'ok'
for f in findings:
    if f.get('severity') == 'critical': worst = 'critical'; break
    elif f.get('severity') == 'warning': worst = 'warning'
print(json.dumps({'status': worst, 'findings': findings}))
" "$root_py" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _HOTEL_DEPS_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _HOTEL_DEPS_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Scanner: Security Posture
# ---------------------------------------------------------------------------
_hotel_scan_posture() {
  local root; root="$(_hotel_project_root)"
  local root_py; root_py="$(_hotel_native_path "$root")"
  local agents_dir="$root/logs/agents"
  local agents_dir_py; agents_dir_py="$(_hotel_native_path "$agents_dir")"

  # Read posture weights from config
  local config_file="$root/didio.config.json"
  local config_py; config_py="$(_hotel_native_path "$config_file")"

  local result
  result="$(python3 -c "
import json, glob, sys, os

root = sys.argv[1]
agents_dir = sys.argv[2]
config_file = sys.argv[3]
owasp_findings = json.loads(sys.argv[4])
deps_findings = json.loads(sys.argv[5])

# Read weights from config
weights = {'secrets': 30, 'shell': 20, 'owasp': 30, 'deps': 20}
try:
    with open(config_file, 'r') as f:
        cfg = json.load(f)
    w = cfg.get('meta_agents', {}).get('blackhawk_hotel', {}).get('posture_weights', {})
    if w:
        weights.update(w)
except Exception:
    pass

# Read latest Delta report
delta_secrets_count = 0
delta_shell_count = 0
delta_reports = sorted(glob.glob(os.path.join(agents_dir, 'delta-report-*.json')))
if delta_reports:
    try:
        with open(delta_reports[-1], 'r') as f:
            delta = json.load(f)
        scanners = delta.get('scanners', {})
        secrets_f = scanners.get('secrets', {}).get('findings', [])
        shell_f = scanners.get('shell', {}).get('findings', [])
        delta_secrets_count = sum(1 for x in secrets_f if x.get('severity') in ('warning', 'critical'))
        delta_shell_count = sum(1 for x in shell_f if x.get('severity') in ('warning', 'critical'))
    except Exception:
        pass

# Count Hotel findings
owasp_count = sum(1 for f in owasp_findings if f.get('type') == 'owasp_finding' and f.get('severity') in ('warning', 'critical'))
deps_vuln_count = sum(1 for f in deps_findings if f.get('type') in ('known_vulnerable_package', 'missing_lockfile') and f.get('severity') in ('warning', 'critical'))

# Compute per-category scores (100 = clean, deduct points per finding)
def category_score(count, max_deduct_per=15):
    return max(0, 100 - count * max_deduct_per)

secrets_score = category_score(delta_secrets_count, 20)
shell_score = category_score(delta_shell_count, 15)
owasp_score = category_score(owasp_count, 10)
deps_score = category_score(deps_vuln_count, 15)

# Weighted aggregate
total_weight = sum(weights.values())
if total_weight == 0:
    total_weight = 100

posture_score = round(
    (secrets_score * weights['secrets'] +
     shell_score * weights['shell'] +
     owasp_score * weights['owasp'] +
     deps_score * weights['deps']) / total_weight
)
posture_score = max(0, min(100, posture_score))

# Determine severity
if posture_score >= 80:
    sev = 'info'
elif posture_score >= 50:
    sev = 'warning'
else:
    sev = 'critical'

findings = [{
    'type': 'posture_score',
    'detail': f'Security posture score: {posture_score}/100 (secrets={secrets_score}, shell={shell_score}, owasp={owasp_score}, deps={deps_score})',
    'severity': sev,
    'score': posture_score,
    'breakdown': {
        'secrets': {'score': secrets_score, 'findings': delta_secrets_count, 'weight': weights['secrets']},
        'shell': {'score': shell_score, 'findings': delta_shell_count, 'weight': weights['shell']},
        'owasp': {'score': owasp_score, 'findings': owasp_count, 'weight': weights['owasp']},
        'deps': {'score': deps_score, 'findings': deps_vuln_count, 'weight': weights['deps']}
    }
}]

# Compare with previous Hotel report
prev_reports = sorted(glob.glob(os.path.join(agents_dir, 'hotel-report-*.json')))
if prev_reports:
    try:
        with open(prev_reports[-1], 'r') as f:
            prev = json.load(f)
        prev_posture = prev.get('scanners', {}).get('posture', {}).get('findings', [])
        for pf in prev_posture:
            if pf.get('type') == 'posture_score':
                prev_score = pf.get('score', 0)
                delta_val = posture_score - prev_score
                trend = 'improving' if delta_val > 0 else ('degrading' if delta_val < 0 else 'stable')
                findings.append({
                    'type': 'posture_trend',
                    'detail': f'Posture trend: {trend} ({delta_val:+d} from previous {prev_score}/100)',
                    'severity': 'warning' if trend == 'degrading' else 'info',
                    'previous_score': prev_score,
                    'delta': delta_val,
                    'trend': trend
                })
                break
    except Exception:
        pass

worst = 'ok'
for f in findings:
    if f.get('severity') == 'critical': worst = 'critical'; break
    elif f.get('severity') == 'warning': worst = 'warning'
print(json.dumps({'status': worst, 'findings': findings}))
" "$root_py" "$agents_dir_py" "$config_py" "$_HOTEL_OWASP_FINDINGS" "$_HOTEL_DEPS_FINDINGS" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _HOTEL_POSTURE_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _HOTEL_POSTURE_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Scanner: Remediation Engine
# ---------------------------------------------------------------------------
_hotel_scan_remediation() {
  local root; root="$(_hotel_project_root)"
  local root_py; root_py="$(_hotel_native_path "$root")"

  local result
  result="$(python3 -c "
import json, sys

owasp_findings = json.loads(sys.argv[1])
deps_findings = json.loads(sys.argv[2])

findings = []

# Remediation templates per OWASP category
remediation_templates = {
    'A1-Injection': {
        'recommendation': 'Use parameterized queries, avoid eval/exec, sanitize all user inputs',
        'example': 'Replace eval(user_input) with ast.literal_eval(user_input) or a safe parser',
        'priority': 'immediate'
    },
    'A2-Broken-Auth': {
        'recommendation': 'Remove hardcoded credentials, use environment variables or secrets manager',
        'example': 'Replace password=\"secret\" with password=os.environ[\"DB_PASSWORD\"]',
        'priority': 'immediate'
    },
    'A3-Sensitive-Data': {
        'recommendation': 'Use HTTPS for all production URLs, encrypt sensitive data at rest',
        'example': 'Replace http://api.example.com with https://api.example.com',
        'priority': 'short-term'
    },
    'A5-Broken-Access-Control': {
        'recommendation': 'Validate and sanitize file paths, use allowlists for path resolution',
        'example': 'Use os.path.realpath() and verify path is within allowed directory',
        'priority': 'immediate'
    },
    'A6-Security-Misconfig': {
        'recommendation': 'Disable debug mode in production, remove default credentials',
        'example': 'Set DEBUG=false in production config, use unique credentials per environment',
        'priority': 'short-term'
    },
    'A7-XSS': {
        'recommendation': 'Use textContent instead of innerHTML, escape all dynamic content',
        'example': 'Replace element.innerHTML = data with element.textContent = data',
        'priority': 'immediate'
    },
    'A9-Known-Vulnerable': {
        'recommendation': 'Replace weak crypto functions with modern alternatives',
        'example': 'Replace md5() with sha256() or better, use bcrypt for password hashing',
        'priority': 'short-term'
    },
    'A10-Insufficient-Logging': {
        'recommendation': 'Add logging to all catch/except blocks, log security-relevant events',
        'example': 'Replace empty catch with: catch(e) { logger.error(\"Operation failed\", e); }',
        'priority': 'backlog'
    },
}

# Generate remediation for OWASP findings
owasp_by_category = {}
for f in owasp_findings:
    if f.get('type') == 'owasp_finding':
        cat = f.get('category', '')
        owasp_by_category.setdefault(cat, []).append(f)

for cat, cat_findings in owasp_by_category.items():
    template = remediation_templates.get(cat, {
        'recommendation': 'Review and fix the identified pattern',
        'example': 'See OWASP documentation for category-specific guidance',
        'priority': 'short-term'
    })
    findings.append({
        'type': 'remediation',
        'finding_ref': cat,
        'finding_count': len(cat_findings),
        'recommendation': template['recommendation'],
        'example': template['example'],
        'priority': template['priority'],
        'detail': f'Remediation for {cat} ({len(cat_findings)} finding(s)): {template[\"recommendation\"]}',
        'severity': 'info',
        'files': list(set(f.get('file', '') for f in cat_findings))[:5]
    })

# Generate remediation for dependency findings
vuln_packages = [f for f in deps_findings if f.get('type') == 'known_vulnerable_package']
if vuln_packages:
    pkg_names = [f.get('package', '?') for f in vuln_packages]
    findings.append({
        'type': 'remediation',
        'finding_ref': 'known_vulnerable_packages',
        'finding_count': len(vuln_packages),
        'recommendation': 'Update or replace known vulnerable packages with safe alternatives',
        'example': f'Run: npm audit fix or manually update {', '.join(pkg_names[:3])}',
        'priority': 'immediate',
        'detail': f'Remediation for {len(vuln_packages)} vulnerable package(s): update or replace',
        'severity': 'info',
        'packages': pkg_names
    })

missing_locks = [f for f in deps_findings if f.get('type') == 'missing_lockfile']
if missing_locks:
    findings.append({
        'type': 'remediation',
        'finding_ref': 'missing_lockfiles',
        'finding_count': len(missing_locks),
        'recommendation': 'Generate and commit lock files to pin dependency versions',
        'example': 'Run: npm install (creates package-lock.json) or cargo generate-lockfile',
        'priority': 'short-term',
        'detail': f'Remediation for {len(missing_locks)} missing lockfile(s): generate and commit',
        'severity': 'info'
    })

# Summary
if findings:
    immediate = sum(1 for f in findings if f.get('priority') == 'immediate')
    short_term = sum(1 for f in findings if f.get('priority') == 'short-term')
    backlog = sum(1 for f in findings if f.get('priority') == 'backlog')
    findings.insert(0, {
        'type': 'remediation_summary',
        'detail': f'Remediation: {len(findings)-1} recommendation(s) -- {immediate} immediate, {short_term} short-term, {backlog} backlog',
        'severity': 'info',
        'metrics': {
            'total': len(findings) - 1,
            'immediate': immediate,
            'short_term': short_term,
            'backlog': backlog
        }
    })

worst = 'ok'
for f in findings:
    if f.get('severity') == 'critical': worst = 'critical'; break
    elif f.get('severity') == 'warning': worst = 'warning'
print(json.dumps({'status': worst, 'findings': findings}))
" "$_HOTEL_OWASP_FINDINGS" "$_HOTEL_DEPS_FINDINGS" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _HOTEL_REMEDIATION_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _HOTEL_REMEDIATION_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Report writer
# ---------------------------------------------------------------------------
_hotel_write_report() {
  local root; root="$(_hotel_project_root)"
  local report_dir="$root/logs/agents"
  local report_dir_py; report_dir_py="$(_hotel_native_path "$report_dir")"
  local ts; ts="$(_hotel_timestamp_id)"
  local report_file="$report_dir/hotel-report-${ts}.json"
  local report_file_py; report_file_py="$(_hotel_native_path "$report_file")"
  local overall="$1"

  mkdir -p "$report_dir"

  python3 -c "
import json, sys, glob, os
from datetime import datetime, timezone

report_file = sys.argv[1]; report_dir = sys.argv[2]; overall = sys.argv[3]
owasp_s = sys.argv[4]; owasp_f = sys.argv[5]
deps_s = sys.argv[6]; deps_f = sys.argv[7]
posture_s = sys.argv[8]; posture_f = sys.argv[9]
remediation_s = sys.argv[10]; remediation_f = sys.argv[11]

now = datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')
all_f = json.loads(owasp_f) + json.loads(deps_f) + json.loads(posture_f) + json.loads(remediation_f)

report = {
    'agent': 'hotel',
    'report_id': 'HT-' + os.path.basename(report_file).replace('hotel-report-','').replace('.json',''),
    'timestamp': now,
    'scanners': {
        'owasp': {'status': owasp_s, 'findings': json.loads(owasp_f)},
        'dependencies': {'status': deps_s, 'findings': json.loads(deps_f)},
        'posture': {'status': posture_s, 'findings': json.loads(posture_f)},
        'remediation': {'status': remediation_s, 'findings': json.loads(remediation_f)}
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

reports = sorted(glob.glob(os.path.join(report_dir, 'hotel-report-*.json')))
while len(reports) > 50: os.remove(reports.pop(0))

print(report_file)
" "$report_file_py" "$report_dir_py" "$overall" \
  "$_HOTEL_OWASP_STATUS" "$_HOTEL_OWASP_FINDINGS" \
  "$_HOTEL_DEPS_STATUS" "$_HOTEL_DEPS_FINDINGS" \
  "$_HOTEL_POSTURE_STATUS" "$_HOTEL_POSTURE_FINDINGS" \
  "$_HOTEL_REMEDIATION_STATUS" "$_HOTEL_REMEDIATION_FINDINGS"
}

# ---------------------------------------------------------------------------
# Card creator
# ---------------------------------------------------------------------------
_hotel_create_cards() {
  local root; root="$(_hotel_project_root)"
  local cards_dir="$root/logs/warroom/cards"
  local cards_dir_py; cards_dir_py="$(_hotel_native_path "$cards_dir")"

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
    title = f'[Hotel] {ft.replace(\"_\",\" \").title()}'
    if title in existing_titles: continue
    worst_sev = 'critical' if any(f.get('severity')=='critical' for f in findings) else 'warning'
    priority = 'high' if worst_sev == 'critical' else 'medium'
    lines = [f'Hotel security scanner detected {len(findings)} finding(s):','']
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
        'tags': ['hotel','security',ft], 'source_agent': 'blackhawk-hotel',
        'source_feature': None
    }
    atomic_write_json(filepath, card)
    created.append(card_id)

if created: print(f'[hotel] Created {len(created)} War Room card(s): {\" \".join(created)}')
else: print('[hotel] No new cards created')
" "$cards_dir_py" \
  "$_HOTEL_OWASP_FINDINGS" "$_HOTEL_DEPS_FINDINGS" \
  "$_HOTEL_POSTURE_FINDINGS" "$_HOTEL_REMEDIATION_FINDINGS"
}

# ---------------------------------------------------------------------------
# Human-readable OWASP report generator
# ---------------------------------------------------------------------------
hotel_generate_owasp_report() {
  local root; root="$(_hotel_project_root)"

  _hotel_scan_owasp

  python3 -c "
import json, sys

findings = json.loads(sys.argv[1])

print('=' * 60)
print('  OWASP TOP 10 SECURITY REPORT')
print('=' * 60)
print()

summary = [f for f in findings if f.get('type') == 'owasp_summary']
if summary:
    s = summary[0]
    print(f'Total findings: {s.get(\"detail\", \"none\")}')
    print()
    counts = s.get('counts', {})
    for cat, cnt in sorted(counts.items()):
        print(f'  {cat}: {cnt} finding(s)')
    print()

details = [f for f in findings if f.get('type') == 'owasp_finding']
if details:
    print(f'DETAILS ({len(details)}):')
    for f in details:
        file_info = f.get('file', '?')
        line_info = f.get('line', '?')
        print(f'  [{f.get(\"category\",\"?\")}] {file_info}:{line_info} -- {f.get(\"detail\",\"\")}')
    print()

if not summary and not details:
    print('  No OWASP findings detected. Clean!')
    print()

print('=' * 60)
" "$_HOTEL_OWASP_FINDINGS"
}

# ---------------------------------------------------------------------------
# Human-readable posture report generator
# ---------------------------------------------------------------------------
hotel_generate_posture_report() {
  local root; root="$(_hotel_project_root)"

  _hotel_scan_owasp
  _hotel_scan_dependencies
  _hotel_scan_posture

  python3 -c "
import json, sys

findings = json.loads(sys.argv[1])

print('=' * 60)
print('  SECURITY POSTURE REPORT')
print('=' * 60)
print()

for f in findings:
    if f.get('type') == 'posture_score':
        score = f.get('score', 0)
        bar_len = score // 2
        bar = '#' * bar_len + '.' * (50 - bar_len)
        print(f'  Overall Score: {score}/100  [{bar}]')
        print()
        breakdown = f.get('breakdown', {})
        for cat, info in breakdown.items():
            cs = info.get('score', 0)
            cf = info.get('findings', 0)
            cw = info.get('weight', 0)
            print(f'  {cat:>10}: {cs:3}/100  (weight: {cw}%, findings: {cf})')
        print()
    elif f.get('type') == 'posture_trend':
        trend = f.get('trend', 'unknown')
        delta = f.get('delta', 0)
        prev = f.get('previous_score', 0)
        arrow = '^' if delta > 0 else ('v' if delta < 0 else '=')
        print(f'  Trend: {trend} ({arrow} {delta:+d} from {prev}/100)')
        print()

if not findings:
    print('  Unable to compute posture score.')
    print()

print('=' * 60)
" "$_HOTEL_POSTURE_FINDINGS"
}

# ---------------------------------------------------------------------------
# Main entry point
# ---------------------------------------------------------------------------
hotel_scan_all() {
  local dry_run=0
  [[ "${1:-}" == "--dry-run" || "${1:-}" == "1" ]] && dry_run=1

  _hotel_scan_owasp
  _hotel_scan_dependencies
  _hotel_scan_posture
  _hotel_scan_remediation

  local overall
  overall="$(_hotel_worst_status "$_HOTEL_OWASP_STATUS" "$_HOTEL_DEPS_STATUS" "$_HOTEL_POSTURE_STATUS" "$_HOTEL_REMEDIATION_STATUS")"

  local report_file
  report_file="$(_hotel_write_report "$overall")"

  if [[ $dry_run -eq 0 ]]; then
    _hotel_create_cards
  fi

  local mode="Scan"
  [[ $dry_run -eq 1 ]] && mode="DRY RUN"
  echo "[hotel] ${mode} complete: owasp=${_HOTEL_OWASP_STATUS} deps=${_HOTEL_DEPS_STATUS} posture=${_HOTEL_POSTURE_STATUS} remediation=${_HOTEL_REMEDIATION_STATUS} overall=${overall}"
  if [[ -n "${report_file:-}" ]]; then
    echo "[hotel] Report: ${report_file}"
  fi
}
