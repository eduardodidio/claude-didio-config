#!/usr/bin/env bash
# demo-recorder.sh -- Video demo recorder library for scripted walkthroughs.
#
# Source this file (do NOT execute directly):
#   source "$DIDIO_HOME/lib/demo-recorder.sh"
#
# Core functions:
#   demo_init_session <session_name>          Create session dir + metadata
#   demo_record_step <num> <title> <command>  Execute & capture a command
#   demo_record_narration <num> <text>        Add narration to a step
#   demo_record_screenshot <num> <desc>       Mark visual element on a step
#   demo_finish_session                       Finalize metadata + totals
#   demo_generate_markdown                    Generate walkthrough.md
#   demo_generate_html                        Generate walkthrough.html
#   demo_list_sessions                        List all sessions
#
# Scanner functions (squad integration):
#   _demo_scan_sessions                       Scan sessions, report stats
#   _demo_scan_coverage                       Check feature demo coverage

# -- Resolve lib dir --
_DEMO_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export PYTHONPATH="${_DEMO_LIB_DIR}${PYTHONPATH:+:$PYTHONPATH}"

_demo_project_root() {
  if [[ -n "${DIDIO_PROJECT_ROOT:-}" ]]; then echo "$DIDIO_PROJECT_ROOT"
  elif [[ -n "${PROJECT_ROOT:-}" ]]; then echo "$PROJECT_ROOT"
  else echo "$PWD"; fi
}

_demo_native_path() {
  if command -v cygpath &>/dev/null; then cygpath -m "$1"; else echo "$1"; fi
}

_demo_now_iso() { date -u +"%Y-%m-%dT%H:%M:%SZ"; }
_demo_timestamp_id() { date -u +"%Y%m%d-%H%M%S"; }

# Session state variables
_DEMO_SESSION_NAME=""
_DEMO_SESSION_DIR=""
_DEMO_SESSION_STARTED=""
_DEMO_STEP_COUNT=0
_DEMO_PASS_COUNT=0
_DEMO_FAIL_COUNT=0

# ---------------------------------------------------------------------------
# demo_init_session <session_name>
# ---------------------------------------------------------------------------
demo_init_session() {
  local session_name="${1:?Usage: demo_init_session <session_name>}"
  local root; root="$(_demo_project_root)"
  local sessions_dir="$root/logs/demo-sessions"

  _DEMO_SESSION_NAME="$session_name"
  _DEMO_SESSION_DIR="$sessions_dir/$session_name"
  _DEMO_SESSION_STARTED="$(_demo_now_iso)"
  _DEMO_STEP_COUNT=0
  _DEMO_PASS_COUNT=0
  _DEMO_FAIL_COUNT=0

  mkdir -p "$_DEMO_SESSION_DIR"

  local meta_file="$_DEMO_SESSION_DIR/metadata.json"
  local meta_py; meta_py="$(_demo_native_path "$meta_file")"

  python3 -c "
import json, sys
meta = {
    'session_name': sys.argv[1],
    'started_at': sys.argv[2],
    'finished_at': None,
    'status': 'recording',
    'steps': 0,
    'passed': 0,
    'failed': 0,
    'total_duration_ms': 0
}
with open(sys.argv[3], 'w') as f:
    json.dump(meta, f, indent=2); f.write('\n')
" "$session_name" "$_DEMO_SESSION_STARTED" "$meta_py"

  echo "[demo] Session '$session_name' initialized at $_DEMO_SESSION_DIR"
}

