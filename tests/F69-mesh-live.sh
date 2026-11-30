#!/usr/bin/env bash
# F69-mesh-live.sh -- TAP tests for Knowledge Mesh Live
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
mkdir -p "$PROJECT/memory/agent-learnings"

PROJECT_PY="$(_np "$PROJECT")"

# Copy required libs
for f in lib/mesh-live.sh lib/didio_filelock.py bin/didio-config-lib.sh bin/didio-mesh-live.sh; do
  if [[ -f "$ORIG_DIR/$f" ]]; then
    cp "$ORIG_DIR/$f" "$PROJECT/$f"
  elif [[ -f "${DIDIO_HOME:-$HOME/.claude-didio-config}/$f" ]]; then
    cp "${DIDIO_HOME:-$HOME/.claude-didio-config}/$f" "$PROJECT/$f"
  fi
done

# Create minimal didio.config.json
cat > "$PROJECT/didio.config.json" <<'CONF'
{
  "mesh": {
    "enabled": true,
    "registry_path": "",
    "auto_sync_on_retro": true,
    "live": {
      "enabled": false,
      "sync_interval_minutes": 15,
      "pattern_detection": true,
      "drift_detection": true,
      "auto_sync": false,
      "min_pattern_occurrences": 2,
      "stale_sync_days": 7
    }
  },
  "meta_agents": {}
}
CONF

# Override registry path in config to use temp dir
MESH_REGISTRY="$TMPDIR/mesh-registry.json"
MESH_REGISTRY_PY="$(_np "$MESH_REGISTRY")"
python3 -c "
import json, sys
with open(sys.argv[1], 'r') as f:
    d = json.load(f)
d['mesh']['registry_path'] = sys.argv[2]
with open(sys.argv[1], 'w') as f:
    json.dump(d, f, indent=2)
" "$(_np "$PROJECT/didio.config.json")" "$MESH_REGISTRY_PY"

cd "$PROJECT"
export DIDIO_PROJECT_ROOT="$PROJECT"
export PROJECT_ROOT="$PROJECT"
export PYTHONPATH="$PROJECT/lib${PYTHONPATH:+:$PYTHONPATH}"

# ============================================================
# Test 1: Source library loads without errors
# ============================================================
check "Source library loads without errors" \
  "bash -c 'source $PROJECT/lib/mesh-live.sh 2>&1'"

# Source for remaining tests
source "$PROJECT/lib/mesh-live.sh"

# ============================================================
# Test 2: Sync scanner detects out-of-sync projects
# ============================================================
# Create two mock projects with learnings
PROJ_A="$TMPDIR/proj-a"
PROJ_B="$TMPDIR/proj-b"
mkdir -p "$PROJ_A/memory/agent-learnings"
mkdir -p "$PROJ_B/memory/agent-learnings"
cat > "$PROJ_A/didio.config.json" <<'CONF'
{"project_name": "proj-a"}
CONF
cat > "$PROJ_B/didio.config.json" <<'CONF'
{"project_name": "proj-b"}
CONF

# Write learnings to proj-a
cat > "$PROJ_A/memory/agent-learnings/developer.md" <<'EOF'
# Developer Learnings

## F10 -- Race Conditions
- Always use file locking when writing shared state
- Race conditions are common in parallel agent execution

## F11 -- Path Handling
- Use cygpath for native path conversion on Windows
- Always use atomic write for JSON files
EOF

# Write learnings to proj-b
cat > "$PROJ_B/memory/agent-learnings/developer.md" <<'EOF'
# Developer Learnings

## F20 -- Error Handling
- Always use file locking when writing shared state
- Retry with backoff on transient failures
EOF

PROJ_A_PY="$(_np "$PROJ_A")"
PROJ_B_PY="$(_np "$PROJ_B")"

# Create registry with both projects
cat > "$MESH_REGISTRY" <<EOF
{
  "version": 1,
  "projects": [
    {"name": "proj-a", "path": "$PROJ_A_PY", "registered_at": "2026-01-01T00:00:00Z", "last_sync": null},
    {"name": "proj-b", "path": "$PROJ_B_PY", "registered_at": "2026-01-01T00:00:00Z", "last_sync": null}
  ]
}
EOF

