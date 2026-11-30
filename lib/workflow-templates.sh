#!/usr/bin/env bash
# workflow-templates.sh -- Workflow template registry library.
#
# Source this file (do NOT execute directly):
#   source "$DIDIO_HOME/lib/workflow-templates.sh"
#
# Functions:
#   workflow_list            List all available templates as JSON
#   workflow_describe <name> Print human-readable description
#   workflow_apply <name> <FXX>  Write task manifest for feature
#   workflow_validate <name>     Validate template has required fields
#
# Scanner functions:
#   _wft_scan_templates      Inventory of available templates
#   _wft_scan_usage          Which workflows have been used
#   _wft_scan_success_rates  Success rate per workflow type

[[ -n "${_WORKFLOW_TEMPLATES_LOADED:-}" ]] && return 0
_WORKFLOW_TEMPLATES_LOADED=1

_wft_project_root() {
  if [[ -n "${DIDIO_PROJECT_ROOT:-}" ]]; then echo "$DIDIO_PROJECT_ROOT"
  elif [[ -n "${PROJECT_ROOT:-}" ]]; then echo "$PROJECT_ROOT"
  else echo "$PWD"; fi
}

_wft_native_path() {
  if command -v cygpath &>/dev/null; then cygpath -m "$1"; else echo "$1"; fi
}

# ---------------------------------------------------------------------------
# Template definitions
# ---------------------------------------------------------------------------
_WFT_TEMPLATES='[
  {
    "name": "feature",
    "description": "Full feature pipeline: Architect, Developer, TechLead, QA with parallel Waves",
    "stages": ["architect", "developer", "techlead", "qa", "readiness", "tea"],
    "file": "agents/workflows/feature-workflow.md"
  },
  {
    "name": "bugfix",
    "description": "Fast-track bugfix: skip Architect, Developer+QA only",
    "stages": ["developer", "qa"],
    "file": "agents/workflows/bugfix-workflow.md"
  },
  {
    "name": "refactor",
    "description": "TechLead-first refactoring: TechLead scope review, Developer, TechLead+QA validation",
    "stages": ["developer", "techlead", "qa"],
    "file": "agents/workflows/refactor-workflow.md"
  },
  {
    "name": "migration",
    "description": "Phased migration with rollback checkpoints at every phase",
    "stages": ["architect", "developer", "techlead", "qa", "readiness", "tea"],
    "file": "agents/workflows/migration-workflow.md"
  },
  {
    "name": "hotfix",
    "description": "Single-wave emergency pipeline: Developer+QA, deferred post-review",
    "stages": ["developer", "qa"],
    "file": "agents/workflows/hotfix-workflow.md"
  },
  {
    "name": "spike",
    "description": "Architect-only research spike: produces ADR, no implementation",
    "stages": ["architect"],
    "file": "agents/workflows/spike-workflow.md"
  }
]'

# ---------------------------------------------------------------------------
# workflow_list — List all available templates as JSON
# ---------------------------------------------------------------------------
workflow_list() {
  local root; root="$(_wft_project_root)"
  local root_py; root_py="$(_wft_native_path "$root")"

  python3 -c "
import json, sys, os

templates = json.loads(sys.argv[1])
root = sys.argv[2]

# Check custom templates dir from config
config_path = os.path.join(root, 'didio.config.json')
custom_dir = ''
if os.path.isfile(config_path):
    try:
        with open(config_path, 'r') as f:
            cfg = json.load(f)
        custom_dir = cfg.get('workflows', {}).get('custom_templates_dir', '')
    except Exception:
        pass

# Verify each template file exists
result = []
for t in templates:
    filepath = os.path.join(root, t['file'])
    t['exists'] = os.path.isfile(filepath)
    result.append(t)

# Scan custom templates directory
if custom_dir and os.path.isdir(os.path.join(root, custom_dir)):
    import glob
    for md in sorted(glob.glob(os.path.join(root, custom_dir, '*-workflow.md'))):
        name = os.path.basename(md).replace('-workflow.md', '')
        if not any(t['name'] == name for t in result):
            result.append({
                'name': name,
                'description': f'Custom workflow: {name}',
                'stages': [],
                'file': os.path.relpath(md, root),
                'exists': True
            })

print(json.dumps(result, indent=2))
" "$_WFT_TEMPLATES" "$root_py"
}

