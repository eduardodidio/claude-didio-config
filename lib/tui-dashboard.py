#!/usr/bin/env python3
"""
tui-dashboard.py -- Interactive TUI dashboard for the didio framework.

Renders a live-updating terminal dashboard with 3 panels:
  - Top: Pipeline status bar
  - Bottom-left: War Room cards (last 10)
  - Bottom-right: Squad health (agent statuses)

Keyboard: q=quit, r=refresh, Tab=cycle focus, 1/2/3=jump to panel, ?=help
Auto-refresh every N seconds (configurable via --refresh).

Data sources (file-based, no network):
  - logs/agents/pipeline-*.state.json
  - logs/warroom/cards/*.json
  - logs/agents/squad-report-*.json
  - logs/agents/scheduler-state.json

Uses ONLY Python stdlib (curses, json, glob, os, time, sys, argparse).
"""

import argparse
import curses
import glob
import json
import os
import sys
import time


# ---------------------------------------------------------------------------
# Data loaders
# ---------------------------------------------------------------------------

def _project_root():
    return os.environ.get("DIDIO_PROJECT_ROOT", os.environ.get("PROJECT_ROOT", os.getcwd()))


def load_pipeline_states(root):
    """Load pipeline state files and return summary dict."""
    pattern = os.path.join(root, "logs", "agents", "pipeline-*.state.json")
    files = sorted(glob.glob(pattern))
    running = 0
    done = 0
    failed = 0
    current_feature = ""
    pipelines = []

    for f in files:
        try:
            with open(f, "r") as fh:
                d = json.load(fh)
        except Exception:
            continue

        status = d.get("status", "unknown")
        feature = d.get("feature", os.path.basename(f))

        if status == "running":
            running += 1
            current_feature = feature
        elif status == "done":
            done += 1
        elif status in ("failed", "error"):
            failed += 1

        pipelines.append({"feature": feature, "status": status})

    return {
        "running": running,
        "done": done,
        "failed": failed,
        "total": len(pipelines),
        "current_feature": current_feature,
        "pipelines": pipelines,
    }


def load_warroom_cards(root, limit=10):
    """Load War Room cards, return last N by creation date."""
    pattern = os.path.join(root, "logs", "warroom", "cards", "*.json")
    files = sorted(glob.glob(pattern))
    cards = []

    for f in files:
        try:
            with open(f, "r") as fh:
                d = json.load(fh)
            cards.append({
                "card_id": d.get("card_id", os.path.basename(f)),
                "title": d.get("title", "Untitled")[:40],
                "status": d.get("status", "unknown"),
                "priority": d.get("priority_suggestion", "medium"),
                "created_at": d.get("created_at", ""),
            })
        except Exception:
            continue

    # Sort by created_at descending, take last N
    cards.sort(key=lambda c: c.get("created_at", ""), reverse=True)
    return cards[:limit]


def load_squad_report(root):
    """Load the latest squad report."""
    pattern = os.path.join(root, "logs", "agents", "squad-report-*.json")
    files = sorted(glob.glob(pattern))
    if not files:
        return None

    try:
        with open(files[-1], "r") as fh:
            return json.load(fh)
    except Exception:
        return None


def load_scheduler_state(root):
    """Load scheduler state."""
    path = os.path.join(root, "logs", "agents", "scheduler-state.json")
    if not os.path.isfile(path):
        return None
    try:
        with open(path, "r") as fh:
            return json.load(fh)
    except Exception:
        return None


# ---------------------------------------------------------------------------
# Color pairs
# ---------------------------------------------------------------------------
COLOR_OK = 1
COLOR_WARNING = 2
COLOR_CRITICAL = 3
COLOR_INFO = 4
COLOR_HEADER = 5
COLOR_DIM = 6
COLOR_FOCUS = 7


def init_colors(theme="dark"):
    curses.start_color()
    curses.use_default_colors()
    bg = -1  # transparent
    if theme == "light":
        bg = curses.COLOR_WHITE

    curses.init_pair(COLOR_OK, curses.COLOR_GREEN, bg)
    curses.init_pair(COLOR_WARNING, curses.COLOR_YELLOW, bg)
    curses.init_pair(COLOR_CRITICAL, curses.COLOR_RED, bg)
    curses.init_pair(COLOR_INFO, curses.COLOR_CYAN, bg)
    curses.init_pair(COLOR_HEADER, curses.COLOR_WHITE, curses.COLOR_BLUE)
    curses.init_pair(COLOR_DIM, curses.COLOR_WHITE, bg)
    curses.init_pair(COLOR_FOCUS, curses.COLOR_BLACK, curses.COLOR_CYAN)


