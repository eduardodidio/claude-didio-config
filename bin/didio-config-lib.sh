#!/usr/bin/env bash
# didio-config-lib.sh — shared config library for claude-didio-config
#
# Source this file (do NOT execute it directly):
#   source "${DIDIO_HOME}/bin/didio-config-lib.sh"
#
# Reads configuration from didio.config.json (project root first, then
# DIDIO_HOME fallback). All functions use python3 for JSON parsing (already
# a dependency of the framework).

# Locate the config file: project root first, then global fallback.
didio_find_config() {
  local project="${PROJECT_ROOT:-$(pwd)}"
  if [[ -f "$project/didio.config.json" ]]; then
    echo "$project/didio.config.json"
  elif [[ -f "${DIDIO_HOME:-$HOME/.claude-didio-config}/didio.config.json" ]]; then
    echo "${DIDIO_HOME:-$HOME/.claude-didio-config}/didio.config.json"
  else
    echo ""
  fi
}

# Read a top-level key from config. Returns empty string if not found.
didio_read_config() {
  local key="$1"
  local config
  config="$(didio_find_config)"
  [[ -z "$config" ]] && return 0
  python3 -c "
import json, sys
with open('$config') as f:
    c = json.load(f)
v = c.get('$key', '')
if isinstance(v, bool):
    print('true' if v else 'false')
elif isinstance(v, (dict, list)):
    print(json.dumps(v))
else:
    print(v)
" 2>/dev/null || true
}

# Write a top-level key to the project config file.
didio_write_config() {
  local key="$1"
  local value="$2"
  local project="${PROJECT_ROOT:-$(pwd)}"
  local config="$project/didio.config.json"

  if [[ ! -f "$config" ]]; then
    cp "${DIDIO_HOME:-$HOME/.claude-didio-config}/templates/didio.config.json" "$config" 2>/dev/null || \
    echo '{}' > "$config"
  fi

  python3 -c "
import json, sys
path, key, raw = '$config', '$key', '$value'
with open(path) as f:
    c = json.load(f)
# Detect type: bool, int, or string
if raw in ('true', 'false'):
    c[key] = raw == 'true'
elif raw.isdigit():
    c[key] = int(raw)
else:
    c[key] = raw
with open(path, 'w') as f:
    json.dump(c, f, indent=2)
    f.write('\n')
" 2>/dev/null
}

# Returns the --model value for a given role, respecting economy mode.
didio_model_for_role() {
  local role="$1"
  local config
  config="$(didio_find_config)"
  [[ -z "$config" ]] && return 0
  python3 -c "
import json
with open('$config') as f:
    c = json.load(f)
economy = c.get('economy', False)
key = 'models_economy' if economy else 'models'
models = c.get(key, c.get('models', {}))
role_cfg = models.get('$role', {})
print(role_cfg.get('model', ''))
" 2>/dev/null || true
}

# Returns the provider for a given role, respecting economy mode. Default "claude".
didio_provider_for_role() {
  local role="$1"
  local config
  config="$(didio_find_config)"
  [[ -z "$config" ]] && echo "claude" && return 0
  python3 -c "
import json
with open('$config') as f:
    c = json.load(f)
economy = c.get('economy', False)
key = 'models_economy' if economy else 'models'
models = c.get(key, c.get('models', {}))
role_cfg = models.get('$role', {})
print(role_cfg.get('provider', 'claude'))
" 2>/dev/null || echo "claude"
}

# Returns "true" or "false" for whether a provider is enabled. Default "false".
# Claude is special-cased: enabled by default even if the field is absent.
didio_provider_enabled() {
  local provider="$1"
  local config
  config="$(didio_find_config)"
  [[ -z "$config" ]] && { [[ "$provider" == "claude" ]] && echo "true" || echo "false"; return 0; }
  python3 -c "
import json
with open('$config') as f:
    c = json.load(f)
providers = c.get('providers', {})
pcfg = providers.get('$provider', {})
default = True if '$provider' == 'claude' else False
print('true' if pcfg.get('enabled', default) else 'false')
" 2>/dev/null || { [[ "$provider" == "claude" ]] && echo "true" || echo "false"; }
}

# Returns the env var name that holds the API key for a provider.
# Default: empty string (no API key configured).
didio_provider_api_key_env() {
  local provider="$1"
  local config
  config="$(didio_find_config)"
  [[ -z "$config" ]] && echo "" && return 0
  python3 -c "
import json
with open('$config') as f:
    c = json.load(f)
providers = c.get('providers', {})
pcfg = providers.get('$provider', {})
print(pcfg.get('api_key_env', ''))
" 2>/dev/null || echo ""
}

