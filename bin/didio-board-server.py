#!/usr/bin/env python3
"""didio board server -- lightweight HTTP server for the Live Kanban Board.

Serves board.html (SPA) and JSON API endpoints that read live project data
from the filesystem. Zero external dependencies -- Python 3 stdlib only.

Usage:
    python3 bin/didio-board-server.py [--port PORT] [--open] [--no-open]

Environment:
    DIDIO_PROJECT_ROOT  Project root directory (default: cwd)
"""
import argparse
import datetime
import glob
import json
import os
import signal
import sys
import threading
import webbrowser
from http.server import HTTPServer, BaseHTTPRequestHandler
from pathlib import Path
from urllib.parse import parse_qs, urlparse

PROJECT_ROOT = Path(os.environ.get("DIDIO_PROJECT_ROOT", os.getcwd()))
SCRIPT_DIR = Path(__file__).resolve().parent
ASSETS_DIR = SCRIPT_DIR / "assets"
SERVER_START_TIME = 0
ENABLED_VIEWS = None  # None = all views enabled; set via --views flag


def read_json_files(pattern):
    """Read all JSON files matching a glob pattern, skipping malformed ones."""
    results = []
    matched = sorted(glob.glob(str(pattern)))
    for fpath in matched:
        try:
            with open(fpath, "r", encoding="utf-8") as f:
                data = json.load(f)
            results.append(data)
        except (json.JSONDecodeError, OSError) as e:
            print(f"[warn] skipping {fpath}: {e}", file=sys.stderr)
    return results


def get_warroom_data():
    """Read warroom cards and compute counts by status."""
    cards_dir = PROJECT_ROOT / "logs" / "warroom" / "cards"
    cards = read_json_files(cards_dir / "*.json")
    statuses = ["incoming", "triaging", "promoted", "published", "deferred", "archived", "needs_input", "triage_failed"]
    counts = {s: 0 for s in statuses}
    for card in cards:
        status = card.get("status", "incoming")
        if status in counts:
            counts[status] += 1
        else:
            counts[status] = counts.get(status, 0) + 1
    return {"cards": cards, "counts": counts, "total": len(cards)}


def get_pipelines_data():
    """Read pipeline state files and compute counts by status."""
    agents_dir = PROJECT_ROOT / "logs" / "agents"
    pipelines = read_json_files(agents_dir / "pipeline-*.state.json")
    statuses = ["planned", "running", "done", "failed", "paused"]
    counts = {s: 0 for s in statuses}
    for p in pipelines:
        status = p.get("status", "planned")
        if status in counts:
            counts[status] += 1
        else:
            counts[status] = counts.get(status, 0) + 1
    return {"pipelines": pipelines, "counts": counts}


def get_features_data():
    """Read feature directories and extract metadata from README files."""
    features_dir = PROJECT_ROOT / "tasks" / "features"
    features = []
    if features_dir.is_dir():
        for d in sorted(features_dir.iterdir()):
            if d.is_dir() and d.name.startswith("F"):
                fid = d.name.split("-")[0] if "-" in d.name else d.name
                name = d.name.replace(fid + "-", "").replace("-", " ").title() if "-" in d.name else d.name
                features.append({
                    "id": fid,
                    "name": name,
                    "dir": d.name,
                    "status": "planned",
                })
    return {"features": features}


def get_alerts_dir():
    """Return the alerts directory path, creating it if needed."""
    d = PROJECT_ROOT / "logs" / "warroom" / "alerts"
    d.mkdir(parents=True, exist_ok=True)
    return d


def get_alerts(include_all=False):
    """Read alert JSON files, optionally filtering to pending only."""
    alerts = read_json_files(get_alerts_dir() / "*.json")
    if not include_all:
        alerts = [a for a in alerts if a.get("status") == "pending"]
    pending_count = sum(1 for a in alerts if a.get("status") == "pending")
    return {"alerts": alerts, "pending_count": pending_count}


def get_latest_india_report():
    """Return the most recent India analytics report, or None."""
    agents_dir = PROJECT_ROOT / "logs" / "agents"
    reports = sorted(agents_dir.glob("india-report-*.json"), reverse=True)
    if reports:
        try:
            with open(reports[0], "r", encoding="utf-8") as f:
                return json.load(f)
        except (json.JSONDecodeError, OSError):
            return None
    return None