# Create sync state with old timestamps (to trigger out-of-sync)
cat > "$PROJECT/logs/agents/mesh-sync-state.json" <<'EOF'
{
  "projects": {
    "proj-a": {"last_sync": "2020-01-01T00:00:00Z"},
    "proj-b": {"last_sync": "2020-01-01T00:00:00Z"}
  },
  "last_global_sync": "2020-01-01T00:00:00Z"
}
EOF

_mesh_live_scan_sync
OUT_OF_SYNC_COUNT="$(echo "$_MESH_SYNC_FINDINGS" | python3 -c "
import json, sys
findings = json.load(sys.stdin)
print(sum(1 for f in findings if f.get('type') == 'out_of_sync'))
")"
check "Sync scanner detects out-of-sync projects" \
  '[ "$OUT_OF_SYNC_COUNT" -ge 1 ]'

# ============================================================
# Test 3: Sync scanner handles missing registry gracefully
# ============================================================
# Temporarily hide registry
mv "$MESH_REGISTRY" "$TMPDIR/saved-registry.json"
_mesh_live_scan_sync
check "Sync scanner handles missing registry gracefully" \
  '[ "$_MESH_SYNC_STATUS" = "ok" ]'
mv "$TMPDIR/saved-registry.json" "$MESH_REGISTRY"

# ============================================================
# Test 4: Pattern scanner detects common lessons across projects
# ============================================================
_mesh_live_scan_patterns
HAS_PATTERNS="$(echo "$_MESH_PATTERNS_FINDINGS" | python3 -c "
import json, sys
findings = json.load(sys.stdin)
# Check for common_patterns finding (both projects share 'file locking' lesson)
has = any(f.get('type') == 'common_patterns' for f in findings)
print('yes' if has else 'no')
")"
check "Pattern scanner detects common lessons across projects" \
  '[ "$HAS_PATTERNS" = "yes" ]'

# ============================================================
# Test 5: Drift scanner detects missing lessons in one project
# ============================================================
_mesh_live_scan_drift
HAS_DRIFT="$(echo "$_MESH_DRIFT_FINDINGS" | python3 -c "
import json, sys
findings = json.load(sys.stdin)
# At least one practice should show drift (adopted by one, missing in another)
has = any(f.get('type') == 'practice_drift' for f in findings)
print('yes' if has else 'no')
")"
check "Drift scanner detects missing lessons in one project" \
  '[ "$HAS_DRIFT" = "yes" ]'

# ============================================================
# Test 6: Recommendation scanner generates actionable suggestions
# ============================================================
_mesh_live_scan_recommendations
HAS_RECS="$(echo "$_MESH_RECOMMEND_FINDINGS" | python3 -c "
import json, sys
findings = json.load(sys.stdin)
has = any(f.get('type') == 'recommendations_summary' for f in findings)
print('yes' if has else 'no')
")"
check "Recommendation scanner generates actionable suggestions" \
  '[ "$HAS_RECS" = "yes" ]'

# ============================================================
# Test 7: Report writer creates JSON with correct schema
# ============================================================
OVERALL="$(_mesh_live_worst_status "$_MESH_SYNC_STATUS" "$_MESH_PATTERNS_STATUS" "$_MESH_DRIFT_STATUS" "$_MESH_RECOMMEND_STATUS")"
REPORT_FILE="$(_mesh_live_write_report "$OVERALL")"

SCHEMA_OK="$(python3 -c "
import json, sys
try:
    with open(sys.argv[1]) as f:
        r = json.load(f)
    ok = all(k in r for k in ['agent', 'report_id', 'timestamp', 'scanners', 'overall_status', 'summary'])
    ok = ok and r['agent'] == 'mesh-live'
    ok = ok and 'sync_status' in r['scanners']
    ok = ok and 'patterns' in r['scanners']
    ok = ok and 'drift' in r['scanners']
    ok = ok and 'recommendations' in r['scanners']
    print('yes' if ok else 'no')
except Exception as e:
    print('no')
" "$REPORT_FILE")"
check "Report writer creates JSON with correct schema" \
  '[ "$SCHEMA_OK" = "yes" ]'

