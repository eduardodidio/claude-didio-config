#!/usr/bin/env bash
# F49-config-validation-e2e.sh — TAP-compatible E2E tests for config validation
#
# Tests validate_config library and bin/didio integration with
# intentionally broken configs.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
LIB="$PROJECT_ROOT/lib"
BIN="$PROJECT_ROOT/bin/didio"

TMPDIR_ROOT="$(mktemp -d)"
trap 'rm -rf "$TMPDIR_ROOT"' EXIT

source "$LIB/validate-config.sh"

PASS=0 FAIL=0 TOTAL=0
tap() {
  TOTAL=$((TOTAL + 1))
  if [[ "$1" == "ok" ]]; then
    PASS=$((PASS + 1)); echo "ok $TOTAL - $2"
  else
    FAIL=$((FAIL + 1)); echo "not ok $TOTAL - $2"
  fi
}

# Helper: create a config from the real one with jq transformation
make_config() {
  local dest="$1"; shift
  jq "$@" "$PROJECT_ROOT/didio.config.json" > "$dest"
}

# ---------------------------------------------------------------------------
# 1. Valid config -> exit 0, no output
# ---------------------------------------------------------------------------

output="$(validate_config "$PROJECT_ROOT/didio.config.json" 2>&1)"
rc=$?
if [[ $rc -eq 0 && -z "$output" ]]; then
  tap "ok" "valid config: exit 0, no output"
else
  tap "not ok" "valid config: exit=$rc output='$output'"
fi

# ---------------------------------------------------------------------------
# 2. Missing 'models' key -> exit 1, ERROR message
# ---------------------------------------------------------------------------

cfg="$TMPDIR_ROOT/missing-models.json"
make_config "$cfg" 'del(.models)'

output="$(validate_config "$cfg" 2>&1)" || true
rc=$?
if [[ $rc -ne 0 ]] || echo "$output" | grep -q 'ERROR.*models'; then
  # re-run to get actual rc since || true masks it
  set +e; validate_config "$cfg" >/dev/null 2>&1; rc=$?; set -e
  if [[ $rc -eq 1 ]] && echo "$output" | grep -q 'ERROR.*models'; then
    tap "ok" "missing models: exit 1, ERROR message"
  else
    tap "not ok" "missing models: exit=$rc output='$output'"
  fi
else
  tap "not ok" "missing models: exit=$rc output='$output'"
fi

# ---------------------------------------------------------------------------
# 3. Missing 'models.architect' -> exit 1, ERROR
# ---------------------------------------------------------------------------

cfg="$TMPDIR_ROOT/missing-architect.json"
make_config "$cfg" 'del(.models.architect)'

output="$(validate_config "$cfg" 2>&1)" || true
set +e; validate_config "$cfg" >/dev/null 2>&1; rc=$?; set -e
if [[ $rc -eq 1 ]] && echo "$output" | grep -q 'ERROR.*models.architect'; then
  tap "ok" "missing models.architect: exit 1, ERROR message"
else
  tap "not ok" "missing models.architect: exit=$rc output='$output'"
fi

# ---------------------------------------------------------------------------
# 4. Missing 'providers' -> exit 1, ERROR
# ---------------------------------------------------------------------------

cfg="$TMPDIR_ROOT/missing-providers.json"
make_config "$cfg" 'del(.providers)'

output="$(validate_config "$cfg" 2>&1)" || true
set +e; validate_config "$cfg" >/dev/null 2>&1; rc=$?; set -e
if [[ $rc -eq 1 ]] && echo "$output" | grep -q 'ERROR.*providers'; then
  tap "ok" "missing providers: exit 1, ERROR message"
else
  tap "not ok" "missing providers: exit=$rc output='$output'"
fi

# ---------------------------------------------------------------------------
# 5. Boolean as string -> exit 0, WARN message
# ---------------------------------------------------------------------------

cfg="$TMPDIR_ROOT/bool-as-string.json"
make_config "$cfg" '.turbo = "yes"'

output="$(validate_config "$cfg" 2>&1)"
rc=$?
if [[ $rc -eq 0 ]] && echo "$output" | grep -q 'WARN.*turbo.*boolean'; then
  tap "ok" "boolean as string: exit 0, WARN about turbo"
else
  tap "not ok" "boolean as string: exit=$rc output='$output'"
fi

# ---------------------------------------------------------------------------
# 6. Number as string -> exit 0, WARN message
# ---------------------------------------------------------------------------

cfg="$TMPDIR_ROOT/num-as-string.json"
make_config "$cfg" '.max_parallel = "3"'

output="$(validate_config "$cfg" 2>&1)"
rc=$?
if [[ $rc -eq 0 ]] && echo "$output" | grep -q 'WARN.*max_parallel.*number'; then
  tap "ok" "number as string: exit 0, WARN about max_parallel"
else
  tap "not ok" "number as string: exit=$rc output='$output'"
fi

# ---------------------------------------------------------------------------
# 7. Unknown key -> exit 0, WARN message
# ---------------------------------------------------------------------------

cfg="$TMPDIR_ROOT/unknown-key.json"
make_config "$cfg" '.foo = {"bar": true}'

