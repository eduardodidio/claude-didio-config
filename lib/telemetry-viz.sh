#!/usr/bin/env bash
# telemetry-viz.sh -- Telemetry flame chart visualization library.
#
# Source this file (do NOT execute directly):
#   source "$DIDIO_HOME/lib/telemetry-viz.sh"
#
# Visualization functions:
#   telemetry_viz_generate <trace_id>  Generate self-contained HTML flame chart
#   telemetry_viz_list                 List all traces as JSON array
#   telemetry_viz_summary              Stats per trace (count, avg spans, error rate)
#
# Scanner functions (Lima agent):
#   _lima_scan_traces       Trace inventory (count, oldest, newest)
#   _lima_scan_slow_spans   Spans exceeding configurable threshold
#   _lima_scan_error_rate   Error % per span type
#   _lima_scan_depth        Trace depth distribution

[[ -n "${_TELEMETRY_VIZ_LOADED:-}" ]] && return 0
_TELEMETRY_VIZ_LOADED=1

# -- Resolve lib dir --
_TVIZ_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export PYTHONPATH="${_TVIZ_LIB_DIR}${PYTHONPATH:+:$PYTHONPATH}"

_tviz_project_root() {
  if [[ -n "${DIDIO_PROJECT_ROOT:-}" ]]; then echo "$DIDIO_PROJECT_ROOT"
  elif [[ -n "${PROJECT_ROOT:-}" ]]; then echo "$PROJECT_ROOT"
  else echo "$PWD"; fi
}

_tviz_native_path() {
  if command -v cygpath &>/dev/null; then cygpath -m "$1"; else echo "$1"; fi
}

_tviz_now_iso() { date -u +"%Y-%m-%dT%H:%M:%SZ"; }

# Scanner result variables
_LIMA_TRACES_STATUS="ok";       _LIMA_TRACES_FINDINGS="[]"
_LIMA_SLOW_SPANS_STATUS="ok";   _LIMA_SLOW_SPANS_FINDINGS="[]"
_LIMA_ERROR_RATE_STATUS="ok";   _LIMA_ERROR_RATE_FINDINGS="[]"
_LIMA_DEPTH_STATUS="ok";        _LIMA_DEPTH_FINDINGS="[]"

# Configurable threshold (ms) for slow span detection
_LIMA_SLOW_SPAN_THRESHOLD_MS="${LIMA_SLOW_SPAN_THRESHOLD_MS:-5000}"