def _now_iso():
    return datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def _get_filelock():
    """Lazy import of filelock module from lib/ (relative to script, not PROJECT_ROOT)."""
    import importlib.util
    fl_path = SCRIPT_DIR.parent / "lib" / "didio_filelock.py"
    spec = importlib.util.spec_from_file_location("didio_filelock", fl_path)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def _get_schema():
    """Lazy import of schema validation module from lib/ (relative to script, not PROJECT_ROOT)."""
    import importlib.util
    schema_path = SCRIPT_DIR.parent / "lib" / "didio_schema.py"
    spec = importlib.util.spec_from_file_location("didio_schema", schema_path)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def _get_emissor():
    """Lazy import of the F93 signal emitter from lib/ (relative to script, not PROJECT_ROOT)."""
    import importlib.util
    path = SCRIPT_DIR.parent / "lib" / "didio_sinais_emissor.py"
    spec = importlib.util.spec_from_file_location("didio_sinais_emissor", path)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def _update_alert(alert_id, updates):
    """Read an alert file, apply updates dict, write back under lock. Returns (alert, error)."""
    alerts_dir = get_alerts_dir()
    alert_file = alerts_dir / f"{alert_id}.json"
    if not alert_file.is_file():
        return None, f"alert {alert_id} not found"
    try:
        fl = _get_filelock()
        result_holder = [None]
        def apply_updates(data):
            data.update(updates)
            result_holder[0] = dict(data)
        fl.locked_json_update(str(alert_file), apply_updates)
        return result_holder[0], None
    except (json.JSONDecodeError, OSError) as e:
        return None, str(e)


def get_health_data():
    """Compute health score from config + state files."""
    config_path = PROJECT_ROOT / "didio.config.json"
    config = {}
    if config_path.is_file():
        try:
            with open(config_path, "r", encoding="utf-8") as f:
                config = json.load(f)
        except (json.JSONDecodeError, OSError):
            pass

    subsystems = []

    # Check pipelines
    pipelines = get_pipelines_data()
    failed = pipelines["counts"].get("failed", 0)
    total = sum(pipelines["counts"].values())
    p_status = "critical" if failed > 2 else "warning" if failed > 0 else "ok"
    subsystems.append({"name": "Pipelines", "status": p_status, "detail": f"{total} total, {failed} failed"})

    # Check agents (meta_agents enabled count)
    meta = config.get("meta_agents", {})
    enabled = sum(1 for v in meta.values() if isinstance(v, dict) and v.get("enabled"))
    subsystems.append({"name": "Agents", "status": "ok" if enabled > 5 else "warning", "detail": f"{enabled} enabled"})

    # Check integrations
    integ = config.get("integrations", {})
    enabled_int = sum(1 for v in integ.values() if isinstance(v, dict) and v.get("enabled"))
    subsystems.append({"name": "Integrations", "status": "ok", "detail": f"{enabled_int} enabled"})

    # Check subsystems (audit, sla, healing, telemetry, plugins)
    checks = ["audit", "sla", "auto_healing", "telemetry", "plugins"]
    enabled_sub = sum(1 for c in checks if config.get(c, {}).get("enabled"))
    subsystems.append({"name": "Subsystems", "status": "ok" if enabled_sub >= 3 else "warning", "detail": f"{enabled_sub}/{len(checks)} enabled"})

    # Check config validity
    has_models = "models" in config
    has_providers = "providers" in config
    subsystems.append({"name": "Config", "status": "ok" if has_models and has_providers else "critical", "detail": "valid" if has_models else "missing models"})

    # Compute score (0-100)
    score_map = {"ok": 100, "warning": 60, "critical": 20}
    weights = [25, 20, 15, 20, 20]  # pipelines, agents, integrations, subsystems, config
    total_w = sum(weights)
    score = sum(score_map.get(s["status"], 50) * w for s, w in zip(subsystems, weights)) // total_w
    grade = "A" if score >= 90 else "B" if score >= 80 else "C" if score >= 70 else "D" if score >= 50 else "F"
    overall = "ok" if score >= 70 else "warning" if score >= 40 else "critical"

    return {"score": score, "grade": grade, "status": overall, "subsystems": subsystems}