# Returns the base URL for a provider. Default: empty string.
didio_provider_base_url() {
  local provider="$1"
  local config
  config="$(didio_find_config)"
  [[ -z "$config" ]] && echo "" && return 0
  python3 -c "
import json
with open('$config') as f:
    c = json.load(f)
providers = c.get('providers', {})
pcfg = providers.get('$provider', {})
print(pcfg.get('base_url', ''))
" 2>/dev/null || echo ""
}

# Returns the CLI binary for a given provider. Default = the provider name itself.
didio_provider_bin() {
  local provider="$1"
  local config
  config="$(didio_find_config)"
  [[ -z "$config" ]] && echo "$provider" && return 0
  python3 -c "
import json
with open('$config') as f:
    c = json.load(f)
providers = c.get('providers', {})
provider_cfg = providers.get('$provider', {})
print(provider_cfg.get('bin', '$provider'))
" 2>/dev/null || echo "$provider"
}

# Returns the provider-correct model id for a given role, respecting economy
# mode. The model id is already provider-namespaced by the config author; this
# helper exists so callers don't assume Claude tiers.
didio_provider_model_for_role() {
  didio_model_for_role "$1"
}

# Returns the --fallback-model value for a given role, respecting economy mode.
didio_fallback_for_role() {
  local role="$1"
  local config
  config="$(didio_find_config)"
  [[ -z "$config" ]] && return 0
  python3 -c "
import json
with open('$config') as f:
    c = json.load(f)
economy = c.get('economy', False)
key = 'models_economy' if economy else 'models'
models = c.get(key, c.get('models', {}))
role_cfg = models.get('$role', {})
print(role_cfg.get('fallback', ''))
" 2>/dev/null || true
}

# Returns the --effort value for a given role. Only consults the main `models`
# block — economy mode (Haiku) deliberately ignores effort. Returns empty string
# if role has no effort field or if config is missing.
didio_effort_for_role() {
  local role="$1"
  local config
  config="$(didio_find_config)"
  [[ -z "$config" ]] && return 0
  python3 -c "
import json
with open('$config') as f:
    c = json.load(f)
economy = c.get('economy', False)
# Economy mode uses Haiku — deliberately ignore any effort override.
if economy:
    print('')
else:
    role_cfg = c.get('models', {}).get('$role', {})
    print(role_cfg.get('effort', ''))
" 2>/dev/null || true
}

# Returns max parallel agents. Turbo mode overrides to 0 (unlimited).
didio_max_parallel() {
  local config
  config="$(didio_find_config)"
  [[ -z "$config" ]] && echo "0" && return 0
  python3 -c "
import json
with open('$config') as f:
    c = json.load(f)
turbo = c.get('turbo', False)
if turbo:
    print(0)
else:
    print(c.get('max_parallel', 0))
" 2>/dev/null || echo "0"
}

# Returns "true" or "false".
didio_is_turbo() {
  local val
  val="$(didio_read_config turbo)"
  echo "${val:-false}"
}

# Returns "true" or "false".
didio_is_economy() {
  local val
  val="$(didio_read_config economy)"
  echo "${val:-false}"
}

# Returns "true" or "false". Default false (conservative: opt-in).
didio_second_brain_enabled() {
  local config
  config="$(didio_find_config)"
  [[ -z "$config" ]] && echo "false" && return 0
  python3 -c "
import json
with open('$config') as f: c = json.load(f)
sb = c.get('second_brain', {})
print('true' if sb.get('enabled', False) else 'false')
" 2>/dev/null || echo "false"
}

# Read a nested key using dot-path (e.g. "session_guard.hard_pct").
# Prints the resolved value, or the supplied default if any path segment is
# missing. Scalars print as JSON-free text; objects/arrays print as JSON.
didio_read_config_path() {
  local key_path="$1"
  local default_val="${2:-}"
  local config
  config="$(didio_find_config)"
  [[ -z "$config" ]] && echo "$default_val" && return 0
  python3 - "$config" "$key_path" "$default_val" <<'PY' 2>/dev/null || echo "$default_val"
import json, sys
path, kp, dv = sys.argv[1], sys.argv[2], sys.argv[3]
try:
    with open(path) as f:
        c = json.load(f)
except Exception:
    print(dv); sys.exit(0)
v = c
for part in kp.split('.'):
    if isinstance(v, dict) and part in v:
        v = v[part]
    else:
        print(dv); sys.exit(0)
if isinstance(v, bool):
    print('true' if v else 'false')
elif isinstance(v, (dict, list)):
    print(json.dumps(v))
else:
    print(v)
PY
}

# Returns "true" or "false". Default false (opt-in).
didio_handler_enabled() {
  didio_read_config_path 'meta_agents.handler.enabled' 'false'
}