# ---------------------------------------------------------------------------
# Visualization: Generate HTML flame chart
# ---------------------------------------------------------------------------
telemetry_viz_generate() {
  local trace_id="${1:?trace_id required}"

  local root; root="$(_tviz_project_root)"
  local traces_dir="$root/logs/telemetry/traces"
  local traces_dir_py; traces_dir_py="$(_tviz_native_path "$traces_dir")"
  local viz_dir="$root/logs/telemetry/viz"
  local viz_dir_py; viz_dir_py="$(_tviz_native_path "$viz_dir")"

  mkdir -p "$viz_dir"

  python3 -c "
import json, sys, os
from datetime import datetime

traces_dir = sys.argv[1]
trace_id = sys.argv[2]
viz_dir = sys.argv[3]

trace_file = os.path.join(traces_dir, trace_id + '.jsonl')
if not os.path.isfile(trace_file):
    print(f'[viz] Trace file not found: {trace_file}', file=sys.stderr)
    sys.exit(1)

entries = []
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
    print(f'[viz] Trace {trace_id}: no spans found', file=sys.stderr)
    sys.exit(1)

# Parse origin time
all_times = []
for s in starts.values():
    try:
        t = datetime.fromisoformat(s['start_time'].replace('Z', '+00:00'))
        all_times.append(t)
    except Exception:
        pass

origin = min(all_times)
span_count = len(starts)

# Compute total duration
max_end_ms = 0
for sid, e in ends.items():
    s = starts.get(sid)
    if s:
        try:
            st = datetime.fromisoformat(s['start_time'].replace('Z', '+00:00'))
            offset_ms = int((st - origin).total_seconds() * 1000)
            end_ms = offset_ms + e.get('duration_ms', 0)
            if end_ms > max_end_ms:
                max_end_ms = end_ms
        except Exception:
            pass

if max_end_ms == 0:
    max_end_ms = 1

# Build tree structure
children = {}
roots = []
for sid, s in starts.items():
    parent = s.get('parent_span_id', '')
    if parent and parent in starts:
        children.setdefault(parent, []).append(sid)
    else:
        roots.append(sid)

# Compute depth per span
def get_depth(sid, depth=0):
    s = starts.get(sid, {})
    parent = s.get('parent_span_id', '')
    if parent and parent in starts:
        return get_depth(parent, depth + 1)
    return depth

# Build span data for JS
spans_js = []
def collect_spans(sid_list):
    for sid in sid_list:
        s = starts.get(sid, {})
        e = ends.get(sid, {})
        name = s.get('name', '?')
        status = e.get('status', 'in-progress')
        dur = e.get('duration_ms', 0)
        depth = get_depth(sid)
        try:
            st = datetime.fromisoformat(s['start_time'].replace('Z', '+00:00'))
            offset_ms = int((st - origin).total_seconds() * 1000)
        except Exception:
            offset_ms = 0

        spans_js.append({
            'id': sid,
            'name': name,
            'status': status,
            'duration_ms': dur,
            'offset_ms': offset_ms,
            'depth': depth,
            'parent': s.get('parent_span_id', '')
        })
        kids = children.get(sid, [])
        if kids:
            collect_spans(sorted(kids, key=lambda x: starts.get(x, {}).get('start_time', '')))

# Sort roots by start time
roots.sort(key=lambda x: starts.get(x, {}).get('start_time', ''))
collect_spans(roots)

error_count = sum(1 for e in ends.values() if e.get('status') == 'error')
origin_str = origin.strftime('%Y-%m-%d %H:%M:%S UTC')

html = '''<!DOCTYPE html>
<html lang=\"en\">
<head>
<meta charset=\"UTF-8\">
<meta name=\"viewport\" content=\"width=device-width, initial-scale=1.0\">
<title>Flame Chart: ''' + trace_id + '''</title>
<style>
  * { margin: 0; padding: 0; box-sizing: border-box; }
  body { font-family: -apple-system, BlinkMacSystemFont, \"Segoe UI\", Roboto, monospace; background: #1a1a2e; color: #e0e0e0; padding: 20px; }
  .header { background: #16213e; border-radius: 8px; padding: 16px 24px; margin-bottom: 20px; border: 1px solid #0f3460; }
  .header h1 { font-size: 18px; color: #e94560; margin-bottom: 8px; }
  .header .meta { display: flex; gap: 24px; font-size: 13px; color: #a0a0c0; }
  .header .meta span { display: inline-flex; align-items: center; gap: 6px; }
  .header .meta .label { color: #7070a0; }
  .flame-chart { background: #16213e; border-radius: 8px; padding: 16px; border: 1px solid #0f3460; overflow-x: auto; }
  .timeline { position: relative; min-height: 40px; margin-top: 8px; }
  .timeline-ruler { display: flex; justify-content: space-between; font-size: 11px; color: #7070a0; padding: 0 0 8px 200px; border-bottom: 1px solid #0f3460; margin-bottom: 8px; }
  .span-row { display: flex; align-items: center; height: 28px; margin: 2px 0; position: relative; }
  .span-label { width: 200px; min-width: 200px; font-size: 12px; color: #c0c0e0; padding-right: 8px; text-align: right; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .span-track { flex: 1; position: relative; height: 24px; }
  .span-bar { position: absolute; height: 22px; border-radius: 3px; min-width: 2px; cursor: pointer; display: flex; align-items: center; padding: 0 6px; font-size: 11px; color: #fff; overflow: hidden; white-space: nowrap; transition: opacity 0.2s; }
  .span-bar:hover { opacity: 0.85; box-shadow: 0 0 8px rgba(255,255,255,0.3); }
  .span-bar.ok { background: #2ecc71; }
  .span-bar.error { background: #e74c3c; }
  .span-bar.in-progress { background: #f39c12; }
  .span-bar.unknown { background: #7f8c8d; }
  .tooltip { display: none; position: fixed; background: #0a0a1a; border: 1px solid #e94560; border-radius: 6px; padding: 10px 14px; font-size: 12px; color: #e0e0e0; z-index: 1000; pointer-events: none; max-width: 300px; }
  .tooltip .tt-name { font-weight: bold; color: #e94560; margin-bottom: 4px; }
  .tooltip .tt-row { margin: 2px 0; }
  .tooltip .tt-label { color: #7070a0; }
  .legend { display: flex; gap: 16px; margin-top: 16px; font-size: 12px; }
  .legend-item { display: flex; align-items: center; gap: 6px; }
  .legend-swatch { width: 14px; height: 14px; border-radius: 3px; }
</style>
</head>
<body>
<div class=\"header\">
  <h1>Flame Chart: ''' + trace_id + '''</h1>
  <div class=\"meta\">
    <span><span class=\"label\">Start:</span> ''' + origin_str + '''</span>
    <span><span class=\"label\">Duration:</span> ''' + str(max_end_ms) + '''ms</span>
    <span><span class=\"label\">Spans:</span> ''' + str(span_count) + '''</span>
    <span><span class=\"label\">Errors:</span> ''' + str(error_count) + '''</span>
  </div>
</div>
<div class=\"flame-chart\">
  <div class=\"timeline-ruler\" id=\"ruler\"></div>
  <div class=\"timeline\" id=\"timeline\"></div>
  <div class=\"legend\">
    <div class=\"legend-item\"><div class=\"legend-swatch\" style=\"background:#2ecc71\"></div> OK</div>
    <div class=\"legend-item\"><div class=\"legend-swatch\" style=\"background:#e74c3c\"></div> Error</div>
    <div class=\"legend-item\"><div class=\"legend-swatch\" style=\"background:#f39c12\"></div> In-Progress</div>
  </div>
</div>
<div class=\"tooltip\" id=\"tooltip\">
  <div class=\"tt-name\" id=\"tt-name\"></div>
  <div class=\"tt-row\"><span class=\"tt-label\">Duration:</span> <span id=\"tt-dur\"></span></div>
  <div class=\"tt-row\"><span class=\"tt-label\">Offset:</span> <span id=\"tt-offset\"></span></div>
  <div class=\"tt-row\"><span class=\"tt-label\">Status:</span> <span id=\"tt-status\"></span></div>
  <div class=\"tt-row\"><span class=\"tt-label\">Depth:</span> <span id=\"tt-depth\"></span></div>
</div>
<script>
var SPANS = ''' + json.dumps(spans_js) + ''';
var TOTAL_MS = ''' + str(max_end_ms) + ''';

var timeline = document.getElementById('timeline');
var ruler = document.getElementById('ruler');
var tooltip = document.getElementById('tooltip');

// Ruler ticks
var TICK_COUNT = 5;
for (var i = 0; i <= TICK_COUNT; i++) {
  var tick = document.createElement('span');
  tick.textContent = Math.round(TOTAL_MS * i / TICK_COUNT) + 'ms';
  ruler.appendChild(tick);
}

SPANS.forEach(function(sp) {
  var row = document.createElement('div');
  row.className = 'span-row';

  var label = document.createElement('div');
  label.className = 'span-label';
  label.style.paddingLeft = (sp.depth * 16) + 'px';
  label.textContent = sp.name;

  var track = document.createElement('div');
  track.className = 'span-track';

  var bar = document.createElement('div');
  var statusClass = sp.status === 'ok' ? 'ok' : sp.status === 'error' ? 'error' : sp.status === 'in-progress' ? 'in-progress' : 'unknown';
  bar.className = 'span-bar ' + statusClass;
  var leftPct = (sp.offset_ms / TOTAL_MS * 100);
  var widthPct = Math.max(0.5, sp.duration_ms / TOTAL_MS * 100);
  bar.style.left = leftPct + '%';
  bar.style.width = widthPct + '%';
  if (widthPct > 5) {
    bar.textContent = sp.duration_ms + 'ms';
  }

  bar.addEventListener('mousemove', function(e) {
    tooltip.style.display = 'block';
    tooltip.style.left = (e.clientX + 12) + 'px';
    tooltip.style.top = (e.clientY + 12) + 'px';
    document.getElementById('tt-name').textContent = sp.name;
    document.getElementById('tt-dur').textContent = sp.duration_ms + 'ms';
    document.getElementById('tt-offset').textContent = sp.offset_ms + 'ms';
    document.getElementById('tt-status').textContent = sp.status;
    document.getElementById('tt-depth').textContent = sp.depth;
  });
  bar.addEventListener('mouseleave', function() {
    tooltip.style.display = 'none';
  });

  track.appendChild(bar);
  row.appendChild(label);
  row.appendChild(track);
  timeline.appendChild(row);
});
</script>
</body>
</html>'''

os.makedirs(viz_dir, exist_ok=True)
out_file = os.path.join(viz_dir, trace_id + '.html')
with open(out_file, 'w') as f:
    f.write(html)

print(out_file)
" "$traces_dir_py" "$trace_id" "$viz_dir_py"
}

