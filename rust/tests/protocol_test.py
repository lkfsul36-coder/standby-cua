#!/usr/bin/env python3
"""Parity protocol test for the Rust server (pair/locked/guide/control/revoke)."""
import json, os, subprocess, sys, tempfile, time, urllib.request, urllib.error
BIN = sys.argv[1] if len(sys.argv) > 1 else "target/debug/standby-cua"
env = {**os.environ, "CUA_HOME": tempfile.mkdtemp(), "CUA_PORT": "18799", "CUA_GUIDE_HEADLESS": "1"}
srv = subprocess.Popen([BIN, "serve"], env=env, stderr=subprocess.DEVNULL)
def post(path, body, token=None):
    r = urllib.request.Request("http://127.0.0.1:18799" + path, data=json.dumps(body).encode(),
        headers={"Content-Type": "application/json", **({"X-CUA-Token": token} if token else {})})
    try:
        with urllib.request.urlopen(r) as x: return json.load(x)
    except urllib.error.HTTPError as e: return json.load(e)
try:
    time.sleep(1)
    code = subprocess.check_output([BIN, "pair-code"], env=env, text=True).strip()
    if code != "000000":
        assert post("/pair", {"code": "000000", "agent_name": "Muse"})["ok"] is False
    p = post("/pair", {"code": code, "agent_name": "Muse"})
    assert p["agent"] == "Muse" and p["approved"] is False, p
    tok = p["token"]
    def call(name, args=None):
        r = post("/mcp", {"jsonrpc": "2.0", "id": 1, "method": "tools/call",
                          "params": {"name": name, "arguments": args or {}}}, tok)
        return r["result"]["content"][0]["text"]
    assert call("shell_run", {"command": "echo hi"}).startswith("LOCKED")
    assert json.loads(call("session_approve_chat", {"mode": "guide", "duration_minutes": 120}))["mode"] == "guide"
    assert call("shell_run", {"command": "echo hi"}).startswith("GUIDE MODE")
    assert json.loads(call("guide_show", {"title": "t", "steps": [
        {"x": 1, "y": 2, "w": 3, "h": 4, "label": "click", "action": "click"}]}))["ok"]
    assert json.loads(call("guide_next"))["status"] == "done"
    assert json.loads(call("session_approve_chat", {"mode": "control", "duration_minutes": 120}))["approved"]
    assert "hello-rust" in call("shell_run", {"command": "echo hello-rust"})
    assert "elevation blocked" in call("shell_run", {"command": "sudo ls"})
    assert json.loads(call("file_write", {"path": "/tmp/cua-rust-test.txt", "content": "ok"}))["ok"]
    assert json.loads(call("file_read", {"path": "/tmp/cua-rust-test.txt"}))["content"] == "ok"
    tools = post("/mcp", {"jsonrpc": "2.0", "id": 1, "method": "tools/list"}, tok)["result"]["tools"]
    assert len(tools) == 40, len(tools)
    assert json.loads(call("session_revoke"))["approved"] is False
    assert call("shell_run", {"command": "echo x"}).startswith("LOCKED")
    print("RUST PROTOCOL TEST PASS")
finally:
    srv.terminate()