def get_squad_full():
    """Return all 15 NATO agents with latest report data."""
    agents_dir = PROJECT_ROOT / "logs" / "agents"
    config_path = PROJECT_ROOT / "didio.config.json"
    config = {}
    if config_path.is_file():
        try:
            with open(config_path, "r", encoding="utf-8") as f:
                config = json.load(f)
        except (json.JSONDecodeError, OSError):
            pass

    meta = config.get("meta_agents", {})
    agent_names = ["alpha", "bravo", "charlie", "delta", "echo", "foxtrot", "golf",
                   "hotel", "india", "juliet", "kilo", "lima", "mike", "november", "oscar"]
    agents = []
    for name in agent_names:
        cfg_key = f"blackhawk_{name}"
        enabled = meta.get(cfg_key, {}).get("enabled", False) if cfg_key in meta else (name == "alpha")
        # Find latest report
        reports = sorted(agents_dir.glob(f"{name}-report-*.json"), reverse=True) if agents_dir.is_dir() else []
        last_scan = None
        findings = 0
        if reports:
            try:
                with open(reports[0], "r", encoding="utf-8") as f:
                    rpt = json.load(f)
                last_scan = rpt.get("timestamp")
                findings = rpt.get("summary", {}).get("total_findings", 0)
            except (json.JSONDecodeError, OSError):
                pass
        agents.append({"name": name, "enabled": enabled, "last_scan": last_scan, "findings": findings})
    return {"agents": agents}