# ---------------------------------------------------------------------------
# Visualization: List all traces
# ---------------------------------------------------------------------------
telemetry_viz_list() {
  local root; root="$(_tviz_project_root)"
  local traces_dir="$root/logs/telemetry/traces"
  local traces_dir_py; traces_dir_py="$(_tviz_native_path "$traces_dir")"

  python3 -c "
import json, glob, sys, os
from datetime import datetime

traces_dir = sys.argv[1]
result = []

if not os.path.isdir(traces_dir):
    print(json.dumps([]))
    sys.exit(0)

trace_files = sorted(glob.glob(os.path.join(traces_dir, '*.jsonl')))

for tf in trace_files:
    trace_id = os.path.splitext(os.path.basename(tf))[0]
    span_count = 0
    start_times = []
    end_times = []
    has_error = False
    all_ended = True

    with open(tf, 'r') as f:
        for line in f:
            try:
                entry = json.loads(line.strip())
                if entry.get('type') == 'span_start':
                    span_count += 1
                    st = entry.get('start_time', '')
                    if st:
                        start_times.append(st)
                elif entry.get('type') == 'span_end':
                    if entry.get('status') == 'error':
                        has_error = True
                    et = entry.get('end_time', '')
                    if et:
                        end_times.append(et)
            except Exception:
                continue

    # Check if all spans ended
    ended_count = len(end_times)
    if ended_count < span_count:
        all_ended = False

    start_time = min(start_times) if start_times else ''

    # Compute duration
    duration_ms = 0
    if start_times and end_times:
        try:
            origin = datetime.fromisoformat(min(start_times).replace('Z', '+00:00'))
            latest = datetime.fromisoformat(max(end_times).replace('Z', '+00:00'))
            duration_ms = int((latest - origin).total_seconds() * 1000)
        except Exception:
            pass

    status = 'error' if has_error else ('in-progress' if not all_ended else 'ok')

    result.append({
        'trace_id': trace_id,
        'span_count': span_count,
        'start_time': start_time,
        'duration_ms': duration_ms,
        'status': status
    })

print(json.dumps(result, indent=2))
" "$traces_dir_py"
}

