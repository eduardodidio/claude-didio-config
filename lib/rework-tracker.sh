#!/usr/bin/env bash
# rework-tracker.sh — Track TechLead/QA rejection rates per feature
# Usage: rework-tracker.sh <feature-id> | --all [--json] [--trend]
set -euo pipefail

DIDIO_HOME="${DIDIO_HOME:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
LOGS_DIR="${DIDIO_HOME}/logs/agents"
LEARNINGS_DIR="${DIDIO_HOME}/memory/agent-learnings"

# --- Argument parsing ---
FEATURE_ID=""
MODE="single"      # single | all
FORMAT="table"      # table | json
SHOW_TREND=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --all)    MODE="all";       shift ;;
    --json)   FORMAT="json";    shift ;;
    --trend)  SHOW_TREND=1;     shift ;;
    --help|-h)
      echo "Usage: rework-tracker.sh <feature-id> | --all [--json] [--trend]"
      echo ""
      echo "Options:"
      echo "  <feature-id>  Show rejection stats for a single feature (e.g., F36)"
      echo "  --all         Aggregate across all features"
      echo "  --json        Output as JSON"
      echo "  --trend       Show rejection rate trend over time (by feature number)"
      echo "  --help        Show this help"
      exit 0
      ;;
    F[0-9]*)  FEATURE_ID="$1";  shift ;;
    *)
      echo "ERROR: Unknown argument: $1" >&2
      echo "Usage: rework-tracker.sh <feature-id> | --all [--json] [--trend]" >&2
      exit 1
      ;;
  esac
done

if [[ "$MODE" == "single" && -z "$FEATURE_ID" ]]; then
  echo "ERROR: Provide a feature ID (e.g., F36) or use --all" >&2
  exit 1
fi

