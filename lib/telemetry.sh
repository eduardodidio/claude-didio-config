#!/usr/bin/env bash
# telemetry.sh -- Agent telemetry tracing library.
#
# Source this file (do NOT execute directly):
#   source "$DIDIO_HOME/lib/telemetry.sh"
#
# Core functions:
#   telemetry_start_span <trace_id> <span_name> [parent_span_id]
#   telemetry_end_span <trace_id> <span_id> [status]
#   telemetry_add_event <trace_id> <span_id> <event_name> [data]
#   telemetry_get_trace <trace_id>
#   telemetry_generate_waterfall <trace_id>
#
# Scanner functions:
#   _telemetry_scan_traces     Report stats (total traces, spans, avg)
#   _telemetry_scan_latency    P50/P90/P99 per span type
#   _telemetry_scan_errors     Failed spans report
#   _telemetry_scan_critical_path  Longest path in trace

[[ -n "${_TELEMETRY_LOADED:-}" ]] && return 0
_TELEMETRY_LOADED=1

# -- Resolve lib dir --
_TEL_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export PYTHONPATH="${_TEL_LIB_DIR}${PYTHONPATH:+:$PYTHONPATH}"

_tel_project_root() {
  if [[ -n "${DIDIO_PROJECT_ROOT:-}" ]]; then echo "$DIDIO_PROJECT_ROOT"
  elif [[ -n "${PROJECT_ROOT:-}" ]]; then echo "$PROJECT_ROOT"
  else echo "$PWD"; fi
}

_tel_native_path() {
  if command -v cygpath &>/dev/null; then cygpath -m "$1"; else echo "$1"; fi
}

_tel_now_iso() { date -u +"%Y-%m-%dT%H:%M:%SZ"; }

# Scanner result variables
_TEL_TRACES_STATUS="ok";        _TEL_TRACES_FINDINGS="[]"
_TEL_LATENCY_STATUS="ok";       _TEL_LATENCY_FINDINGS="[]"
_TEL_ERRORS_STATUS="ok";        _TEL_ERRORS_FINDINGS="[]"
_TEL_CRITICAL_PATH_STATUS="ok"; _TEL_CRITICAL_PATH_FINDINGS="[]"

# ---------------------------------------------------------------------------
# Core: Start a span
# ---------------------------------------------------------------------------
telemetry_start_span() {
  local trace_id="${1:?trace_id required}"
  local span_name="${2:?span_name required}"
  local parent_span_id="${3:-}"

  local root; root="$(_tel_project_root)"
  local traces_dir="$root/logs/telemetry/traces"
  local traces_dir_py; traces_dir_py="$(_tel_native_path "$traces_dir")"

  mkdir -p "$traces_dir"

  python3 -c "
import json, sys, os, uuid
from datetime import datetime, timezone

traces_dir = sys.argv[1]
trace_id = sys.argv[2]
span_name = sys.argv[3]
parent_span_id = sys.argv[4] if len(sys.argv) > 4 and sys.argv[4] else ''

span_id = uuid.uuid4().hex[:16]
now = datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')

entry = {
    'type': 'span_start',
    'trace_id': trace_id,
    'span_id': span_id,
    'parent_span_id': parent_span_id,
    'name': span_name,
    'start_time': now,
    'attributes': {}
}

trace_file = os.path.join(traces_dir, trace_id + '.jsonl')
with open(trace_file, 'a') as f:
    f.write(json.dumps(entry) + '\n')

print(span_id)
" "$traces_dir_py" "$trace_id" "$span_name" "$parent_span_id"
}