class BoardHandler(BaseHTTPRequestHandler):
    """HTTP request handler for the board server."""

    def log_message(self, format, *args):
        """Override to use stderr with prefix."""
        print(f"[board] {args[0]}", file=sys.stderr)

    def send_json(self, data, status=200):
        """Send a JSON response with CORS and Last-Modified headers."""
        body = json.dumps(data, ensure_ascii=False, indent=2).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Last-Modified",
                         datetime.datetime.now(datetime.timezone.utc).strftime(
                             "%a, %d %b %Y %H:%M:%S GMT"))
        self.end_headers()
        self.wfile.write(body)

    def send_html(self, html_path):
        """Send an HTML file."""
        try:
            with open(html_path, "r", encoding="utf-8") as f:
                body = f.read().encode("utf-8")
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.send_header("Access-Control-Allow-Origin", "*")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
        except FileNotFoundError:
            self.send_error(404, "board.html not found")

    def send_file(self, nome, content_type):
        """Send a fixed-name file from ASSETS_DIR (no URL-derived path)."""
        try:
            body = (ASSETS_DIR / nome).read_bytes()
        except OSError:
            self.send_error(404, "asset not found")
            return
        self.send_response(200)
        self.send_header("Content-Type", content_type)
        self.send_header("Cache-Control", "max-age=86400")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        parsed = urlparse(self.path)
        path = parsed.path.rstrip("/") or "/"

        if path == "/":
            self.send_html(SCRIPT_DIR / "dashboard.html")
        elif path == "/board.html":
            self.send_html(SCRIPT_DIR / "board.html")
        elif path in ("/favicon.ico", "/assets/hawk.jpg"):
            self.send_file("hawk.jpg", "image/jpeg")
        elif path == "/api/status":
            import time as _time
            cards_dir = PROJECT_ROOT / "logs" / "warroom" / "cards"
            agents_dir = PROJECT_ROOT / "logs" / "agents"
            traces_dir = PROJECT_ROOT / "logs" / "telemetry" / "traces"
            approvals_dir = PROJECT_ROOT / "logs" / "approvals"
            views_with_data = {
                "board": cards_dir.is_dir() and any(cards_dir.glob("*.json")),
                "pipeline": agents_dir.is_dir() and any(agents_dir.glob("pipeline-*.state.json")),
                "telemetry": traces_dir.is_dir() and any(traces_dir.glob("*.jsonl")),
                "health": True,
                "squad": True,
                "cost": agents_dir.is_dir() and any(agents_dir.glob("mike-report-*.json")),
                "approvals": approvals_dir.is_dir() and any(approvals_dir.glob("AC-*.json")),
            }
            self.send_json({
                "server": "didio-dashboard",
                "version": "0.9.0",
                "project_root": str(PROJECT_ROOT),
                "views": views_with_data,
                "uptime_seconds": int(_time.time() - SERVER_START_TIME),
            })
        elif path == "/api/views":
            all_views = ["board", "pipeline", "telemetry", "health", "squad", "cost", "approvals"]
            if ENABLED_VIEWS is not None:
                filtered = [v for v in all_views if v in ENABLED_VIEWS]
                self.send_json({"views": filtered})
            else:
                self.send_json({"views": all_views})
        elif path == "/api/warroom":
            self.send_json(get_warroom_data())
        elif path == "/api/pipelines":
            self.send_json(get_pipelines_data())
        elif path == "/api/features":
            self.send_json(get_features_data())
        elif path == "/api/config":
            config_path = PROJECT_ROOT / "didio.config.json"
            if config_path.is_file():
                try:
                    with open(config_path, "r", encoding="utf-8") as f:
                        self.send_json(json.load(f))
                except (json.JSONDecodeError, OSError):
                    self.send_json({"error": "config unreadable"}, 500)
            else:
                self.send_json({})
        elif path == "/api/alerts":
            qs = parse_qs(parsed.query)
            include_all = qs.get("all", [""])[0].lower() in ("true", "1", "yes")
            self.send_json(get_alerts(include_all=include_all))
        elif path == "/api/jira/status":
            config_path = PROJECT_ROOT / "didio.config.json"
            jira_status = {"enabled": False, "linked_count": 0, "total_cards": 0}
            if config_path.is_file():
                try:
                    with open(config_path, "r", encoding="utf-8") as f:
                        cfg = json.load(f)
                    jira_cfg = cfg.get("integrations", {}).get("jira", {})
                    jira_status["enabled"] = jira_cfg.get("enabled", False)
                    jira_status["base_url"] = jira_cfg.get("base_url", "")
                    jira_status["project_key"] = jira_cfg.get("project_key", "")
                except (json.JSONDecodeError, OSError):
                    pass
            # Count linked cards
            cards_dir = PROJECT_ROOT / "logs" / "warroom" / "cards"
            if cards_dir.is_dir():
                cards = read_json_files(cards_dir / "*.json")
                jira_status["total_cards"] = len(cards)
                jira_status["linked_count"] = sum(
                    1 for c in cards
                    if c.get("jira_key") and c["jira_key"] != "null"
                )
            self.send_json(jira_status)
        elif path == "/api/squad":
            agents_dir = PROJECT_ROOT / "logs" / "agents"
            reports = read_json_files(agents_dir / "squad-report-*.json")
            bravo = read_json_files(agents_dir / "bravo-report-*.json")
            charlie = read_json_files(agents_dir / "charlie-report-*.json")
            delta = read_json_files(agents_dir / "delta-report-*.json")
            self.send_json({
                "squad": reports[-1] if reports else None,
                "bravo": bravo[-1] if bravo else None,
                "charlie": charlie[-1] if charlie else None,
                "delta": delta[-1] if delta else None,
            })
        elif path == "/api/health":
            self.send_json(get_health_data())
        elif path == "/api/squad/full":
            self.send_json(get_squad_full())
        elif path.startswith("/api/pipelines/detail/"):
            feature_id = path.split("/")[-1]
            state_file = PROJECT_ROOT / "logs" / "agents" / f"pipeline-{feature_id}.state.json"
            if state_file.is_file():
                try:
                    with open(state_file, "r", encoding="utf-8") as f:
                        data = json.load(f)
                    # Enrich with stage durations if stages dict present
                    stages = data.get("stages", {})
                    for name, stage in stages.items():
                        if isinstance(stage, dict) and "duration_seconds" not in stage:
                            s = stage.get("started_at")
                            e = stage.get("ended_at")
                            if s and e:
                                try:
                                    fmt = "%Y-%m-%dT%H:%M:%SZ"
                                    dt_s = datetime.datetime.strptime(s, fmt)
                                    dt_e = datetime.datetime.strptime(e, fmt)
                                    stage["duration_seconds"] = (dt_e - dt_s).total_seconds()
                                except (ValueError, TypeError):
                                    pass
                    self.send_json(data)
                except (json.JSONDecodeError, OSError):
                    self.send_json({"error": f"pipeline {feature_id} unreadable"}, 500)
            else:
                self.send_json({"error": f"pipeline {feature_id} not found"}, 404)
        elif path == "/api/pipelines/history":
            all_pipelines = get_pipelines_data()["pipelines"]
            completed = [p for p in all_pipelines if p.get("status") == "done"]
            completed.sort(key=lambda p: p.get("updated_at", ""), reverse=True)
            self.send_json({"history": completed[:20], "total": len(completed)})
        elif path == "/api/scheduler/status":
            sched_path = PROJECT_ROOT / "logs" / "agents" / "scheduler-state.json"
            if sched_path.is_file():
                try:
                    with open(sched_path, "r", encoding="utf-8") as f:
                        self.send_json(json.load(f))
                except (json.JSONDecodeError, OSError):
                    self.send_json({"error": "scheduler state unreadable"}, 500)
            else:
                self.send_json({"status": "not_initialized", "queue": []})
        # ==================== TELEMETRY & ANALYTICS (F104) ====================
        elif path == "/api/telemetry/traces":
            traces_dir = PROJECT_ROOT / "logs" / "telemetry" / "traces"
            traces = []
            if traces_dir.is_dir():
                trace_files = sorted(traces_dir.glob("*.jsonl"), reverse=True)[:50]
                for f in trace_files:
                    trace_id = f.stem
                    spans = []
                    try:
                        with open(f, "r", encoding="utf-8") as fh:
                            for line in fh:
                                line = line.strip()
                                if line:
                                    try:
                                        spans.append(json.loads(line))
                                    except json.JSONDecodeError:
                                        pass
                    except OSError:
                        pass
                    starts = [s for s in spans if s.get("type") == "span_start"]
                    ends = [s for s in spans if s.get("type") == "span_end"]
                    traces.append({
                        "trace_id": trace_id,
                        "span_count": len(starts),
                        "has_errors": any(e.get("status") == "error" for e in ends)
                    })
            self.send_json({"traces": traces})

        elif path.startswith("/api/telemetry/trace/"):
            trace_id = path.split("/")[-1]
            trace_file = PROJECT_ROOT / "logs" / "telemetry" / "traces" / f"{trace_id}.jsonl"
            if trace_file.is_file():
                spans = []
                try:
                    with open(trace_file, "r", encoding="utf-8") as fh:
                        for line in fh:
                            line = line.strip()
                            if line:
                                try:
                                    spans.append(json.loads(line))
                                except json.JSONDecodeError:
                                    pass
                except OSError:
                    pass
                starts = {s["span_id"]: s for s in spans if s.get("type") == "span_start"}
                for end in spans:
                    if end.get("type") == "span_end" and end.get("span_id") in starts:
                        starts[end["span_id"]].update({
                            "end_time": end.get("end_time"),
                            "duration_ms": end.get("duration_ms"),
                            "status": end.get("status", "ok")
                        })
                self.send_json({"trace_id": trace_id, "spans": list(starts.values())})
            else:
                self.send_json({"error": f"trace {trace_id} not found"}, 404)

        elif path == "/api/analytics/velocity":
            report = get_latest_india_report()
            if report:
                self.send_json({"velocity": report.get("velocity", {})})
            else:
                self.send_json({"velocity": None, "message": "no analytics data"})

        elif path == "/api/analytics/bottlenecks":
            report = get_latest_india_report()
            if report:
                self.send_json({"bottlenecks": report.get("bottlenecks", {})})
            else:
                self.send_json({"bottlenecks": None, "message": "no analytics data"})

        elif path == "/api/analytics/trends":
            report = get_latest_india_report()
            if report:
                self.send_json({"trends": report.get("trends", {})})
            else:
                self.send_json({"trends": None, "message": "no analytics data"})

        # ==================== COST & APPROVALS (F106) ====================
        elif path == "/api/cost/report":
            agents_dir = PROJECT_ROOT / "logs" / "agents"
            reports = sorted(agents_dir.glob("mike-report-*.json"), reverse=True) if agents_dir.is_dir() else []
            if reports:
                try:
                    with open(reports[0], "r", encoding="utf-8") as f:
                        self.send_json(json.load(f))
                except (json.JSONDecodeError, OSError):
                    self.send_json({"error": "cost report unreadable", "scanners": {}}, 500)
            else:
                self.send_json({"error": "no cost reports available", "scanners": {}})

        elif path == "/api/cost/history":
            agents_dir = PROJECT_ROOT / "logs" / "agents"
            reports = sorted(agents_dir.glob("mike-report-*.json"))[-20:] if agents_dir.is_dir() else []
            history = []
            for r in reports:
                try:
                    with open(r, "r", encoding="utf-8") as f:
                        history.append(json.load(f))
                except (json.JSONDecodeError, OSError):
                    pass
            self.send_json({"history": history, "total": len(history)})

        elif path == "/api/approvals":
            approvals_dir = PROJECT_ROOT / "logs" / "approvals"
            chains = read_json_files(approvals_dir / "AC-*.json") if approvals_dir.is_dir() else []
            active = [c for c in chains if c.get("status") == "active"]
            self.send_json({"chains": chains, "active_count": len(active)})

        else:
            self.send_error(404, f"Not found: {path}")

    def do_POST(self):
        """Handle action requests from the command center."""
        parsed = urlparse(self.path)
        path = parsed.path.rstrip("/")
        content_length = int(self.headers.get("Content-Length", 0))
        body = self.rfile.read(content_length) if content_length else b""
        try:
            payload = json.loads(body) if body else {}
        except json.JSONDecodeError:
            self.send_json({"error": "invalid JSON"}, 400)
            return

        if path == "/api/warroom/move":
            # Schema validation (F47)
            schema = _get_schema()
            move_errors = schema.validate_card_move(payload)
            if move_errors:
                self.send_json({"error": "validation failed", "details": move_errors}, 400)
                return
            card_id = payload.get("card_id")
            new_status = payload.get("status")
            cards_dir = PROJECT_ROOT / "logs" / "warroom" / "cards"
            card_file = cards_dir / f"{card_id}.json"
            if not card_file.is_file():
                self.send_json({"error": f"card {card_id} not found"}, 404)
                return
            try:
                fl = _get_filelock()
                def move_card(data):
                    data["status"] = new_status
                    data["updated_at"] = _now_iso()
                fl.locked_json_update(str(card_file), move_card)
                self.send_json({"ok": True, "card_id": card_id, "status": new_status})
            except (json.JSONDecodeError, OSError) as e:
                self.send_json({"error": str(e)}, 500)

        elif path == "/api/warroom/add":
            # Schema validation (F47)
            schema = _get_schema()
            add_errors = schema.validate_card_create_input(payload)
            if add_errors:
                self.send_json({"error": "validation failed", "details": add_errors}, 400)
                return
            title = payload.get("title", "").strip()
            body_text = payload.get("body", "").strip()
            priority = payload.get("priority", "medium")
            tags = payload.get("tags", [])
            cards_dir = PROJECT_ROOT / "logs" / "warroom" / "cards"
            cards_dir.mkdir(parents=True, exist_ok=True)
            today = datetime.datetime.now(datetime.timezone.utc).strftime("%Y%m%d")
            now_iso = _now_iso()
            fl = _get_filelock()
            prefix = f"WR-{today}-"
            card_id, filepath = fl.next_seq_id(str(cards_dir), prefix)
            card = {
                "card_id": card_id, "title": title, "body": body_text,
                "source": "operator", "status": "incoming",
                "priority_suggestion": priority, "tags": tags if isinstance(tags, list) else [],
                "created_at": now_iso, "updated_at": None,
                "overlord_assessment": None, "promoted_to": None,
            }
            fl.atomic_write_json(filepath, card)
            self.send_json({"ok": True, "card_id": card_id})

        elif path == "/api/alerts/approve":
            alert_id = payload.get("alert_id")
            if not alert_id:
                self.send_json({"error": "alert_id required"}, 400)
                return
            alert, err = _update_alert(alert_id, {"status": "approved", "resolved_at": _now_iso()})
            if err:
                self.send_json({"error": err}, 404)
                return
            suggestion = alert.get("suggestion", "")
            resp = {"ok": True, "alert_id": alert_id}
            if suggestion.startswith("didio "):
                resp["suggestion"] = suggestion
            try:  # F93: o sinal nunca derruba a aprovacao do alerta
                sig = _get_emissor().emitir(
                    PROJECT_ROOT, alert.get("portao") or alert.get("frase"), alert.get("card_id"), alert_id)
                resp["sinal"] = sig.get("sinal")
                if sig.get("motivo"):
                    resp["sinal_motivo"] = sig["motivo"]
            except Exception:
                resp["sinal"], resp["sinal_motivo"] = None, "erro_emissor"
            self.send_json(resp)

        elif path == "/api/alerts/reject":
            alert_id = payload.get("alert_id")
            if not alert_id:
                self.send_json({"error": "alert_id required"}, 400)
                return
            alert, err = _update_alert(alert_id, {"status": "rejected", "resolved_at": _now_iso()})
            if err:
                self.send_json({"error": err}, 404)
                return
            self.send_json({"ok": True, "alert_id": alert_id})

        elif path == "/api/alerts/approve-all":
            alerts_data = get_alerts(include_all=False)
            count = 0
            for a in alerts_data["alerts"]:
                aid = a.get("alert_id")
                if aid:
                    _update_alert(aid, {"status": "approved", "resolved_at": _now_iso()})
                    count += 1
            self.send_json({"ok": True, "approved_count": count})

        elif path == "/api/alerts/dismiss-all":
            alerts_data = get_alerts(include_all=False)
            count = 0
            for a in alerts_data["alerts"]:
                aid = a.get("alert_id")
                if aid:
                    _update_alert(aid, {"status": "rejected", "resolved_at": _now_iso()})
                    count += 1
            self.send_json({"ok": True, "dismissed_count": count})

        elif path == "/api/command":
            # Execute a didio command suggestion
            action = payload.get("action")
            self.send_json({"ok": True, "action": action, "note": "queued for review"})

        # ==================== APPROVALS ADVANCE (F106) ====================
        elif path == "/api/approvals/advance":
            chain_id = payload.get("chain_id")
            decision = payload.get("decision")  # "approve" or "reject"
            approver = payload.get("approver", "operator")

            if not chain_id or not decision:
                self.send_json({"error": "chain_id and decision required"}, 400)
                return

            approvals_dir = PROJECT_ROOT / "logs" / "approvals"
            chain_file = approvals_dir / f"{chain_id}.json"
            if not chain_file.is_file():
                self.send_json({"error": f"chain {chain_id} not found"}, 404)
                return

            try:
                with open(chain_file, "r", encoding="utf-8") as f:
                    chain = json.load(f)
            except (json.JSONDecodeError, OSError) as e:
                self.send_json({"error": str(e)}, 500)
                return

            # Find current pending step
            steps = chain.get("steps", [])
            current = None
            for step in steps:
                if step.get("status") == "pending":
                    current = step
                    break

            if not current:
                self.send_json({"error": "no pending step"}, 400)
                return

            current["status"] = "approved" if decision == "approve" else "rejected"
            current["approver"] = approver
            current["decided_at"] = _now_iso()

            if decision == "reject":
                chain["status"] = "rejected"
            elif all(s.get("status") == "approved" for s in steps):
                chain["status"] = "completed"
            else:
                # Advance next step to pending
                for step in steps:
                    if step.get("status") == "waiting":
                        step["status"] = "pending"
                        break

            try:
                with open(chain_file, "w", encoding="utf-8") as f:
                    json.dump(chain, f, indent=2)
            except OSError as e:
                self.send_json({"error": str(e)}, 500)
                return

            self.send_json({"ok": True, "chain": chain})

        elif path.startswith("/api/scheduler/approve"):
            # POST /api/scheduler/approve/<FXX> or /api/scheduler/approve-all
            parts = path.split("/")
            signals_dir = PROJECT_ROOT / "logs" / "agents" / "signals"
            sched_path = PROJECT_ROOT / "logs" / "agents" / "scheduler-state.json"

            if len(parts) == 5 and parts[4] not in ("", "all"):
                # /api/scheduler/approve/<FXX>
                item_id = parts[4]
                if sched_path.is_file():
                    try:
                        fl = _get_filelock()
                        now = _now_iso()
                        def approve_item(data):
                            for item in data.get("queue", []):
                                if item.get("item_id") == item_id:
                                    if item.get("state") in ("pending-approval", "plan-ready"):
                                        item["state"] = "approved"
                                        item["approved_at"] = now
                                        item["updated_at"] = now
                                    break
                            pa = data.get("pending_approvals", [])
                            data["pending_approvals"] = [p for p in pa if p != item_id]
                        fl.locked_json_update(str(sched_path), approve_item)
                        self.send_json({"ok": True, "item_id": item_id})
                    except (json.JSONDecodeError, OSError) as e:
                        self.send_json({"error": str(e)}, 500)
                else:
                    self.send_json({"error": "scheduler not initialized"}, 404)
            else:
                # /api/scheduler/approve-all or /api/scheduler/approve (body has no item_id)
                if sched_path.is_file():
                    try:
                        fl = _get_filelock()
                        now = _now_iso()
                        count_holder = [0]
                        def approve_all(data):
                            for item in data.get("queue", []):
                                if item.get("state") in ("pending-approval", "plan-ready"):
                                    item["state"] = "approved"
                                    item["approved_at"] = now
                                    item["updated_at"] = now
                                    count_holder[0] += 1
                            data["pending_approvals"] = []
                        fl.locked_json_update(str(sched_path), approve_all)
                        self.send_json({"ok": True, "approved_count": count_holder[0]})
                    except (json.JSONDecodeError, OSError) as e:
                        self.send_json({"error": str(e)}, 500)
                else:
                    self.send_json({"error": "scheduler not initialized"}, 404)

        elif path == "/api/scheduler/pause":
            signals_dir = PROJECT_ROOT / "logs" / "agents" / "signals"
            signals_dir.mkdir(parents=True, exist_ok=True)
            (signals_dir / "scheduler.pause").touch()
            self.send_json({"ok": True, "signal": "scheduler.pause"})

        elif path == "/api/scheduler/resume":
            signals_dir = PROJECT_ROOT / "logs" / "agents" / "signals"
            signals_dir.mkdir(parents=True, exist_ok=True)
            (signals_dir / "scheduler.resume").touch()
            # Remove pause signal if present
            pause_file = signals_dir / "scheduler.pause"
            if pause_file.is_file():
                pause_file.unlink()
            self.send_json({"ok": True, "signal": "scheduler.resume"})

        else:
            self.send_json({"error": f"unknown POST route: {path}"}, 404)

    def do_OPTIONS(self):
        """Handle CORS preflight."""
        self.send_response(204)
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Access-Control-Allow-Methods", "GET, POST, OPTIONS")
        self.send_header("Access-Control-Allow-Headers", "Content-Type")
        self.end_headers()