# ---------------------------------------------------------------------------
# demo_record_step <step_num> <title> <command>
# ---------------------------------------------------------------------------
demo_record_step() {
  local step_num="${1:?Usage: demo_record_step <step_num> <title> <command>}"
  local title="${2:?}"
  local command="${3:?}"

  if [[ -z "$_DEMO_SESSION_DIR" ]]; then
    echo "[demo] ERROR: No session initialized. Call demo_init_session first." >&2
    return 1
  fi

  local step_file
  step_file="$_DEMO_SESSION_DIR/step-$(printf '%02d' "$step_num").json"
  local step_py; step_py="$(_demo_native_path "$step_file")"

  local start_time; start_time="$(_demo_now_iso)"
  local start_ms; start_ms="$(date +%s%3N 2>/dev/null || python3 -c 'import time; print(int(time.time()*1000))')"

  # Execute the command and capture output
  local stdout_file; stdout_file="$(mktemp)"
  local stderr_file; stderr_file="$(mktemp)"
  local exit_code=0

  eval "$command" >"$stdout_file" 2>"$stderr_file" || exit_code=$?

  local end_time; end_time="$(_demo_now_iso)"
  local end_ms; end_ms="$(date +%s%3N 2>/dev/null || python3 -c 'import time; print(int(time.time()*1000))')"
  local duration_ms=$(( end_ms - start_ms ))

  local stdout_content; stdout_content="$(cat "$stdout_file")"
  local stderr_content; stderr_content="$(cat "$stderr_file")"
  rm -f "$stdout_file" "$stderr_file"

  _DEMO_STEP_COUNT=$(( _DEMO_STEP_COUNT + 1 ))
  if [[ $exit_code -eq 0 ]]; then
    _DEMO_PASS_COUNT=$(( _DEMO_PASS_COUNT + 1 ))
  else
    _DEMO_FAIL_COUNT=$(( _DEMO_FAIL_COUNT + 1 ))
  fi

  python3 -c "
import json, sys
step = {
    'step_num': int(sys.argv[1]),
    'title': sys.argv[2],
    'command': sys.argv[3],
    'stdout': sys.argv[4],
    'stderr': sys.argv[5],
    'exit_code': int(sys.argv[6]),
    'start_time': sys.argv[7],
    'end_time': sys.argv[8],
    'duration_ms': int(sys.argv[9]),
    'narration': '',
    'screenshot': None
}
with open(sys.argv[10], 'w') as f:
    json.dump(step, f, indent=2); f.write('\n')
" "$step_num" "$title" "$command" "$stdout_content" "$stderr_content" \
  "$exit_code" "$start_time" "$end_time" "$duration_ms" "$step_py"

  local status_icon="OK"
  [[ $exit_code -ne 0 ]] && status_icon="FAIL"
  echo "[demo] Step $step_num: $title [$status_icon] (${duration_ms}ms)"
}

# ---------------------------------------------------------------------------
# demo_record_narration <step_num> <narration_text>
# ---------------------------------------------------------------------------
demo_record_narration() {
  local step_num="${1:?Usage: demo_record_narration <step_num> <narration_text>}"
  local narration="${2:?}"

  if [[ -z "$_DEMO_SESSION_DIR" ]]; then
    echo "[demo] ERROR: No session initialized." >&2
    return 1
  fi

  local step_file
  step_file="$_DEMO_SESSION_DIR/step-$(printf '%02d' "$step_num").json"
  local step_py; step_py="$(_demo_native_path "$step_file")"

  if [[ ! -f "$step_file" ]]; then
    echo "[demo] ERROR: Step $step_num not found. Record it first." >&2
    return 1
  fi

  python3 -c "
import json, sys
with open(sys.argv[1], 'r') as f: step = json.load(f)
step['narration'] = sys.argv[2]
with open(sys.argv[1], 'w') as f:
    json.dump(step, f, indent=2); f.write('\n')
" "$step_py" "$narration"
}

# ---------------------------------------------------------------------------
# demo_record_screenshot <step_num> <description>
# ---------------------------------------------------------------------------
demo_record_screenshot() {
  local step_num="${1:?Usage: demo_record_screenshot <step_num> <description>}"
  local description="${2:?}"

  if [[ -z "$_DEMO_SESSION_DIR" ]]; then
    echo "[demo] ERROR: No session initialized." >&2
    return 1
  fi

  local step_file
  step_file="$_DEMO_SESSION_DIR/step-$(printf '%02d' "$step_num").json"
  local step_py; step_py="$(_demo_native_path "$step_file")"

  if [[ ! -f "$step_file" ]]; then
    echo "[demo] ERROR: Step $step_num not found. Record it first." >&2
    return 1
  fi

  python3 -c "
import json, sys
with open(sys.argv[1], 'r') as f: step = json.load(f)
step['screenshot'] = sys.argv[2]
with open(sys.argv[1], 'w') as f:
    json.dump(step, f, indent=2); f.write('\n')
" "$step_py" "$description"
}