# ---------------------------------------------------------------------------
# Core: End a span
# ---------------------------------------------------------------------------
telemetry_end_span() {
  local trace_id="${1:?trace_id required}"
  local span_id="${2:?span_id required}"
  local status="${3:-ok}"

  local root; root="$(_tel_project_root)"
  local traces_dir="$root/logs/telemetry/traces"
  local traces_dir_py; traces_dir_py="$(_tel_native_path "$traces_dir")"

  python3 -c "
import json, sys, os
from datetime import datetime, timezone

traces_dir = sys.argv[1]
trace_id = sys.argv[2]
span_id = sys.argv[3]
status = sys.argv[4]

trace_file = os.path.join(traces_dir, trace_id + '.jsonl')
now = datetime.now(timezone.utc)
now_str = now.strftime('%Y-%m-%dT%H:%M:%SZ')

# Find start time
duration_ms = 0
if os.path.isfile(trace_file):
    with open(trace_file, 'r') as f:
        for line in f:
            try:
                entry = json.loads(line.strip())
                if entry.get('type') == 'span_start' and entry.get('span_id') == span_id:
                    start_str = entry.get('start_time', '')
                    start = datetime.fromisoformat(start_str.replace('Z', '+00:00'))
                    duration_ms = int((now - start).total_seconds() * 1000)
                    break
            except Exception:
                continue

end_entry = {
    'type': 'span_end',
    'trace_id': trace_id,
    'span_id': span_id,
    'end_time': now_str,
    'duration_ms': duration_ms,
    'status': status
}

with open(trace_file, 'a') as f:
    f.write(json.dumps(end_entry) + '\n')

print(json.dumps({'span_id': span_id, 'duration_ms': duration_ms, 'status': status}))
" "$traces_dir_py" "$trace_id" "$span_id" "$status"
}

# ---------------------------------------------------------------------------
# Core: Add event to span
# ---------------------------------------------------------------------------
telemetry_add_event() {
  local trace_id="${1:?trace_id required}"
  local span_id="${2:?span_id required}"
  local event_name="${3:?event_name required}"
  local data="${4:-{}}"

  local root; root="$(_tel_project_root)"
  local traces_dir="$root/logs/telemetry/traces"
  local traces_dir_py; traces_dir_py="$(_tel_native_path "$traces_dir")"

  mkdir -p "$traces_dir"

  python3 -c "
import json, sys, os
from datetime import datetime, timezone

traces_dir = sys.argv[1]
trace_id = sys.argv[2]
span_id = sys.argv[3]
event_name = sys.argv[4]
data_str = sys.argv[5] if len(sys.argv) > 5 else '{}'

try:
    data = json.loads(data_str)
except Exception:
    data = {'raw': data_str}

now = datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')

entry = {
    'type': 'event',
    'trace_id': trace_id,
    'span_id': span_id,
    'name': event_name,
    'time': now,
    'data': data
}

trace_file = os.path.join(traces_dir, trace_id + '.jsonl')
with open(trace_file, 'a') as f:
    f.write(json.dumps(entry) + '\n')

print('ok')
" "$traces_dir_py" "$trace_id" "$span_id" "$event_name" "$data"
}

# ---------------------------------------------------------------------------
# Core: Get full trace
# ---------------------------------------------------------------------------
telemetry_get_trace() {
  local trace_id="${1:?trace_id required}"

  local root; root="$(_tel_project_root)"
  local traces_dir="$root/logs/telemetry/traces"
  local traces_dir_py; traces_dir_py="$(_tel_native_path "$traces_dir")"

  python3 -c "
import json, sys, os

traces_dir = sys.argv[1]
trace_id = sys.argv[2]

trace_file = os.path.join(traces_dir, trace_id + '.jsonl')
entries = []

if os.path.isfile(trace_file):
    with open(trace_file, 'r') as f:
        for line in f:
            line = line.strip()
            if line:
                try:
                    entries.append(json.loads(line))
                except Exception:
                    continue

result = {
    'trace_id': trace_id,
    'entries': entries,
    'span_count': len([e for e in entries if e.get('type') == 'span_start']),
    'event_count': len([e for e in entries if e.get('type') == 'event'])
}

print(json.dumps(result, indent=2))
" "$traces_dir_py" "$trace_id"
}

