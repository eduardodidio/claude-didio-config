#!/usr/bin/env bash
# F47-schema-validation.sh -- E2E tests for schema validation on card/alert creation
#
# Tests:
#   Section 1: Schema module unit tests (no server)
#   Section 2: CLI rejection/acceptance tests (no server)
#   Section 3: HTTP endpoint tests (starts board server)
#   Section 4: Backward compatibility checks
#
# Usage: bash tests/F47-schema-validation.sh

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
BIN="$PROJECT_ROOT/bin"
LIB="$PROJECT_ROOT/lib"

TMPDIR_ROOT="$(mktemp -d)"
export DIDIO_PROJECT_ROOT="$TMPDIR_ROOT"
export PYTHONPATH="${LIB}${PYTHONPATH:+:$PYTHONPATH}"

# Use a high random port to avoid conflicts
TEST_PORT=$((20000 + RANDOM % 10000))

trap 'rm -rf "$TMPDIR_ROOT"; kill "$SERVER_PID" 2>/dev/null || true' EXIT

mkdir -p "$TMPDIR_ROOT/logs/warroom/cards"
mkdir -p "$TMPDIR_ROOT/logs/warroom/alerts"
mkdir -p "$TMPDIR_ROOT/tasks/features"

PASS=0 FAIL=0 TOTAL=0

pass() {
  TOTAL=$((TOTAL + 1))
  PASS=$((PASS + 1))
  echo "ok $TOTAL - $1"
}

fail() {
  TOTAL=$((TOTAL + 1))
  FAIL=$((FAIL + 1))
  echo "not ok $TOTAL - $1"
}

# ===========================================================================
# Section 1: Schema Module Unit Tests
# ===========================================================================
echo "# Section 1: Schema Module Unit Tests"

# 1. Missing title rejected
result="$(python3 -c "
from didio_schema import validate_card_create_input
errs = validate_card_create_input({})
assert any('title' in e.lower() for e in errs), f'Expected title error, got {errs}'
print('ok')
" 2>&1)" && [[ "$result" == "ok" ]] && pass "card: missing title rejected" || fail "card: missing title rejected"

# 2. Invalid priority rejected
result="$(python3 -c "
from didio_schema import validate_card_create_input
errs = validate_card_create_input({'title': 'x', 'priority': 'banana'})
assert any('priority' in e.lower() for e in errs), f'Expected priority error, got {errs}'
print('ok')
" 2>&1)" && [[ "$result" == "ok" ]] && pass "card: invalid priority 'banana' rejected" || fail "card: invalid priority 'banana' rejected"

# 3. Valid card (title only)
result="$(python3 -c "
from didio_schema import validate_card_create_input
errs = validate_card_create_input({'title': 'test card'})
assert errs == [], f'Expected no errors, got {errs}'
print('ok')
" 2>&1)" && [[ "$result" == "ok" ]] && pass "card: valid title-only passes" || fail "card: valid title-only passes"

# 4. Valid card with priority=max
result="$(python3 -c "
from didio_schema import validate_card_create_input
errs = validate_card_create_input({'title': 'x', 'priority': 'max'})
assert errs == [], f'Expected no errors, got {errs}'
print('ok')
" 2>&1)" && [[ "$result" == "ok" ]] && pass "card: valid priority 'max' passes" || fail "card: valid priority 'max' passes"

# 5. All valid priorities pass
result="$(python3 -c "
from didio_schema import validate_card_create_input
for p in ['low', 'medium', 'high', 'max']:
    errs = validate_card_create_input({'title': 'x', 'priority': p})
    assert errs == [], f'Priority {p} should be valid, got {errs}'
# null priority is also valid
errs = validate_card_create_input({'title': 'x', 'priority': None})
assert errs == [], f'Priority None should be valid, got {errs}'
print('ok')
" 2>&1)" && [[ "$result" == "ok" ]] && pass "card: all valid priorities pass (low/medium/high/max/null)" || fail "card: all valid priorities pass"

# 6. Alert missing type+title
result="$(python3 -c "
from didio_schema import validate_alert_create_input
errs = validate_alert_create_input({})
assert len(errs) >= 2, f'Expected 2+ errors, got {errs}'
assert any('type' in e.lower() for e in errs)
assert any('title' in e.lower() for e in errs)
print('ok')
" 2>&1)" && [[ "$result" == "ok" ]] && pass "alert: missing type+title rejected (2+ errors)" || fail "alert: missing type+title rejected"

