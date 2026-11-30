#!/usr/bin/env bash
# nl-board.sh -- Natural language board interaction library.
#
# Source this file (do NOT execute directly):
#   source "$DIDIO_HOME/lib/nl-board.sh"
#
# Core functions:
#   nlb_parse_intent <text>           Parse natural language into structured intent JSON
#   nlb_execute_intent <intent_json>  Execute the parsed intent via board APIs
#   nlb_suggest_completion <partial>  Suggest completions for partial input
#   nlb_log_interaction <input> <intent_json> <result>  Log to history file
#
# Scanner functions:
#   _nlb_scan_patterns     Report pattern coverage
#   _nlb_scan_usage        Track NL command usage from history
#   _nlb_scan_failures     Unrecognized inputs
#   _nlb_scan_suggestions  Recommend new patterns based on failures

# -- Resolve lib dir for didio_filelock --
_NLB_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export PYTHONPATH="${_NLB_LIB_DIR}${PYTHONPATH:+:$PYTHONPATH}"

_nlb_project_root() {
  if [[ -n "${DIDIO_PROJECT_ROOT:-}" ]]; then echo "$DIDIO_PROJECT_ROOT"
  elif [[ -n "${PROJECT_ROOT:-}" ]]; then echo "$PROJECT_ROOT"
  else echo "$PWD"; fi
}

_nlb_native_path() {
  if command -v cygpath &>/dev/null; then cygpath -m "$1"; else echo "$1"; fi
}

_nlb_now_iso() { date -u +"%Y-%m-%dT%H:%M:%SZ"; }
_nlb_timestamp_id() { date -u +"%Y%m%d-%H%M%S"; }

# Scanner result variables
_NLB_PATTERNS_STATUS="ok";     _NLB_PATTERNS_FINDINGS="[]"
_NLB_USAGE_STATUS="ok";        _NLB_USAGE_FINDINGS="[]"
_NLB_FAILURES_STATUS="ok";     _NLB_FAILURES_FINDINGS="[]"
_NLB_SUGGESTIONS_STATUS="ok";  _NLB_SUGGESTIONS_FINDINGS="[]"

_nlb_worst_status() {
  local worst="ok"
  for s in "$@"; do
    case "$s" in
      critical) echo "critical"; return 0 ;;
      warning)  worst="warning" ;;
    esac
  done
  echo "$worst"
}

# ---------------------------------------------------------------------------
# Config reader
# ---------------------------------------------------------------------------
_nlb_read_config() {
  local root; root="$(_nlb_project_root)"
  local config_file="$root/didio.config.json"
  local config_py; config_py="$(_nlb_native_path "$config_file")"
  local key="$1"
  local default="$2"

  python3 -c "
import json, sys
try:
    with open(sys.argv[1], 'r') as f: d = json.load(f)
    val = d.get('nl_board', {}).get(sys.argv[2], sys.argv[3])
    if isinstance(val, bool):
        print(str(val).lower())
    else:
        print(val)
except: print(sys.argv[3])
" "$config_py" "$key" "$default" 2>/dev/null || echo "$default"
}

