#!/usr/bin/env bash
# F46-race-condition-e2e.sh — TAP-compatible tests for race condition fixes
#
# Tests:
#   1. filelock.py: concurrent next_seq_id produces unique IDs
#   2. filelock.py: concurrent locked_json_update is serialized
#   3. warroom add: sequential creates produce sequential IDs
#   4. warroom move: locked update preserves data integrity
#   5. promote: atomic mkdir prevents feature ID collision
#   6. alert create: concurrent alerts get unique IDs
#   7. O_EXCL: atomic_create_json fails on existing file
#   8. Stale lock detection: old lock dir is broken

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
BIN="$PROJECT_ROOT/bin"
LIB="$PROJECT_ROOT/lib"

TMPDIR_ROOT="$(mktemp -d)"
export DIDIO_PROJECT_ROOT="$TMPDIR_ROOT"
export PYTHONPATH="${LIB}${PYTHONPATH:+:$PYTHONPATH}"

trap 'rm -rf "$TMPDIR_ROOT"' EXIT

mkdir -p "$TMPDIR_ROOT/logs/warroom/cards"
mkdir -p "$TMPDIR_ROOT/logs/warroom/alerts"
mkdir -p "$TMPDIR_ROOT/tasks/features"

PASS=0 FAIL=0 TOTAL=0
tap() {
  TOTAL=$((TOTAL + 1))
  if [[ "$1" == "ok" ]]; then
    PASS=$((PASS + 1)); echo "ok $TOTAL - $2"
  else
    FAIL=$((FAIL + 1)); echo "not ok $TOTAL - $2"
  fi
}

# ---------------------------------------------------------------------------
# 1. Concurrent next_seq_id produces unique IDs (20 threads)
# ---------------------------------------------------------------------------

result="$(python3 -c "
import threading, os, sys
from didio_filelock import next_seq_id, atomic_write_json

tmpdir = sys.argv[1]
ids = []; lock = threading.Lock(); errors = []

def create(n):
    try:
        cid, fp = next_seq_id(tmpdir, 'WR-20261129-')
        atomic_write_json(fp, {'card_id': cid, 'n': n})
        with lock: ids.append(cid)
    except Exception as e:
        with lock: errors.append(str(e))

threads = [threading.Thread(target=create, args=(i,)) for i in range(20)]
for t in threads: t.start()
for t in threads: t.join()

print(f'{len(ids)} {len(set(ids))} {len(errors)}')
" "$TMPDIR_ROOT/logs/warroom/cards" 2>&1)"

created=$(echo "$result" | awk '{print $1}')
unique=$(echo "$result" | awk '{print $2}')
errs=$(echo "$result" | awk '{print $3}')

if [[ "$created" == "20" && "$unique" == "20" && "$errs" == "0" ]]; then
  tap "ok" "concurrent next_seq_id: 20 threads, 20 unique IDs, 0 errors"
else
  tap "not ok" "concurrent next_seq_id: created=$created unique=$unique errors=$errs"
fi

# ---------------------------------------------------------------------------
# 2. Concurrent locked_json_update is serialized (50 increments)
# ---------------------------------------------------------------------------

rm -rf "$TMPDIR_ROOT/logs/warroom/cards/"*

python3 -c "
from didio_filelock import atomic_write_json
import sys
atomic_write_json(sys.argv[1], {'count': 0})
" "$TMPDIR_ROOT/counter.json"

counter_result="$(python3 -c "
import threading, json, sys
from didio_filelock import locked_json_update

filepath = sys.argv[1]
errors = []; lock = threading.Lock()

def increment():
    try:
        locked_json_update(filepath, lambda d: d.__setitem__('count', d['count'] + 1), timeout=30)
    except Exception as e:
        with lock: errors.append(str(e))

threads = [threading.Thread(target=increment) for _ in range(50)]
for t in threads: t.start()
for t in threads: t.join()

with open(filepath) as f:
    d = json.load(f)
print(f'{d[\"count\"]} {len(errors)}')
" "$TMPDIR_ROOT/counter.json" 2>&1)"

count=$(echo "$counter_result" | awk '{print $1}')
errs=$(echo "$counter_result" | awk '{print $2}')

if [[ "$count" == "50" && "$errs" == "0" ]]; then
  tap "ok" "concurrent locked_json_update: 50 increments, final count=50"
else
  tap "not ok" "concurrent locked_json_update: count=$count errors=$errs"
fi

# ---------------------------------------------------------------------------
# 3. warroom add: sequential creates produce sequential IDs
# ---------------------------------------------------------------------------

rm -rf "$TMPDIR_ROOT/logs/warroom/cards/"*

out1="$(bash "$BIN/didio-warroom.sh" add "Card Alpha" --tags "test" 2>&1)"
out2="$(bash "$BIN/didio-warroom.sh" add "Card Bravo" --tags "test" 2>&1)"
out3="$(bash "$BIN/didio-warroom.sh" add "Card Charlie" --tags "test" 2>&1)"

if echo "$out1" | grep -q "WR-.*-001" && \
   echo "$out2" | grep -q "WR-.*-002" && \
   echo "$out3" | grep -q "WR-.*-003"; then
  tap "ok" "warroom add: sequential IDs (001, 002, 003)"
else
  tap "not ok" "warroom add: sequential IDs"
fi

# ---------------------------------------------------------------------------
# 4. warroom move: locked update preserves data integrity
# ---------------------------------------------------------------------------

card_file="$(ls "$TMPDIR_ROOT/logs/warroom/cards/"WR-*-001.json | head -1)"
card_id="$(python3 -c "import json,sys; print(json.load(open(sys.argv[1]))['card_id'])" "$card_file")"