# 7. Alert invalid type
result="$(python3 -c "
from didio_schema import validate_alert_create_input
errs = validate_alert_create_input({'type': 'bad', 'title': 'x'})
assert any('type' in e.lower() for e in errs), f'Expected type error, got {errs}'
print('ok')
" 2>&1)" && [[ "$result" == "ok" ]] && pass "alert: invalid type 'bad' rejected" || fail "alert: invalid type 'bad' rejected"

# 8. Alert valid
result="$(python3 -c "
from didio_schema import validate_alert_create_input
errs = validate_alert_create_input({'type': 'escalation', 'title': 'x'})
assert errs == [], f'Expected no errors, got {errs}'
print('ok')
" 2>&1)" && [[ "$result" == "ok" ]] && pass "alert: valid type+title passes" || fail "alert: valid type+title passes"

# 9. All valid alert types pass
result="$(python3 -c "
from didio_schema import validate_alert_create_input
for t in ['needs_approval', 'failed_pipeline', 'low_confidence', 'escalation']:
    errs = validate_alert_create_input({'type': t, 'title': 'x'})
    assert errs == [], f'Type {t} should be valid, got {errs}'
print('ok')
" 2>&1)" && [[ "$result" == "ok" ]] && pass "alert: all valid types pass" || fail "alert: all valid types pass"

# 10. Move: invalid status
result="$(python3 -c "
from didio_schema import validate_card_move
errs = validate_card_move({'card_id': 'WR-1', 'status': 'flying'})
assert any('status' in e.lower() for e in errs), f'Expected status error, got {errs}'
print('ok')
" 2>&1)" && [[ "$result" == "ok" ]] && pass "move: invalid status 'flying' rejected" || fail "move: invalid status 'flying' rejected"

# 11. Move: valid
result="$(python3 -c "
from didio_schema import validate_card_move
errs = validate_card_move({'card_id': 'WR-1', 'status': 'promoted'})
assert errs == [], f'Expected no errors, got {errs}'
print('ok')
" 2>&1)" && [[ "$result" == "ok" ]] && pass "move: valid card_id+status passes" || fail "move: valid card_id+status passes"

# 12. Move: missing card_id
result="$(python3 -c "
from didio_schema import validate_card_move
errs = validate_card_move({'status': 'promoted'})
assert any('card_id' in e.lower() for e in errs), f'Expected card_id error, got {errs}'
print('ok')
" 2>&1)" && [[ "$result" == "ok" ]] && pass "move: missing card_id rejected" || fail "move: missing card_id rejected"

# 13. Confidence boundaries
result="$(python3 -c "
from didio_schema import validate_alert_create_input
# 0.0 valid
errs = validate_alert_create_input({'type': 'escalation', 'title': 'x', 'confidence': 0.0})
assert errs == [], f'0.0 should be valid, got {errs}'
# 1.0 valid
errs = validate_alert_create_input({'type': 'escalation', 'title': 'x', 'confidence': 1.0})
assert errs == [], f'1.0 should be valid, got {errs}'
# -0.1 invalid
errs = validate_alert_create_input({'type': 'escalation', 'title': 'x', 'confidence': -0.1})
assert any('confidence' in e.lower() for e in errs), f'-0.1 should be invalid, got {errs}'
# 1.1 invalid
errs = validate_alert_create_input({'type': 'escalation', 'title': 'x', 'confidence': 1.1})
assert any('confidence' in e.lower() for e in errs), f'1.1 should be invalid, got {errs}'
print('ok')
" 2>&1)" && [[ "$result" == "ok" ]] && pass "alert: confidence boundary values (0.0/1.0 ok, -0.1/1.1 fail)" || fail "alert: confidence boundary values"

# 14. All valid card statuses pass move validation
result="$(python3 -c "
from didio_schema import validate_card_move, VALID_CARD_STATUSES
for s in sorted(VALID_CARD_STATUSES):
    errs = validate_card_move({'card_id': 'WR-1', 'status': s})
    assert errs == [], f'Status {s} should be valid, got {errs}'
print('ok')
" 2>&1)" && [[ "$result" == "ok" ]] && pass "move: all valid statuses pass" || fail "move: all valid statuses pass"