def status_color(status):
    s = status.lower()
    if s in ("done", "ok", "healthy", "green"):
        return curses.color_pair(COLOR_OK)
    elif s in ("warning", "triaging", "incoming", "running"):
        return curses.color_pair(COLOR_WARNING)
    elif s in ("failed", "error", "critical", "red"):
        return curses.color_pair(COLOR_CRITICAL)
    return curses.color_pair(COLOR_INFO)


# ---------------------------------------------------------------------------
# Drawing helpers
# ---------------------------------------------------------------------------

def safe_addstr(win, y, x, text, attr=0):
    """addstr that silently ignores out-of-bounds writes."""
    try:
        h, w = win.getmaxyx()
        if y < 0 or y >= h or x < 0:
            return
        max_len = w - x - 1
        if max_len <= 0:
            return
        win.addnstr(y, x, text, max_len, attr)
    except curses.error:
        pass


def draw_box(win, title="", focused=False):
    """Draw border and optional title."""
    try:
        if focused:
            win.attron(curses.color_pair(COLOR_FOCUS))
        win.box()
        if focused:
            win.attroff(curses.color_pair(COLOR_FOCUS))
        if title:
            attr = curses.color_pair(COLOR_HEADER) | curses.A_BOLD
            safe_addstr(win, 0, 2, f" {title} ", attr)
    except curses.error:
        pass


def draw_pipeline_panel(win, data, focused=False):
    """Draw the top pipeline status bar panel."""
    win.erase()
    draw_box(win, "Pipeline Status", focused)
    h, w = win.getmaxyx()

    if data is None:
        safe_addstr(win, 1, 2, "No pipeline data", curses.color_pair(COLOR_DIM))
        win.noutrefresh()
        return

    # Summary line
    running = data.get("running", 0)
    done = data.get("done", 0)
    failed = data.get("failed", 0)
    total = data.get("total", 0)
    current = data.get("current_feature", "")

    y = 1
    x = 2
    safe_addstr(win, y, x, f"Total: {total}", curses.color_pair(COLOR_INFO) | curses.A_BOLD)
    x += len(f"Total: {total}") + 3

    safe_addstr(win, y, x, f"Running: {running}", curses.color_pair(COLOR_WARNING) | curses.A_BOLD)
    x += len(f"Running: {running}") + 3

    safe_addstr(win, y, x, f"Done: {done}", curses.color_pair(COLOR_OK) | curses.A_BOLD)
    x += len(f"Done: {done}") + 3

    safe_addstr(win, y, x, f"Failed: {failed}", curses.color_pair(COLOR_CRITICAL) | curses.A_BOLD)

    if current:
        safe_addstr(win, y, w - len(f"Current: {current}") - 3, f"Current: {current}",
                    curses.color_pair(COLOR_INFO))

    # Scheduler state on line 2 if available
    if h > 3:
        sched = data.get("scheduler")
        if sched:
            sched_status = sched.get("status", "unknown")
            cycles = sched.get("cycle_count", 0)
            queue_len = len(sched.get("queue", []))
            line = f"Scheduler: {sched_status} | Cycles: {cycles} | Queue: {queue_len}"
            safe_addstr(win, 2, 2, line, status_color(sched_status))

    win.noutrefresh()