# ---------------------------------------------------------------------------
# Parse intent: NL text -> structured JSON
# ---------------------------------------------------------------------------
nlb_parse_intent() {
  local text="$1"
  local root; root="$(_nlb_project_root)"
  local config_file="$root/didio.config.json"
  local config_py; config_py="$(_nlb_native_path "$config_file")"

  python3 -c "
import json, re, sys

text = sys.argv[1]
config_path = sys.argv[2]

# Read config
try:
    with open(config_path, 'r') as f:
        cfg = json.load(f).get('nl_board', {})
except:
    cfg = {}

fuzzy = cfg.get('fuzzy_matching', True)
threshold = cfg.get('confidence_threshold', 0.6)

text_lower = text.strip().lower()

# Pattern definitions: (regex, action, extract_fn)
patterns = [
    # Create patterns
    (r'^(?:create\s+(?:a\s+)?card\s+(?:about|for|titled?|named?)\s+)(.+)$', 'create', lambda m: {'title': m.group(1).strip()}),
    (r'^(?:add\s+(?:a\s+)?card\s+)(.+)$', 'create', lambda m: {'title': m.group(1).strip()}),
    (r'^\+\s*(.+)$', 'create', lambda m: {'title': m.group(1).strip()}),
    (r'^(?:new\s+card\s+)(.+)$', 'create', lambda m: {'title': m.group(1).strip()}),

    # Promote patterns
    (r'^promote\s+(WR-[\w-]+)$', 'promote', lambda m: {'card_id': m.group(1)}),
    (r'^move\s+(WR-[\w-]+)\s+to\s+standard$', 'promote', lambda m: {'card_id': m.group(1)}),
    (r'^advance\s+(WR-[\w-]+)$', 'promote', lambda m: {'card_id': m.group(1)}),

    # Defer patterns
    (r'^defer\s+(WR-[\w-]+)$', 'defer', lambda m: {'card_id': m.group(1)}),
    (r'^shelve\s+(WR-[\w-]+)$', 'defer', lambda m: {'card_id': m.group(1)}),
    (r'^postpone\s+(WR-[\w-]+)$', 'defer', lambda m: {'card_id': m.group(1)}),

    # Archive patterns
    (r'^archive\s+(WR-[\w-]+)$', 'archive', lambda m: {'card_id': m.group(1)}),
    (r'^close\s+(WR-[\w-]+)$', 'archive', lambda m: {'card_id': m.group(1)}),

    # Query patterns
    (r'^(?:what.?s\s+in\s+the\s+war\s*room|show\s+war\s*room|list\s+cards|show\s+cards).*$', 'query', lambda m: {'scope': 'warroom'}),
    (r'^(?:show\s+incoming|list\s+incoming)$', 'query', lambda m: {'scope': 'incoming'}),
    (r'^(?:show\s+deferred|list\s+deferred)$', 'query', lambda m: {'scope': 'deferred'}),

    # Status patterns
    (r'^(?:show\s+)?board\s+status$', 'status', lambda m: {}),
    (r'^status$', 'status', lambda m: {}),
    (r'^(?:how.?s\s+the\s+board|board\s+overview).*$', 'status', lambda m: {}),

    # Prioritize patterns
    (r'^(?:prioritize|set\s+priority\s+(?:of\s+)?)\s*(WR-[\w-]+)\s+(?:as|to)\s+(critical|high|medium|low)$', 'prioritize', lambda m: {'card_id': m.group(1), 'priority': m.group(2)}),
    (r'^(?:mark\s+)(WR-[\w-]+)\s+(?:as\s+)?(critical|high|medium|low)$', 'prioritize', lambda m: {'card_id': m.group(1), 'priority': m.group(2)}),
]

result = None
confidence = 0.0

for pattern, action, extract_fn in patterns:
    flags = re.IGNORECASE if fuzzy else 0
    m = re.match(pattern, text_lower if fuzzy else text.strip(), flags)
    if m:
        params = extract_fn(m)
        # Restore original case for title
        if 'title' in params:
            # Re-extract from original text
            m_orig = re.match(pattern, text.strip(), re.IGNORECASE)
            if m_orig:
                for k, v in extract_fn(m_orig).items():
                    if k == 'title':
                        params['title'] = v
        # Card IDs should be uppercase
        if 'card_id' in params:
            params['card_id'] = params['card_id'].upper()
        result = {
            'action': action,
            'target': params.get('card_id', params.get('title', '')),
            'parameters': params,
            'confidence': 0.95,
            'original_text': text
        }
        confidence = 0.95
        break

if result is None:
    # Try fuzzy keyword matching if enabled
    if fuzzy:
        keyword_map = {
            'create': ['create', 'add', 'new', 'make'],
            'promote': ['promote', 'advance', 'move up', 'upgrade'],
            'defer': ['defer', 'shelve', 'postpone', 'delay', 'hold'],
            'archive': ['archive', 'close', 'done', 'finish'],
            'query': ['show', 'list', 'what', 'display', 'view'],
            'status': ['status', 'overview', 'summary', 'health'],
            'prioritize': ['prioritize', 'priority', 'urgent', 'important']
        }
        best_action = None
        best_score = 0.0
        for action, keywords in keyword_map.items():
            for kw in keywords:
                if kw in text_lower:
                    score = len(kw) / max(len(text_lower), 1) * 0.7
                    if score > best_score:
                        best_score = score
                        best_action = action
        if best_action and best_score >= threshold * 0.5:
            result = {
                'action': best_action,
                'target': text.strip(),
                'parameters': {'raw_text': text.strip()},
                'confidence': min(best_score, 0.6),
                'original_text': text,
                'fuzzy': True
            }
            confidence = result['confidence']

if result is None:
    result = {
        'action': 'unknown',
        'target': '',
        'parameters': {'raw_text': text.strip()},
        'confidence': 0.0,
        'original_text': text
    }

print(json.dumps(result))
" "$text" "$config_py"
}