# Returns "true" or "false". Default false (opt-in).
didio_gatekeeper_enabled() {
  didio_read_config_path 'meta_agents.gatekeeper.enabled' 'false'
}

# Backward-compat aliases — call the new canonical functions.
didio_t800_enabled() {
  didio_handler_enabled
}

didio_t1000_enabled() {
  didio_gatekeeper_enabled
}

# Returns "true" or "false". Default true.
didio_auto_governance() {
  didio_read_config_path 'meta_agents.handler.auto_governance' 'true'
}

# Returns the review mode for GateKeeper. Default "post-decision".
didio_governance_review_mode() {
  didio_read_config_path 'meta_agents.gatekeeper.review_mode' 'post-decision'
}

# Returns the display name for Handler from persona config. Default "Handler".
didio_handler_name() {
  didio_read_config_path 'persona.handler_name' 'Handler'
}

# Returns the display name for GateKeeper from persona config. Default "GateKeeper".
didio_gatekeeper_name() {
  didio_read_config_path 'persona.gatekeeper_name' 'GateKeeper'
}

# Returns "true" or "false". Default true (if the config section exists but
# the key is missing, assume fallback is safe).
didio_second_brain_fallback() {
  local config
  config="$(didio_find_config)"
  [[ -z "$config" ]] && echo "true" && return 0
  python3 -c "
import json
with open('$config') as f: c = json.load(f)
sb = c.get('second_brain', {})
print('true' if sb.get('fallback_to_local', True) else 'false')
" 2>/dev/null || echo "true"
}

# Resolve the absolute path to a local didio-second-brain-claude install.
# Precedence:
#   1. $DIDIO_SECOND_BRAIN_HOME (if set and points to a dir containing .git)
#   2. didio.config.json second_brain.home (resolved via didio_read_config_path)
#   3. Heuristic search of $HOME/didio-second-brain-claude, $HOME/.claude-second-brain
# Returns absolute path on stdout, or empty string. Never errors.
didio_second_brain_home() {
  if [[ -n "${DIDIO_SECOND_BRAIN_HOME:-}" && -d "$DIDIO_SECOND_BRAIN_HOME/.git" ]]; then
    echo "$DIDIO_SECOND_BRAIN_HOME"
    return 0
  fi
  local from_config
  from_config="$(didio_read_config_path 'second_brain.home' '')"
  if [[ -n "$from_config" && -d "$from_config/.git" ]]; then
    echo "$from_config"
    return 0
  fi
  local candidate
  for candidate in "$HOME/didio-second-brain-claude" "$HOME/.claude-second-brain"; do
    if [[ -d "$candidate/.git" ]]; then
      echo "$candidate"
      return 0
    fi
  done
  echo ""
}

# Returns "true" iff didio_second_brain_home resolves AND the expected
# hook layout is present at that path. Used by smoke + skill.
didio_second_brain_installed() {
  local home
  home="$(didio_second_brain_home)"
  if [[ -n "$home" && -f "$home/patterns/hooks/stop-session-summary/hook.sh" ]]; then
    echo "true"
  else
    echo "false"
  fi
}

# Returns "true" or "false". Default false (opt-in).
didio_graphify_enabled() {
  didio_read_config_path 'graphify.enabled' 'false'
}

# Returns the Graphify output directory. Default "graphify-out".
didio_graphify_output_dir() {
  didio_read_config_path 'graphify.output_dir' 'graphify-out'
}

# Returns "true" or "false". Default false (opt-in).
didio_rtk_enabled() {
  didio_read_config_path 'rtk.enabled' 'false'
}

# Print a summary of current config (for menu display).
didio_config_summary() {
  local config
  config="$(didio_find_config)"
  if [[ -z "$config" ]]; then
    echo "  [nenhum didio.config.json encontrado]"
    return
  fi
  python3 -c "
import json
with open('$config') as f:
    c = json.load(f)

badges = []
if c.get('turbo', False): badges.append('TURBO')
if c.get('economy', False): badges.append('ECONOMY')

economy = c.get('economy', False)
key = 'models_economy' if economy else 'models'
models = c.get(key, c.get('models', {}))
mp = 0 if c.get('turbo', False) else c.get('max_parallel', 0)

badge_str = ' '.join(f'[{b}]' for b in badges) if badges else '[STANDARD]'
mp_str = 'ilimitado' if mp == 0 else str(mp)

print(f'  Modo: {badge_str}')
print(f'  Paralelismo max: {mp_str}')
for role in ['architect', 'developer', 'techlead', 'qa']:
    m = models.get(role, {})
    line = f'    {role:10} -> {m.get(\"model\", \"?\")} (fallback: {m.get(\"fallback\", \"?\")}'
    eff = m.get('effort', '')
    if eff and not economy:
        line += f', effort: {eff}'
    line += ')'
    print(line)
" 2>/dev/null || echo "  [erro lendo config]"
}

