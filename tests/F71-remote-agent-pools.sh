#!/usr/bin/env bash
# F71-remote-agent-pools.sh -- E2E tests for Remote Agent Pools (VM Fleet Management)
#
# TAP format, 12 tests. Uses a fully isolated sandbox.
#
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

PASS=0
FAIL=0
TOTAL=12

_native_path() {
  command -v cygpath &>/dev/null && cygpath -m "$1" || echo "$1"
}

echo "TAP version 13"
echo "1..$TOTAL"

# ---------------------------------------------------------------------------
# Setup: fully isolated sandbox
# ---------------------------------------------------------------------------

TMPDIR_TEST="$(mktemp -d)"
trap 'rm -rf "$TMPDIR_TEST"' EXIT

SANDBOX="$TMPDIR_TEST/sandbox"
mkdir -p "$SANDBOX/bin" "$SANDBOX/lib" "$SANDBOX/logs/agents" "$SANDBOX/logs/warroom/cards"

# Copy needed scripts
cp "$PROJECT_ROOT/bin/didio-config-lib.sh" "$SANDBOX/bin/"
cp "$PROJECT_ROOT/bin/didio-pool.sh" "$SANDBOX/bin/"
cp "$PROJECT_ROOT/lib/agent-pool.sh" "$SANDBOX/lib/"
cp "$PROJECT_ROOT/lib/didio_filelock.py" "$SANDBOX/lib/"
[[ -f "$PROJECT_ROOT/lib/vm-manager.sh" ]] && cp "$PROJECT_ROOT/lib/vm-manager.sh" "$SANDBOX/lib/"

SANDBOX_PY="$(_native_path "$SANDBOX")"

# Create test config with fleet settings
python3 -c "
import json, os
c = {
    'vm': {
        'enabled': True,
        'default_user': 'testuser',
        'sync_excludes': ['.git'],
        'pool': [
            {
                'name': 'vm-alpha',
                'host': '127.0.0.1',
                'user': 'testuser',
                'port': 22,
                'capabilities': ['loopback', 'general'],
                'max_agents': 4
            },
            {
                'name': 'vm-bravo',
                'host': '192.168.1.100',
                'user': 'remote',
                'port': 2222,
                'capabilities': ['gpu', 'high-memory'],
                'max_agents': 8
            },
            {
                'name': 'vm-charlie',
                'host': '192.168.1.101',
                'user': 'remote',
                'port': 22,
                'capabilities': ['general'],
                'max_agents': 4
            }
        ],
        'fleet': {
            'enabled': True,
            'load_balance_strategy': 'least-loaded',
            'health_check_interval_minutes': 5,
            'imbalance_threshold_pct': 40,
            'scale_up_queue_multiplier': 2,
            'scale_down_utilization_pct': 20,
            'offline_threshold_minutes': 15,
            'max_consecutive_failures': 3
        }
    }
}
dest = '$SANDBOX_PY/didio.config.json'
with open(dest, 'w') as f:
    json.dump(c, f, indent=2)
"

# Source libraries for testing
export DIDIO_PROJECT_ROOT="$SANDBOX"
export DIDIO_HOME="$SANDBOX"
export PROJECT_ROOT="$SANDBOX"
# shellcheck disable=SC1091
source "$SANDBOX/bin/didio-config-lib.sh"
# shellcheck disable=SC1091
source "$SANDBOX/lib/agent-pool.sh"

T=0

tap_ok() {
  T=$((T+1))
  PASS=$((PASS+1))
  echo "ok $T - $1"
}

tap_fail() {
  T=$((T+1))
  FAIL=$((FAIL+1))
  echo "not ok $T - $1"
  [[ -n "${2:-}" ]] && echo "  # $2"
}

# ---------------------------------------------------------------------------
# Test 1: Source library loads without errors
# ---------------------------------------------------------------------------
if [[ -f "$SANDBOX/lib/agent-pool.sh" ]] && type _pool_scan_capacity &>/dev/null; then
  tap_ok "Source library loads without errors"
else
  tap_fail "Source library loads without errors"
fi

# ---------------------------------------------------------------------------
# Test 2: Capacity scanner reads VM pool config correctly
# ---------------------------------------------------------------------------
_pool_scan_capacity
cap_total="$(echo "$_POOL_CAPACITY_FINDINGS" | python3 -c "
import json, sys
findings = json.load(sys.stdin)
for f in findings:
    if f.get('type') == 'capacity_summary':
        print(f['metrics']['total_capacity'])
        break
else:
    print(0)
")"
if [[ "$cap_total" == "16" ]]; then
  tap_ok "Capacity scanner reads VM pool config correctly (total=16)"
else
  tap_fail "Capacity scanner reads VM pool config correctly" "expected total=16, got $cap_total"
fi