# --- Core analysis via python3 ---
_run_analysis() {
  local target_feature="$1"
  local scan_mode="$2"  # single | all

  python3 - "$LOGS_DIR" "$LEARNINGS_DIR" "$target_feature" "$scan_mode" "$FORMAT" "$SHOW_TREND" <<'PYEOF'
import json, os, sys, re, glob
from collections import defaultdict

logs_dir = sys.argv[1]
learnings_dir = sys.argv[2]
target_feature = sys.argv[3]
scan_mode = sys.argv[4]
out_format = sys.argv[5]
show_trend = sys.argv[6] == "1"

verdict_re = re.compile(r"\b(APPROVED_WITH_FOLLOWUP|APPROVED|REJECTED)\b")
# Root cause keywords mapped to categories
cause_map = {
    "architecture": "arch",
    "architectural": "arch",
    "design": "arch",
    "component": "arch",
    "structure": "arch",
    "test": "test",
    "testing": "test",
    "coverage": "test",
    "assertion": "test",
    "spec": "test",
    "guardrail": "guardrail",
    "safety": "guardrail",
    "security": "guardrail",
    "validation": "guardrail",
    "permission": "guardrail",
    "documentation": "doc",
    "readme": "doc",
    "diagram": "doc",
    "docs": "doc",
    "comment": "doc",
    "jsdoc": "doc",
}

cause_re = re.compile(r"\b(" + "|".join(cause_map.keys()) + r")\b", re.IGNORECASE)

def extract_feature_id(filename):
    """Extract feature ID like F36 from filename."""
    m = re.match(r"(F\d+)-", filename)
    return m.group(1) if m else None

def feature_sort_key(fid):
    """Sort features numerically."""
    m = re.match(r"F(\d+)", fid)
    return int(m.group(1)) if m else 0

# Collect per-feature stats: {feature: {approved: N, followup: N, rejected: N, causes: [...]}}
stats = defaultdict(lambda: {"approved": 0, "followup": 0, "rejected": 0, "causes": []})

# --- Primary source: JSONL log files ---
jsonl_found = False
if os.path.isdir(logs_dir):
    pattern_parts = []
    if scan_mode == "single":
        pattern_parts.append(os.path.join(logs_dir, f"{target_feature}-techlead-*.jsonl"))
        pattern_parts.append(os.path.join(logs_dir, f"{target_feature}-qa-*.jsonl"))
    else:
        pattern_parts.append(os.path.join(logs_dir, "F*-techlead-*.jsonl"))
        pattern_parts.append(os.path.join(logs_dir, "F*-qa-*.jsonl"))

    for pat in pattern_parts:
        for fpath in sorted(glob.glob(pat)):
            fname = os.path.basename(fpath)
            fid = extract_feature_id(fname)
            if not fid:
                continue
            jsonl_found = True
            try:
                with open(fpath, "r", encoding="utf-8", errors="replace") as f:
                    # Buffer lines around rejections for cause analysis
                    lines = f.readlines()
                    for i, line in enumerate(lines):
                        matches = verdict_re.findall(line)
                        for m in matches:
                            if m == "APPROVED_WITH_FOLLOWUP":
                                stats[fid]["followup"] += 1
                            elif m == "APPROVED":
                                stats[fid]["approved"] += 1
                            elif m == "REJECTED":
                                stats[fid]["rejected"] += 1
                                # Classify root cause from surrounding context
                                context_window = " ".join(lines[max(0, i-2):i+3])
                                found_causes = set()
                                for cm in cause_re.finditer(context_window):
                                    found_causes.add(cause_map[cm.group(1).lower()])
                                if found_causes:
                                    stats[fid]["causes"].extend(found_causes)
                                else:
                                    stats[fid]["causes"].append("unknown")
            except (IOError, OSError):
                continue

# --- Fallback: learnings files ---
if not jsonl_found and os.path.isdir(learnings_dir):
    for md_file in glob.glob(os.path.join(learnings_dir, "*.md")):
        try:
            with open(md_file, "r", encoding="utf-8", errors="replace") as f:
                content = f.read()
            # Parse by feature section headers like "## F36 —"
            sections = re.split(r"(?=^## F\d+)", content, flags=re.MULTILINE)
            for section in sections:
                hdr = re.match(r"## (F\d+)", section)
                if not hdr:
                    continue
                fid = hdr.group(1)
                if scan_mode == "single" and fid != target_feature:
                    continue
                matches = verdict_re.findall(section)
                for m in matches:
                    if m == "APPROVED_WITH_FOLLOWUP":
                        stats[fid]["followup"] += 1
                    elif m == "APPROVED":
                        stats[fid]["approved"] += 1
                    elif m == "REJECTED":
                        stats[fid]["rejected"] += 1
                        found_causes = set()
                        for cm in cause_re.finditer(section):
                            found_causes.add(cause_map[cm.group(1).lower()])
                        if found_causes:
                            stats[fid]["causes"].extend(found_causes)
                        else:
                            stats[fid]["causes"].append("unknown")
        except (IOError, OSError):
            continue

if not stats:
    if scan_mode == "single":
        print(f"No review data found for {target_feature}", file=sys.stderr)
    else:
        print("No review data found in logs or learnings", file=sys.stderr)
    sys.exit(0)

# --- Compute aggregates ---
def compute_rate(s):
    total = s["approved"] + s["followup"] + s["rejected"]
    if total == 0:
        return 0.0
    return (s["rejected"] / total) * 100.0

def cause_summary(causes):
    counts = defaultdict(int)
    for c in causes:
        counts[c] += 1
    if not counts:
        return "-"
    return ", ".join(f"{k}({v})" for k, v in sorted(counts.items(), key=lambda x: -x[1]))

sorted_features = sorted(stats.keys(), key=feature_sort_key)

# --- JSON output ---
if out_format == "json":
    result = {}
    overall = {"approved": 0, "followup": 0, "rejected": 0, "causes": []}
    for fid in sorted_features:
        s = stats[fid]
        total = s["approved"] + s["followup"] + s["rejected"]
        rate = compute_rate(s)
        result[fid] = {
            "approved": s["approved"],
            "with_followup": s["followup"],
            "rejected": s["rejected"],
            "total": total,
            "rejection_rate": round(rate, 1),
            "root_causes": dict(defaultdict(int, {c: s["causes"].count(c) for c in set(s["causes"])}))
        }
        overall["approved"] += s["approved"]
        overall["followup"] += s["followup"]
        overall["rejected"] += s["rejected"]
        overall["causes"].extend(s["causes"])

    overall_total = overall["approved"] + overall["followup"] + overall["rejected"]
    overall_rate = (overall["rejected"] / overall_total * 100.0) if overall_total > 0 else 0.0
    result["_overall"] = {
        "approved": overall["approved"],
        "with_followup": overall["followup"],
        "rejected": overall["rejected"],
        "total": overall_total,
        "rejection_rate": round(overall_rate, 1),
        "root_causes": dict(defaultdict(int, {c: overall["causes"].count(c) for c in set(overall["causes"])}))
    }
    print(json.dumps(result, indent=2))
    sys.exit(0)

# --- Trend output ---
if show_trend:
    print("Rejection Rate Trend (by feature)")
    print("=" * 50)
    for fid in sorted_features:
        s = stats[fid]
        rate = compute_rate(s)
        total = s["approved"] + s["followup"] + s["rejected"]
        bar_len = int(rate / 2)  # scale: 50 chars = 100%
        bar = "#" * bar_len + "." * (25 - bar_len)
        rej = s["rejected"]
        print(f"  {fid:<8} [{bar}] {rate:5.1f}% ({rej}/{total})")
    print()

# --- Table output ---
sep = "-"
print(f"{'Feature':<9}| {'Approved':>8} | {'WithFollowup':>12} | {'Rejected':>8} | {'Rate':>5} | Root Causes")
print(f"{sep*9}|{sep*10}|{sep*14}|{sep*10}|{sep*7}|{sep*20}")

overall = {"approved": 0, "followup": 0, "rejected": 0, "causes": []}
for fid in sorted_features:
    s = stats[fid]
    rate = compute_rate(s)
    causes = cause_summary(s["causes"])
    app = s["approved"]
    fup = s["followup"]
    rej = s["rejected"]
    print(f"{fid:<9}| {app:>8} | {fup:>12} | {rej:>8} | {rate:4.1f}% | {causes}")
    overall["approved"] += s["approved"]
    overall["followup"] += s["followup"]
    overall["rejected"] += s["rejected"]
    overall["causes"].extend(s["causes"])

overall_total = overall["approved"] + overall["followup"] + overall["rejected"]
overall_rate = (overall["rejected"] / overall_total * 100.0) if overall_total > 0 else 0.0
overall_causes = cause_summary(overall["causes"])
print(f"{sep*9}|{sep*10}|{sep*14}|{sep*10}|{sep*7}|{sep*20}")
o_app = overall["approved"]
o_fup = overall["followup"]
o_rej = overall["rejected"]
print(f"{'Overall':<9}| {o_app:>8} | {o_fup:>12} | {o_rej:>8} | {overall_rate:4.1f}% | {overall_causes}")
PYEOF
}

# --- Main ---
if [[ "$MODE" == "all" ]]; then
  _run_analysis "" "all"
else
  _run_analysis "$FEATURE_ID" "single"
fi
