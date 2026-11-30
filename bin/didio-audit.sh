#!/usr/bin/env bash
# didio-audit.sh -- Audit Trail CLI for immutable action logging + compliance.
set -euo pipefail

DIDIO_HOME="${DIDIO_HOME:-$HOME/.claude-didio-config}"

_resolve_lib() {
  local name="$1"
  if [[ -f "$PWD/$name" ]]; then echo "$PWD/$name"
  elif [[ -f "$DIDIO_HOME/$name" ]]; then echo "$DIDIO_HOME/$name"
  else echo ""; fi
}

AUDIT_LIB="$(_resolve_lib lib/audit-trail.sh)"

if [[ -z "$AUDIT_LIB" ]]; then echo "[audit] audit-trail library not found" >&2; exit 2; fi

# shellcheck disable=SC1090
source "$AUDIT_LIB"

SUBCMD="${1:-scan}"
shift || true

if [[ "$SUBCMD" == "--help" || "$SUBCMD" == "-h" || "$SUBCMD" == "help" ]]; then
  cat <<'EOF'
USAGE:
  didio audit <subcommand> [OPTIONS]

SUBCOMMANDS:
  scan       Run all 4 audit scanners and produce JSON report (default)
  log        Add an audit entry: didio audit log <actor> <action> <target> [detail]
  report     Generate human-readable compliance report
  verify     Verify hash chain integrity
  tail       Show recent audit entries (default: last 10)

OPTIONS:
  --dry-run      Scan and report but do NOT create War Room cards
  --json         Output raw JSON (for tail)
EOF
  exit 0
fi

PROJECT_ROOT="${DIDIO_PROJECT_ROOT:-$PWD}"

if ! command -v python3 &>/dev/null; then echo "[audit] python3 not found" >&2; exit 2; fi

DRY_RUN=0; JSON_OUT=0
remaining_args=()
for arg in "$@"; do
  case "$arg" in
    --dry-run) DRY_RUN=1 ;;
    --json) JSON_OUT=1 ;;
    *) remaining_args+=("$arg") ;;
  esac
done
set -- "${remaining_args[@]+${remaining_args[@]}}"

case "$SUBCMD" in
  scan)
    if [[ $DRY_RUN -eq 1 ]]; then audit_scan_all --dry-run
    else audit_scan_all; fi
    ;;
  log)
    actor="${1:?Usage: didio audit log <actor> <action> <target> [detail]}"
    action="${2:?Usage: didio audit log <actor> <action> <target> [detail]}"
    target="${3:?Usage: didio audit log <actor> <action> <target> [detail]}"
    detail="${4:-}"
    result="$(audit_log "$actor" "$action" "$target" "$detail")"
    if [[ $JSON_OUT -eq 1 ]]; then
      echo "$result"
    else
      echo "[audit] Entry logged: $action on $target by $actor"
    fi
    ;;
  report)
    audit_generate_compliance_report
    ;;
  verify)
    audit_verify_chain
    ;;
  tail)
    count="${1:-10}"
    trail_file="$PROJECT_ROOT/logs/audit/audit-trail.jsonl"
    if [[ ! -f "$trail_file" ]]; then
      echo "[audit] No audit trail found at $trail_file"
      exit 0
    fi
    if [[ $JSON_OUT -eq 1 ]]; then
      tail -n "$count" "$trail_file"
    else
      python3 -c "
import json, sys

trail_file = sys.argv[1]
count = int(sys.argv[2])

with open(trail_file, 'r') as f:
    lines = [l.strip() for l in f if l.strip()]

for line in lines[-count:]:
    try:
        e = json.loads(line)
        ts = e.get('timestamp', '?')[:19]
        actor = e.get('actor', '?')
        action = e.get('action', '?')
        target = e.get('target', '?')
        detail = e.get('detail', '')
        seq = e.get('seq', '?')
        d = f' -- {detail}' if detail else ''
        print(f'[{seq:>4}] {ts}  {actor:<15} {action:<20} {target}{d}')
    except:
        print(f'  (unparseable line)')
" "$trail_file" "$count"
    fi
    ;;
  *)
    echo "[audit] Unknown subcommand: $SUBCMD. Try 'didio audit help'." >&2
    exit 1
    ;;
esac