# ===========================================================================
# Section 2: CLI Tests
# ===========================================================================
echo ""
echo "# Section 2: CLI Tests"

# 15. CLI: warroom add with empty title exits 1
output="$(bash "$BIN/didio-warroom.sh" add "" 2>&1)" && {
  fail "CLI: empty title should exit 1 (got exit 0)"
} || {
  if echo "$output" | grep -qi "title"; then
    pass "CLI: empty title exits 1 with title error"
  else
    fail "CLI: empty title exits 1 but no title error in output: $output"
  fi
}

# 16. CLI: warroom add with invalid priority exits 1
output="$(bash "$BIN/didio-warroom.sh" add "test" --priority banana 2>&1)" && {
  fail "CLI: invalid priority should exit 1 (got exit 0)"
} || {
  if echo "$output" | grep -qi "priority"; then
    pass "CLI: invalid priority 'banana' exits 1 with priority error"
  else
    fail "CLI: invalid priority exits 1 but no priority error in output: $output"
  fi
}

# 17. CLI: warroom add with valid input succeeds
output="$(bash "$BIN/didio-warroom.sh" add "F47 test card" --priority high 2>&1)" && {
  pass "CLI: valid add with priority=high exits 0"
} || {
  fail "CLI: valid add with priority=high failed: $output"
}

# 18. CLI: warroom add without priority succeeds
output="$(bash "$BIN/didio-warroom.sh" add "F47 no-priority card" 2>&1)" && {
  pass "CLI: valid add without priority exits 0"
} || {
  fail "CLI: valid add without priority failed: $output"
}

# 19. CLI: warroom move with invalid status exits 1
# First create a card to move
card_line="$(bash "$BIN/didio-warroom.sh" add "F47 move test" 2>&1 | head -1)"
card_id="$(echo "$card_line" | grep -oP 'WR-\d+-\d+' || echo "")"
if [[ -n "$card_id" ]]; then
  output="$(bash "$BIN/didio-warroom.sh" move "$card_id" flying 2>&1)" && {
    fail "CLI: invalid move status should exit 1 (got exit 0)"
  } || {
    if echo "$output" | grep -qi "status"; then
      pass "CLI: invalid move status 'flying' exits 1 with status error"
    else
      fail "CLI: invalid move status exits 1 but no status error: $output"
    fi
  }
else
  fail "CLI: could not create card for move test"
fi

# 20. CLI: warroom move with valid status succeeds
if [[ -n "$card_id" ]]; then
  output="$(bash "$BIN/didio-warroom.sh" move "$card_id" deferred 2>&1)" && {
    pass "CLI: valid move to 'deferred' exits 0"
  } || {
    fail "CLI: valid move to 'deferred' failed: $output"
  }
else
  fail "CLI: could not test valid move (no card_id)"
fi

# ===========================================================================
# Section 3: HTTP Tests
# ===========================================================================
echo ""
echo "# Section 3: HTTP Tests"

SERVER_PID=""

# Start board server in background
python3 "$BIN/didio-board-server.py" --no-open --port "$TEST_PORT" &
SERVER_PID=$!

# Wait for server to be ready (up to 5s)
for i in $(seq 1 25); do
  if curl -s "http://localhost:$TEST_PORT/api/warroom" >/dev/null 2>&1; then
    break
  fi
  sleep 0.2
done

# 21. HTTP: POST /api/warroom/add with empty body returns 400
http_code="$(curl -s -o /dev/null -w "%{http_code}" -X POST \
  "http://localhost:$TEST_PORT/api/warroom/add" \
  -H "Content-Type: application/json" \
  -d '{}')"
if [[ "$http_code" == "400" ]]; then
  pass "HTTP: POST /api/warroom/add {} returns 400"
else
  fail "HTTP: POST /api/warroom/add {} expected 400, got $http_code"
fi

# 22. HTTP: POST /api/warroom/add with invalid priority returns 400
http_code="$(curl -s -o /dev/null -w "%{http_code}" -X POST \
  "http://localhost:$TEST_PORT/api/warroom/add" \
  -H "Content-Type: application/json" \
  -d '{"title":"x","priority":"banana"}')"
if [[ "$http_code" == "400" ]]; then
  pass "HTTP: POST /api/warroom/add with priority=banana returns 400"
else
  fail "HTTP: POST /api/warroom/add with priority=banana expected 400, got $http_code"
