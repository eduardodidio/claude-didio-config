#!/usr/bin/env bash
# learning-promoter.sh — Scan agent learnings for recurring anti-patterns
# Usage: learning-promoter.sh [--verbose]
# Generates memory/agent-learnings/_anti-pattern-index.md
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
LEARNINGS_DIR="$PROJECT_ROOT/memory/agent-learnings"
INDEX_FILE="$LEARNINGS_DIR/_anti-pattern-index.md"
VERBOSE=0

for arg in "$@"; do
  [[ "$arg" == "--verbose" ]] && VERBOSE=1
done

if [[ ! -d "$LEARNINGS_DIR" ]]; then
  echo "ERROR: learnings directory not found: $LEARNINGS_DIR" >&2
  exit 1
fi

# Collect all .md files except the index itself
_learnings_files=()
for f in "$LEARNINGS_DIR"/*.md; do
  [[ -f "$f" ]] || continue
  [[ "$(basename "$f")" == "_anti-pattern-index.md" ]] && continue
  _learnings_files+=("$f")
done

if [[ ${#_learnings_files[@]} -eq 0 ]]; then
  echo "No learnings files found in $LEARNINGS_DIR" >&2
  exit 0
fi

# Use python3 for the actual pattern analysis
_native_path() {
  command -v cygpath &>/dev/null && cygpath -m "$1" || echo "$1"
}

_native_dir="$(_native_path "$LEARNINGS_DIR")"
_native_index="$(_native_path "$INDEX_FILE")"

python3 <<'PYEOF' - "$_native_dir" "$_native_index" "$VERBOSE"
import os
import sys
import re
from collections import defaultdict
from datetime import datetime, timezone

learnings_dir = sys.argv[1]
index_path = sys.argv[2]
verbose = sys.argv[3] == "1"

# Collect all .md files (skip the index)
files = {}
for fname in sorted(os.listdir(learnings_dir)):
    if not fname.endswith(".md"):
        continue
    if fname == "_anti-pattern-index.md":
        continue
    fpath = os.path.join(learnings_dir, fname)
    with open(fpath, "r", encoding="utf-8", errors="replace") as f:
        files[fname] = f.read()

if not files:
    print("No learnings files with content found.")
    sys.exit(0)

# --- Pattern detection ---

# 1. Parse each file into feature sections
# Format: ## FXX — YYYY-MM-DD  or  ## FXX-FYY — YYYY-MM-DD
feature_section_re = re.compile(r"^##\s+(F\d+(?:-F\d+)?)\s", re.MULTILINE)

def parse_sections(text):
    """Return list of (feature_id, section_text) tuples."""
    matches = list(feature_section_re.finditer(text))
    sections = []
    for i, m in enumerate(matches):
        start = m.start()
        end = matches[i+1].start() if i+1 < len(matches) else len(text)
        sections.append((m.group(1), text[start:end]))
    return sections

all_sections = {}  # (filename, feature_id) -> section_text
for fname, text in files.items():
    for fid, section in parse_sections(text):
        all_sections[(fname, fid)] = section

# 2. Detect recurring patterns

patterns_found = []  # list of dicts: {pattern, occurrences, first_seen, files, evidence}

# --- Strategy A: Recurrence keywords ---
# Lines containing words that signal repetition
recurrence_keywords = [
    "recurred", "recurrence", "recurring", "again", "repeated",
    "same issue", "still happening", "still missed", "continues to",
    "consecutive", "nth occurrence", "nd occurrence", "rd occurrence",
    "th occurrence", "flagged since", "carry-over",
]

recurrence_hits = defaultdict(list)  # keyword_phrase -> [(fname, fid, line)]
for (fname, fid), text in all_sections.items():
    for line in text.split("\n"):
        line_lower = line.lower().strip()
        if not line_lower:
            continue
        for kw in recurrence_keywords:
            if kw in line_lower:
                recurrence_hits[line.strip()].append((fname, fid))
                break

# Group recurrence hits by their semantic content (deduplicate similar lines)
# We track unique (line, file) combos
seen_recurrence_lines = set()
for line, occurrences in recurrence_hits.items():
    if line in seen_recurrence_lines:
        continue
    seen_recurrence_lines.add(line)
    # Extract a short pattern description from the line
    # Remove markdown formatting
    clean = re.sub(r"\*\*|\*|`", "", line).strip("- ").strip()
    if len(clean) > 120:
        clean = clean[:117] + "..."
    fnames = sorted(set(fn for fn, _ in occurrences))
    fids = sorted(set(fid for _, fid in occurrences))
    # This is mentioned in a recurrence context, so count the features it spans
    patterns_found.append({
        "pattern": clean,
        "occurrences": len(occurrences),
        "first_seen": fids[0] if fids else "?",
        "files": fnames,
        "type": "recurrence-keyword",
    })

# --- Strategy B: INDEX.md staleness (known cross-feature pattern) ---
index_mentions = []
for (fname, fid), text in all_sections.items():
    if "INDEX.md" in text and ("miss" in text.lower() or "stale" in text.lower()
                                or "forgot" in text.lower() or "gap" in text.lower()
                                or "entry" in text.lower()):
        index_mentions.append((fname, fid))

if len(index_mentions) >= 2:
    fnames = sorted(set(fn for fn, _ in index_mentions))
    fids = sorted(set(fid for _, fid in index_mentions))
    patterns_found.append({
        "pattern": "INDEX.md staleness — missing entries when diagrams are created",
        "occurrences": len(index_mentions),
        "first_seen": fids[0] if fids else "?",
        "files": fnames,
        "type": "cross-file",
    })

# --- Strategy C: AC checkbox issues ---
ac_mentions = []
for (fname, fid), text in all_sections.items():
    text_lower = text.lower()
    if ("checkbox" in text_lower or "[ ]" in text or "[x]" in text_lower) and \
       ("unchecked" in text_lower or "false-positive" in text_lower or
        "tick" in text_lower or "checked" in text_lower):
        ac_mentions.append((fname, fid))

if len(ac_mentions) >= 2:
    fnames = sorted(set(fn for fn, _ in ac_mentions))
    fids = sorted(set(fid for _, fid in ac_mentions))
    patterns_found.append({
        "pattern": "AC checkbox integrity — unchecked or false-positive checkboxes in task files",
        "occurrences": len(ac_mentions),
        "first_seen": fids[0] if fids else "?",
        "files": fnames,
        "type": "cross-file",
    })

# --- Strategy D: Smoke/test not executed ---
test_not_run = []
for (fname, fid), text in all_sections.items():
    text_lower = text.lower()
    if ("not run" in text_lower or "not executed" in text_lower or
        "never executed" in text_lower or "never been executed" in text_lower or
        "never created" in text_lower or "unexecuted" in text_lower) and \
       ("test" in text_lower or "smoke" in text_lower or "harness" in text_lower):
        test_not_run.append((fname, fid))

if len(test_not_run) >= 2:
    fnames = sorted(set(fn for fn, _ in test_not_run))
    fids = sorted(set(fid for _, fid in test_not_run))
    patterns_found.append({
        "pattern": "Test/smoke script created but never executed before marking done",
        "occurrences": len(test_not_run),
        "first_seen": fids[0] if fids else "?",
        "files": fnames,
        "type": "cross-file",
    })

# --- Strategy E: Missing artifacts (file doesn't exist but task marked done) ---
missing_artifact = []
for (fname, fid), text in all_sections.items():
    text_lower = text.lower()
    if ("artifact" in text_lower or "file" in text_lower) and \
       ("missing" in text_lower or "absent" in text_lower or
        "doesn't exist" in text_lower or "didn't exist" in text_lower or
        "did not exist" in text_lower or "does not exist" in text_lower or
        "never created" in text_lower) and \
       ("done" in text_lower or "status" in text_lower or "marked" in text_lower):
        missing_artifact.append((fname, fid))

if len(missing_artifact) >= 2:
    fnames = sorted(set(fn for fn, _ in missing_artifact))
    fids = sorted(set(fid for _, fid in missing_artifact))
    patterns_found.append({
        "pattern": "Task marked done but primary file artifact missing/absent",
        "occurrences": len(missing_artifact),
        "first_seen": fids[0] if fids else "?",
        "files": fnames,
        "type": "cross-file",
    })

# --- Strategy F: Dispatcher bypass pattern ---
dispatcher_issues = []
for (fname, fid), text in all_sections.items():
    text_lower = text.lower()
    if "dispatcher" in text_lower and ("stale" in text_lower or "bypass" in text_lower
                                        or "wrong binary" in text_lower or "global" in text_lower):
        dispatcher_issues.append((fname, fid))

if len(dispatcher_issues) >= 2:
    fnames = sorted(set(fn for fn, _ in dispatcher_issues))
    fids = sorted(set(fid for _, fid in dispatcher_issues))
    patterns_found.append({
        "pattern": "CLI dispatcher delegates to stale global binary instead of local script",
        "occurrences": len(dispatcher_issues),
        "first_seen": fids[0] if fids else "?",
        "files": fnames,
        "type": "cross-file",
    })

# --- Strategy G: Repeated file/concept mentions across 2+ features ---
# Track which specific files/concepts appear in "What to avoid" across multiple features
avoid_file_mentions = defaultdict(list)  # filename_mentioned -> [(learnings_file, feature)]
file_pattern = re.compile(r'`([A-Za-z0-9_./-]+\.[a-z]{1,5})`')  # backtick-quoted filenames

for (fname, fid), text in all_sections.items():
    # Only look in "What to avoid" sections
    avoid_start = text.lower().find("what to avoid")
    if avoid_start == -1:
        continue
    # Find next section header or end
    next_section = re.search(r"\n\*\*(?:What worked|Pattern to repeat)", text[avoid_start+14:])
    avoid_end = avoid_start + 14 + next_section.start() if next_section else len(text)
    avoid_text = text[avoid_start:avoid_end]

    for m in file_pattern.finditer(avoid_text):
        mentioned = m.group(1)
        # Skip very short or generic names
        if len(mentioned) < 5 or mentioned in ("set", "true", "false", "null"):
            continue
        avoid_file_mentions[mentioned].append((fname, fid))

for mentioned, occurrences in avoid_file_mentions.items():
    unique_features = set(fid for _, fid in occurrences)
    if len(unique_features) >= 2:
        fnames = sorted(set(fn for fn, _ in occurrences))
        fids = sorted(unique_features)
        patterns_found.append({
            "pattern": f"Repeated issue with `{mentioned}` in avoid sections",
            "occurrences": len(unique_features),
            "first_seen": fids[0] if fids else "?",
            "files": fnames,
            "type": "repeated-file",
        })

# --- Deduplicate patterns (merge similar ones) ---
# Sort by occurrences descending
patterns_found.sort(key=lambda p: -p["occurrences"])

# Remove patterns with < 2 occurrences
patterns_found = [p for p in patterns_found if p["occurrences"] >= 2]

# Deduplicate by checking if pattern text is a substring of another
deduped = []
seen_patterns = set()
for p in patterns_found:
    # Normalize for dedup
    norm = p["pattern"].lower()[:60]
    if norm in seen_patterns:
        continue
    seen_patterns.add(norm)
    deduped.append(p)

patterns_found = deduped

# --- Generate the index ---
now = datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")

lines = []
lines.append("# Anti-Pattern Index")
lines.append("")
lines.append(f"Generated: {now}")
lines.append("")
lines.append(f"Total patterns detected: {len(patterns_found)}")
lines.append("")

blocking = [p for p in patterns_found if p["occurrences"] >= 2]
if blocking:
    lines.append("## BLOCKING Patterns (2+ recurrences)")
    lines.append("")
    lines.append("| Pattern | Occurrences | First Seen | Files |")
    lines.append("|---------|-------------|------------|-------|")
    for p in blocking:
        files_str = ", ".join(p["files"])
        lines.append(f"| {p['pattern']} | {p['occurrences']} | {p['first_seen']} | {files_str} |")
    lines.append("")

# Summary section
lines.append("## Detection Methods")
lines.append("")
lines.append("- **recurrence-keyword**: Lines containing words like 'recurred', 'again', 'consecutive'")
lines.append("- **cross-file**: Same anti-pattern detected across multiple roles/features")
lines.append("- **repeated-file**: Same file mentioned in 'What to avoid' across 2+ features")
lines.append("")

# Stats
role_files = [f for f in files.keys() if not f.startswith("_")]
total_sections = len(all_sections)
lines.append("## Stats")
lines.append("")
lines.append(f"- Learnings files scanned: {len(role_files)}")
lines.append(f"- Feature sections analyzed: {total_sections}")
lines.append(f"- Anti-patterns detected: {len(patterns_found)}")
lines.append("")

with open(index_path, "w", encoding="utf-8") as f:
    f.write("\n".join(lines))

print(f"Anti-pattern index generated: {index_path}")
print(f"  Patterns detected: {len(patterns_found)}")
print(f"  Files scanned: {len(role_files)}")
print(f"  Sections analyzed: {total_sections}")

if verbose:
    print()
    for p in patterns_found:
        print(f"  [{p['type']:20}] ({p['occurrences']}x from {p['first_seen']}) {p['pattern'][:80]}")

PYEOF