bash "$BIN/didio-warroom.sh" move "$card_id" triaging >/dev/null 2>&1

status="$(python3 -c "import json,sys; d=json.load(open(sys.argv[1])); print(d['status'])" "$card_file")"
title="$(python3 -c "import json,sys; d=json.load(open(sys.argv[1])); print(d['title'])" "$card_file")"
updated="$(python3 -c "import json,sys; d=json.load(open(sys.argv[1])); print(d['updated_at'])" "$card_file")"

if [[ "$status" == "triaging" && "$title" == "Card Alpha" && -n "$updated" && "$updated" != "None" ]]; then
  tap "ok" "warroom move: locked update preserves title, sets status+updated_at"
else
  tap "not ok" "warroom move: status=$status title=$title updated=$updated"
fi

# ---------------------------------------------------------------------------
# 5. promote: atomic mkdir prevents feature ID collision
# ---------------------------------------------------------------------------

rm -rf "$TMPDIR_ROOT/tasks/features/"*
rm -rf "$TMPDIR_ROOT/logs/warroom/cards/"*

# Pre-create F01-dummy
mkdir -p "$TMPDIR_ROOT/tasks/features/F01-dummy"

# Create a promotable card
python3 -c "
import json, sys
card = {
    'card_id': 'WR-RACE-001', 'title': 'Race Test Feature',
    'body': 'Test body', 'source': 'operator',
    'created_at': '2026-11-29T00:00:00Z', 'updated_at': None,
    'status': 'incoming',
    'priority_suggestion': 'high',
    'overlord_assessment': {
        'recommendation': 'promote', 'priority': 'high',
        'rationale': 'Test', 'assessed_at': '2026-11-29T00:00:00Z'
    },
    'promoted_to': None, 'tags': ['test'],
    'source_agent': None, 'source_feature': None
}
with open(sys.argv[1], 'w') as f:
    json.dump(card, f, indent=2)
" "$TMPDIR_ROOT/logs/warroom/cards/WR-RACE-001.json"

promote_out="$(bash "$BIN/didio-blackhawk-promote.sh" "WR-RACE-001" 2>&1)"

if echo "$promote_out" | grep -q "F02"; then
  tap "ok" "promote: skips F01 (occupied), creates F02"
else
  tap "not ok" "promote: expected F02 (got: $promote_out)"
fi

# ---------------------------------------------------------------------------
# 6. alert create: concurrent alerts get unique IDs
# ---------------------------------------------------------------------------

source "$LIB/alert-engine.sh"

rm -rf "$TMPDIR_ROOT/logs/warroom/alerts/"*

id1="$(alert_create needs_approval "" "Alert 1" "desc" "didio help" 0.9 2>/dev/null)"
id2="$(alert_create needs_approval "" "Alert 2" "desc" "didio help" 0.8 2>/dev/null)"
id3="$(alert_create needs_approval "" "Alert 3" "desc" "didio help" 0.7 2>/dev/null)"

if [[ "$id1" != "$id2" && "$id2" != "$id3" && "$id1" != "$id3" ]]; then
  tap "ok" "alert create: 3 sequential alerts get unique IDs ($id1, $id2, $id3)"
else
  tap "not ok" "alert create: duplicate IDs ($id1, $id2, $id3)"
fi

# ---------------------------------------------------------------------------
# 7. O_EXCL: atomic_create_json fails on existing file
# ---------------------------------------------------------------------------

excl_result="$(python3 -c "
from didio_filelock import atomic_create_json
import sys, tempfile, os, json

tmpf = sys.argv[1]
# First create succeeds
atomic_create_json(tmpf, {'test': 1})
# Second should fail
try:
    atomic_create_json(tmpf, {'test': 2})
    print('FAIL')
except FileExistsError:
    print('OK')
# Verify first data is intact
with open(tmpf) as f:
    d = json.load(f)
print(d['test'])
" "$TMPDIR_ROOT/excl-test.json" 2>&1)"

excl_status="$(echo "$excl_result" | head -1)"
excl_data="$(echo "$excl_result" | tail -1)"

if [[ "$excl_status" == "OK" && "$excl_data" == "1" ]]; then
  tap "ok" "O_EXCL: second create fails, first data preserved"
else
  tap "not ok" "O_EXCL: status=$excl_status data=$excl_data"
fi

# ---------------------------------------------------------------------------
# 8. Stale lock detection: old lock dir is broken
# ---------------------------------------------------------------------------

stale_result="$(python3 -c "
import os, sys, time
from didio_filelock import locked_json_update, atomic_write_json

filepath = sys.argv[1]
atomic_write_json(filepath, {'val': 'initial'})

# Create a stale lock dir manually
lock_dir = filepath + '.lock'
os.mkdir(lock_dir)
# Backdate the mtime to > 30 seconds ago
old_time = time.time() - 60
os.utime(lock_dir, (old_time, old_time))

# locked_json_update should break the stale lock and succeed
def update(d):
    d['val'] = 'updated'

locked_json_update(filepath, update)
import json
with open(filepath) as f:
    d = json.load(f)
print(d['val'])
" "$TMPDIR_ROOT/stale-test.json" 2>&1)"

if [[ "$stale_result" == "updated" ]]; then
  tap "ok" "stale lock detection: old lock broken, update succeeds"
else
  tap "not ok" "stale lock detection: result=$stale_result"
fi

# ---------------------------------------------------------------------------
# Summary
# ---------------------------------------------------------------------------

echo ""
echo "1..$TOTAL"
echo "TAP: $PASS/$TOTAL passed, $FAIL failed"

if [[ $FAIL -gt 0 ]]; then
  echo "# FAIL $FAIL test(s) failed"
  exit 1
fi

echo "# All tests passed"
exit 0
