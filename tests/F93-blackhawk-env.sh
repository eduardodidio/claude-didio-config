#!/usr/bin/env bash
# F93-T08 — blackhawk status/queue/triage sem PROJECT_ROOT exportado e fora da raiz do framework (TAP)
set -euo pipefail

WT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/proj/logs/warroom"

n=0; fail=0
ok()  { n=$((n+1)); echo "ok $n - $1"; }
nok() { n=$((n+1)); fail=$((fail+1)); echo "not ok $n - $1"; [[ -n "${2:-}" ]] && echo "# $2"; return 0; }

echo "TAP version 13"
echo "1..9"

run() { # run <nome-da-saida> -- comando...   (stdout em $TMP/<nome>.out, stderr em .err)
  local name="$1"; shift
  set +e; (cd "$TMP/proj" && "$@") >"$TMP/$name.out" 2>"$TMP/$name.err"; RC=$?; set -e
}

for sub in status queue; do
  run "$sub" env -u PROJECT_ROOT -u DIDIO_PROJECT_ROOT DIDIO_SKIP_VALIDATION=1 DIDIO_HOME="$WT" bash "$WT/bin/didio" blackhawk "$sub"
  if [[ $RC -eq 0 ]]; then ok "$sub sem PROJECT_ROOT sai 0"; else nok "$sub sem PROJECT_ROOT sai 0" "rc=$RC"; fi
  if ! grep -q "unbound variable" "$TMP/$sub.err"; then ok "$sub sem 'unbound variable'"; else nok "$sub sem 'unbound variable'" "$(cat "$TMP/$sub.err")"; fi
done
# limite: sem logs/warroom/scheduler-state → informa vazio
if grep -q "No scheduler state found" "$TMP/status.out"; then ok "status informa vazio sem estado"; else nok "status informa vazio sem estado"; fi

# edge: DIDIO_PROJECT_ROOT é usado quando PROJECT_ROOT ausente
mkdir -p "$TMP/alt/logs/agents"
echo '{"status":"idle","queue":[]}' > "$TMP/alt/logs/agents/scheduler-state.json"
run alt env -u PROJECT_ROOT DIDIO_PROJECT_ROOT="$TMP/alt" DIDIO_SKIP_VALIDATION=1 DIDIO_HOME="$WT" bash "$WT/bin/didio" blackhawk status
if [[ $RC -eq 0 ]] && grep -q "Scheduler Status: idle" "$TMP/alt.out"; then ok "DIDIO_PROJECT_ROOT respeitado"; else nok "DIDIO_PROJECT_ROOT respeitado" "rc=$RC"; fi

# edge: PROJECT_ROOT exportado continua respeitado
run exp env PROJECT_ROOT="$TMP/alt" DIDIO_SKIP_VALIDATION=1 DIDIO_HOME="$WT" bash "$WT/bin/didio" blackhawk status
if [[ $RC -eq 0 ]] && grep -q "Scheduler Status: idle" "$TMP/exp.out"; then ok "PROJECT_ROOT exportado respeitado"; else nok "PROJECT_ROOT exportado respeitado" "rc=$RC"; fi

# triage --help (inócuo: só imprime ajuda) fora da worktree, libs via DIDIO_HOME
run tri env -u PROJECT_ROOT -u DIDIO_PROJECT_ROOT DIDIO_HOME="$WT" bash "$WT/bin/didio-blackhawk-triage.sh" --help
if [[ $RC -eq 0 ]] && grep -q "USAGE" "$TMP/tri.out"; then ok "triage --help resolve libs por DIDIO_HOME"; else nok "triage --help resolve libs por DIDIO_HOME" "rc=$RC $(cat "$TMP/tri.err")"; fi

# erro: DIDIO_HOME inexistente → mensagem clara, exit != 0, sem 'unbound'
run bad env -u PROJECT_ROOT -u DIDIO_PROJECT_ROOT DIDIO_HOME="$TMP/nao-existe" bash "$WT/bin/didio-blackhawk-triage.sh" --help
if [[ $RC -ne 0 ]] && ! grep -q "unbound variable" "$TMP/bad.err" && grep -q "not found" "$TMP/bad.err"; then ok "DIDIO_HOME inexistente → erro claro"; else nok "DIDIO_HOME inexistente → erro claro" "rc=$RC $(cat "$TMP/bad.err")"; fi

[[ $fail -eq 0 ]]
