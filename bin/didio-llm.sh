#!/usr/bin/env bash
# didio-llm.sh -- Multi-LLM provider management CLI.
#
# Usage: didio llm <subcommand> [args...]
#   list                Show all configured providers with status
#   test <provider>     Test provider connectivity (mock-safe)
#   validate            Check all model->provider mappings are valid
#   help                Show this help
#
# F57: Multi-LLM Provider Abstraction

set -euo pipefail

DIDIO_HOME="${DIDIO_HOME:-$HOME/.claude-didio-config}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Source config lib
if [[ -f "$SCRIPT_DIR/didio-config-lib.sh" ]]; then
  # shellcheck disable=SC1090
  source "$SCRIPT_DIR/didio-config-lib.sh"
elif [[ -f "$DIDIO_HOME/bin/didio-config-lib.sh" ]]; then
  # shellcheck disable=SC1090
  source "$DIDIO_HOME/bin/didio-config-lib.sh"
else
  echo "ERROR: didio-config-lib.sh not found" >&2
  exit 1
fi

# MINGW: python3 cannot read POSIX paths like /c/Users/...
# Convert to native Windows paths when cygpath is available.
_native_path() { command -v cygpath &>/dev/null && cygpath -m "$1" || echo "$1"; }

SUBCMD="${1:-help}"
shift 2>/dev/null || true

_check_api_key() {
  local env_var="$1"
  if [[ -z "$env_var" ]]; then
    echo "no env var configured"
    return
  fi
  if [[ -n "${!env_var:-}" ]]; then
    echo "set"
  else
    echo "not set"
  fi
}

_has_driver() {
  local provider="$1"
  local project="${PROJECT_ROOT:-$(pwd)}"
  if [[ -x "$project/drivers/${provider}-driver.sh" ]]; then
    echo "found (project)"
  elif [[ -x "$DIDIO_HOME/drivers/${provider}-driver.sh" ]]; then
    echo "found (framework)"
  else
    echo "missing"
  fi
}

llm_list() {
  local config
  config="$(didio_find_config)"
  if [[ -z "$config" ]]; then
    echo "No didio.config.json found" >&2
    exit 1
  fi

  echo "Multi-LLM Providers"
  echo "==================="
  echo ""

  local native_config
  native_config="$(_native_path "$config")"

  local providers
  providers="$(python3 -c "
import json
with open('$native_config') as f:
    c = json.load(f)
for name in c.get('providers', {}).keys():
    print(name)
" 2>/dev/null | tr -d '\r')"

  if [[ -z "$providers" ]]; then
    echo "(no providers configured)"
    return
  fi

  # Fetch all provider metadata in a single python3 call to avoid MINGW path
  # issues with repeated python3 invocations via config-lib helpers.
  # Output: provider|enabled|bin|api_key_env|is_default  (one per line)
  local provider_data
  provider_data="$(python3 -c "
import json
with open('$native_config') as f:
    c = json.load(f)
for name, pcfg in c.get('providers', {}).items():
    enabled = 'true' if pcfg.get('enabled', name == 'claude') else 'false'
    cli_bin = pcfg.get('bin', name)
    api_env = pcfg.get('api_key_env', '')
    is_default = 'true' if pcfg.get('default', False) else 'false'
    print(f'{name}|{enabled}|{cli_bin}|{api_env}|{is_default}')
" 2>/dev/null | tr -d '\r')"

  printf "%-12s %-10s %-8s %-20s %-16s %s\n" "PROVIDER" "ENABLED" "CLI" "API_KEY_ENV" "API_KEY" "DRIVER"
  printf "%-12s %-10s %-8s %-20s %-16s %s\n" "--------" "-------" "---" "-----------" "-------" "------"

  while IFS='|' read -r provider enabled bin api_key_env is_default; do
    [[ -z "$provider" ]] && continue
    local api_key_status driver_status cli_status

    api_key_status="$(_check_api_key "$api_key_env")"
    driver_status="$(_has_driver "$provider")"

    if command -v "$bin" >/dev/null 2>&1; then
      cli_status="ok"
    else
      cli_status="missing"
    fi

    local display_enabled="$enabled"
    [[ "$is_default" == "true" ]] && display_enabled="${enabled} *"

    printf "%-12s %-10s %-8s %-20s %-16s %s\n" \
      "$provider" "$display_enabled" "$cli_status" "${api_key_env:--}" "$api_key_status" "$driver_status"
  done <<< "$provider_data"

  echo ""
  echo "* = default provider"
  echo ""

  # Show role->provider mapping summary
  echo "Role -> Provider Mapping"
  echo "------------------------"
  local economy
  economy="$(didio_is_economy)"
  python3 -c "
import json
with open('$native_config') as f:
    c = json.load(f)
economy = '$economy' == 'true'
key = 'models_economy' if economy else 'models'
models = c.get(key, c.get('models', {}))
for role, rcfg in sorted(models.items()):
    provider = rcfg.get('provider', 'claude')
    model = rcfg.get('model', '(default)')
    print(f'  {role:20} -> {provider:10} ({model})')
" 2>/dev/null || echo "  (error reading model config)"
}

