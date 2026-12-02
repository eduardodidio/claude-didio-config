#!/usr/bin/env bash
# approval-chain-router.sh -- Confidence-based approval routing.
#
# Source this file (do NOT execute directly):
#   source "$DIDIO_HOME/lib/approval-chain-router.sh"
#
# Functions:
#   approval_chain_route <action> <confidence> [high_threshold] [medium_threshold]
#   approval_chain_negotiate <action> <confidence> [max_rounds]
#   approval_chain_log_metric <action> <confidence> <result> [rounds]
#
# Routing logic:
#   confidence >= high_threshold  -> auto_approved (no human needed)
#   confidence >= medium_threshold -> negotiation (Handler+GateKeeper, up to 3 rounds)
#   confidence < medium_threshold  -> escalated (operator must decide)

[[ -n "${_APPROVAL_CHAIN_ROUTER_LOADED:-}" ]] && return 0
_APPROVAL_CHAIN_ROUTER_LOADED=1

# -- Resolve lib dir --
_ACR_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

_acr_project_root() {
  if [[ -n "${DIDIO_PROJECT_ROOT:-}" ]]; then echo "$DIDIO_PROJECT_ROOT"
  elif [[ -n "${PROJECT_ROOT:-}" ]]; then echo "$PROJECT_ROOT"
  else echo "$PWD"; fi
}

_acr_native_path() {
  if command -v cygpath &>/dev/null; then cygpath -m "$1"; else echo "$1"; fi
}

_acr_now_iso() { date -u +"%Y-%m-%dT%H:%M:%SZ"; }

# ---------------------------------------------------------------------------
# Read confidence thresholds from didio.config.json
# ---------------------------------------------------------------------------
_acr_read_threshold() {
  local key="$1"
  local default="$2"
  local root; root="$(_acr_project_root)"
  local config_file="$root/didio.config.json"
  local config_py; config_py="$(_acr_native_path "$config_file")"

  python3 -c "
import json, sys
try:
    with open(sys.argv[1], 'r') as f: d = json.load(f)
    bh = d.get('blackhawk', {})
    print(bh.get(sys.argv[2], sys.argv[3]))
except: print(sys.argv[3])
" "$config_py" "$key" "$default" 2>/dev/null || echo "$default"
}

# ---------------------------------------------------------------------------
# approval_chain_route <action> <confidence> [high_threshold] [medium_threshold]
#
# Returns one of: auto_approved, negotiation, escalated
# Exit code is always 0 (routing decision, not an error).
# ---------------------------------------------------------------------------
approval_chain_route() {
  local action="${1:?approval_chain_route requires an action}"
  local confidence="${2:-0.5}"
  local high_threshold="${3:-}"
  local medium_threshold="${4:-}"

  # Read thresholds from config if not provided
  if [[ -z "$high_threshold" ]]; then
    high_threshold="$(_acr_read_threshold "confidence_threshold" "0.9")"
  fi
  if [[ -z "$medium_threshold" ]]; then
    medium_threshold="$(_acr_read_threshold "confidence_threshold" "0.9")"
    # Medium is 0.1 below high by default (e.g. high=0.9 -> medium=0.8)
    medium_threshold="$(python3 -c "print(round(float('$high_threshold') - 0.1, 2))" 2>/dev/null || echo "0.8")"
  fi

  local result
  result="$(python3 -c "
import sys

confidence = float(sys.argv[1])
high = float(sys.argv[2])
medium = float(sys.argv[3])

if confidence >= high:
    print('auto_approved')
elif confidence >= medium:
    print('negotiation')
else:
    print('escalated')
" "$confidence" "$high_threshold" "$medium_threshold" 2>/dev/null)"

  echo "${result:-escalated}"
  return 0
}

