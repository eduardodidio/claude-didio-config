#!/usr/bin/env bash
# F68-multi-project-dashboard.sh -- TAP tests for Multi-Project Dashboard
set -euo pipefail

TOTAL=12
echo "TAP version 13"
echo "1..$TOTAL"

T=0
pass() { T=$((T+1)); echo "ok $T - $1"; }
fail() { T=$((T+1)); echo "not ok $T - $1"; }
check() { if eval "$2"; then pass "$1"; else fail "$1"; fi; }

# Native path helper for Python string literals
_np() {
  if command -v cygpath &>/dev/null; then cygpath -m "$1"; else echo "$1"; fi
}

# -- Setup temp project structure --
ORIG_DIR="$PWD"
TMPDIR="$(mktemp -d)"
trap 'rm -rf "$TMPDIR"' EXIT

PROJECT="$TMPDIR/project"
mkdir -p "$PROJECT/logs/agents"
mkdir -p "$PROJECT/logs/warroom/cards"
mkdir -p "$PROJECT/lib"
mkdir -p "$PROJECT/bin"

PROJECT_PY="$(_np "$PROJECT")"

# Copy required libs
for f in lib/multi-project-dashboard.sh lib/didio_filelock.py bin/didio-config-lib.sh bin/didio-multiproject.sh; do
  if [[ -f "$ORIG_DIR/$f" ]]; then
    cp "$ORIG_DIR/$f" "$PROJECT/$f"
  elif [[ -f "${DIDIO_HOME:-$HOME/.claude-didio-config}/$f" ]]; then
    cp "${DIDIO_HOME:-$HOME/.claude-didio-config}/$f" "$PROJECT/$f"
  fi
done

# Create minimal didio.config.json
cat > "$PROJECT/didio.config.json" <<'CONF'
{
  "multi_project": {
    "enabled": false,
    "dashboard_port": 8855,
    "scan_interval_minutes": 30,
    "auto_discover": true,
    "registry_path": "",
    "max_projects": 20
  },
  "mesh": {
    "enabled": true,
    "registry_path": ""
  },
  "meta_agents": {}
}
CONF

cd "$PROJECT"
export DIDIO_PROJECT_ROOT="$PROJECT"
export PROJECT_ROOT="$PROJECT"
export PYTHONPATH="$PROJECT/lib${PYTHONPATH:+:$PYTHONPATH}"

# ============================================================
# Test 1: Source library loads without errors
# ============================================================
check "Source library loads without errors" \
  "bash -c 'source $PROJECT/lib/multi-project-dashboard.sh 2>&1'"

# Source for remaining tests
source "$PROJECT/lib/multi-project-dashboard.sh"