# ---------------------------------------------------------------------------
# demo_finish_session
# ---------------------------------------------------------------------------
demo_finish_session() {
  if [[ -z "$_DEMO_SESSION_DIR" ]]; then
    echo "[demo] ERROR: No session initialized." >&2
    return 1
  fi

  local meta_file="$_DEMO_SESSION_DIR/metadata.json"
  local meta_py; meta_py="$(_demo_native_path "$meta_file")"
  local session_dir_py; session_dir_py="$(_demo_native_path "$_DEMO_SESSION_DIR")"
  local finished_at; finished_at="$(_demo_now_iso)"

  python3 -c "
import json, sys, glob, os

meta_file = sys.argv[1]
session_dir = sys.argv[2]
finished_at = sys.argv[3]

with open(meta_file, 'r') as f: meta = json.load(f)

# Compute totals from step files
steps = sorted(glob.glob(os.path.join(session_dir, 'step-*.json')))
total_duration = 0
passed = 0
failed = 0
for sf in steps:
    try:
        with open(sf, 'r') as f: s = json.load(f)
        total_duration += s.get('duration_ms', 0)
        if s.get('exit_code', 0) == 0:
            passed += 1
        else:
            failed += 1
    except Exception:
        pass

meta['finished_at'] = finished_at
meta['status'] = 'complete'
meta['steps'] = len(steps)
meta['passed'] = passed
meta['failed'] = failed
meta['total_duration_ms'] = total_duration

with open(meta_file, 'w') as f:
    json.dump(meta, f, indent=2); f.write('\n')

print(f'[demo] Session complete: {len(steps)} steps, {passed} passed, {failed} failed, {total_duration}ms total')
" "$meta_py" "$session_dir_py" "$finished_at"
}

# ---------------------------------------------------------------------------
# demo_generate_markdown
# ---------------------------------------------------------------------------
demo_generate_markdown() {
  if [[ -z "$_DEMO_SESSION_DIR" ]]; then
    echo "[demo] ERROR: No session initialized." >&2
    return 1
  fi

  local output_dir="${1:-$_DEMO_SESSION_DIR}"
  local output_file="$output_dir/walkthrough.md"
  local session_dir_py; session_dir_py="$(_demo_native_path "$_DEMO_SESSION_DIR")"
  local output_py; output_py="$(_demo_native_path "$output_file")"

  mkdir -p "$output_dir"

  python3 -c "
import json, sys, glob, os

session_dir = sys.argv[1]
output_file = sys.argv[2]

meta_file = os.path.join(session_dir, 'metadata.json')
with open(meta_file, 'r') as f: meta = json.load(f)

lines = []
lines.append(f'# Demo Walkthrough: {meta[\"session_name\"]}')
lines.append('')
lines.append(f'**Recorded:** {meta.get(\"started_at\", \"unknown\")}')
lines.append(f'**Duration:** {meta.get(\"total_duration_ms\", 0)}ms')
lines.append(f'**Steps:** {meta.get(\"steps\", 0)} ({meta.get(\"passed\", 0)} passed, {meta.get(\"failed\", 0)} failed)')
lines.append('')
lines.append('---')
lines.append('')

steps = sorted(glob.glob(os.path.join(session_dir, 'step-*.json')))
for sf in steps:
    try:
        with open(sf, 'r') as f: s = json.load(f)
    except Exception:
        continue

    num = s.get('step_num', '?')
    title = s.get('title', 'Untitled')
    status = 'PASS' if s.get('exit_code', 0) == 0 else 'FAIL'
    duration = s.get('duration_ms', 0)

    lines.append(f'## Step {num}: {title}')
    lines.append('')

    narration = s.get('narration', '')
    if narration:
        lines.append(f'> {narration}')
        lines.append('')

    screenshot = s.get('screenshot')
    if screenshot:
        lines.append(f'*Visual: {screenshot}*')
        lines.append('')

    lines.append(f'**Command:** \`{s.get(\"command\", \"\")}\`')
    lines.append(f'**Status:** {status} | **Duration:** {duration}ms')
    lines.append('')

    stdout = s.get('stdout', '')
    if stdout:
        lines.append('**Output:**')
        lines.append('\`\`\`')
        # Truncate long output
        out_lines = stdout.split('\\n')
        if len(out_lines) > 30:
            lines.extend(out_lines[:30])
            lines.append(f'... ({len(out_lines) - 30} more lines)')
        else:
            lines.append(stdout)
        lines.append('\`\`\`')
        lines.append('')

    stderr = s.get('stderr', '')
    if stderr:
        lines.append('**Errors:**')
        lines.append('\`\`\`')
        lines.append(stderr)
        lines.append('\`\`\`')
        lines.append('')

    lines.append('---')
    lines.append('')

with open(output_file, 'w') as f:
    f.write('\n'.join(lines))

print(output_file)
" "$session_dir_py" "$output_py"
}