# ---------------------------------------------------------------------------
# workflow_describe <name> — Print human-readable description
# ---------------------------------------------------------------------------
workflow_describe() {
  local name="${1:?workflow_describe requires a template name}"
  local root; root="$(_wft_project_root)"
  local root_py; root_py="$(_wft_native_path "$root")"

  python3 -c "
import json, sys, os

templates = json.loads(sys.argv[1])
name = sys.argv[2]
root = sys.argv[3]

tmpl = None
for t in templates:
    if t['name'] == name:
        tmpl = t
        break

if not tmpl:
    print(f'ERROR: Unknown workflow template: {name}', file=sys.stderr)
    sys.exit(1)

filepath = os.path.join(root, tmpl['file'])

print(f'Workflow: {tmpl[\"name\"]}')
print(f'Description: {tmpl[\"description\"]}')
print(f'Stages: {\" -> \".join(tmpl[\"stages\"])}')
print(f'Template file: {tmpl[\"file\"]}')
print(f'File exists: {os.path.isfile(filepath)}')
print()

if os.path.isfile(filepath):
    with open(filepath, 'r', errors='replace') as f:
        content = f.read()
    # Extract stages section
    in_stages = False
    for line in content.split(chr(10)):
        if line.startswith('## Stages'):
            in_stages = True
            print('Stage Configuration:')
            continue
        if in_stages:
            if line.startswith('## '):
                break
            if line.strip().startswith('- **'):
                print(f'  {line.strip()}')
" "$_WFT_TEMPLATES" "$name" "$root_py"
}

# ---------------------------------------------------------------------------
# workflow_apply <name> <FXX> — Write task manifest for feature
# ---------------------------------------------------------------------------
workflow_apply() {
  local name="${1:?workflow_apply requires a template name}"
  local feature="${2:?workflow_apply requires a feature ID (e.g. F96)}"
  local root; root="$(_wft_project_root)"
  local root_py; root_py="$(_wft_native_path "$root")"

  python3 -c "
import json, sys, os

templates = json.loads(sys.argv[1])
name = sys.argv[2]
feature = sys.argv[3]
root = sys.argv[4]

tmpl = None
for t in templates:
    if t['name'] == name:
        tmpl = t
        break

if not tmpl:
    print(f'ERROR: Unknown workflow template: {name}', file=sys.stderr)
    sys.exit(1)

# Create task manifest directory
task_dir = os.path.join(root, 'tasks', 'features', feature)
os.makedirs(task_dir, exist_ok=True)

readme_path = os.path.join(task_dir, f'{feature}-README.md')

# Generate stage config
stage_lines = []
for stage in ['architect', 'developer', 'techlead', 'qa', 'readiness', 'tea']:
    if stage in tmpl['stages']:
        stage_lines.append(f'| {stage.capitalize():<12} | REQUIRED |')
    else:
        stage_lines.append(f'| {stage.capitalize():<12} | SKIP     |')

content = f'''# {feature} Task Manifest

## Workflow: {tmpl['name']}

{tmpl['description']}

## Pipeline Stages

| Stage        | Status   |
|--------------|----------|
{chr(10).join(stage_lines)}

## Template

Source: \`{tmpl['file']}\`

## Notes

- Generated by \`didio workflow use {name} {feature}\`
- Edit this file to customize stages for this specific feature
'''

with open(readme_path, 'w') as f:
    f.write(content)

print(f'[workflow] Created task manifest: {os.path.relpath(readme_path, root)}')
print(f'[workflow] Workflow: {name} ({len(tmpl[\"stages\"])} stages)')
" "$_WFT_TEMPLATES" "$name" "$feature" "$root_py"
}

# ---------------------------------------------------------------------------
# workflow_validate <name> — Validate a template file has required fields
# ---------------------------------------------------------------------------
workflow_validate() {
  local name="${1:?workflow_validate requires a template name}"
  local root; root="$(_wft_project_root)"
  local root_py; root_py="$(_wft_native_path "$root")"

  python3 -c "
import json, sys, os, re

templates = json.loads(sys.argv[1])
name = sys.argv[2]
root = sys.argv[3]

tmpl = None
for t in templates:
    if t['name'] == name:
        tmpl = t
        break

if not tmpl:
    print(f'ERROR: Unknown workflow template: {name}', file=sys.stderr)
    sys.exit(1)

filepath = os.path.join(root, tmpl['file'])
if not os.path.isfile(filepath):
    print(f'ERROR: Template file not found: {tmpl[\"file\"]}', file=sys.stderr)
    sys.exit(1)

with open(filepath, 'r', errors='replace') as f:
    content = f.read()

errors = []
warnings = []

# Required sections
required_sections = ['Pipeline', 'Testing Gate']
for section in required_sections:
    if f'## {section}' not in content:
        errors.append(f'Missing required section: ## {section}')

# Check for stage definitions if present
if '## Stages' in content:
    stages_block = content.split('## Stages')[1].split('## ')[0]
    for keyword in ['REQUIRED', 'SKIP', 'OPTIONAL']:
        if keyword in stages_block:
            break
    else:
        warnings.append('Stages section does not use REQUIRED/SKIP/OPTIONAL markers')

# Optional but recommended sections
recommended = ['Stages', 'Waves', 'PRD Requirement', 'Diagram Gate', 'Post-Review Gate']
for section in recommended:
    if f'## {section}' not in content:
        warnings.append(f'Missing recommended section: ## {section}')

if errors:
    for e in errors:
        print(f'ERROR: {e}')
    sys.exit(1)
elif warnings:
    for w in warnings:
        print(f'WARN: {w}')
    print(f'VALID (with {len(warnings)} warning(s))')
else:
    print('VALID')
" "$_WFT_TEMPLATES" "$name" "$root_py"
}