# ---------------------------------------------------------------------------
# Execute intent: perform the action
# ---------------------------------------------------------------------------
nlb_execute_intent() {
  local intent_json="$1"
  local root; root="$(_nlb_project_root)"
  local cards_dir="$root/logs/warroom/cards"
  local cards_dir_py; cards_dir_py="$(_nlb_native_path "$cards_dir")"

  python3 -c "
import json, sys, os, glob
from datetime import datetime, timezone

intent = json.loads(sys.argv[1])
cards_dir = sys.argv[2]

action = intent.get('action', 'unknown')
params = intent.get('parameters', {})
result = {'success': False, 'action': action, 'message': ''}

if action == 'create':
    title = params.get('title', params.get('raw_text', 'Untitled'))
    if not title:
        result['message'] = 'No title provided for card creation'
        print(json.dumps(result))
        sys.exit(0)

    os.makedirs(cards_dir, exist_ok=True)
    now = datetime.now(timezone.utc)
    date_str = now.strftime('%Y%m%d')
    prefix = f'WR-{date_str}-'

    # Find next sequence number
    existing = sorted(glob.glob(os.path.join(cards_dir, prefix + '*.json')))
    seq = len(existing) + 1
    card_id = f'{prefix}{seq:03d}'
    filepath = os.path.join(cards_dir, card_id + '.json')

    card = {
        'card_id': card_id,
        'title': title,
        'body': f'Created via natural language: \"{intent.get(\"original_text\", \"\")}\"',
        'source': 'nl-board',
        'created_at': now.strftime('%Y-%m-%dT%H:%M:%SZ'),
        'updated_at': None,
        'status': 'incoming',
        'priority_suggestion': 'medium',
        'overlord_assessment': None,
        'promoted_to': None,
        'tags': ['nl-board'],
        'source_agent': 'nl-board',
        'source_feature': None
    }

    with open(filepath, 'w') as f:
        json.dump(card, f, indent=2)
        f.write('\n')

    result['success'] = True
    result['message'] = f'Created card {card_id}: {title}'
    result['card_id'] = card_id

elif action == 'promote':
    card_id = params.get('card_id', '')
    if not card_id:
        result['message'] = 'No card ID provided'
        print(json.dumps(result))
        sys.exit(0)

    # Find the card file
    card_file = None
    if os.path.isdir(cards_dir):
        for f in glob.glob(os.path.join(cards_dir, '*.json')):
            try:
                with open(f) as fh:
                    c = json.load(fh)
                if c.get('card_id') == card_id:
                    card_file = f
                    break
            except:
                continue

    if not card_file:
        result['message'] = f'Card {card_id} not found'
    else:
        with open(card_file) as fh:
            card = json.load(fh)
        card['status'] = 'promoted'
        card['updated_at'] = datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')
        with open(card_file, 'w') as fh:
            json.dump(card, fh, indent=2)
            fh.write('\n')
        result['success'] = True
        result['message'] = f'Promoted card {card_id} to standard board'

elif action == 'defer':
    card_id = params.get('card_id', '')
    if not card_id:
        result['message'] = 'No card ID provided'
        print(json.dumps(result))
        sys.exit(0)

    card_file = None
    if os.path.isdir(cards_dir):
        for f in glob.glob(os.path.join(cards_dir, '*.json')):
            try:
                with open(f) as fh:
                    c = json.load(fh)
                if c.get('card_id') == card_id:
                    card_file = f
                    break
            except:
                continue

    if not card_file:
        result['message'] = f'Card {card_id} not found'
    else:
        with open(card_file) as fh:
            card = json.load(fh)
        card['status'] = 'deferred'
        card['updated_at'] = datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')
        with open(card_file, 'w') as fh:
            json.dump(card, fh, indent=2)
            fh.write('\n')
        result['success'] = True
        result['message'] = f'Deferred card {card_id}'

elif action == 'archive':
    card_id = params.get('card_id', '')
    if not card_id:
        result['message'] = 'No card ID provided'
        print(json.dumps(result))
        sys.exit(0)

    card_file = None
    if os.path.isdir(cards_dir):
        for f in glob.glob(os.path.join(cards_dir, '*.json')):
            try:
                with open(f) as fh:
                    c = json.load(fh)
                if c.get('card_id') == card_id:
                    card_file = f
                    break
            except:
                continue

    if not card_file:
        result['message'] = f'Card {card_id} not found'
    else:
        with open(card_file) as fh:
            card = json.load(fh)
        card['status'] = 'archived'
        card['updated_at'] = datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')
        with open(card_file, 'w') as fh:
            json.dump(card, fh, indent=2)
            fh.write('\n')
        result['success'] = True
        result['message'] = f'Archived card {card_id}'

elif action == 'query':
    scope = params.get('scope', 'warroom')
    cards = []
    if os.path.isdir(cards_dir):
        for f in sorted(glob.glob(os.path.join(cards_dir, '*.json'))):
            try:
                with open(f) as fh:
                    c = json.load(fh)
                if scope == 'warroom' and c.get('status') in ('incoming', 'triaging'):
                    cards.append(c)
                elif scope == 'incoming' and c.get('status') == 'incoming':
                    cards.append(c)
                elif scope == 'deferred' and c.get('status') == 'deferred':
                    cards.append(c)
            except:
                continue
    result['success'] = True
    result['message'] = f'{len(cards)} card(s) found in {scope}'
    result['cards'] = [{'card_id': c.get('card_id','?'), 'title': c.get('title',''), 'status': c.get('status','')} for c in cards]

elif action == 'status':
    counts = {}
    if os.path.isdir(cards_dir):
        for f in glob.glob(os.path.join(cards_dir, '*.json')):
            try:
                with open(f) as fh:
                    c = json.load(fh)
                s = c.get('status', 'unknown')
                counts[s] = counts.get(s, 0) + 1
            except:
                continue
    total = sum(counts.values())
    parts = [f'{k}={v}' for k, v in sorted(counts.items())]
    result['success'] = True
    result['message'] = f'Board status: {total} total cards. ' + (', '.join(parts) if parts else 'No cards.')
    result['counts'] = counts

elif action == 'prioritize':
    card_id = params.get('card_id', '')
    priority = params.get('priority', 'medium')
    if not card_id:
        result['message'] = 'No card ID provided'
        print(json.dumps(result))
        sys.exit(0)

    card_file = None
    if os.path.isdir(cards_dir):
        for f in glob.glob(os.path.join(cards_dir, '*.json')):
            try:
                with open(f) as fh:
                    c = json.load(fh)
                if c.get('card_id') == card_id:
                    card_file = f
                    break
            except:
                continue

    if not card_file:
        result['message'] = f'Card {card_id} not found'
    else:
        with open(card_file) as fh:
            card = json.load(fh)
        card['priority_suggestion'] = priority
        card['updated_at'] = datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')
        with open(card_file, 'w') as fh:
            json.dump(card, fh, indent=2)
            fh.write('\n')
        result['success'] = True
        result['message'] = f'Set priority of {card_id} to {priority}'

else:
    result['message'] = f'Unrecognized action: {action}. Try \"create a card about ...\", \"promote WR-XXX\", \"show war room\", etc.'

print(json.dumps(result))
" "$intent_json" "$cards_dir_py"
}