# ---------------------------------------------------------------------------
# Core: Generate waterfall view
# ---------------------------------------------------------------------------
telemetry_generate_waterfall() {
  local trace_id="${1:?trace_id required}"

  local root; root="$(_tel_project_root)"
  local traces_dir="$root/logs/telemetry/traces"
  local traces_dir_py; traces_dir_py="$(_tel_native_path "$traces_dir")"

  python3 -c "
import json, sys, os
from datetime import datetime

traces_dir = sys.argv[1]
trace_id = sys.argv[2]

trace_file = os.path.join(traces_dir, trace_id + '.jsonl')
entries = []

if os.path.isfile(trace_file):
    with open(trace_file, 'r') as f:
        for line in f:
            line = line.strip()
            if line:
                try:
                    entries.append(json.loads(line))
                except Exception:
                    continue

starts = {}
ends = {}
for e in entries:
    if e.get('type') == 'span_start':
        starts[e['span_id']] = e
    elif e.get('type') == 'span_end':
        ends[e['span_id']] = e

if not starts:
    print(f'Trace {trace_id}: no spans found')
    sys.exit(0)

# Parse all start times to find the trace origin
all_times = []
for s in starts.values():
    try:
        t = datetime.fromisoformat(s['start_time'].replace('Z', '+00:00'))
        all_times.append(t)
    except Exception:
        pass

if not all_times:
    print(f'Trace {trace_id}: no valid timestamps')
    sys.exit(0)

origin = min(all_times)

# Find max duration for scaling
max_end_ms = 0
for sid, e in ends.items():
    dur = e.get('duration_ms', 0)
    s = starts.get(sid)
    if s:
        try:
            st = datetime.fromisoformat(s['start_time'].replace('Z', '+00:00'))
            offset_ms = int((st - origin).total_seconds() * 1000)
            end_ms = offset_ms + dur
            if end_ms > max_end_ms:
                max_end_ms = end_ms
        except Exception:
            pass

if max_end_ms == 0:
    max_end_ms = 1

BAR_WIDTH = 40
print(f'=== Waterfall: {trace_id} ===')
print(f'Total duration: {max_end_ms}ms')
print()

# Build tree order (roots first, then children)
def get_depth(span_id, depth=0):
    s = starts.get(span_id, {})
    parent = s.get('parent_span_id', '')
    if parent and parent in starts:
        return get_depth(parent, depth + 1)
    return depth

span_order = sorted(starts.keys(), key=lambda sid: (
    get_depth(sid),
    starts[sid].get('start_time', '')
))

for sid in span_order:
    s = starts[sid]
    e = ends.get(sid, {})
    name = s.get('name', '?')
    status = e.get('status', 'running')
    dur = e.get('duration_ms', 0)
    depth = get_depth(sid)
    indent = '  ' * depth

    try:
        st = datetime.fromisoformat(s['start_time'].replace('Z', '+00:00'))
        offset_ms = int((st - origin).total_seconds() * 1000)
    except Exception:
        offset_ms = 0

    # Build bar
    bar_start = int(offset_ms / max_end_ms * BAR_WIDTH) if max_end_ms > 0 else 0
    bar_len = max(1, int(dur / max_end_ms * BAR_WIDTH)) if max_end_ms > 0 else 1
    bar_start = min(bar_start, BAR_WIDTH - 1)
    bar_len = min(bar_len, BAR_WIDTH - bar_start)

    bar = '.' * bar_start + '#' * bar_len + '.' * (BAR_WIDTH - bar_start - bar_len)
    status_char = 'OK' if status == 'ok' else 'FAIL' if status == 'error' else status.upper()

    print(f'{indent}{name:<20s} [{bar}] {dur:>6d}ms {status_char}')

print()
" "$traces_dir_py" "$trace_id"
}