# ---------------------------------------------------------------------------
# demo_generate_html
# ---------------------------------------------------------------------------
demo_generate_html() {
  if [[ -z "$_DEMO_SESSION_DIR" ]]; then
    echo "[demo] ERROR: No session initialized." >&2
    return 1
  fi

  local output_dir="${1:-$_DEMO_SESSION_DIR}"
  local speed="${2:-2}"
  local output_file="$output_dir/walkthrough.html"
  local session_dir_py; session_dir_py="$(_demo_native_path "$_DEMO_SESSION_DIR")"
  local output_py; output_py="$(_demo_native_path "$output_file")"

  mkdir -p "$output_dir"

  python3 -c "
import json, sys, glob, os, html

session_dir = sys.argv[1]
output_file = sys.argv[2]
speed = int(sys.argv[3])

meta_file = os.path.join(session_dir, 'metadata.json')
with open(meta_file, 'r') as f: meta = json.load(f)

steps = []
for sf in sorted(glob.glob(os.path.join(session_dir, 'step-*.json'))):
    try:
        with open(sf, 'r') as f: s = json.load(f)
        steps.append(s)
    except Exception:
        pass

# Build JSON data for embedding
steps_json = json.dumps(steps)
meta_json = json.dumps(meta)

typing_speed = max(10, 100 - (speed * 20))

html_content = '''<!DOCTYPE html>
<html lang=\"en\">
<head>
<meta charset=\"UTF-8\">
<meta name=\"viewport\" content=\"width=device-width, initial-scale=1.0\">
<title>Demo: ''' + html.escape(meta['session_name']) + '''</title>
<style>
  * { box-sizing: border-box; margin: 0; padding: 0; }
  body { font-family: 'Courier New', monospace; background: #0a0a0a; color: #00ff41; min-height: 100vh; display: flex; }
  .sidebar { width: 280px; background: #111; border-right: 1px solid #333; overflow-y: auto; flex-shrink: 0; }
  .sidebar h2 { padding: 16px; font-size: 14px; color: #00ff41; border-bottom: 1px solid #333; }
  .sidebar .meta { padding: 8px 16px; font-size: 11px; color: #888; }
  .step-list { list-style: none; }
  .step-list li { padding: 10px 16px; cursor: pointer; border-bottom: 1px solid #222; font-size: 12px; transition: background 0.2s; }
  .step-list li:hover { background: #1a1a1a; }
  .step-list li.active { background: #002200; border-left: 3px solid #00ff41; }
  .step-list li .num { color: #00ff41; font-weight: bold; margin-right: 8px; }
  .step-list li .status { float: right; }
  .step-list li .status.pass { color: #00ff41; }
  .step-list li .status.fail { color: #ff4141; }
  .main { flex: 1; display: flex; flex-direction: column; overflow: hidden; }
  .controls { display: flex; align-items: center; gap: 12px; padding: 12px 20px; background: #111; border-bottom: 1px solid #333; }
  .controls button { background: #222; color: #00ff41; border: 1px solid #444; padding: 6px 16px; cursor: pointer; font-family: inherit; font-size: 13px; border-radius: 3px; }
  .controls button:hover { background: #333; }
  .controls button.active { background: #002200; border-color: #00ff41; }
  .controls .info { margin-left: auto; font-size: 11px; color: #888; }
  .controls label { font-size: 12px; color: #888; }
  .controls select { background: #222; color: #00ff41; border: 1px solid #444; padding: 4px 8px; font-family: inherit; }
  .terminal { flex: 1; overflow-y: auto; padding: 20px; }
  .step-display { margin-bottom: 24px; }
  .step-title { font-size: 18px; color: #00ff41; margin-bottom: 8px; font-weight: bold; }
  .step-narration { color: #aaa; font-style: italic; margin-bottom: 12px; font-size: 13px; padding: 8px 12px; border-left: 2px solid #444; }
  .step-screenshot { color: #ffaa00; margin-bottom: 8px; font-size: 12px; }
  .prompt { color: #00ff41; }
  .prompt::before { content: \"$ \"; color: #888; }
  .cmd-text { color: #fff; }
  .output-block { margin: 8px 0; padding: 12px; background: #0d0d0d; border: 1px solid #222; border-radius: 4px; white-space: pre-wrap; word-wrap: break-word; font-size: 12px; color: #ccc; max-height: 300px; overflow-y: auto; }
  .error-block { color: #ff6666; }
  .step-meta { font-size: 11px; color: #666; margin-top: 8px; }
  .step-meta .pass { color: #00ff41; }
  .step-meta .fail { color: #ff4141; }
  .cursor { display: inline-block; width: 8px; height: 14px; background: #00ff41; animation: blink 1s step-end infinite; vertical-align: middle; }
  @keyframes blink { 0%, 100% { opacity: 1; } 50% { opacity: 0; } }
  .hidden { display: none; }
</style>
</head>
<body>
<div class=\"sidebar\">
  <h2>DEMO WALKTHROUGH</h2>
  <div class=\"meta\" id=\"session-meta\"></div>
  <ul class=\"step-list\" id=\"step-list\"></ul>
</div>
<div class=\"main\">
  <div class=\"controls\">
    <button id=\"btn-prev\" onclick=\"prevStep()\">Prev</button>
    <button id=\"btn-play\" onclick=\"togglePlay()\">Play</button>
    <button id=\"btn-next\" onclick=\"nextStep()\">Next</button>
    <label>Speed:
      <select id=\"speed-select\" onchange=\"changeSpeed(this.value)\">
        <option value=\"1\">1x</option>
        <option value=\"2\">2x</option>
        <option value=\"3\">3x</option>
        <option value=\"4\">4x</option>
        <option value=\"5\">5x</option>
      </select>
    </label>
    <span class=\"info\" id=\"step-counter\"></span>
  </div>
  <div class=\"terminal\" id=\"terminal\"></div>
</div>
<script>
const STEPS = ''' + steps_json + ''';
const META = ''' + meta_json + ''';
let currentStep = 0;
let isPlaying = false;
let playTimer = null;
let typingTimer = null;
let speed = ''' + str(speed) + ''';
let baseTypingMs = ''' + str(typing_speed) + ''';

function init() {
  document.getElementById(\"session-meta\").innerHTML =
    META.session_name + \"<br>\" +
    \"Steps: \" + META.steps + \" | \" +
    \"Passed: \" + META.passed + \" | \" +
    \"Failed: \" + META.failed + \"<br>\" +
    \"Duration: \" + META.total_duration_ms + \"ms\";

  const list = document.getElementById(\"step-list\");
  STEPS.forEach((s, i) => {
    const li = document.createElement(\"li\");
    const statusClass = s.exit_code === 0 ? \"pass\" : \"fail\";
    const statusText = s.exit_code === 0 ? \"OK\" : \"FAIL\";
    li.innerHTML = \"<span class=\\\"num\\\">\" + s.step_num + \"</span>\" +
      s.title +
      \"<span class=\\\"status \" + statusClass + \"\\\">\" + statusText + \"</span>\";
    li.onclick = () => goToStep(i);
    list.appendChild(li);
  });

  document.getElementById(\"speed-select\").value = speed;
  showStep(0);
}

function showStep(idx) {
  if (idx < 0 || idx >= STEPS.length) return;
  currentStep = idx;
  clearTyping();

  const s = STEPS[idx];
  const terminal = document.getElementById(\"terminal\");
  const statusClass = s.exit_code === 0 ? \"pass\" : \"fail\";
  const statusText = s.exit_code === 0 ? \"PASS\" : \"FAIL\";

  let html = \"<div class=\\\"step-display\\\">\";
  html += \"<div class=\\\"step-title\\\">Step \" + s.step_num + \": \" + escHtml(s.title) + \"</div>\";
  if (s.narration) html += \"<div class=\\\"step-narration\\\">\" + escHtml(s.narration) + \"</div>\";
  if (s.screenshot) html += \"<div class=\\\"step-screenshot\\\">[Visual: \" + escHtml(s.screenshot) + \"]</div>\";
  html += \"<div class=\\\"prompt\\\"><span class=\\\"cmd-text\\\" id=\\\"cmd-text\\\"></span><span class=\\\"cursor\\\" id=\\\"cursor\\\"></span></div>\";
  html += \"<div class=\\\"output-block hidden\\\" id=\\\"output-block\\\">\" + escHtml(s.stdout || \"\") + \"</div>\";
  if (s.stderr) html += \"<div class=\\\"output-block error-block hidden\\\" id=\\\"stderr-block\\\">\" + escHtml(s.stderr) + \"</div>\";
  html += \"<div class=\\\"step-meta\\\"><span class=\\\"\" + statusClass + \"\\\">\" + statusText + \"</span> | \" + s.duration_ms + \"ms</div>\";
  html += \"</div>\";

  terminal.innerHTML = html;
  updateStepList();
  updateCounter();
  typeCommand(s.command);
}

function typeCommand(cmd) {
  const el = document.getElementById(\"cmd-text\");
  if (!el) return;
  let i = 0;
  const typingMs = Math.max(5, baseTypingMs / speed);
  function typeChar() {
    if (i < cmd.length) {
      el.textContent += cmd[i];
      i++;
      typingTimer = setTimeout(typeChar, typingMs);
    } else {
      document.getElementById(\"cursor\").style.display = \"none\";
      setTimeout(() => {
        const ob = document.getElementById(\"output-block\");
        if (ob) ob.classList.remove(\"hidden\");
        const sb = document.getElementById(\"stderr-block\");
        if (sb) sb.classList.remove(\"hidden\");
      }, 200);
    }
  }
  typeChar();
}

function clearTyping() {
  if (typingTimer) { clearTimeout(typingTimer); typingTimer = null; }
}

function goToStep(idx) { stopPlay(); showStep(idx); }
function nextStep() { if (currentStep < STEPS.length - 1) showStep(currentStep + 1); else stopPlay(); }
function prevStep() { if (currentStep > 0) showStep(currentStep - 1); }

function togglePlay() {
  if (isPlaying) { stopPlay(); }
  else { startPlay(); }
}

function startPlay() {
  isPlaying = true;
  document.getElementById(\"btn-play\").textContent = \"Pause\";
  document.getElementById(\"btn-play\").classList.add(\"active\");
  scheduleNext();
}

function stopPlay() {
  isPlaying = false;
  if (playTimer) { clearTimeout(playTimer); playTimer = null; }
  document.getElementById(\"btn-play\").textContent = \"Play\";
  document.getElementById(\"btn-play\").classList.remove(\"active\");
}

function scheduleNext() {
  if (!isPlaying) return;
  const s = STEPS[currentStep];
  const delay = Math.max(1000, (s.command.length * baseTypingMs / speed) + 2000 / speed);
  playTimer = setTimeout(() => { nextStep(); if (isPlaying) scheduleNext(); }, delay);
}

function changeSpeed(v) { speed = parseInt(v); }

function updateStepList() {
  const items = document.querySelectorAll(\".step-list li\");
  items.forEach((li, i) => { li.classList.toggle(\"active\", i === currentStep); });
}

function updateCounter() {
  document.getElementById(\"step-counter\").textContent = (currentStep + 1) + \" / \" + STEPS.length;
}

function escHtml(s) { const d = document.createElement(\"div\"); d.textContent = s; return d.innerHTML; }

init();
</script>
</body>
</html>'''

with open(output_file, 'w', encoding='utf-8') as f:
    f.write(html_content)

print(output_file)
" "$session_dir_py" "$output_py" "$speed"
}

