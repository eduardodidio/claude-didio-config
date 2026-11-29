#!/usr/bin/env python3
"""Mock Jira REST API server for F56 E2E tests.

Simulates Jira REST API v2 endpoints:
  - POST /rest/api/2/issue          (create issue)
  - GET  /rest/api/2/issue/{key}    (get issue)
  - PUT  /rest/api/2/issue/{key}    (update issue)
  - GET  /rest/api/2/search          (JQL search)
  - POST /rest/api/2/issue/{key}/transitions  (transition issue)

Stores issues in memory. No persistence.

Usage:
    python3 tests/F56-mock-jira-server.py [--port PORT]
"""

import argparse
import json
import sys
import threading
from http.server import HTTPServer, BaseHTTPRequestHandler
from urllib.parse import urlparse, parse_qs


class MockJiraStore:
    """In-memory issue store."""

    def __init__(self, project_key="TEST"):
        self.project_key = project_key
        self.issues = {}
        self.next_num = 1
        self.lock = threading.Lock()

    def create_issue(self, fields):
        with self.lock:
            key = f"{self.project_key}-{self.next_num}"
            self.next_num += 1
            issue = {
                "id": str(10000 + self.next_num),
                "key": key,
                "self": f"/rest/api/2/issue/{key}",
                "fields": {
                    "summary": fields.get("summary", ""),
                    "description": fields.get("description", ""),
                    "issuetype": fields.get("issuetype", {"name": "Task"}),
                    "project": fields.get("project", {"key": self.project_key}),
                    "status": {"name": "To Do", "id": "1"},
                    "labels": fields.get("labels", []),
                },
            }
            self.issues[key] = issue
            return {"id": issue["id"], "key": key, "self": issue["self"]}

    def get_issue(self, key):
        return self.issues.get(key)

    def update_issue(self, key, fields):
        issue = self.issues.get(key)
        if not issue:
            return None
        for k, v in fields.items():
            issue["fields"][k] = v
        return issue

    def search(self, jql, max_results=50):
        # Simple search: return all issues (mock ignores JQL complexity)
        issues = list(self.issues.values())[:max_results]
        return {
            "startAt": 0,
            "maxResults": max_results,
            "total": len(issues),
            "issues": issues,
        }

    def transition(self, key, transition_id):
        issue = self.issues.get(key)
        if not issue:
            return None
        # Map transition IDs to status names
        status_map = {
            "11": {"name": "In Analysis", "id": "11"},
            "21": {"name": "Ready", "id": "21"},
            "31": {"name": "Done", "id": "31"},
            "41": {"name": "Backlog", "id": "41"},
        }
        new_status = status_map.get(transition_id, {"name": "To Do", "id": "1"})
        issue["fields"]["status"] = new_status
        return issue


store = MockJiraStore()


class MockJiraHandler(BaseHTTPRequestHandler):
    """HTTP handler for mock Jira API."""

    def log_message(self, format, *args):
        print(f"[mock-jira] {args[0]}", file=sys.stderr)

    def send_json(self, data, status=200):
        body = json.dumps(data, ensure_ascii=False, indent=2).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def _read_body(self):
        length = int(self.headers.get("Content-Length", 0))
        raw = self.rfile.read(length) if length else b""
        try:
            return json.loads(raw) if raw else {}
        except json.JSONDecodeError:
            return {}

    def do_GET(self):
        parsed = urlparse(self.path)
        path = parsed.path.rstrip("/")

        # GET /rest/api/2/issue/{key}
        if path.startswith("/rest/api/2/issue/"):
            key = path.split("/")[-1]
            issue = store.get_issue(key)
            if issue:
                self.send_json(issue)
            else:
                self.send_json({"errorMessages": [f"Issue {key} not found"]}, 404)

        # GET /rest/api/2/search?jql=...
        elif path == "/rest/api/2/search":
            qs = parse_qs(parsed.query)
            jql = qs.get("jql", [""])[0]
            max_results = int(qs.get("maxResults", ["50"])[0])
            result = store.search(jql, max_results)
            self.send_json(result)

        else:
            self.send_json({"errorMessages": ["Not found"]}, 404)

    def do_POST(self):
        parsed = urlparse(self.path)
        path = parsed.path.rstrip("/")
        payload = self._read_body()

        # POST /rest/api/2/issue (create)
        if path == "/rest/api/2/issue":
            fields = payload.get("fields", {})
            result = store.create_issue(fields)
            self.send_json(result, 201)

        # POST /rest/api/2/issue/{key}/transitions
        elif "/transitions" in path:
            key = path.split("/")[-2]
            transition = payload.get("transition", {})
            tid = transition.get("id", "")
            issue = store.transition(key, tid)
            if issue:
                self.send_json({}, 204)
            else:
                self.send_json({"errorMessages": ["Issue not found"]}, 404)

        else:
            self.send_json({"errorMessages": ["Not found"]}, 404)

    def do_PUT(self):
        parsed = urlparse(self.path)
        path = parsed.path.rstrip("/")
        payload = self._read_body()

        # PUT /rest/api/2/issue/{key}
        if path.startswith("/rest/api/2/issue/"):
            key = path.split("/")[-1]
            fields = payload.get("fields", {})
            issue = store.update_issue(key, fields)
            if issue:
                self.send_json({}, 204)
            else:
                self.send_json({"errorMessages": ["Issue not found"]}, 404)

        else:
            self.send_json({"errorMessages": ["Not found"]}, 404)


def main():
    parser = argparse.ArgumentParser(description="Mock Jira REST API server")
    parser.add_argument("--port", type=int, default=18080, help="Port (default: 18080)")
    args = parser.parse_args()

    server = HTTPServer(("127.0.0.1", args.port), MockJiraHandler)
    print(f"[mock-jira] Listening on http://127.0.0.1:{args.port}", file=sys.stderr)

    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()


if __name__ == "__main__":
    main()