# ---------------------------------------------------------------------------
# Visualization: Summary stats
# ---------------------------------------------------------------------------
telemetry_viz_summary() {
  local root; root="$(_tviz_project_root)"
  local traces_dir="$root/logs/telemetry/traces"
  local traces_dir_py; traces_dir_py="$(_tviz_native_path "$traces_dir")"

  python3 -c "
import json, glob, sys, os
from datetime import datetime

traces_dir = sys.argv[1]

if not os.path.isdir(traces_dir):
    print(json.dumps({'trace_count': 0, 'avg_spans': 0, 'error_rate_pct': 0, 'avg_duration_ms': 0}))
    sys.exit(0)

trace_files = sorted(glob.glob(os.path.join(traces_dir, '*.jsonl')))
trace_count = len(trace_files)
total_spans = 0
total_ended = 0
total_errors = 0
total_duration_ms = 0

for tf in trace_files:
    spans_in_trace = 0
    start_times = []
    end_times = []

    with open(tf, 'r') as f:
        for line in f:
            try:
                entry = json.loads(line.strip())
                if entry.get('type') == 'span_start':
                    total_spans += 1
                    spans_in_trace += 1
                    st = entry.get('start_time', '')
                    if st:
                        start_times.append(st)
                elif entry.get('type') == 'span_end':
                    total_ended += 1
                    if entry.get('status') == 'error':
                        total_errors += 1
                    et = entry.get('end_time', '')
                    if et:
                        end_times.append(et)
            except Exception:
                continue

    if start_times and end_times:
        try:
            origin = datetime.fromisoformat(min(start_times).replace('Z', '+00:00'))
            latest = datetime.fromisoformat(max(end_times).replace('Z', '+00:00'))
            total_duration_ms += int((latest - origin).total_seconds() * 1000)
        except Exception:
            pass

avg_spans = round(total_spans / trace_count, 1) if trace_count > 0 else 0
error_rate = round(total_errors / total_ended * 100, 1) if total_ended > 0 else 0
avg_duration = round(total_duration_ms / trace_count, 1) if trace_count > 0 else 0

result = {
    'trace_count': trace_count,
    'total_spans': total_spans,
    'avg_spans': avg_spans,
    'total_errors': total_errors,
    'error_rate_pct': error_rate,
    'avg_duration_ms': avg_duration
}

print(json.dumps(result, indent=2))
" "$traces_dir_py"
}

