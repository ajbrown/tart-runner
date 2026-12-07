#!/usr/bin/env python3
"""Minimal stdio MCP server exposing the tart-runner CLI. Stdlib only (works on macOS /usr/bin/python3)."""
import json
import os
import subprocess
import sys

CLI = os.environ.get("TART_RUNNER_CLI", os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "bin", "tart-runner"))

ORG = {"type": "string", "description": "Org (or repo target) name, e.g. 'my-org'. Omit for all configured orgs."}

TOOLS = [
    {"name": "runner_status", "description": "State of the laptop GitHub Actions runners per org: stopped, starting, idle, busy, or draining, with runner count and busy_count. Each VM includes its CPU, memory and disk, and when busy its job: name, status, repo, workflow, ref, and a url to the job's live log on GitHub. A trouble list names runners that keep failing to start, with the reason (such as low disk) and since when.",
     "inputSchema": {"type": "object", "properties": {"org": ORG}}},
    {"name": "runner_start", "description": "Start the laptop runner for an org (or all) so it begins taking GitHub Actions jobs.",
     "inputSchema": {"type": "object", "properties": {"org": ORG}}},
    {"name": "runner_stop", "description": "Stop the laptop runner for an org (or all). By default a running job finishes first; now=true kills it (that job fails).",
     "inputSchema": {"type": "object", "properties": {"org": ORG, "now": {"type": "boolean", "default": False}}}},
    {"name": "runner_scale", "description": "Set how many concurrent runners (VMs, one job each) an org keeps up. A running org applies it within seconds: extra runners start, surplus ones stop after their current job.",
     "inputSchema": {"type": "object", "required": ["org", "count"],
                     "properties": {"org": {"type": "string", "description": "Org (or repo target) name, e.g. 'my-org'."},
                                    "count": {"type": "integer", "minimum": 1, "maximum": 99}}}},
    {"name": "runner_resources", "description": "What the runner VMs cost this Mac right now: VM count, CPU (100 = one core), memory, and disk (base VM, per-job growth, image cache), plus the host's cores and RAM.",
     "inputSchema": {"type": "object", "properties": {}}},
    {"name": "runner_stats", "description": "Jobs run on this Mac for today, this week (from Monday), this month and all time: jobs, passed, failed, other, run time in seconds, and value (what the same minutes would cost on GitHub-hosted Linux runners), plus an all-time breakdown by org.",
     "inputSchema": {"type": "object", "properties": {}}},
    {"name": "runner_logs", "description": "Recent lines of the runner controller log.",
     "inputSchema": {"type": "object", "properties": {"lines": {"type": "integer", "default": 50, "minimum": 1, "maximum": 1000}}}},
]


def run_cli(*args):
    p = subprocess.run([CLI, *args], capture_output=True, text=True, timeout=120)
    return (p.stdout + p.stderr).strip() or "(no output)", p.returncode != 0


def call_tool(name, args):
    org = str(args.get("org") or "").strip()
    # a leading "-" would reach the CLI as a flag: org="--now" means "stop every org now"
    if org and (org.startswith("-") or not org.replace("-", "").replace("_", "").replace(".", "").replace(":", "").replace("/", "").isalnum()):
        return f"invalid org name: {org!r}", True
    target = [org] if org else []
    if name == "runner_status":
        return run_cli("status", *target, "--json")
    if name == "runner_start":
        return run_cli("start", *target)
    if name == "runner_stop":
        return run_cli("stop", *target, *(["--now"] if args.get("now") else []))
    if name == "runner_stats":
        return run_cli("stats", "--json")
    if name == "runner_resources":
        return run_cli("resources")
    if name == "runner_scale":
        count = args.get("count")
        if not org or not isinstance(count, int) or isinstance(count, bool) or not 1 <= count <= 99:
            return "runner_scale needs org and an integer count from 1 to 99", True
        return run_cli("scale", org, str(count))
    if name == "runner_logs":
        lines = int(args.get("lines", 50))
        return run_cli("logs", str(max(1, min(lines, 1000))))
    raise KeyError(name)


def handle(msg):
    method, mid = msg.get("method"), msg.get("id")
    if method == "initialize":
        version = msg.get("params", {}).get("protocolVersion", "2025-06-18")
        result = {"protocolVersion": version, "capabilities": {"tools": {}},
                  "serverInfo": {"name": "tart-runner", "version": "0.1.0"}}
    elif method == "tools/list":
        result = {"tools": TOOLS}
    elif method == "tools/call":
        p = msg.get("params", {})
        try:
            text, is_error = call_tool(p.get("name"), p.get("arguments") or {})
        except KeyError:
            return {"jsonrpc": "2.0", "id": mid, "error": {"code": -32602, "message": f"unknown tool {p.get('name')}"}}
        except Exception as e:  # CLI missing, timeout, etc.
            text, is_error = f"{type(e).__name__}: {e}", True
        result = {"content": [{"type": "text", "text": text}], "isError": is_error}
    elif method == "ping":
        result = {}
    elif mid is None:
        return None  # notification (e.g. notifications/initialized)
    else:
        return {"jsonrpc": "2.0", "id": mid, "error": {"code": -32601, "message": f"method not found: {method}"}}
    return {"jsonrpc": "2.0", "id": mid, "result": result}


def main():
    for line in sys.stdin:
        if not line.strip():
            continue
        try:
            reply = handle(json.loads(line))
        except json.JSONDecodeError:
            reply = {"jsonrpc": "2.0", "id": None, "error": {"code": -32700, "message": "parse error"}}
        if reply is not None:
            sys.stdout.write(json.dumps(reply) + "\n")
            sys.stdout.flush()


if __name__ == "__main__":
    main()
