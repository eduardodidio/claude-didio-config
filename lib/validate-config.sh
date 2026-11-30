#!/usr/bin/env bash
# lib/validate-config.sh — Config validation for didio.config.json
# Source this file and call validate_config "$CONFIG_PATH"
# Returns 0 if no errors (warnings OK), 1 if any errors.
#
# F49: Config Validation at Startup

# Known top-level keys (forward-compatible: unknown keys are WARN, not ERROR)
_KNOWN_TOPLEVEL_KEYS='turbo economy max_parallel providers models models_economy retrospective second_brain session_guard sharding tea meta_agents research poc graphify rtk persona negotiation pipeline token_monitor blackhawk mesh dob vm cicd plugins audit auto_healing sla integrations rbac multi_project demo routing marketplace tuning tui test_runner predictive_scheduler telemetry nl_board cost_optimizer workflows cross_learning experiments rollback health approval_chains'

validate_config() {
  local config_path="${1:?validate_config requires a config file path}"
  local _diag _errors=0 _warnings=0

  if [[ ! -f "$config_path" ]]; then
    echo "WARN: config file not found: $config_path" >&2
    return 0
  fi

  # Validate JSON syntax first
  if ! jq empty "$config_path" 2>/dev/null; then
    echo "ERROR: invalid JSON in $config_path" >&2
    return 1
  fi

  # Single jq invocation that outputs all diagnostics
  _diag="$(jq -r --arg known "$_KNOWN_TOPLEVEL_KEYS" '
    def check_type($path; $expected):
      getpath($path | split(".")) as $val |
      if $val == null then empty
      elif $expected == "boolean" and ($val | type) != "boolean" then
        "WARN: \"\($path)\" should be boolean, got \($val | type)"
      elif $expected == "number" and ($val | type) != "number" then
        "WARN: \"\($path)\" should be number, got \($val | type)"
      elif $expected == "string" and ($val | type) != "string" then
        "WARN: \"\($path)\" should be string, got \($val | type)"
      elif $expected == "array" and ($val | type) != "array" then
        "WARN: \"\($path)\" should be array, got \($val | type)"
      else empty
      end;

    # Required keys (ERROR if missing)
    (if .models == null then "ERROR: missing required key \"models\"" else empty end),
    (if .models != null and (.models | type) != "object" then "ERROR: \"models\" should be object, got \(.models | type)" else empty end),
    (if .models != null and (.models | type) == "object" and .models.architect == null then "ERROR: missing required key \"models.architect\"" else empty end),
    (if .providers == null then "ERROR: missing required key \"providers\"" else empty end),
    (if .providers != null and (.providers | type) != "object" then "ERROR: \"providers\" should be object, got \(.providers | type)" else empty end),
    (if .providers != null and (.providers | type) == "object" and (.providers | length) == 0 then "ERROR: \"providers\" must have at least one entry" else empty end),

    # Boolean type checks
    check_type("turbo"; "boolean"),
    check_type("economy"; "boolean"),
    check_type("sharding.enabled"; "boolean"),
    check_type("tea.enabled"; "boolean"),
    check_type("graphify.enabled"; "boolean"),
    check_type("rtk.enabled"; "boolean"),
    check_type("dob.enabled"; "boolean"),
    check_type("mesh.enabled"; "boolean"),
    check_type("pipeline.autonomous"; "boolean"),
    check_type("blackhawk.enabled"; "boolean"),
    check_type("blackhawk.auto_advance"; "boolean"),

    # Number type checks
    check_type("max_parallel"; "number"),
    check_type("session_guard.soft_pct"; "number"),
    check_type("session_guard.hard_pct"; "number"),
    check_type("blackhawk.auto_confidence_threshold"; "number"),
    check_type("blackhawk.auto_interval_minutes"; "number"),
    check_type("negotiation.max_rounds"; "number"),
    check_type("research.web_search_budget"; "number"),

    # String type checks
    check_type("persona.theme"; "string"),

    # Array type checks
    check_type("blackhawk.knowledge_sources"; "array"),

    # Unknown top-level keys
    ($known | split(" ")) as $kl |
    (keys[] | select(. as $k | $kl | index($k) | not) |
      "WARN: unknown top-level key \"\(.)\"")
  ' "$config_path" 2>/dev/null)"

  if [[ -z "$_diag" ]]; then
    return 0
  fi

  # Count errors and warnings, print to stderr
  while IFS= read -r line; do
    if [[ "$line" == ERROR:* ]]; then
      _errors=$((_errors + 1))
    elif [[ "$line" == WARN:* ]]; then
      _warnings=$((_warnings + 1))
    fi
    echo "$line" >&2
  done <<< "$_diag"

  if [[ $_errors -gt 0 ]]; then
    echo "Config validation: $_errors error(s), $_warnings warning(s)" >&2
    return 1
  fi

  return 0
}

validate_config_quiet() {
  local config_path="${1:?validate_config_quiet requires a config file path}"
  validate_config "$config_path" 2>/dev/null
}
