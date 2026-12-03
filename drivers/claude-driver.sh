#!/usr/bin/env bash
#
# claude-driver.sh — Claude Code execution driver.
#
# Reproduces today's `claude -p` invocation verbatim (see
# tasks/features/F01-multi-model-providers/_brief/01-execution-provider-abstraction.md,
# "Current invocation"). Consumes the driver contract env vars defined in
# drivers/DRIVER_CONTRACT.md (F01-T02): DIDIO_PROMPT, DIDIO_MODEL,
# DIDIO_FALLBACK, DIDIO_EFFORT, DIDIO_LOG_FILE, DIDIO_ROLE, DIDIO_FEATURE,
# DIDIO_TASK_ID.
#
# AC3 fidelity: this reproduces the CURRENT didio-spawn-agent.sh invocation
# byte-for-byte, which DOES pass --effort (when DIDIO_EFFORT is set) and
# --allowedTools. (The F01 plan was written against an older snapshot that
# lacked these flags; preserving today's real behavior is what AC3 requires.)

set -uo pipefail

# Allow spawning claude CLI from within a Claude Code session. The env var
# CLAUDECODE is set by the parent session and triggers a "nested session"
# guard. Unsetting it is safe here because the driver runs in its own process
# with an isolated prompt — no shared runtime resources.
unset CLAUDECODE 2>/dev/null || true

# 2026-09-21 — O prompt passa por STDIN, nao mais por argv.
#
# Motivo: `claude -p "$DIDIO_PROMPT"` colocava o prompt inteiro na linha de
# comando. No Windows o limite e ~32 KB, e o prompt do GateKeeper (texto do
# papel + o JSON da decisao inteiro) o ultrapassa. O sintoma era
# `claude: Argument list too long` seguido de `exit 126` — o defeito D1 em
# claude_zuul/logs/decisions/D-20260918-001-resolucao.md.
#
# `-p` fica por ULTIMO de proposito: sem argumento posicional e com stdin
# redirecionado, o prompt vem do pipe. O restante da invocacao e identico.

set +e
printf '%s' "$DIDIO_PROMPT" | claude \
  --output-format stream-json \
  --verbose \
  ${DIDIO_MODEL:+--model "$DIDIO_MODEL"} \
  ${DIDIO_FALLBACK:+--fallback-model "$DIDIO_FALLBACK"} \
  ${DIDIO_EFFORT:+--effort "$DIDIO_EFFORT"} \
  --dangerously-skip-permissions \
  --allowedTools "Edit Write MultiEdit Read Bash Glob Grep" \
  -p \
  > "$DIDIO_LOG_FILE" 2>&1
EXIT_CODE=$?
set -e

exit $EXIT_CODE
