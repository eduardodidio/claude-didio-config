#!/usr/bin/env bash
# didio-dob-chart.sh — Generate HTML comparison chart from DOB multi-feature comparison
# Usage: didio dob-chart <comparison-dir-or-json>
set -euo pipefail

# --- help ---
if [[ "${1:-}" == "--help" || "${1:-}" == "-h" ]]; then
  cat <<'HELP'
USAGE:
  didio dob-chart <comparison-dir-or-json>

ARGUMENTS:
  comparison-dir-or-json   Path to a multi-feature directory containing
                           comparison.json, or direct path to comparison.json

OUTPUT:
  Writes chart.html in the same directory as comparison.json.
  Opens in browser if not running headless.
  Exit 0 on success, exit 1 on missing input.
HELP
  exit 0
fi

INPUT="${1:-}"
if [[ -z "$INPUT" ]]; then
  echo "[dob-chart] ERROR: comparison-dir-or-json argument required" >&2
  exit 2
fi

# Resolve the comparison.json path
if [[ -d "$INPUT" ]]; then
  COMPARISON_JSON="$INPUT/comparison.json"
elif [[ -f "$INPUT" ]]; then
  COMPARISON_JSON="$INPUT"
else
  echo "[dob-chart] ERROR: not found: $INPUT" >&2
  exit 1
fi

if [[ ! -f "$COMPARISON_JSON" ]]; then
  echo "[dob-chart] ERROR: comparison.json not found in $INPUT" >&2
  exit 1
fi

OUTPUT_DIR="$(dirname "$COMPARISON_JSON")"
OUTPUT_HTML="$OUTPUT_DIR/chart.html"

echo "[dob-chart] input=$COMPARISON_JSON output=$OUTPUT_HTML"

python3 -c "
import json, os

comparison = json.load(open('$COMPARISON_JSON'))
fixtures = comparison.get('fixtures', {})
cross = comparison.get('cross_comparison', {})
size_analysis = comparison.get('size_category_analysis', {})
k = comparison.get('k', 3)

# Dimension display names
DIM_NAMES = {
    'task_decomposition': 'Task Decomp.',
    'parallel_efficiency': 'Parallel Eff.',
    'context_isolation': 'Context Isol.',
    'token_efficiency': 'Token Eff.',
    'test_coverage_delta': 'Test Coverage',
    'diagram_accuracy': 'Diagram Acc.',
    'guardrail_compliance': 'Guardrails',
    'recovery_resilience': 'Recovery',
    'learning_retention': 'Learning Ret.',
    'pipeline_autonomy': 'Autonomy',
    'time_to_feature': 'Time-to-Feature',
    'rework_rate': 'Rework Rate'
}

# Size category colors
SIZE_COLORS = {
    'small': '#22c55e',    # green
    'medium': '#eab308',   # yellow
    'large': '#ef4444'     # red
}

# Fixture colors (distinct per fixture)
FIXTURE_COLORS = ['#3b82f6', '#22c55e', '#ef4444', '#eab308', '#a855f7']

# Build ordered fixture list by size
size_order = {'small': 0, 'medium': 1, 'large': 2, 'unknown': 3}
sorted_fixtures = sorted(fixtures.items(), key=lambda x: size_order.get(x[1]['size_category'], 99))
fixture_names = [f[0] for f in sorted_fixtures]

# Dimension IDs in order
dim_ids = sorted(cross.keys())

# Build chart data
chart_data = []
for idx, fname in enumerate(fixture_names):
    fdata = fixtures[fname]
    color = FIXTURE_COLORS[idx % len(FIXTURE_COLORS)]
    values = []
    for dim_id in dim_ids:
        dim_cross = cross.get(dim_id, {})
        if fname in dim_cross:
            values.append(dim_cross[fname]['mean'])
        else:
            values.append(0)
    chart_data.append({
        'name': fname,
        'size': fdata['size_category'],
        'color': color,
        'values': values,
        'overall_score': fdata['overall_score'],
        'overall_pct': fdata['overall_pct']
    })