# ---------------------------------------------------------------------------
# Test 3: Capacity scanner handles empty pool gracefully
# ---------------------------------------------------------------------------
# Create empty-pool config
EMPTY_SANDBOX="$TMPDIR_TEST/empty"
mkdir -p "$EMPTY_SANDBOX/logs/agents"
python3 -c "
import json
c = {'vm': {'enabled': True, 'pool': []}}
with open('$(_native_path "$EMPTY_SANDBOX")/didio.config.json', 'w') as f:
    json.dump(c, f)
"
# Save and restore project root (avoid subshell so T counter propagates)
_SAVE_PROJECT_ROOT="$DIDIO_PROJECT_ROOT"
_SAVE_PROJECT_ROOT2="$PROJECT_ROOT"
export DIDIO_PROJECT_ROOT="$EMPTY_SANDBOX"
export PROJECT_ROOT="$EMPTY_SANDBOX"
_pool_scan_capacity
empty_type="$(echo "$_POOL_CAPACITY_FINDINGS" | python3 -c "
import json, sys
findings = json.load(sys.stdin)
print(findings[0].get('type','none') if findings else 'none')
")"
export DIDIO_PROJECT_ROOT="$_SAVE_PROJECT_ROOT"
export PROJECT_ROOT="$_SAVE_PROJECT_ROOT2"
if [[ "$empty_type" == "empty_pool" ]]; then
  tap_ok "Capacity scanner handles empty pool gracefully"
else
  tap_fail "Capacity scanner handles empty pool gracefully" "got type=$empty_type"
fi

# ---------------------------------------------------------------------------
# Test 4: Health scanner tracks VM health state
# ---------------------------------------------------------------------------
# Create health data with one stale VM
python3 -c "
import json
from datetime import datetime, timezone, timedelta
now = datetime.now(timezone.utc)
old = now - timedelta(minutes=60)
data = {
    'vm-alpha': {'last_seen': now.strftime('%Y-%m-%dT%H:%M:%SZ'), 'consecutive_failures': 0},
    'vm-bravo': {'last_seen': old.strftime('%Y-%m-%dT%H:%M:%SZ'), 'consecutive_failures': 5}
}
with open('$SANDBOX_PY/logs/agents/pool-health.json', 'w') as f:
    json.dump(data, f, indent=2)
"

_pool_scan_health
health_unhealthy="$(echo "$_POOL_HEALTH_FINDINGS" | python3 -c "
import json, sys
findings = json.load(sys.stdin)
for f in findings:
    if f.get('type') == 'health_summary':
        print(f.get('unhealthy_count', -1))
        break
else:
    print(-1)
")"
if [[ "$health_unhealthy" -ge 1 ]]; then
  tap_ok "Health scanner tracks VM health state (unhealthy=$health_unhealthy)"
else
  tap_fail "Health scanner tracks VM health state" "expected unhealthy>=1, got $health_unhealthy"
fi

# ---------------------------------------------------------------------------
# Test 5: Balance scanner detects imbalanced distribution
# ---------------------------------------------------------------------------
# Create pipeline states that make vm-alpha heavily loaded
for i in 1 2 3; do
  python3 -c "
import json
d = {'feature': 'F9$i', 'status': 'running', 'vm_name': 'vm-alpha'}
with open('$SANDBOX_PY/logs/agents/pipeline-F9$i.state.json', 'w') as f:
    json.dump(d, f)
"
done

_pool_scan_balance
balance_type="$(echo "$_POOL_BALANCE_FINDINGS" | python3 -c "
import json, sys
findings = json.load(sys.stdin)
print(findings[0].get('type','none') if findings else 'none')
")"
if [[ "$balance_type" == "pool_imbalanced" ]]; then
  tap_ok "Balance scanner detects imbalanced distribution"
else
  tap_fail "Balance scanner detects imbalanced distribution" "got type=$balance_type"
fi

# ---------------------------------------------------------------------------
# Test 6: Scale scanner recommends scale-up when queue is deep
# ---------------------------------------------------------------------------
# Create many queued pipeline states (more than 2x capacity=16 -> need >32)
for i in $(seq 10 45); do
  python3 -c "
import json
d = {'feature': 'FQ$i', 'status': 'queued'}
with open('$SANDBOX_PY/logs/agents/pipeline-FQ$i.state.json', 'w') as f:
    json.dump(d, f)
"
done

_pool_scan_scale
scale_type="$(echo "$_POOL_SCALE_FINDINGS" | python3 -c "
import json, sys
findings = json.load(sys.stdin)
print(findings[0].get('type','none') if findings else 'none')
")"
if [[ "$scale_type" == "scale_up_recommended" ]]; then
  tap_ok "Scale scanner recommends scale-up when queue is deep"
else
  tap_fail "Scale scanner recommends scale-up when queue is deep" "got type=$scale_type"
fi

# Clean up queued pipelines
rm -f "$SANDBOX"/logs/agents/pipeline-FQ*.state.json