# ---------------------------------------------------------------------------
# Scanner: Trace inventory (Lima)
# ---------------------------------------------------------------------------
_lima_scan_traces() {
  local root; root="$(_tviz_project_root)"
  local traces_dir="$root/logs/telemetry/traces"
  local traces_dir_py; traces_dir_py="$(_tviz_native_path "$traces_dir")"

  local result
  result="$(python3 -c "
import json, glob, sys, os

traces_dir = sys.argv[1]
findings = []

if not os.path.isdir(traces_dir):
    print(json.dumps({'status': 'ok', 'findings': [{'type': 'trace_inventory', 'detail': '0 traces found', 'severity': 'info', 'metrics': {'count': 0, 'oldest': '', 'newest': ''}}]}))
    sys.exit(0)

trace_files = sorted(glob.glob(os.path.join(traces_dir, '*.jsonl')))
count = len(trace_files)

oldest = ''
newest = ''
if trace_files:
    oldest = os.path.splitext(os.path.basename(trace_files[0]))[0]
    newest = os.path.splitext(os.path.basename(trace_files[-1]))[0]

findings.append({
    'type': 'trace_inventory',
    'detail': f'{count} trace(s) found. Oldest: {oldest}. Newest: {newest}.',
    'severity': 'info',
    'metrics': {'count': count, 'oldest': oldest, 'newest': newest}
})

print(json.dumps({'status': 'ok', 'findings': findings}))
" "$traces_dir_py" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _LIMA_TRACES_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _LIMA_TRACES_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Scanner: Slow spans (Lima)
# ---------------------------------------------------------------------------
_lima_scan_slow_spans() {
  local root; root="$(_tviz_project_root)"
  local traces_dir="$root/logs/telemetry/traces"
  local traces_dir_py; traces_dir_py="$(_tviz_native_path "$traces_dir")"
  local threshold="${_LIMA_SLOW_SPAN_THRESHOLD_MS}"

  local result
  result="$(python3 -c "
import json, glob, sys, os

traces_dir = sys.argv[1]
threshold_ms = int(sys.argv[2])
findings = []

if not os.path.isdir(traces_dir):
    print(json.dumps({'status': 'ok', 'findings': []}))
    sys.exit(0)

trace_files = sorted(glob.glob(os.path.join(traces_dir, '*.jsonl')))
span_names = {}
slow_count = 0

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
                elif entry.get('type') == 'span_end':
                    dur = entry.get('duration_ms', 0)
                    if dur > threshold_ms:
                        sid = entry.get('span_id', '')
                        info = span_names.get(sid, {'name': 'unknown', 'trace_id': ''})
                        findings.append({
                            'type': 'slow_span',
                            'detail': f'Span \"{info[\"name\"]}\" took {dur}ms (threshold: {threshold_ms}ms) in trace {info[\"trace_id\"]}',
                            'severity': 'warning',
                            'span_id': sid,
                            'trace_id': info['trace_id'],
                            'span_name': info['name'],
                            'duration_ms': dur
                        })
                        slow_count += 1
            except Exception:
                continue

worst = 'ok'
if slow_count > 0:
    findings.insert(0, {
        'type': 'slow_spans_summary',
        'detail': f'{slow_count} span(s) exceeded {threshold_ms}ms threshold',
        'severity': 'warning',
        'metrics': {'slow_count': slow_count, 'threshold_ms': threshold_ms}
    })
    worst = 'warning'

print(json.dumps({'status': worst, 'findings': findings}))
" "$traces_dir_py" "$threshold" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _LIMA_SLOW_SPANS_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _LIMA_SLOW_SPANS_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Scanner: Error rate per span type (Lima)
# ---------------------------------------------------------------------------
_lima_scan_error_rate() {
  local root; root="$(_tviz_project_root)"
  local traces_dir="$root/logs/telemetry/traces"
  local traces_dir_py; traces_dir_py="$(_tviz_native_path "$traces_dir")"

  local result
  result="$(python3 -c "
import json, glob, sys, os

traces_dir = sys.argv[1]
findings = []

if not os.path.isdir(traces_dir):
    print(json.dumps({'status': 'ok', 'findings': []}))
    sys.exit(0)

trace_files = sorted(glob.glob(os.path.join(traces_dir, '*.jsonl')))
span_names = {}
counts_by_type = {}  # name -> {'total': N, 'errors': N}

for tf in trace_files:
    with open(tf, 'r') as f:
        for line in f:
            try:
                entry = json.loads(line.strip())
                if entry.get('type') == 'span_start':
                    span_names[entry['span_id']] = entry.get('name', 'unknown')
                elif entry.get('type') == 'span_end':
                    sid = entry.get('span_id', '')
                    name = span_names.get(sid, 'unknown')
                    if name not in counts_by_type:
                        counts_by_type[name] = {'total': 0, 'errors': 0}
                    counts_by_type[name]['total'] += 1
                    if entry.get('status') == 'error':
                        counts_by_type[name]['errors'] += 1
            except Exception:
                continue

worst = 'ok'
for name, counts in sorted(counts_by_type.items()):
    total = counts['total']
    errors = counts['errors']
    rate = round(errors / total * 100, 1) if total > 0 else 0
    sev = 'warning' if rate > 0 else 'info'
    if sev == 'warning':
        worst = 'warning'

    findings.append({
        'type': 'error_rate_by_type',
        'detail': f'{name}: {errors}/{total} errors ({rate}%)',
        'severity': sev,
        'span_name': name,
        'metrics': {'total': total, 'errors': errors, 'error_rate_pct': rate}
    })

print(json.dumps({'status': worst, 'findings': findings}))
" "$traces_dir_py" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _LIMA_ERROR_RATE_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _LIMA_ERROR_RATE_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Scanner: Trace depth distribution (Lima)
# ---------------------------------------------------------------------------
_lima_scan_depth() {
  local root; root="$(_tviz_project_root)"
  local traces_dir="$root/logs/telemetry/traces"
  local traces_dir_py; traces_dir_py="$(_tviz_native_path "$traces_dir")"

  local result
  result="$(python3 -c "
import json, glob, sys, os

traces_dir = sys.argv[1]
findings = []

if not os.path.isdir(traces_dir):
    print(json.dumps({'status': 'ok', 'findings': [{'type': 'depth_distribution', 'detail': 'No traces found', 'severity': 'info', 'metrics': {'distribution': {}}}]}))
    sys.exit(0)

trace_files = sorted(glob.glob(os.path.join(traces_dir, '*.jsonl')))
depth_counts = {}  # depth -> count of traces with that max depth

for tf in trace_files:
    starts = {}
    with open(tf, 'r') as f:
        for line in f:
            try:
                entry = json.loads(line.strip())
                if entry.get('type') == 'span_start':
                    starts[entry['span_id']] = entry
            except Exception:
                continue

    if not starts:
        continue

    # Compute max depth in this trace
    def get_depth(sid, visited=None):
        if visited is None:
            visited = set()
        if sid in visited:
            return 0
        visited.add(sid)
        s = starts.get(sid, {})
        parent = s.get('parent_span_id', '')
        if parent and parent in starts:
            return 1 + get_depth(parent, visited)
        return 0

    max_depth = 0
    for sid in starts:
        d = get_depth(sid)
        if d > max_depth:
            max_depth = d

    depth_counts[max_depth] = depth_counts.get(max_depth, 0) + 1

# Format distribution
dist_parts = [f'depth {d}: {c} trace(s)' for d, c in sorted(depth_counts.items())]
detail = '; '.join(dist_parts) if dist_parts else 'No traces found'

findings.append({
    'type': 'depth_distribution',
    'detail': f'Trace depth distribution: {detail}',
    'severity': 'info',
    'metrics': {'distribution': {str(k): v for k, v in depth_counts.items()}}
})

print(json.dumps({'status': 'ok', 'findings': findings}))
" "$traces_dir_py" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _LIMA_DEPTH_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _LIMA_DEPTH_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Main: Run all Lima scanners
# ---------------------------------------------------------------------------
lima_scan_all() {
  _lima_scan_traces
  _lima_scan_slow_spans
  _lima_scan_error_rate
  _lima_scan_depth

  echo "[lima] Scan complete: traces=${_LIMA_TRACES_STATUS} slow_spans=${_LIMA_SLOW_SPANS_STATUS} error_rate=${_LIMA_ERROR_RATE_STATUS} depth=${_LIMA_DEPTH_STATUS}"
}