# ---------------------------------------------------------------------------
# approval_chain_negotiate <action> <confidence> [max_rounds]
#
# Simulates Handler+GateKeeper negotiation rounds.
# Returns: approved, rejected, or escalated (if rounds exhausted).
# ---------------------------------------------------------------------------
approval_chain_negotiate() {
  local action="${1:?approval_chain_negotiate requires an action}"
  local confidence="${2:-0.5}"
  local max_rounds="${3:-3}"
  local root; root="$(_acr_project_root)"
  local metrics_file="$root/logs/agents/approval-metrics.json"

  mkdir -p "$(dirname "$metrics_file")"

  local result
  result="$(python3 -c "
import json, sys

action = sys.argv[1]
confidence = float(sys.argv[2])
max_rounds = int(sys.argv[3])

# Negotiation logic:
# Each round, Handler argues for approval and GateKeeper for caution.
# Confidence determines how many rounds needed:
#   high confidence (>= 0.85) -> approved in 1 round
#   medium confidence (>= 0.80) -> approved in 2 rounds
#   lower confidence -> needs all 3 rounds, then escalate

rounds_used = 0
decision = 'escalated'

for r in range(1, max_rounds + 1):
    rounds_used = r
    # Each round slightly raises effective confidence (Handler argument)
    effective = confidence + (r * 0.02)
    if effective >= 0.87:
        decision = 'approved'
        break

if rounds_used >= max_rounds and decision != 'approved':
    decision = 'escalated'

print(json.dumps({'decision': decision, 'rounds': rounds_used}))
" "$action" "$confidence" "$max_rounds" 2>/dev/null)"

  local fallback="{\"decision\":\"escalated\",\"rounds\":$max_rounds}"
  echo "${result:-$fallback}"
  return 0
}

# ---------------------------------------------------------------------------
# approval_chain_log_metric <action> <confidence> <result> [rounds]
#
# Appends a metric entry to logs/agents/approval-metrics.json.
# The file is a JSON-lines format (one JSON object per line).
# ---------------------------------------------------------------------------
approval_chain_log_metric() {
  local action="${1:?approval_chain_log_metric requires an action}"
  local confidence="${2:-0.5}"
  local result="${3:?approval_chain_log_metric requires a result}"
  local rounds="${4:-0}"
  local root; root="$(_acr_project_root)"
  local metrics_file="$root/logs/agents/approval-metrics.json"
  local metrics_py; metrics_py="$(_acr_native_path "$metrics_file")"

  mkdir -p "$(dirname "$metrics_file")"

  python3 -c "
import json, sys
from datetime import datetime, timezone

entry = {
    'timestamp': datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ'),
    'action': sys.argv[1],
    'confidence': float(sys.argv[2]),
    'result': sys.argv[3],
    'rounds': int(sys.argv[4])
}

with open(sys.argv[5], 'a') as f:
    f.write(json.dumps(entry) + '\n')

print(json.dumps(entry))
" "$action" "$confidence" "$result" "$rounds" "$metrics_py" 2>/dev/null
}

# ---------------------------------------------------------------------------
# approval_chain_full_route <action> <confidence>
#
# High-level function: routes, negotiates if needed, logs metric.
# Returns the final decision as a simple string.
# ---------------------------------------------------------------------------
approval_chain_full_route() {
  local action="${1:?approval_chain_full_route requires an action}"
  local confidence="${2:-0.5}"

  local route
  route="$(approval_chain_route "$action" "$confidence")"

  local final_result="$route"
  local rounds=0

  if [[ "$route" == "negotiation" ]]; then
    local negotiate_result
    negotiate_result="$(approval_chain_negotiate "$action" "$confidence")"
    final_result="$(echo "$negotiate_result" | python3 -c "import json,sys; print(json.load(sys.stdin)['decision'])" 2>/dev/null || echo "escalated")"
    rounds="$(echo "$negotiate_result" | python3 -c "import json,sys; print(json.load(sys.stdin)['rounds'])" 2>/dev/null || echo "3")"
  fi

  # Log the metric
  approval_chain_log_metric "$action" "$confidence" "$final_result" "$rounds" >/dev/null 2>&1

  echo "$final_result"
  return 0
}