def draw_warroom_panel(win, cards, focused=False):
    """Draw the bottom-left War Room cards panel."""
    win.erase()
    draw_box(win, "War Room Cards", focused)
    h, w = win.getmaxyx()

    if not cards:
        safe_addstr(win, 1, 2, "No cards", curses.color_pair(COLOR_DIM))
        win.noutrefresh()
        return

    for i, card in enumerate(cards):
        y = i + 1
        if y >= h - 1:
            break
        cid = card.get("card_id", "?")[:12]
        status = card.get("status", "?")[:10]
        title = card.get("title", "")
        priority = card.get("priority", "medium")

        # Priority indicator
        pri_char = "M"
        pri_color = curses.color_pair(COLOR_DIM)
        if priority == "high":
            pri_char = "H"
            pri_color = curses.color_pair(COLOR_CRITICAL) | curses.A_BOLD
        elif priority == "max":
            pri_char = "!"
            pri_color = curses.color_pair(COLOR_CRITICAL) | curses.A_BOLD
        elif priority == "low":
            pri_char = "L"
            pri_color = curses.color_pair(COLOR_DIM)

        safe_addstr(win, y, 2, f"[{pri_char}]", pri_color)
        safe_addstr(win, y, 6, f"{cid:<13}", curses.color_pair(COLOR_INFO))
        safe_addstr(win, y, 20, f"{status:<11}", status_color(status))

        max_title = w - 33
        if max_title > 0:
            safe_addstr(win, y, 32, title[:max_title], curses.color_pair(COLOR_DIM))

    win.noutrefresh()


def draw_squad_panel(win, report, focused=False):
    """Draw the bottom-right Squad health panel."""
    win.erase()
    draw_box(win, "Squad Health", focused)
    h, w = win.getmaxyx()

    if report is None:
        safe_addstr(win, 1, 2, "No squad data", curses.color_pair(COLOR_DIM))
        win.noutrefresh()
        return

    agents = report.get("agents", report.get("scanners", {}))
    if isinstance(agents, dict):
        y = 1
        for name, info in agents.items():
            if y >= h - 1:
                break
            if isinstance(info, dict):
                st = info.get("status", info.get("overall_status", "unknown"))
                findings_count = len(info.get("findings", []))
                line = f"{name:<15} {st:<10} ({findings_count} findings)"
            else:
                st = str(info)
                line = f"{name:<15} {st}"

            safe_addstr(win, y, 2, line, status_color(st))
            y += 1
    elif isinstance(agents, list):
        for i, agent in enumerate(agents):
            y = i + 1
            if y >= h - 1:
                break
            name = agent.get("name", agent.get("agent", "?"))
            st = agent.get("status", "unknown")
            safe_addstr(win, y, 2, f"{name:<15} {st}", status_color(st))

    # Overall status at bottom
    overall = report.get("overall_status", report.get("status", ""))
    if overall and h > 2:
        safe_addstr(win, h - 2, 2, f"Overall: {overall}", status_color(overall) | curses.A_BOLD)

    win.noutrefresh()