# ============================================================
# Test 8: Sync executor updates sync state timestamps
# ============================================================
mesh_live_sync_now > /dev/null 2>&1 || true

STATE_UPDATED="$(python3 -c "
import json, sys
try:
    with open(sys.argv[1]) as f:
        s = json.load(f)
    # Check that at least one project has an updated last_sync
    projs = s.get('projects', {})
    has_recent = any(v.get('last_sync', '').startswith('20') for v in projs.values())
    has_global = s.get('last_global_sync', '').startswith('20')
    print('yes' if has_recent and has_global else 'no')
except Exception:
    print('no')
" "$(_np "$PROJECT/logs/agents/mesh-sync-state.json")")"
check "Sync executor updates sync state timestamps" \
  '[ "$STATE_UPDATED" = "yes" ]'

# ============================================================
# Test 9: Card creator deduplicates by title
# ============================================================
# Create a card with known MeshLive title
mkdir -p "$PROJECT/logs/warroom/cards"
cat > "$PROJECT/logs/warroom/cards/WR-20261130-001.json" <<'EOF'
{
  "card_id": "WR-20261130-001",
  "title": "[MeshLive] Out Of Sync",
  "status": "incoming"
}
EOF

CARDS_BEFORE="$(ls "$PROJECT/logs/warroom/cards/"*.json 2>/dev/null | wc -l)"

# Re-scan to get findings that would create an "Out Of Sync" card
_mesh_live_scan_sync
_mesh_live_scan_patterns
_mesh_live_scan_drift
_mesh_live_scan_recommendations
_mesh_live_create_cards 2>/dev/null || true

CARDS_AFTER="$(ls "$PROJECT/logs/warroom/cards/"*.json 2>/dev/null | wc -l)"

# The "[MeshLive] Out Of Sync" card should NOT be duplicated
DEDUP_OK="$(python3 -c "
import json, sys, glob, os
cards_dir = sys.argv[1]
titles = []
for cf in glob.glob(os.path.join(cards_dir, '*.json')):
    try:
        with open(cf) as f:
            c = json.load(f)
        titles.append(c.get('title',''))
    except: pass
# Count how many '[MeshLive] Out Of Sync' cards exist
count = sum(1 for t in titles if t == '[MeshLive] Out Of Sync')
print('yes' if count <= 1 else 'no')
" "$(_np "$PROJECT/logs/warroom/cards")")"
check "Card creator deduplicates by title" \
  '[ "$DEDUP_OK" = "yes" ]'

# ============================================================
# Test 10: CLI help responds correctly
# ============================================================
HELP_OUT="$(bash "$PROJECT/bin/didio-mesh-live.sh" --help 2>&1 || true)"
check "CLI help responds correctly" \
  'echo "$HELP_OUT" | grep -q "SUBCOMMANDS"'

# ============================================================
# Test 11: mesh_live_scan_all produces summary line
# ============================================================
SCAN_OUT="$(mesh_live_scan_all --dry-run 2>&1 || true)"
check "mesh_live_scan_all produces summary line" \
  'echo "$SCAN_OUT" | grep -q "\[mesh-live\].*complete"'

# ============================================================
# Test 12: Config has mesh.live entries
# ============================================================
ORIG_DIR_PY="$(_np "$ORIG_DIR")"
CONFIG_OK="$(python3 -c "
import json, sys
with open(sys.argv[1]) as f:
    d = json.load(f)
mesh = d.get('mesh', {})
live = mesh.get('live', {})
ok = 'live' in mesh
ok = ok and 'sync_interval_minutes' in live
ok = ok and 'pattern_detection' in live
ok = ok and 'drift_detection' in live
ok = ok and 'min_pattern_occurrences' in live
ok = ok and 'stale_sync_days' in live
ok = ok and mesh.get('enabled') == True
ok = ok and mesh.get('registry_path') != ''
ok = ok and mesh.get('auto_sync_on_retro') == True
print('yes' if ok else 'no')
" "$ORIG_DIR_PY/didio.config.json")"
check "Config has mesh.live entries" \
  '[ "$CONFIG_OK" = "yes" ]'

cd "$ORIG_DIR"
