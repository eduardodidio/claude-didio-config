#!/usr/bin/env bash
# tap-helpers.sh -- Shared TAP (Test Anything Protocol) helper library
#
# Source this file from any test script to get consistent TAP output.
#
# Usage:
#   source "$PROJECT_ROOT/lib/tap-helpers.sh"
#   tap_plan 5
#   tap_ok "first test passed"
#   tap_not_ok "second test failed"
#   tap_skip "third test skipped (no server)"
#   tap_assert_eq "actual" "expected" "values match"
#   tap_assert_contains "hello world" "world" "contains substring"
#   tap_summary
#
# TAP output format:
#   1..N
#   ok 1 - description
#   not ok 2 - description
#   ok 3 - description # SKIP reason
#   # pass X / Y
#   # All tests passed

[[ -n "${_TAP_HELPERS_LOADED:-}" ]] && return 0
_TAP_HELPERS_LOADED=1

_TAP_PASS=0
_TAP_FAIL=0
_TAP_SKIP=0
_TAP_TOTAL=0
_TAP_PLANNED=0

# tap_plan N -- Print the TAP plan line (1..N). Optional; if omitted, the plan
# is printed by tap_summary based on the actual test count.
tap_plan() {
  _TAP_PLANNED="${1:-0}"
  echo "1..$_TAP_PLANNED"
}

# tap_ok "description" -- Record a passing test
tap_ok() {
  _TAP_TOTAL=$((_TAP_TOTAL + 1))
  _TAP_PASS=$((_TAP_PASS + 1))
  echo "ok $_TAP_TOTAL - $1"
}

# tap_not_ok "description" -- Record a failing test
tap_not_ok() {
  _TAP_TOTAL=$((_TAP_TOTAL + 1))
  _TAP_FAIL=$((_TAP_FAIL + 1))
  echo "not ok $_TAP_TOTAL - $1"
}

# tap_skip "description" -- Record a skipped test
tap_skip() {
  _TAP_TOTAL=$((_TAP_TOTAL + 1))
  _TAP_SKIP=$((_TAP_SKIP + 1))
  echo "ok $_TAP_TOTAL - $1 # SKIP"
}

# tap_assert_eq actual expected "description"
# Compare two values; auto ok/not ok
tap_assert_eq() {
  local actual="$1"
  local expected="$2"
  local desc="$3"
  if [[ "$actual" == "$expected" ]]; then
    tap_ok "$desc"
  else
    tap_not_ok "$desc (expected '$expected', got '$actual')"
  fi
}

# tap_assert_contains haystack needle "description"
# Check if haystack contains needle (grep -qF)
tap_assert_contains() {
  local haystack="$1"
  local needle="$2"
  local desc="$3"
  if echo "$haystack" | grep -qF "$needle"; then
    tap_ok "$desc"
  else
    tap_not_ok "$desc (expected to contain '$needle')"
  fi
}

# tap_summary -- Print summary and exit with appropriate code
# If tap_plan was not called, prints the plan line here (trailing plan).
tap_summary() {
  echo ""
  if [[ "$_TAP_PLANNED" -eq 0 ]]; then
    echo "1..$_TAP_TOTAL"
  fi
  echo "# pass $_TAP_PASS / $_TAP_TOTAL"
  if [[ "$_TAP_SKIP" -gt 0 ]]; then
    echo "# skip $_TAP_SKIP"
  fi
  if [[ "$_TAP_FAIL" -gt 0 ]]; then
    echo "# FAIL $_TAP_FAIL test(s) failed"
    exit 1
  fi
  echo "# All tests passed"
  exit 0
}