llm_test() {
  local provider="${1:-}"
  if [[ -z "$provider" ]]; then
    echo "Usage: didio llm test <provider>" >&2
    echo "Available: claude, codex, openai, gemini" >&2
    exit 1
  fi

  local config
  config="$(didio_find_config)"
  if [[ -z "$config" ]]; then
    echo "No didio.config.json found" >&2
    exit 1
  fi

  # Check if provider exists in config
  local native_config
  native_config="$(_native_path "$config")"
  local exists
  exists="$(python3 -c "
import json
with open('$native_config') as f:
    c = json.load(f)
print('true' if '$provider' in c.get('providers', {}) else 'false')
" 2>/dev/null | tr -d '\r')"
  [[ -z "$exists" ]] && exists="false"

  if [[ "$exists" != "true" ]]; then
    echo "FAIL: provider '$provider' not found in config" >&2
    exit 1
  fi

  # Fetch provider metadata in a single python3 call (MINGW-safe)
  local pmeta
  pmeta="$(python3 -c "
import json
with open('$native_config') as f:
    c = json.load(f)
pcfg = c.get('providers', {}).get('$provider', {})
enabled = 'true' if pcfg.get('enabled', '$provider' == 'claude') else 'false'
cli_bin = pcfg.get('bin', '$provider')
api_env = pcfg.get('api_key_env', '')
print(f'{enabled}|{cli_bin}|{api_env}')
" 2>/dev/null | tr -d '\r')"
  [[ -z "$pmeta" ]] && pmeta="false|$provider|"

  local enabled bin api_key_env driver_status
  IFS='|' read -r enabled bin api_key_env <<< "$pmeta"
  driver_status="$(_has_driver "$provider")"

  echo "Testing provider: $provider"
  echo ""

  local all_ok=true

  # 1. Enabled check
  if [[ "$enabled" == "true" ]]; then
    echo "  [PASS] enabled: true"
  else
    echo "  [INFO] enabled: false (provider is disabled in config)"
  fi

  # 2. Driver check
  if [[ "$driver_status" != "missing" ]]; then
    echo "  [PASS] driver: $driver_status"
  else
    echo "  [FAIL] driver: missing (no ${provider}-driver.sh found)"
    all_ok=false
  fi

  # 3. CLI binary check
  if command -v "$bin" >/dev/null 2>&1; then
    local version_info=""
    # For claude, try to get version
    if [[ "$provider" == "claude" ]]; then
      version_info="$($bin --version 2>/dev/null | head -1 || echo "unknown version")"
      echo "  [PASS] CLI binary: $bin ($version_info)"
    else
      echo "  [PASS] CLI binary: $bin (found on PATH)"
    fi
  else
    # For curl-based providers, curl is almost always available
    if [[ "$bin" == "curl" ]] && command -v curl >/dev/null 2>&1; then
      echo "  [PASS] CLI binary: curl (found on PATH)"
    else
      echo "  [FAIL] CLI binary: $bin (not found on PATH)"
      all_ok=false
    fi
  fi

  # 4. API key check
  if [[ -n "$api_key_env" ]]; then
    if [[ -n "${!api_key_env:-}" ]]; then
      echo "  [PASS] API key: \$$api_key_env is set"
    else
      echo "  [WARN] API key: \$$api_key_env is not set (provider not configured for use)"
      # For non-default providers, missing API key means "not configured"
      if [[ "$provider" != "claude" ]]; then
        echo ""
        echo "Result: NOT CONFIGURED (set \$$api_key_env to enable)"
        return 0
      fi
    fi
  else
    echo "  [INFO] API key: no env var configured"
  fi

  echo ""
  if [[ "$all_ok" == "true" ]]; then
    echo "Result: OK"
  else
    echo "Result: FAIL (see above)"
    return 1
  fi
}