output="$(validate_config "$cfg" 2>&1)"
rc=$?
if [[ $rc -eq 0 ]] && echo "$output" | grep -q 'WARN.*unknown.*foo'; then
  tap "ok" "unknown key: exit 0, WARN about foo"
else
  tap "not ok" "unknown key: exit=$rc output='$output'"
fi

# ---------------------------------------------------------------------------
# 8. Multiple errors -> exit 1, two ERROR messages
# ---------------------------------------------------------------------------

cfg="$TMPDIR_ROOT/multi-error.json"
make_config "$cfg" 'del(.models) | del(.providers)'

output="$(validate_config "$cfg" 2>&1)" || true
set +e; validate_config "$cfg" >/dev/null 2>&1; rc=$?; set -e
err_count="$(echo "$output" | grep -c 'ERROR' || true)"
if [[ $rc -eq 1 && $err_count -ge 2 ]]; then
  tap "ok" "multiple errors: exit 1, $err_count ERROR messages"
else
  tap "not ok" "multiple errors: exit=$rc err_count=$err_count output='$output'"
fi

# ---------------------------------------------------------------------------
# 9. Empty config {} -> exit 1
# ---------------------------------------------------------------------------

cfg="$TMPDIR_ROOT/empty.json"
echo '{}' > "$cfg"

output="$(validate_config "$cfg" 2>&1)" || true
set +e; validate_config "$cfg" >/dev/null 2>&1; rc=$?; set -e
if [[ $rc -eq 1 ]] && echo "$output" | grep -q 'ERROR'; then
  tap "ok" "empty config: exit 1, has ERROR messages"
else
  tap "not ok" "empty config: exit=$rc output='$output'"
fi

# ---------------------------------------------------------------------------
# 10. --skip-validation flag bypasses validation
# ---------------------------------------------------------------------------

cfg="$TMPDIR_ROOT/skip-flag-test.json"
echo '{}' > "$cfg"

# Create a temp dir with broken config to test bin/didio integration
test_dir="$TMPDIR_ROOT/skip-flag-dir"
mkdir -p "$test_dir"
echo '{}' > "$test_dir/didio.config.json"

output="$(cd "$test_dir" && DIDIO_HOME="$PROJECT_ROOT" bash "$BIN" --skip-validation help 2>&1)" || true
rc=$?
if [[ $rc -eq 0 ]] && echo "$output" | grep -q 'didio'; then
  tap "ok" "--skip-validation flag: bypasses validation, help works"
else
  tap "not ok" "--skip-validation flag: exit=$rc output='$(echo "$output" | head -3)'"
fi

# ---------------------------------------------------------------------------
# 11. DIDIO_SKIP_VALIDATION=1 env var bypasses validation
# ---------------------------------------------------------------------------

output="$(cd "$test_dir" && DIDIO_HOME="$PROJECT_ROOT" DIDIO_SKIP_VALIDATION=1 bash "$BIN" help 2>&1)" || true
rc=$?
if [[ $rc -eq 0 ]] && echo "$output" | grep -q 'didio'; then
  tap "ok" "DIDIO_SKIP_VALIDATION=1: bypasses validation, help works"
else
  tap "not ok" "DIDIO_SKIP_VALIDATION=1: exit=$rc"
fi

# ---------------------------------------------------------------------------
# 12. didio help with broken config still works (exempt)
# ---------------------------------------------------------------------------

output="$(cd "$test_dir" && DIDIO_HOME="$PROJECT_ROOT" bash "$BIN" help 2>&1)"
rc=$?
if [[ $rc -eq 0 ]] && echo "$output" | grep -q 'didio'; then
  tap "ok" "help exemption: works with broken config"
else
  tap "not ok" "help exemption: exit=$rc"
fi

# ---------------------------------------------------------------------------
# 13. Missing config file -> WARN, exit 0 (for help/non-critical)
# ---------------------------------------------------------------------------

no_config_dir="$TMPDIR_ROOT/no-config-dir"
mkdir -p "$no_config_dir"

# Running a subcommand that would need config but config file is missing
# should produce a WARN and NOT fail (graceful degradation)
output="$(cd "$no_config_dir" && DIDIO_HOME="$PROJECT_ROOT" bash "$BIN" version 2>&1)"
rc=$?
if [[ $rc -eq 0 ]]; then
  tap "ok" "missing config file: version works, exit 0"
else
  tap "not ok" "missing config file: exit=$rc output='$output'"
fi

# ---------------------------------------------------------------------------
# 14. Performance: valid config validates in under 500ms
# ---------------------------------------------------------------------------

start_ms="$(python3 -c 'import time; print(int(time.time()*1000))')"
validate_config "$PROJECT_ROOT/didio.config.json" >/dev/null 2>&1
end_ms="$(python3 -c 'import time; print(int(time.time()*1000))')"
elapsed=$((end_ms - start_ms))

if [[ $elapsed -lt 500 ]]; then
  tap "ok" "performance: validation completed in ${elapsed}ms (< 500ms)"
else
  tap "not ok" "performance: validation took ${elapsed}ms (>= 500ms)"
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
