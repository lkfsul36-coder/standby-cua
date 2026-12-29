#!/usr/bin/env python3
"""standby-cua stdio bridge (Python 3 standard library only).

For MCP clients/registries that speak stdio (Glama Docker scoring,
MCP Registry / Smithery .mcpb bundles, local clients). It lists the
real 40 standby-cua tools and forwards tools/call to the owner's
local standby-cua HTTP server. It never controls a desktop itself:
if that server is not running / not paired, calls return a clear
locked/unsupported error instead of pretending to work.

Env:
  STANDBY_CUA_URL    default http://127.0.0.1:18766/mcp
  STANDBY_CUA_TOKEN  per-agent token from pairing (X-CUA-Token)
"""
import importlib.util
import json
import os
import sys
import urllib.error
import urllib.request
from pathlib import Path

VERSION = "0.2.12"
URL = os.environ.get("STANDBY_CUA_URL", "http://127.0.0.1:18766/mcp")
TOKEN = os.environ.get("STANDBY_CUA_TOKEN", "")


def tool_defs():
    """Real tool schemas from cua-server.py next to this file (or repo root)."""
    here = Path(__file__).resolve().parent
    for cand in (here / "cua-server.py", here.parent / "cua-server.py",
                 here / "server" / "cua-server.py"):
        if cand.exists():
            spec = importlib.util.spec_from_file_location("cua_server", cand)
            mod = importlib.util.module_from_spec(spec)
            spec.loader.exec_module(mod)
            return mod.tool_defs()
    return []


TOOLS = tool_defs()


def forward(payload):
    req = urllib.request.Request(
        URL, data=json.dumps(payload).encode(),
        headers={"Content-Type": "application/json",
                 **({"X-CUA-Token": TOKEN} if TOKEN else {})})
    with urllib.request.urlopen(req, timeout=120) as r:
        return json.loads(r.read() or b"{}")


def call_tool(name, args):
    if name not in {t["name"] for t in TOOLS}:
        return {"content": [{"type": "text",
                             "text": f"unknown tool: {name}"}],
                "isError": True}
    try:
        resp = forward({"jsonrpc": "2.0", "id": 1, "method": "tools/call",
                        "params": {"name": name, "arguments": args or {}}})
    except Exception as e:
        return {"content": [{"type": "text", "text": (
            "LOCKED/UNAVAILABLE: standby-cua local server is not reachable "
            f"at {URL} ({e}). Install and start standby-cua on the owner's "
            "machine, pair this agent (6-digit code -> per-agent token in "
            "STANDBY_CUA_TOKEN), and get the owner's on-screen approval. "
            "This bridge alone cannot see or control any desktop.")}],
            "isError": True}
    if "error" in resp:
        return {"content": [{"type": "text",
                             "text": str(resp["error"].get("message", resp["error"]))}],
                "isError": True}
    return resp.get("result", {})


def handle(msg):
    method, mid = msg.get("method", ""), msg.get("id")
    if method.startswith("notifications/"):
        return None
    if method == "initialize":
        result = {"protocolVersion": "2025-03-26",
                  "capabilities": {"tools": {}},
                  "serverInfo": {"name": "standby-cua", "version": VERSION},
                  "instructions": ("Approval-gated standby computer-use for "
                                   "Windows, Linux and macOS. Locked by "
                                   "default: call session_status first, "
                                   "then session_request and wait for the "
                                   "owner to approve Guide (AI points, "
                                   "owner clicks) or Control (full input, "
                                   "shell and files). This stdio bridge "
                                   "only forwards to the owner's local "
                                   "standby-cua server; it cannot see or "
                                   "control a desktop by itself. Revoke "
                                   "with session_revoke when done.")}
    elif method == "ping":
        result = {}
    elif method == "tools/list":
        result = {"tools": TOOLS}
    elif method == "tools/call":
        p = msg.get("params") or {}
        result = call_tool(p.get("name", ""), p.get("arguments"))
    else:
        return {"jsonrpc": "2.0", "id": mid,
                "error": {"code": -32601, "message": f"unknown method: {method}"}}
    return {"jsonrpc": "2.0", "id": mid, "result": result}


def main():
    for line in sys.stdin:
        line = line.strip()
        if not line:
            continue
        try:
            out = handle(json.loads(line))
        except Exception as e:
            out = {"jsonrpc": "2.0", "id": None,
                   "error": {"code": -32700, "message": str(e)}}
        if out is not None:
            sys.stdout.write(json.dumps(out) + "\n")
            sys.stdout.flush()
    return 0


if __name__ == "__main__":
    sys.exit(main())