# ---------------------------------------------------------------------------
# Suggest completions
# ---------------------------------------------------------------------------
nlb_suggest_completion() {
  local partial="$1"

  python3 -c "
import json, sys

partial = sys.argv[1].strip().lower()
suggestions = []

templates = [
    'create a card about ',
    'add card ',
    'promote WR-',
    'defer WR-',
    'archive WR-',
    'show war room',
    'list cards',
    'board status',
    'status',
    'prioritize WR-',
    'shelve WR-',
    'move WR-',
]

for t in templates:
    if t.lower().startswith(partial) or partial in t.lower():
        suggestions.append(t)

# Limit to top 5
suggestions = suggestions[:5]
print(json.dumps({'suggestions': suggestions, 'count': len(suggestions)}))
" "$partial"
}

# ---------------------------------------------------------------------------
# Log interaction
# ---------------------------------------------------------------------------
nlb_log_interaction() {
  local input_text="$1"
  local intent_json="$2"
  local result_text="$3"
  local root; root="$(_nlb_project_root)"
  local history_file="$root/logs/agents/nl-board-history.jsonl"
  local history_py; history_py="$(_nlb_native_path "$history_file")"

  local log_enabled
  log_enabled="$(_nlb_read_config "log_interactions" "true")"
  if [[ "$log_enabled" != "true" ]]; then return 0; fi

  mkdir -p "$(dirname "$history_file")"

  python3 -c "
import json, sys
from datetime import datetime, timezone

entry = {
    'timestamp': datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ'),
    'input': sys.argv[1],
    'intent': json.loads(sys.argv[2]),
    'result': sys.argv[3]
}
with open(sys.argv[4], 'a') as f:
    f.write(json.dumps(entry) + '\n')
" "$input_text" "$intent_json" "$result_text" "$history_py"
}