# ---------------------------------------------------------------------------
# demo_list_sessions
# ---------------------------------------------------------------------------
demo_list_sessions() {
  local root; root="$(_demo_project_root)"
  local sessions_dir="$root/logs/demo-sessions"
  local sessions_dir_py; sessions_dir_py="$(_demo_native_path "$sessions_dir")"

  if [[ ! -d "$sessions_dir" ]]; then
    echo "No demo sessions found."
    return 0
  fi

  python3 -c "
import json, sys, os

sessions_dir = sys.argv[1]
entries = []
for name in sorted(os.listdir(sessions_dir)):
    meta_file = os.path.join(sessions_dir, name, 'metadata.json')
    if not os.path.isfile(meta_file):
        continue
    try:
        with open(meta_file, 'r') as f: meta = json.load(f)
        entries.append(meta)
    except Exception:
        entries.append({'session_name': name, 'status': 'corrupt'})

if not entries:
    print('No demo sessions found.')
else:
    print(f\"{'SESSION':<30} {'STATUS':<12} {'STEPS':<8} {'PASSED':<8} {'FAILED':<8} {'DURATION'}\")
    print('-' * 90)
    for e in entries:
        name = e.get('session_name', '?')
        status = e.get('status', '?')
        steps = e.get('steps', 0)
        passed = e.get('passed', 0)
        failed = e.get('failed', 0)
        dur = e.get('total_duration_ms', 0)
        print(f'{name:<30} {status:<12} {steps:<8} {passed:<8} {failed:<8} {dur}ms')
" "$sessions_dir_py"
}

# ---------------------------------------------------------------------------
# Scanner: Session Stats
# ---------------------------------------------------------------------------
_demo_scan_sessions() {
  local root; root="$(_demo_project_root)"
  local sessions_dir="$root/logs/demo-sessions"
  local sessions_dir_py; sessions_dir_py="$(_demo_native_path "$sessions_dir")"

  if [[ ! -d "$sessions_dir" ]]; then
    echo '{"status":"ok","findings":[{"type":"no_sessions","detail":"No demo sessions directory found","severity":"info"}]}'
    return 0
  fi

  python3 -c "
import json, sys, os

sessions_dir = sys.argv[1]
findings = []
total = 0
complete = 0
total_duration = 0
total_steps = 0
latest_name = ''
latest_time = ''

for name in sorted(os.listdir(sessions_dir)):
    meta_file = os.path.join(sessions_dir, name, 'metadata.json')
    if not os.path.isfile(meta_file):
        continue
    try:
        with open(meta_file, 'r') as f: meta = json.load(f)
    except Exception:
        continue

    total += 1
    if meta.get('status') == 'complete':
        complete += 1
    total_duration += meta.get('total_duration_ms', 0)
    total_steps += meta.get('steps', 0)
    started = meta.get('started_at', '')
    if started > latest_time:
        latest_time = started
        latest_name = name

avg_duration = total_duration // total if total > 0 else 0
pass_rate = (complete / total * 100) if total > 0 else 0

findings.append({
    'type': 'session_stats',
    'detail': f'{total} sessions, {complete} complete, latest: {latest_name}, avg duration: {avg_duration}ms, pass rate: {pass_rate:.0f}%',
    'severity': 'info',
    'metrics': {
        'total_sessions': total,
        'complete': complete,
        'latest': latest_name,
        'avg_duration_ms': avg_duration,
        'total_steps': total_steps,
        'pass_rate_pct': round(pass_rate, 1)
    }
})

print(json.dumps({'status': 'ok', 'findings': findings}))
" "$sessions_dir_py"
}

# ---------------------------------------------------------------------------
# Scanner: Feature Demo Coverage
# ---------------------------------------------------------------------------
_demo_scan_coverage() {
  local root; root="$(_demo_project_root)"
  local sessions_dir="$root/logs/demo-sessions"
  local sessions_dir_py; sessions_dir_py="$(_demo_native_path "$sessions_dir")"
  local root_py; root_py="$(_demo_native_path "$root")"

  python3 -c "
import json, sys, os, glob, re

sessions_dir = sys.argv[1]
root = sys.argv[2]
findings = []

# Major features to check
major_features = [
    'board', 'squad', 'blackhawk', 'warroom', 'pipeline',
    'echo', 'foxtrot', 'golf', 'hotel', 'heal', 'mesh', 'multiproject'
]

# Scan step files for feature mentions
covered = set()
if os.path.isdir(sessions_dir):
    for session_name in os.listdir(sessions_dir):
        session_path = os.path.join(sessions_dir, session_name)
        if not os.path.isdir(session_path):
            continue
        for sf in glob.glob(os.path.join(session_path, 'step-*.json')):
            try:
                with open(sf, 'r') as f: step = json.load(f)
                cmd = step.get('command', '').lower()
                title = step.get('title', '').lower()
                for feat in major_features:
                    if feat in cmd or feat in title:
                        covered.add(feat)
            except Exception:
                pass

uncovered = [f for f in major_features if f not in covered]
coverage_pct = (len(covered) / len(major_features) * 100) if major_features else 100

severity = 'ok'
if coverage_pct < 50:
    severity = 'warning'

findings.append({
    'type': 'demo_coverage',
    'detail': f'{len(covered)}/{len(major_features)} major features have demo coverage ({coverage_pct:.0f}%)',
    'severity': 'info' if coverage_pct >= 50 else 'warning',
    'covered': sorted(covered),
    'uncovered': uncovered,
    'coverage_pct': round(coverage_pct, 1)
})

if uncovered:
    findings.append({
        'type': 'uncovered_features',
        'detail': f'Features without demo coverage: {', '.join(uncovered)}',
        'severity': 'info'
    })

print(json.dumps({'status': severity, 'findings': findings}))
" "$sessions_dir_py" "$root_py"
}