def main():
    global SERVER_START_TIME, ENABLED_VIEWS
    import time as _time

    parser = argparse.ArgumentParser(description="didio dashboard server")
    parser.add_argument("--port", type=int, default=8844,
                        help="Port to listen on (default: 8844)")
    parser.add_argument("--open", action="store_true", default=True,
                        help="Open browser automatically (default)")
    parser.add_argument("--no-open", action="store_true",
                        help="Do not open browser")
    parser.add_argument("--views", default="",
                        help="Comma-separated list of views to enable (default: all)")
    args = parser.parse_args()

    if args.no_open:
        args.open = False

    # Parse --views filter
    if args.views.strip():
        ENABLED_VIEWS = set(v.strip() for v in args.views.split(",") if v.strip())
    else:
        ENABLED_VIEWS = None

    SERVER_START_TIME = _time.time()
    port = args.port
    server = HTTPServer(("", port), BoardHandler)

    # Graceful shutdown
    def shutdown_handler(signum, frame):
        print(f"\n[dashboard] Shutting down...", file=sys.stderr)
        threading.Thread(target=server.shutdown).start()

    signal.signal(signal.SIGINT, shutdown_handler)
    signal.signal(signal.SIGTERM, shutdown_handler)

    # Startup health check and banner
    cards_dir = PROJECT_ROOT / "logs" / "warroom" / "cards"
    agents_dir = PROJECT_ROOT / "logs" / "agents"
    traces_dir = PROJECT_ROOT / "logs" / "telemetry" / "traces"
    approvals_dir = PROJECT_ROOT / "logs" / "approvals"
    has_board = cards_dir.is_dir() and any(cards_dir.glob("*.json"))
    has_pipeline = agents_dir.is_dir() and any(agents_dir.glob("pipeline-*.state.json"))
    has_telemetry = traces_dir.is_dir() and any(traces_dir.glob("*.jsonl"))
    has_cost = agents_dir.is_dir() and any(agents_dir.glob("mike-report-*.json"))
    has_approvals = approvals_dir.is_dir() and any(approvals_dir.glob("AC-*.json"))

    print(f"[dashboard] Serving on http://localhost:{port}", file=sys.stderr)
    print(f"[dashboard] Project root: {PROJECT_ROOT}", file=sys.stderr)
    print(f"[dashboard] Views: Board={'data' if has_board else 'empty'}"
          f" | Pipeline={'data' if has_pipeline else 'empty'}"
          f" | Telemetry={'data' if has_telemetry else 'empty'}"
          f" | Health=ready | Squad=ready"
          f" | Cost={'data' if has_cost else 'empty'}"
          f" | Approvals={'data' if has_approvals else 'empty'}", file=sys.stderr)
    if ENABLED_VIEWS is not None:
        print(f"[dashboard] Filtered views: {', '.join(sorted(ENABLED_VIEWS))}", file=sys.stderr)

    if args.open:
        threading.Timer(0.5, lambda: webbrowser.open(f"http://localhost:{port}")).start()

    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()
        print("[dashboard] Server stopped.", file=sys.stderr)


if __name__ == "__main__":
    main()