# ============================================================
# Test 2: Projects scanner discovers from mock registry
# ============================================================
# Create a fake second project with pipeline state
FAKE_PROJECT="$TMPDIR/fake-proj"
mkdir -p "$FAKE_PROJECT/logs/agents"
NOW_ISO="$(python3 -c "from datetime import datetime, timezone; print(datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ'))")"
cat > "$FAKE_PROJECT/logs/agents/pipeline-F01.state.json" <<EOF
{"feature": "F01", "status": "done", "exit_code": 0, "updated_at": "$NOW_ISO", "stages": {}}
EOF

# Create mock mesh registry
REGISTRY="$TMPDIR/mesh-registry.json"
FAKE_PY="$(_np "$FAKE_PROJECT")"
cat > "$REGISTRY" <<EOF
[
  {"name": "fake-proj", "path": "$FAKE_PY"},
  {"name": "missing-proj", "path": "$TMPDIR/nonexistent"}
]
EOF

# Point config to our registry
REGISTRY_PY="$(_np "$REGISTRY")"
python3 -c "
import json
with open('$(_np "$PROJECT/didio.config.json")', 'r') as f: d = json.load(f)
d['multi_project']['registry_path'] = '$REGISTRY_PY'
d['mesh']['registry_path'] = '$REGISTRY_PY'
with open('$(_np "$PROJECT/didio.config.json")', 'w') as f: json.dump(d, f, indent=2)
"

_mpd_scan_projects
INVENTORY_COUNT="$(echo "$_MPD_PROJECTS_FINDINGS" | python3 -c "
import json, sys
findings = json.load(sys.stdin)
for f in findings:
    if f.get('type') == 'project_inventory':
        print(f.get('counts',{}).get('total',0))
        break
else:
    print(0)
")"
check "Projects scanner discovers from mock registry" \
  "[[ \"$INVENTORY_COUNT\" -ge 2 ]]"

# ============================================================
# Test 3: Projects scanner handles missing registry gracefully
# ============================================================
# Temporarily point to a nonexistent registry
python3 -c "
import json
with open('$(_np "$PROJECT/didio.config.json")', 'r') as f: d = json.load(f)
d['multi_project']['registry_path'] = '$TMPDIR/nonexistent-registry.json'
d['mesh']['registry_path'] = '$TMPDIR/nonexistent-registry.json'
with open('$(_np "$PROJECT/didio.config.json")', 'w') as f: json.dump(d, f, indent=2)
"

_mpd_scan_projects
HAS_WARNING="$(echo "$_MPD_PROJECTS_FINDINGS" | python3 -c "
import json, sys
findings = json.load(sys.stdin)
print('yes' if any(f.get('type') == 'no_registry' for f in findings) else 'no')
")"
check "Projects scanner handles missing registry gracefully" \
  "[[ \"$HAS_WARNING\" == \"yes\" ]]"

# Restore registry
python3 -c "
import json
with open('$(_np "$PROJECT/didio.config.json")', 'r') as f: d = json.load(f)
d['multi_project']['registry_path'] = '$REGISTRY_PY'
d['mesh']['registry_path'] = '$REGISTRY_PY'
with open('$(_np "$PROJECT/didio.config.json")', 'w') as f: json.dump(d, f, indent=2)
"

# ============================================================
# Test 4: Velocity scanner computes per-project velocity
# ============================================================
_mpd_scan_velocity
VEL_HAS_DATA="$(echo "$_MPD_VELOCITY_FINDINGS" | python3 -c "
import json, sys
findings = json.load(sys.stdin)
print('yes' if any(f.get('type') == 'velocity_summary' for f in findings) else 'no')
")"
check "Velocity scanner computes per-project velocity" \
  "[[ \"$VEL_HAS_DATA\" == \"yes\" ]]"

# ============================================================
# Test 5: Health scanner reads squad reports
# ============================================================
# Create a mock squad report in the fake project
cat > "$FAKE_PROJECT/logs/agents/squad-report-20261130-120000.json" <<'EOF'
{
  "overall_status": "ok",
  "timestamp": "2026-11-30T12:00:00Z",
  "scanners": {
    "bravo": {"status": "ok"},
    "charlie": {"status": "ok"},
    "delta": {"status": "ok"}
  }
}
EOF

_mpd_scan_health
HEALTH_HAS_DATA="$(echo "$_MPD_HEALTH_FINDINGS" | python3 -c "
import json, sys
findings = json.load(sys.stdin)
print('yes' if any(f.get('type') == 'health_summary' for f in findings) else 'no')
")"
check "Health scanner reads squad reports" \
  "[[ \"$HEALTH_HAS_DATA\" == \"yes\" ]]"

# ============================================================
# Test 6: War Room scanner aggregates card counts
# ============================================================
# Create some cards in the fake project
mkdir -p "$FAKE_PROJECT/logs/warroom/cards"
cat > "$FAKE_PROJECT/logs/warroom/cards/WR-20261130-001.json" <<'EOF'
{"card_id": "WR-20261130-001", "title": "Test Card", "status": "incoming", "created_at": "2026-11-30T10:00:00Z"}
EOF
cat > "$FAKE_PROJECT/logs/warroom/cards/WR-20261130-002.json" <<'EOF'
{"card_id": "WR-20261130-002", "title": "Done Card", "status": "done", "created_at": "2026-11-30T10:00:00Z"}
EOF

_mpd_scan_warroom
WR_HAS_DATA="$(echo "$_MPD_WARROOM_FINDINGS" | python3 -c "
import json, sys
findings = json.load(sys.stdin)
for f in findings:
    if f.get('type') == 'warroom_summary':
        t = f.get('totals', {})
        print('yes' if t.get('grand_total', 0) >= 2 else 'no')
        break
else:
    print('no')
")"
check "War Room scanner aggregates card counts" \
  "[[ \"$WR_HAS_DATA\" == \"yes\" ]]"

# ============================================================
# Test 7: Report writer creates JSON with correct schema
# ============================================================
_mpd_scan_projects
_mpd_scan_velocity
_mpd_scan_health
_mpd_scan_warroom
OVERALL="$(_mpd_worst_status "$_MPD_PROJECTS_STATUS" "$_MPD_VELOCITY_STATUS" "$_MPD_HEALTH_STATUS" "$_MPD_WARROOM_STATUS")"
REPORT_FILE="$(_mpd_write_report "$OVERALL")"
REPORT_VALID="$(python3 -c "
import json, sys
try:
    with open(sys.argv[1], 'r') as f:
        d = json.load(f)
    has_keys = all(k in d for k in ['agent', 'report_id', 'timestamp', 'scanners', 'overall_status', 'summary'])
    has_scanners = all(k in d['scanners'] for k in ['projects', 'velocity', 'health', 'warroom'])
    print('yes' if has_keys and has_scanners else 'no')
except Exception as e:
    print('no')
" "$REPORT_FILE" 2>/dev/null || echo "no")"
check "Report writer creates JSON with correct schema" \
  "[[ \"$REPORT_VALID\" == \"yes\" ]]"

# ============================================================
# Test 8: Dashboard HTML generator creates valid HTML
# ============================================================
HTML_FILE="$(mpd_generate_dashboard_html)"
HTML_VALID="$(python3 -c "
import sys
try:
    with open(sys.argv[1], 'r') as f:
        content = f.read()
    has_doctype = '<!DOCTYPE html>' in content
    has_title = 'Multi-Project Dashboard' in content
    has_refresh = 'refresh' in content
    has_toggle = 'toggleTheme' in content
    print('yes' if has_doctype and has_title and has_refresh and has_toggle else 'no')
except:
    print('no')
" "$HTML_FILE" 2>/dev/null || echo "no")"
check "Dashboard HTML generator creates valid HTML" \
  "[[ \"$HTML_VALID\" == \"yes\" ]]"

# ============================================================
# Test 9: Card creator deduplicates by title
# ============================================================
mkdir -p "$PROJECT/logs/warroom/cards"

# Reset findings to have warning-level items
_MPD_PROJECTS_FINDINGS='[{"type":"stale_project","detail":"Test stale","severity":"warning"}]'
_MPD_VELOCITY_FINDINGS='[]'
_MPD_HEALTH_FINDINGS='[]'
_MPD_WARROOM_FINDINGS='[]'

_mpd_create_cards 2>/dev/null
CARD_COUNT1="$(ls "$PROJECT/logs/warroom/cards/"*.json 2>/dev/null | wc -l)"

# Run again -- should not create duplicate
_mpd_create_cards 2>/dev/null
CARD_COUNT2="$(ls "$PROJECT/logs/warroom/cards/"*.json 2>/dev/null | wc -l)"

check "Card creator deduplicates by title" \
  "[[ \"$CARD_COUNT1\" == \"$CARD_COUNT2\" ]]"

# ============================================================
# Test 10: CLI help responds correctly
# ============================================================
HELP_OUTPUT="$(bash "$PROJECT/bin/didio-multiproject.sh" --help 2>&1 || true)"
check "CLI help responds correctly" \
  "[[ \"\$HELP_OUTPUT\" == *\"multiproject\"* && \"\$HELP_OUTPUT\" == *\"scan\"* ]]"

# ============================================================
# Test 11: mpd_scan_all produces summary line
# ============================================================
SCAN_OUTPUT="$(mpd_scan_all --dry-run 2>&1)"
check "mpd_scan_all produces summary line" \
  "[[ \"\$SCAN_OUTPUT\" == *\"[mpd]\"* && \"\$SCAN_OUTPUT\" == *\"complete\"* ]]"

# ============================================================
# Test 12: Config has multi_project entries
# ============================================================
CONFIG_CHECK="$(python3 -c "
import json
with open('$(_np "$ORIG_DIR/didio.config.json")', 'r') as f:
    d = json.load(f)
mp = d.get('multi_project', {})
has_keys = all(k in mp for k in ['enabled', 'dashboard_port', 'scan_interval_minutes', 'auto_discover', 'registry_path', 'max_projects'])
print('yes' if has_keys else 'no')
" 2>/dev/null || echo "no")"
check "Config has multi_project entries" \
  "[[ \"$CONFIG_CHECK\" == \"yes\" ]]"