# Resolve the feature directory for a given feature ID.
# Prints the path to stdout; returns 1 if not found.
didio_find_feature_dir() {
  local feature="${1:?feature-id required (e.g. F01)}"
  local project="${PROJECT_ROOT:-$(pwd)}"
  local match
  match=$(find "$project/tasks/features" -maxdepth 1 -type d -name "${feature}-*" 2>/dev/null | head -n1)
  if [[ -n "$match" ]]; then
    echo "$match"
    return 0
  fi
  return 1
}

# --- Black Hawk Alpha helpers ---

# Returns "true" or "false". Default true.
didio_blackhawk_enabled() {
  didio_read_config_path 'blackhawk.enabled' 'true'
}

# Returns "true" or "false". Default true.
didio_blackhawk_auto_triage() {
  didio_read_config_path 'blackhawk.auto_triage' 'true'
}

# Returns triage interval in minutes. Default 30.
didio_blackhawk_triage_interval() {
  didio_read_config_path 'blackhawk.triage_interval_minutes' '30'
}

# Returns max concurrent promotions. Default 2.
didio_blackhawk_max_promotions() {
  didio_read_config_path 'blackhawk.max_concurrent_promotions' '2'
}

# Returns blackhawk.knowledge_sources as a JSON array. Default '["adr", "learnings", "retrospectives"]'.
didio_blackhawk_knowledge_sources() {
  didio_read_config_path 'blackhawk.knowledge_sources' '["adr", "learnings", "retrospectives"]'
}

# --- Black Hawk Desktop helpers ---

# Returns "true" or "false". Default true.
didio_blackhawk_auto_launch() {
  didio_read_config_path 'blackhawk.auto_launch' 'true'
}

# Returns "true" or "false". Default false.
didio_blackhawk_silent_mode() {
  didio_read_config_path 'blackhawk.silent_mode' 'false'
}

# Returns the custom avatar path. Default "" (use built-in).
didio_blackhawk_avatar_path() {
  didio_read_config_path 'blackhawk.avatar_path' ''
}

# Returns chat history retention in days. Default 30.
didio_blackhawk_chat_history_days() {
  didio_read_config_path 'blackhawk.chat_history_days' '30'
}

# --- Backward-compat aliases (Overlord -> Black Hawk) ---
didio_overlord_enabled()           { didio_blackhawk_enabled; }
didio_overlord_auto_triage()       { didio_blackhawk_auto_triage; }
didio_overlord_triage_interval()   { didio_blackhawk_triage_interval; }
didio_overlord_max_promotions()    { didio_blackhawk_max_promotions; }
didio_overlord_knowledge_sources() { didio_blackhawk_knowledge_sources; }
didio_overlord_auto_launch()       { didio_blackhawk_auto_launch; }
didio_overlord_silent_mode()       { didio_blackhawk_silent_mode; }
didio_overlord_avatar_path()       { didio_blackhawk_avatar_path; }
didio_overlord_chat_history_days() { didio_blackhawk_chat_history_days; }

# --- Negotiation helpers ---

# Returns negotiation.max_rounds. Default 3.
didio_negotiation_max_rounds() {
  didio_read_config_path 'negotiation.max_rounds' '3'
}

# Returns "true" or "false". Default true.
didio_post_work_review_enabled() {
  didio_read_config_path 'negotiation.post_work_review' 'true'
}

# --- Pipeline helpers ---

# Returns "true" or "false". Default true.
didio_pipeline_autonomous() {
  didio_read_config_path 'pipeline.autonomous' 'true'
}

# Returns the pipeline signal directory. Default "logs/agents/signals".
didio_pipeline_signal_dir() {
  didio_read_config_path 'pipeline.signal_dir' 'logs/agents/signals'
}

# --- Token monitor helpers ---

# Returns "true" or "false". Default true.
didio_token_monitor_enabled() {
  didio_read_config_path 'token_monitor.enabled' 'true'
}

# Returns token_monitor.check_interval_minutes. Default 10.
didio_token_monitor_interval() {
  didio_read_config_path 'token_monitor.check_interval_minutes' '10'
}

# Recommended parallelism for a model tier.
didio_recommend_parallel() {
  local model="${1:-sonnet}"
  case "$model" in
    opus*)  echo "3-4 (modelo pesado, alto custo)" ;;
    sonnet*) echo "5-8 (equilibrio custo/qualidade)" ;;
    haiku*) echo "8-12 (leve e rapido)" ;;
    *)      echo "5-8 (padrao)" ;;
  esac
}