llm_validate() {
  local config
  config="$(didio_find_config)"
  if [[ -z "$config" ]]; then
    echo "No didio.config.json found" >&2
    exit 1
  fi

  echo "Validating model -> provider mappings..."
  echo ""

  local errors=0
  local economy
  economy="$(didio_is_economy)"

  # Get all role -> provider mappings
  local native_config
  native_config="$(_native_path "$config")"
  local mappings
  mappings="$(python3 -c "
import json
with open('$native_config') as f:
    c = json.load(f)
economy = '$economy' == 'true'
key = 'models_economy' if economy else 'models'
models = c.get(key, c.get('models', {}))
providers = c.get('providers', {})
for role, rcfg in sorted(models.items()):
    provider = rcfg.get('provider', 'claude')
    model = rcfg.get('model', '')
    in_providers = provider in providers
    has_driver_config = True  # driver resolution is filesystem-based
    print(f'{role}|{provider}|{model}|{\"true\" if in_providers else \"false\"}')
" 2>/dev/null | tr -d '\r')"

  local project="${PROJECT_ROOT:-$(pwd)}"

  while IFS='|' read -r role provider model in_config; do
    [[ -z "$role" ]] && continue

    local issues=""

    # Check provider is in config
    if [[ "$in_config" != "true" ]]; then
      issues="${issues}provider '$provider' not in config; "
      errors=$((errors + 1))
    fi

    # Check driver exists
    local driver_found=false
    if [[ -x "$project/drivers/${provider}-driver.sh" ]] || \
       [[ -x "$DIDIO_HOME/drivers/${provider}-driver.sh" ]]; then
      driver_found=true
    fi
    if [[ "$driver_found" != "true" ]]; then
      issues="${issues}no driver file; "
      errors=$((errors + 1))
    fi

    if [[ -n "$issues" ]]; then
      printf "  [FAIL] %-20s -> %-10s (%s): %s\n" "$role" "$provider" "$model" "$issues"
    else
      printf "  [OK]   %-20s -> %-10s (%s)\n" "$role" "$provider" "$model"
    fi
  done <<< "$mappings"

  echo ""
  if [[ $errors -gt 0 ]]; then
    echo "Validation FAILED: $errors issue(s) found"
    return 1
  else
    echo "Validation PASSED: all model -> provider mappings are valid"
    return 0
  fi
}

llm_help() {
  cat <<'EOF'
Usage: didio llm <subcommand> [args...]

Subcommands:
  list                Show all configured providers with status
                      (enabled, CLI binary, API key, driver)
  test <provider>     Test provider connectivity and readiness
                      Returns "OK", "NOT CONFIGURED", or "FAIL"
  validate            Check all model->provider mappings resolve to
                      valid providers with driver files
  help                Show this help

Examples:
  didio llm list                    # Show all providers
  didio llm test claude             # Test Claude provider (should be OK)
  didio llm test openai             # Test OpenAI (likely NOT CONFIGURED)
  didio llm validate                # Validate all role mappings

Providers are configured in didio.config.json under "providers".
Each provider needs:
  - A driver script at drivers/<provider>-driver.sh
  - An "enabled: true" flag in config (optional, default false)
  - An API key env var set (for non-Claude providers)

Adding a new provider:
  1. Create drivers/<provider>-driver.sh following DRIVER_CONTRACT.md
  2. Add provider entry to didio.config.json "providers" section
  3. Set the role's "provider" field in "models" section
  4. Run: didio llm validate
EOF
}

case "$SUBCMD" in
  list)     llm_list ;;
  test)     llm_test "$@" ;;
  validate) llm_validate ;;
  help|--help|-h) llm_help ;;
  *)
    echo "didio llm: unknown subcommand '$SUBCMD'. Try 'didio llm help'." >&2
    exit 1
    ;;
esac