fi

# 23. HTTP: error response has correct shape
body="$(curl -s -X POST \
  "http://localhost:$TEST_PORT/api/warroom/add" \
  -H "Content-Type: application/json" \
  -d '{}')"
has_error="$(echo "$body" | python3 -c "
import json, sys
d = json.load(sys.stdin)
ok = d.get('error') == 'validation failed' and isinstance(d.get('details'), list) and len(d['details']) > 0
print('ok' if ok else 'fail')
" 2>/dev/null || echo "fail")"
if [[ "$has_error" == "ok" ]]; then
  pass "HTTP: error response has {error, details} shape"
else
  fail "HTTP: error response shape wrong: $body"
fi

# 24. HTTP: POST /api/warroom/add with valid data returns 200
http_code="$(curl -s -o /dev/null -w "%{http_code}" -X POST \
  "http://localhost:$TEST_PORT/api/warroom/add" \
  -H "Content-Type: application/json" \
  -d '{"title":"F47 HTTP test card"}')"
if [[ "$http_code" == "200" ]]; then
  pass "HTTP: POST /api/warroom/add with valid title returns 200"
else
  fail "HTTP: POST /api/warroom/add with valid title expected 200, got $http_code"
fi

# 25. HTTP: POST /api/warroom/move with invalid status returns 400
http_code="$(curl -s -o /dev/null -w "%{http_code}" -X POST \
  "http://localhost:$TEST_PORT/api/warroom/move" \
  -H "Content-Type: application/json" \
  -d '{"card_id":"WR-FAKE-001","status":"flying"}')"
if [[ "$http_code" == "400" ]]; then
  pass "HTTP: POST /api/warroom/move with status=flying returns 400"
else
  fail "HTTP: POST /api/warroom/move with status=flying expected 400, got $http_code"
fi

# Kill server
kill "$SERVER_PID" 2>/dev/null || true
wait "$SERVER_PID" 2>/dev/null || true
SERVER_PID=""

# ===========================================================================
# Section 4: Backward Compatibility
# ===========================================================================
echo ""
echo "# Section 4: Backward Compatibility"

# 26. All existing card files pass validate_card()
# Use the REAL project root for this check, not the temp dir
result="$(PYTHONPATH="$LIB" python3 -c "
import json, glob, sys, os

project = sys.argv[1]
from didio_schema import validate_card, validate_alert

card_errors = []
card_count = 0
for f in sorted(glob.glob(os.path.join(project, 'logs/warroom/cards/WR-*.json'))):
    with open(f) as fh:
        data = json.load(fh)
    errs = validate_card(data)
    card_count += 1
    if errs:
        card_errors.append((f, errs))

if card_errors:
    for f, e in card_errors:
        print(f'FAIL: {f}: {e}', file=sys.stderr)
    sys.exit(1)
print(f'ok:{card_count}')
" "$PROJECT_ROOT" 2>&1)" && {
  count="${result#ok:}"
  pass "backward compat: all $count existing cards pass validate_card()"
} || {
  fail "backward compat: existing cards failed validation: $result"
}

# 27. All existing alert files pass validate_alert()
result="$(PYTHONPATH="$LIB" python3 -c "
import json, glob, sys, os

project = sys.argv[1]
from didio_schema import validate_alert

alert_errors = []
alert_count = 0
for f in sorted(glob.glob(os.path.join(project, 'logs/warroom/alerts/ALT-*.json'))):
    with open(f) as fh:
        data = json.load(fh)
    errs = validate_alert(data)
    alert_count += 1
    if errs:
        alert_errors.append((f, errs))

if alert_errors:
    for f, e in alert_errors:
        print(f'FAIL: {f}: {e}', file=sys.stderr)
    sys.exit(1)
print(f'ok:{alert_count}')
" "$PROJECT_ROOT" 2>&1)" && {
  count="${result#ok:}"
  pass "backward compat: all $count existing alerts pass validate_alert()"
} || {
  fail "backward compat: existing alerts failed validation: $result"
}

# ===========================================================================
# Summary
# ===========================================================================
echo ""
echo "# Summary"
echo "$PASS/$TOTAL tests passed, $FAIL failed"
if [[ $FAIL -eq 0 ]]; then
  echo "ALL TESTS PASSED"
  exit 0
else
  echo "SOME TESTS FAILED"
  exit 1
fi