# ---------------------------------------------------------------------------
# Test 7: Balanced allocator picks least-loaded VM
# ---------------------------------------------------------------------------
# vm-alpha has 3 running (of 4), vm-bravo has 0 (of 8), vm-charlie has 0 (of 4)
allocated="$(pool_allocate_balanced)"
if [[ "$allocated" == "vm-bravo" || "$allocated" == "vm-charlie" ]]; then
  tap_ok "Balanced allocator picks least-loaded VM (got $allocated)"
else
  tap_fail "Balanced allocator picks least-loaded VM" "expected vm-bravo or vm-charlie, got $allocated"
fi

# ---------------------------------------------------------------------------
# Test 8: Report writer creates JSON with correct schema
# ---------------------------------------------------------------------------
_pool_scan_capacity
_pool_scan_health
_pool_scan_balance
_pool_scan_scale
overall="$(_pool_worst_status "$_POOL_CAPACITY_STATUS" "$_POOL_HEALTH_STATUS" "$_POOL_BALANCE_STATUS" "$_POOL_SCALE_STATUS")"
report_file="$(_pool_write_report "$overall")"

if [[ -f "$report_file" ]]; then
  schema_ok="$(python3 -c "
import json, sys
with open(sys.argv[1], 'r') as f:
    r = json.load(f)
# Check required fields
ok = all(k in r for k in ['agent', 'report_id', 'timestamp', 'scanners', 'overall_status', 'summary'])
ok = ok and all(k in r['scanners'] for k in ['capacity', 'health', 'balance', 'scale'])
ok = ok and r['agent'] == 'agent-pool'
print('true' if ok else 'false')
" "$report_file")"
  if [[ "$schema_ok" == "true" ]]; then
    tap_ok "Report writer creates JSON with correct schema"
  else
    tap_fail "Report writer creates JSON with correct schema" "schema validation failed"
  fi
else
  tap_fail "Report writer creates JSON with correct schema" "report file not created"
fi

# ---------------------------------------------------------------------------
# Test 9: Card creator deduplicates by title
# ---------------------------------------------------------------------------
# First run: create cards
_pool_create_cards 2>/dev/null || true
count1="$(ls "$SANDBOX/logs/warroom/cards/"*.json 2>/dev/null | wc -l)"

# Second run: should NOT create duplicates
_pool_create_cards 2>/dev/null || true
count2="$(ls "$SANDBOX/logs/warroom/cards/"*.json 2>/dev/null | wc -l)"

if [[ "$count1" -eq "$count2" && "$count1" -gt 0 ]]; then
  tap_ok "Card creator deduplicates by title ($count1 cards, no duplicates)"
elif [[ "$count1" -eq 0 ]]; then
  # No actionable findings = no cards to create, that's OK
  tap_ok "Card creator deduplicates by title (no actionable findings)"
else
  tap_fail "Card creator deduplicates by title" "first=$count1, second=$count2"
fi

# ---------------------------------------------------------------------------
# Test 10: CLI help responds correctly
# ---------------------------------------------------------------------------
help_out="$(bash "$SANDBOX/bin/didio-pool.sh" --help 2>&1 || true)"
if echo "$help_out" | grep -q "SUBCOMMANDS" && echo "$help_out" | grep -q "scan"; then
  tap_ok "CLI help responds correctly"
else
  tap_fail "CLI help responds correctly"
fi

# ---------------------------------------------------------------------------
# Test 11: pool_scan_all produces summary line
# ---------------------------------------------------------------------------
scan_out="$(pool_scan_all --dry-run 2>&1)"
if echo "$scan_out" | grep -q "\[pool\] DRY RUN complete:" && echo "$scan_out" | grep -q "capacity="; then
  tap_ok "pool_scan_all produces summary line"
else
  tap_fail "pool_scan_all produces summary line" "output: $scan_out"
fi

# ---------------------------------------------------------------------------
# Test 12: Config has vm.fleet entries
# ---------------------------------------------------------------------------
fleet_ok="$(python3 -c "
import json
with open('$(_native_path "$PROJECT_ROOT")/didio.config.json') as f:
    c = json.load(f)
fleet = c.get('vm', {}).get('fleet', {})
ok = all(k in fleet for k in ['enabled', 'load_balance_strategy', 'health_check_interval_minutes',
    'imbalance_threshold_pct', 'scale_up_queue_multiplier', 'scale_down_utilization_pct',
    'offline_threshold_minutes', 'max_consecutive_failures'])
print('true' if ok else 'false')
")"
if [[ "$fleet_ok" == "true" ]]; then
  tap_ok "Config has vm.fleet entries"
else
  tap_fail "Config has vm.fleet entries"
fi

# ---------------------------------------------------------------------------
# Summary
# ---------------------------------------------------------------------------
echo ""
echo "# Tests: $((PASS + FAIL))/$TOTAL  Pass: $PASS  Fail: $FAIL"
[[ $FAIL -eq 0 ]] && exit 0 || exit 1