# ---------------------------------------------------------------------------
# Scanner: Trace stats
# ---------------------------------------------------------------------------
_telemetry_scan_traces() {
  local root; root="$(_tel_project_root)"
  local traces_dir="$root/logs/telemetry/traces"
  local traces_dir_py; traces_dir_py="$(_tel_native_path "$traces_dir")"

  local result
  result="$(python3 -c "
import json, glob, sys, os

traces_dir = sys.argv[1]
findings = []

if not os.path.isdir(traces_dir):
    print(json.dumps({'status': 'ok', 'findings': []}))
    sys.exit(0)

trace_files = sorted(glob.glob(os.path.join(traces_dir, '*.jsonl')))
total_traces = len(trace_files)
total_spans = 0

for tf in trace_files:
    with open(tf, 'r') as f:
        for line in f:
            try:
                entry = json.loads(line.strip())
                if entry.get('type') == 'span_start':
                    total_spans += 1
            except Exception:
                continue

avg_spans = round(total_spans / total_traces, 1) if total_traces > 0 else 0

findings.append({
    'type': 'trace_stats',
    'detail': f'{total_traces} traces, {total_spans} spans, avg {avg_spans} spans/trace',
    'severity': 'info',
    'metrics': {
        'total_traces': total_traces,
        'total_spans': total_spans,
        'avg_spans_per_trace': avg_spans
    }
})

print(json.dumps({'status': 'ok', 'findings': findings}))
" "$traces_dir_py" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _TEL_TRACES_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _TEL_TRACES_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Scanner: Latency percentiles
# ---------------------------------------------------------------------------
_telemetry_scan_latency() {
  local root; root="$(_tel_project_root)"
  local traces_dir="$root/logs/telemetry/traces"
  local traces_dir_py; traces_dir_py="$(_tel_native_path "$traces_dir")"

  local result
  result="$(python3 -c "
import json, glob, sys, os

traces_dir = sys.argv[1]
findings = []

if not os.path.isdir(traces_dir):
    print(json.dumps({'status': 'ok', 'findings': []}))
    sys.exit(0)

# Collect durations per span name
durations_by_name = {}
trace_files = sorted(glob.glob(os.path.join(traces_dir, '*.jsonl')))

# First pass: collect span names from starts
span_names = {}
for tf in trace_files:
    with open(tf, 'r') as f:
        for line in f:
            try:
                entry = json.loads(line.strip())
                if entry.get('type') == 'span_start':
                    span_names[entry['span_id']] = entry.get('name', 'unknown')
            except Exception:
                continue

# Second pass: collect durations from ends
for tf in trace_files:
    with open(tf, 'r') as f:
        for line in f:
            try:
                entry = json.loads(line.strip())
                if entry.get('type') == 'span_end':
                    sid = entry.get('span_id', '')
                    name = span_names.get(sid, 'unknown')
                    dur = entry.get('duration_ms', 0)
                    durations_by_name.setdefault(name, []).append(dur)
            except Exception:
                continue

if not durations_by_name:
    print(json.dumps({'status': 'ok', 'findings': []}))
    sys.exit(0)

def percentile(arr, p):
    arr_sorted = sorted(arr)
    idx = int(len(arr_sorted) * p / 100)
    idx = min(idx, len(arr_sorted) - 1)
    return arr_sorted[idx]

for name, durs in sorted(durations_by_name.items()):
    p50 = percentile(durs, 50)
    p90 = percentile(durs, 90)
    p99 = percentile(durs, 99)
    findings.append({
        'type': 'latency_percentiles',
        'detail': f'{name}: P50={p50}ms P90={p90}ms P99={p99}ms (n={len(durs)})',
        'severity': 'info',
        'span_name': name,
        'metrics': {
            'p50_ms': p50,
            'p90_ms': p90,
            'p99_ms': p99,
            'count': len(durs)
        }
    })

print(json.dumps({'status': 'ok', 'findings': findings}))
" "$traces_dir_py" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _TEL_LATENCY_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _TEL_LATENCY_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Scanner: Error spans
# ---------------------------------------------------------------------------
_telemetry_scan_errors() {
  local root; root="$(_tel_project_root)"
  local traces_dir="$root/logs/telemetry/traces"
  local traces_dir_py; traces_dir_py="$(_tel_native_path "$traces_dir")"

  local result
  result="$(python3 -c "
import json, glob, sys, os

traces_dir = sys.argv[1]
findings = []

if not os.path.isdir(traces_dir):
    print(json.dumps({'status': 'ok', 'findings': []}))
    sys.exit(0)

trace_files = sorted(glob.glob(os.path.join(traces_dir, '*.jsonl')))

# Collect span names
span_names = {}
for tf in trace_files:
    with open(tf, 'r') as f:
        for line in f:
            try:
                entry = json.loads(line.strip())
                if entry.get('type') == 'span_start':
                    span_names[entry['span_id']] = {
                        'name': entry.get('name', 'unknown'),
                        'trace_id': entry.get('trace_id', '')
                    }
            except Exception:
                continue

# Find failed spans
failed_count = 0
total_ended = 0
for tf in trace_files:
    with open(tf, 'r') as f:
        for line in f:
            try:
                entry = json.loads(line.strip())
                if entry.get('type') == 'span_end':
                    total_ended += 1
                    if entry.get('status') == 'error':
                        sid = entry.get('span_id', '')
                        info = span_names.get(sid, {'name': 'unknown', 'trace_id': ''})
                        findings.append({
                            'type': 'failed_span',
                            'detail': f'Span \"{info[\"name\"]}\" failed in trace {info[\"trace_id\"]}',
                            'severity': 'warning',
                            'span_id': sid,
                            'trace_id': info['trace_id'],
                            'span_name': info['name'],
                            'duration_ms': entry.get('duration_ms', 0)
                        })
                        failed_count += 1
            except Exception:
                continue

worst = 'ok'
if failed_count > 0:
    error_rate = (failed_count / total_ended * 100) if total_ended > 0 else 0
    findings.insert(0, {
        'type': 'error_summary',
        'detail': f'{failed_count} failed span(s) out of {total_ended} ({error_rate:.1f}% error rate)',
        'severity': 'warning',
        'metrics': {
            'failed': failed_count,
            'total': total_ended,
            'error_rate_pct': round(error_rate, 1)
        }
    })
    worst = 'warning'

print(json.dumps({'status': worst, 'findings': findings}))
" "$traces_dir_py" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _TEL_ERRORS_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _TEL_ERRORS_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Scanner: Critical path (longest path in trace)
# ---------------------------------------------------------------------------
_telemetry_scan_critical_path() {
  local root; root="$(_tel_project_root)"
  local traces_dir="$root/logs/telemetry/traces"
  local traces_dir_py; traces_dir_py="$(_tel_native_path "$traces_dir")"

  local result
  result="$(python3 -c "
import json, glob, sys, os

traces_dir = sys.argv[1]
findings = []

if not os.path.isdir(traces_dir):
    print(json.dumps({'status': 'ok', 'findings': []}))
    sys.exit(0)

trace_files = sorted(glob.glob(os.path.join(traces_dir, '*.jsonl')))

for tf in trace_files:
    starts = {}
    ends = {}
    trace_id = os.path.splitext(os.path.basename(tf))[0]

    with open(tf, 'r') as f:
        for line in f:
            try:
                entry = json.loads(line.strip())
                if entry.get('type') == 'span_start':
                    starts[entry['span_id']] = entry
                elif entry.get('type') == 'span_end':
                    ends[entry['span_id']] = entry
            except Exception:
                continue

    if not starts:
        continue

    # Build parent->children map
    children = {}
    roots = []
    for sid, s in starts.items():
        parent = s.get('parent_span_id', '')
        if parent and parent in starts:
            children.setdefault(parent, []).append(sid)
        else:
            roots.append(sid)

    # DFS to find longest path by total duration
    def longest_path(sid):
        dur = ends.get(sid, {}).get('duration_ms', 0)
        name = starts.get(sid, {}).get('name', '?')
        kids = children.get(sid, [])
        if not kids:
            return dur, [name]
        best_dur = 0
        best_path = []
        for kid in kids:
            kid_dur, kid_path = longest_path(kid)
            if kid_dur > best_dur:
                best_dur = kid_dur
                best_path = kid_path
        return dur + best_dur, [name] + best_path

    best_total = 0
    best_chain = []
    for r in roots:
        total, chain = longest_path(r)
        if total > best_total:
            best_total = total
            best_chain = chain

    if best_chain:
        path_str = ' -> '.join(best_chain)
        findings.append({
            'type': 'critical_path',
            'detail': f'Trace {trace_id}: critical path {best_total}ms ({path_str})',
            'severity': 'info',
            'trace_id': trace_id,
            'total_ms': best_total,
            'path': best_chain
        })

print(json.dumps({'status': 'ok', 'findings': findings}))
" "$traces_dir_py" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _TEL_CRITICAL_PATH_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _TEL_CRITICAL_PATH_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Main: Run all scanners
# ---------------------------------------------------------------------------
telemetry_scan_all() {
  _telemetry_scan_traces
  _telemetry_scan_latency
  _telemetry_scan_errors
  _telemetry_scan_critical_path

  echo "[telemetry] Scan complete: traces=${_TEL_TRACES_STATUS} latency=${_TEL_LATENCY_STATUS} errors=${_TEL_ERRORS_STATUS} critical_path=${_TEL_CRITICAL_PATH_STATUS}"
}