dim_labels = [DIM_NAMES.get(d, d) for d in dim_ids]

html = '''<!DOCTYPE html>
<html lang=\"en\">
<head>
<meta charset=\"UTF-8\">
<meta name=\"viewport\" content=\"width=device-width, initial-scale=1.0\">
<title>DOB Multi-Feature Benchmark Comparison</title>
<style>
  * { margin: 0; padding: 0; box-sizing: border-box; }
  body { font-family: -apple-system, BlinkMacSystemFont, 'Segoe UI', sans-serif; background: #0f172a; color: #e2e8f0; padding: 24px; }
  h1 { font-size: 1.5rem; margin-bottom: 8px; color: #f8fafc; }
  h2 { font-size: 1.1rem; margin: 24px 0 12px; color: #94a3b8; }
  .subtitle { color: #64748b; font-size: 0.9rem; margin-bottom: 24px; }
  .summary-cards { display: flex; gap: 16px; flex-wrap: wrap; margin-bottom: 24px; }
  .summary-card { background: #1e293b; border-radius: 8px; padding: 16px 20px; min-width: 200px; flex: 1; }
  .summary-card .name { font-weight: 600; font-size: 1rem; }
  .summary-card .size { font-size: 0.75rem; padding: 2px 8px; border-radius: 999px; display: inline-block; margin-left: 8px; }
  .summary-card .score { font-size: 1.8rem; font-weight: 700; margin: 8px 0 4px; }
  .summary-card .pct { color: #94a3b8; font-size: 0.85rem; }
  .chart-container { background: #1e293b; border-radius: 8px; padding: 24px; margin-bottom: 24px; overflow-x: auto; }
  .chart { display: flex; align-items: flex-end; gap: 4px; height: 300px; min-width: 800px; padding-bottom: 60px; position: relative; }
  .dim-group { display: flex; flex-direction: column; align-items: center; flex: 1; min-width: 60px; }
  .bars { display: flex; gap: 2px; align-items: flex-end; height: 240px; }
  .bar { width: 20px; border-radius: 3px 3px 0 0; transition: opacity 0.2s; position: relative; }
  .bar:hover { opacity: 0.8; }
  .bar-label { position: absolute; top: -18px; left: 50%; transform: translateX(-50%); font-size: 0.65rem; color: #cbd5e1; white-space: nowrap; }
  .dim-label { font-size: 0.7rem; color: #94a3b8; margin-top: 8px; text-align: center; writing-mode: vertical-rl; transform: rotate(180deg); height: 50px; }
  .legend { display: flex; gap: 16px; margin-top: 16px; flex-wrap: wrap; }
  .legend-item { display: flex; align-items: center; gap: 6px; font-size: 0.8rem; }
  .legend-swatch { width: 14px; height: 14px; border-radius: 3px; }
  .gridlines { position: absolute; left: 0; right: 0; bottom: 60px; height: 240px; pointer-events: none; }
  .gridline { position: absolute; left: 0; right: 0; border-top: 1px dashed #334155; }
  .gridline-label { position: absolute; left: -24px; font-size: 0.6rem; color: #475569; transform: translateY(-50%); }
  .score-color-high { color: #22c55e; }
  .score-color-mid { color: #eab308; }
  .score-color-low { color: #ef4444; }
  .table-container { background: #1e293b; border-radius: 8px; padding: 16px; overflow-x: auto; }
  table { width: 100%; border-collapse: collapse; font-size: 0.85rem; }
  th { text-align: left; padding: 8px 12px; border-bottom: 1px solid #334155; color: #94a3b8; font-weight: 600; }
  td { padding: 8px 12px; border-bottom: 1px solid #1e293b; }
  tr:hover td { background: #334155; }
  .footer { margin-top: 24px; color: #475569; font-size: 0.75rem; text-align: center; }
</style>
</head>
<body>
<h1>DOB Multi-Feature Benchmark</h1>
<p class=\"subtitle\">K=''' + str(k) + ''' runs per fixture | ''' + str(len(fixture_names)) + ''' features compared | Generated by didio dob-chart</p>

<div class=\"summary-cards\">
'''