# ---------------------------------------------------------------------------
# Scanner: _wft_scan_templates — Inventory of available templates
# ---------------------------------------------------------------------------
_wft_scan_templates() {
  local root; root="$(_wft_project_root)"
  local root_py; root_py="$(_wft_native_path "$root")"

  python3 -c "
import json, sys, os

templates = json.loads(sys.argv[1])
root = sys.argv[2]

total = len(templates)
existing = sum(1 for t in templates if os.path.isfile(os.path.join(root, t['file'])))
missing = total - existing

result = {
    'total': total,
    'existing': existing,
    'missing': missing,
    'templates': []
}

for t in templates:
    filepath = os.path.join(root, t['file'])
    result['templates'].append({
        'name': t['name'],
        'exists': os.path.isfile(filepath),
        'stages_count': len(t['stages'])
    })

print(json.dumps(result, indent=2))
" "$_WFT_TEMPLATES" "$root_py"
}

# ---------------------------------------------------------------------------
# Scanner: _wft_scan_usage — Which workflows have been used
# ---------------------------------------------------------------------------
_wft_scan_usage() {
  local root; root="$(_wft_project_root)"
  local root_py; root_py="$(_wft_native_path "$root")"

  python3 -c "
import json, sys, os, glob

root = sys.argv[1]
task_dir = os.path.join(root, 'tasks', 'features')

usage = {}
if os.path.isdir(task_dir):
    for readme in glob.glob(os.path.join(task_dir, '*', '*-README.md')):
        try:
            with open(readme, 'r', errors='replace') as f:
                content = f.read()
            # Look for '## Workflow: <name>'
            for line in content.split(chr(10)):
                if line.startswith('## Workflow:'):
                    wf_name = line.split(':', 1)[1].strip()
                    usage[wf_name] = usage.get(wf_name, 0) + 1
                    break
        except Exception:
            continue

print(json.dumps(usage, indent=2))
" "$root_py"
}

# ---------------------------------------------------------------------------
# Scanner: _wft_scan_success_rates — Success rate per workflow type
# ---------------------------------------------------------------------------
_wft_scan_success_rates() {
  local root; root="$(_wft_project_root)"
  local root_py; root_py="$(_wft_native_path "$root")"

  python3 -c "
import json, sys, os, glob

root = sys.argv[1]
task_dir = os.path.join(root, 'tasks', 'features')
state_dir = os.path.join(root, 'logs', 'agents')

# Map features to workflow types
feature_workflows = {}
if os.path.isdir(task_dir):
    for readme in glob.glob(os.path.join(task_dir, '*', '*-README.md')):
        try:
            feature = os.path.basename(os.path.dirname(readme))
            with open(readme, 'r', errors='replace') as f:
                content = f.read()
            for line in content.split(chr(10)):
                if line.startswith('## Workflow:'):
                    wf_name = line.split(':', 1)[1].strip()
                    feature_workflows[feature] = wf_name
                    break
        except Exception:
            continue

# Check pipeline state files
rates = {}
if os.path.isdir(state_dir):
    for state_file in glob.glob(os.path.join(state_dir, 'pipeline-*.state.json')):
        try:
            with open(state_file, 'r') as f:
                state = json.load(f)
            feature = state.get('feature', '')
            wf_type = feature_workflows.get(feature, 'feature')
            if wf_type not in rates:
                rates[wf_type] = {'total': 0, 'success': 0, 'failed': 0}
            rates[wf_type]['total'] += 1
            status = state.get('status', '')
            exit_code = state.get('exit_code')
            if status == 'done' and (exit_code is None or exit_code == 0):
                rates[wf_type]['success'] += 1
            elif exit_code is not None and exit_code != 0:
                rates[wf_type]['failed'] += 1
        except Exception:
            continue

# Calculate rates
for wf_type, data in rates.items():
    if data['total'] > 0:
        data['success_rate_pct'] = round(data['success'] / data['total'] * 100, 1)
    else:
        data['success_rate_pct'] = 0.0

print(json.dumps(rates, indent=2))
" "$root_py"
}