# ---------------------------------------------------------------------------
# Scanner: Pattern Coverage
# ---------------------------------------------------------------------------
_nlb_scan_patterns() {
  python3 -c "
import json

# Count recognized pattern categories
categories = {
    'create': 4,
    'promote': 3,
    'defer': 3,
    'archive': 2,
    'query': 3,
    'status': 3,
    'prioritize': 2
}
total_patterns = sum(categories.values())
total_actions = len(categories)

findings = [{
    'type': 'pattern_coverage',
    'detail': f'{total_patterns} patterns across {total_actions} action types',
    'severity': 'info',
    'categories': categories,
    'total_patterns': total_patterns,
    'total_actions': total_actions
}]

print(json.dumps({'status': 'ok', 'findings': findings}))
"
}

# ---------------------------------------------------------------------------
# Scanner: Usage from history
# ---------------------------------------------------------------------------
_nlb_scan_usage() {
  local root; root="$(_nlb_project_root)"
  local history_file="$root/logs/agents/nl-board-history.jsonl"
  local history_py; history_py="$(_nlb_native_path "$history_file")"

  local result
  result="$(python3 -c "
import json, sys, os

history_file = sys.argv[1]
findings = []

if not os.path.isfile(history_file):
    print(json.dumps({'status': 'ok', 'findings': [{'type': 'no_usage', 'detail': 'No NL board interaction history found', 'severity': 'info'}]}))
    sys.exit(0)

action_counts = {}
total = 0
try:
    with open(history_file, 'r') as f:
        for line in f:
            line = line.strip()
            if not line:
                continue
            try:
                entry = json.loads(line)
                action = entry.get('intent', {}).get('action', 'unknown')
                action_counts[action] = action_counts.get(action, 0) + 1
                total += 1
            except:
                continue
except:
    pass

parts = [f'{k}={v}' for k, v in sorted(action_counts.items(), key=lambda x: -x[1])]
findings.append({
    'type': 'usage_summary',
    'detail': f'{total} total interactions: {', '.join(parts) if parts else 'none'}',
    'severity': 'info',
    'action_counts': action_counts,
    'total': total
})

worst = 'ok'
print(json.dumps({'status': worst, 'findings': findings}))
" "$history_py" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _NLB_USAGE_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _NLB_USAGE_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Scanner: Failures (unrecognized inputs)
# ---------------------------------------------------------------------------
_nlb_scan_failures() {
  local root; root="$(_nlb_project_root)"
  local history_file="$root/logs/agents/nl-board-history.jsonl"
  local history_py; history_py="$(_nlb_native_path "$history_file")"

  local result
  result="$(python3 -c "
import json, sys, os

history_file = sys.argv[1]
findings = []

if not os.path.isfile(history_file):
    print(json.dumps({'status': 'ok', 'findings': []}))
    sys.exit(0)

failures = []
total = 0
try:
    with open(history_file, 'r') as f:
        for line in f:
            line = line.strip()
            if not line:
                continue
            try:
                entry = json.loads(line)
                total += 1
                if entry.get('intent', {}).get('action') == 'unknown':
                    failures.append(entry.get('input', ''))
            except:
                continue
except:
    pass

if failures:
    fail_rate = len(failures) / max(total, 1) * 100
    severity = 'warning' if fail_rate > 20 else 'info'
    findings.append({
        'type': 'unrecognized_inputs',
        'detail': f'{len(failures)} unrecognized input(s) out of {total} ({fail_rate:.0f}%)',
        'severity': severity,
        'samples': failures[:10],
        'count': len(failures),
        'total': total
    })
else:
    findings.append({
        'type': 'no_failures',
        'detail': 'All inputs recognized',
        'severity': 'info'
    })

worst = 'ok'
for f in findings:
    if f.get('severity') == 'warning': worst = 'warning'
print(json.dumps({'status': worst, 'findings': findings}))
" "$history_py" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _NLB_FAILURES_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _NLB_FAILURES_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Scanner: Suggestions (new patterns based on failures)
# ---------------------------------------------------------------------------
_nlb_scan_suggestions() {
  local root; root="$(_nlb_project_root)"
  local history_file="$root/logs/agents/nl-board-history.jsonl"
  local history_py; history_py="$(_nlb_native_path "$history_file")"

  local result
  result="$(python3 -c "
import json, sys, os, re
from collections import Counter

history_file = sys.argv[1]
findings = []

if not os.path.isfile(history_file):
    print(json.dumps({'status': 'ok', 'findings': []}))
    sys.exit(0)

# Collect unrecognized inputs
failures = []
try:
    with open(history_file, 'r') as f:
        for line in f:
            line = line.strip()
            if not line:
                continue
            try:
                entry = json.loads(line)
                if entry.get('intent', {}).get('action') == 'unknown':
                    failures.append(entry.get('input', '').lower().strip())
            except:
                continue
except:
    pass

if not failures:
    findings.append({
        'type': 'no_suggestions',
        'detail': 'No unrecognized patterns to suggest improvements for',
        'severity': 'info'
    })
else:
    # Extract common words from failures
    words = Counter()
    for f in failures:
        for w in re.findall(r'\w+', f):
            if len(w) > 2:
                words[w] += 1

    common = words.most_common(5)
    suggestions = [f'Consider adding pattern for keyword \"{w}\" ({c} occurrences)' for w, c in common if c > 1]

    if suggestions:
        findings.append({
            'type': 'pattern_suggestions',
            'detail': f'{len(suggestions)} pattern suggestion(s) based on {len(failures)} unrecognized inputs',
            'severity': 'info',
            'suggestions': suggestions
        })
    else:
        findings.append({
            'type': 'no_common_patterns',
            'detail': f'{len(failures)} unrecognized inputs but no common patterns detected',
            'severity': 'info'
        })

worst = 'ok'
print(json.dumps({'status': worst, 'findings': findings}))
" "$history_py" 2>/dev/null || echo '{"status":"ok","findings":[]}')"

  _NLB_SUGGESTIONS_STATUS="$(echo "$result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _NLB_SUGGESTIONS_FINDINGS="$(echo "$result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"
}

# ---------------------------------------------------------------------------
# Scan all
# ---------------------------------------------------------------------------
nlb_scan_all() {
  local pat_result
  pat_result="$(_nlb_scan_patterns)"
  _NLB_PATTERNS_STATUS="$(echo "$pat_result" | python3 -c "import json,sys; print(json.load(sys.stdin)['status'])")"
  _NLB_PATTERNS_FINDINGS="$(echo "$pat_result" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)['findings']))")"

  _nlb_scan_usage
  _nlb_scan_failures
  _nlb_scan_suggestions

  local overall
  overall="$(_nlb_worst_status "$_NLB_PATTERNS_STATUS" "$_NLB_USAGE_STATUS" "$_NLB_FAILURES_STATUS" "$_NLB_SUGGESTIONS_STATUS")"

  echo "[nl-board] Scan complete: patterns=${_NLB_PATTERNS_STATUS} usage=${_NLB_USAGE_STATUS} failures=${_NLB_FAILURES_STATUS} suggestions=${_NLB_SUGGESTIONS_STATUS} overall=${overall}"

  # Print findings summary
  python3 -c "
import json, sys

findings = json.loads(sys.argv[1]) + json.loads(sys.argv[2]) + json.loads(sys.argv[3]) + json.loads(sys.argv[4])
for f in findings:
    sev = f.get('severity', 'info').upper()
    detail = f.get('detail', '')
    print(f'  [{sev}] {detail}')
" "$_NLB_PATTERNS_FINDINGS" "$_NLB_USAGE_FINDINGS" "$_NLB_FAILURES_FINDINGS" "$_NLB_SUGGESTIONS_FINDINGS"
}

# ---------------------------------------------------------------------------
# Show pattern library
# ---------------------------------------------------------------------------
nlb_show_patterns() {
  python3 -c "
import json

categories = {
    'create': [
        'create a card about <title>',
        'add card <title>',
        '+<title>',
        'new card <title>'
    ],
    'promote': [
        'promote WR-XXX',
        'move WR-XXX to standard',
        'advance WR-XXX'
    ],
    'defer': [
        'defer WR-XXX',
        'shelve WR-XXX',
        'postpone WR-XXX'
    ],
    'archive': [
        'archive WR-XXX',
        'close WR-XXX'
    ],
    'query': [
        'what\\'s in the war room?',
        'show war room',
        'list cards'
    ],
    'status': [
        'board status',
        'status',
        'how\\'s the board?'
    ],
    'prioritize': [
        'prioritize WR-XXX as <level>',
        'mark WR-XXX as <level>'
    ]
}

print('=' * 50)
print('  NL BOARD PATTERN LIBRARY')
print('=' * 50)
print()
total = 0
for action, patterns in categories.items():
    print(f'  {action.upper()} ({len(patterns)} patterns):')
    for p in patterns:
        print(f'    - {p}')
    total += len(patterns)
    print()
print(f'Total: {total} patterns across {len(categories)} actions')
print('=' * 50)
"
}

# ---------------------------------------------------------------------------
# Show interaction history
# ---------------------------------------------------------------------------
nlb_show_history() {
  local root; root="$(_nlb_project_root)"
  local history_file="$root/logs/agents/nl-board-history.jsonl"
  local history_py; history_py="$(_nlb_native_path "$history_file")"
  local limit="${1:-20}"

  python3 -c "
import json, sys, os

history_file = sys.argv[1]
limit = int(sys.argv[2])

if not os.path.isfile(history_file):
    print('No interaction history found.')
    sys.exit(0)

entries = []
with open(history_file, 'r') as f:
    for line in f:
        line = line.strip()
        if not line: continue
        try:
            entries.append(json.loads(line))
        except: continue

if not entries:
    print('No interaction history found.')
    sys.exit(0)

# Show most recent N
recent = entries[-limit:]
print(f'Showing {len(recent)} of {len(entries)} interactions:')
print()
for e in recent:
    ts = e.get('timestamp', '?')
    inp = e.get('input', '?')
    action = e.get('intent', {}).get('action', '?')
    conf = e.get('intent', {}).get('confidence', 0)
    result = e.get('result', '')
    print(f'  [{ts}] \"{inp}\"')
    print(f'    -> {action} (confidence: {conf:.2f}) {result[:60]}')
" "$history_py" "$limit"
}