for cd in chart_data:
    score_class = 'score-color-high' if cd['overall_pct'] >= 75 else ('score-color-mid' if cd['overall_pct'] >= 50 else 'score-color-low')
    size_color = SIZE_COLORS.get(cd['size'], '#64748b')
    html += f'''  <div class=\"summary-card\">
    <span class=\"name\">{cd['name']}</span>
    <span class=\"size\" style=\"background:{size_color}33;color:{size_color}\">{cd['size'].upper()}</span>
    <div class=\"score {score_class}\">{cd['overall_score']}/{fixtures[cd['name']]['overall_max']}</div>
    <div class=\"pct\">{cd['overall_pct']}% of maximum</div>
  </div>
'''

html += '</div>\\n<h2>Dimension Comparison</h2>\\n<div class=\"chart-container\">\\n<div class=\"chart\">\\n'

# Gridlines
html += '<div class=\"gridlines\">\\n'
for val in [2, 4, 6, 8, 10]:
    pct = val / 10 * 100
    html += f'  <div class=\"gridline\" style=\"bottom:{pct}%\"><span class=\"gridline-label\">{val}</span></div>\\n'
html += '</div>\\n'

# Bars per dimension
for di, dim_id in enumerate(dim_ids):
    html += '<div class=\"dim-group\">\\n<div class=\"bars\">\\n'
    for cd in chart_data:
        val = cd['values'][di]
        height_pct = val / 10 * 100
        height_px = val / 10 * 240
        html += f'  <div class=\"bar\" style=\"height:{height_px}px;background:{cd[\"color\"]}\" title=\"{cd[\"name\"]}: {val}\"><span class=\"bar-label\">{val}</span></div>\\n'
    html += '</div>\\n'
    html += f'<div class=\"dim-label\">{dim_labels[di]}</div>\\n'
    html += '</div>\\n'

html += '</div>\\n'

# Legend
html += '<div class=\"legend\">\\n'
for cd in chart_data:
    html += f'  <div class=\"legend-item\"><div class=\"legend-swatch\" style=\"background:{cd[\"color\"]}\"></div>{cd[\"name\"]} ({cd[\"size\"]})</div>\\n'
html += '</div>\\n</div>\\n'

# Detail table
html += '<h2>Detailed Scores</h2>\\n<div class=\"table-container\">\\n<table>\\n<tr><th>Dimension</th>'
for cd in chart_data:
    html += f'<th>{cd[\"name\"]}<br><small>({cd[\"size\"]})</small></th>'
html += '</tr>\\n'

for di, dim_id in enumerate(dim_ids):
    html += f'<tr><td>{dim_labels[di]}</td>'
    for cd in chart_data:
        val = cd['values'][di]
        cls = 'score-color-high' if val >= 8 else ('score-color-mid' if val >= 5 else 'score-color-low')
        html += f'<td class=\"{cls}\">{val}</td>'
    html += '</tr>\\n'

# Overall row
html += '<tr style=\"font-weight:700;border-top:2px solid #475569\"><td>OVERALL</td>'
for cd in chart_data:
    cls = 'score-color-high' if cd['overall_pct'] >= 75 else ('score-color-mid' if cd['overall_pct'] >= 50 else 'score-color-low')
    html += f'<td class=\"{cls}\">{cd[\"overall_score\"]} ({cd[\"overall_pct\"]}%)</td>'
html += '</tr>\\n</table>\\n</div>\\n'

html += '''
<div class=\"footer\">
  DOB (Didio Orchestrator Benchmark) | claude-didio-config framework | F63
</div>
</body>
</html>
'''

out_path = '$OUTPUT_HTML'
with open(out_path, 'w') as f:
    f.write(html)
print(f'[dob-chart] chart written to {out_path}')
"

echo "[dob-chart] done: $OUTPUT_HTML"