def draw_help_overlay(stdscr):
    """Draw a centered help overlay."""
    h, w = stdscr.getmaxyx()
    oh = 12
    ow = 50
    y = max(0, (h - oh) // 2)
    x = max(0, (w - ow) // 2)

    try:
        overlay = curses.newwin(oh, ow, y, x)
        overlay.erase()
        overlay.box()
        safe_addstr(overlay, 0, 2, " Keyboard Help ", curses.color_pair(COLOR_HEADER) | curses.A_BOLD)
        lines = [
            "  q        Quit",
            "  r        Refresh now",
            "  Tab      Cycle focused panel",
            "  1/2/3    Jump to panel 1/2/3",
            "  ?        Toggle this help",
            "",
            "  Panels: 1=Pipeline, 2=War Room, 3=Squad",
            "",
            "  Press any key to close",
        ]
        for i, line in enumerate(lines):
            safe_addstr(overlay, i + 1, 1, line, curses.color_pair(COLOR_INFO))
        overlay.noutrefresh()
        curses.doupdate()
        overlay.getch()
    except curses.error:
        pass


def draw_status_line(stdscr, last_refresh, interval, focused_panel):
    """Draw the bottom status line."""
    h, w = stdscr.getmaxyx()
    y = h - 1
    panel_names = {0: "Pipeline", 1: "War Room", 2: "Squad"}
    focus_name = panel_names.get(focused_panel, "?")
    ts = time.strftime("%H:%M:%S", time.localtime(last_refresh))
    line = f" Last refresh: {ts} | Interval: {interval}s | Focus: {focus_name} | q=quit r=refresh ?=help "
    # Pad to full width
    line = line.ljust(w - 1)
    safe_addstr(stdscr, y, 0, line, curses.color_pair(COLOR_HEADER))
    stdscr.noutrefresh()


# ---------------------------------------------------------------------------
# Main TUI loop
# ---------------------------------------------------------------------------

def tui_main(stdscr, refresh_interval=5, theme="dark"):
    """Main curses loop."""
    curses.curs_set(0)
    stdscr.nodelay(True)
    stdscr.timeout(500)  # 500ms getch timeout for responsive keyboard

    init_colors(theme)

    root = _project_root()
    focused_panel = 0
    show_help = False
    last_refresh = 0

    while True:
        h, w = stdscr.getmaxyx()

        # Terminal too small check
        if h < 24 or w < 80:
            stdscr.erase()
            msg = f"Terminal too small ({w}x{h}). Need at least 80x24."
            safe_addstr(stdscr, h // 2, max(0, (w - len(msg)) // 2), msg,
                       curses.color_pair(COLOR_CRITICAL) | curses.A_BOLD)
            stdscr.noutrefresh()
            curses.doupdate()
            key = stdscr.getch()
            if key == ord("q"):
                return
            continue

        # Auto-refresh
        now = time.time()
        if now - last_refresh >= refresh_interval:
            pipeline_data = load_pipeline_states(root)
            sched = load_scheduler_state(root)
            if sched:
                pipeline_data["scheduler"] = sched
            cards = load_warroom_cards(root)
            squad = load_squad_report(root)
            last_refresh = now

        stdscr.erase()

        # Layout: top panel = 5 rows, bottom panels split remaining
        top_h = 5
        bottom_h = h - top_h - 1  # -1 for status line
        left_w = w // 2
        right_w = w - left_w

        try:
            top_win = curses.newwin(top_h, w, 0, 0)
            bot_left = curses.newwin(bottom_h, left_w, top_h, 0)
            bot_right = curses.newwin(bottom_h, right_w, top_h, left_w)
        except curses.error:
            continue

        draw_pipeline_panel(top_win, pipeline_data, focused_panel == 0)
        draw_warroom_panel(bot_left, cards, focused_panel == 1)
        draw_squad_panel(bot_right, squad, focused_panel == 2)
        draw_status_line(stdscr, last_refresh, refresh_interval, focused_panel)

        curses.doupdate()

        if show_help:
            draw_help_overlay(stdscr)
            show_help = False
            last_refresh = 0  # Force refresh after help closes
            continue

        # Handle keyboard
        key = stdscr.getch()
        if key == ord("q"):
            return
        elif key == ord("r"):
            last_refresh = 0  # Force refresh
        elif key == ord("\t") or key == 9:
            focused_panel = (focused_panel + 1) % 3
        elif key == ord("1"):
            focused_panel = 0
        elif key == ord("2"):
            focused_panel = 1
        elif key == ord("3"):
            focused_panel = 2
        elif key == ord("?"):
            show_help = True
        elif key == curses.KEY_RESIZE:
            stdscr.clear()


def main():
    parser = argparse.ArgumentParser(
        prog="tui-dashboard",
        description="Interactive TUI dashboard for the didio framework",
    )
    parser.add_argument("--help-keys", action="store_true",
                        help="Show keyboard shortcuts and exit")
    parser.add_argument("--refresh", type=int, default=5,
                        help="Auto-refresh interval in seconds (default: 5)")
    parser.add_argument("--theme", choices=["dark", "light"], default="dark",
                        help="Color theme (default: dark)")

    # Support --help flag that prints usage and exits (for testability)
    if "--help" in sys.argv or "-h" in sys.argv:
        parser.print_help()
        sys.exit(0)

    args = parser.parse_args()

    if args.help_keys:
        print("Keyboard shortcuts:")
        print("  q        Quit the TUI")
        print("  r        Force refresh")
        print("  Tab      Cycle focused panel")
        print("  1/2/3    Jump to panel 1, 2, or 3")
        print("  ?        Show help overlay")
        print()
        print("Panels:")
        print("  1  Pipeline Status (top)")
        print("  2  War Room Cards (bottom-left)")
        print("  3  Squad Health (bottom-right)")
        sys.exit(0)

    curses.wrapper(tui_main, refresh_interval=args.refresh, theme=args.theme)


if __name__ == "__main__":
    main()
