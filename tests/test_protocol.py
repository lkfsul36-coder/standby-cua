#!/usr/bin/env python3
"""Protocol test for cua-server.py (Linux/macOS): pairing, locked gate,
chat approval, shell + file tools. Run: python3 tests/test_protocol.py"""
import json, os, subprocess, sys, tempfile, time, urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PORT = 18799
BASE = f"http://127.0.0.1:{PORT}"

def post(path, obj, token=None):
    req = urllib.request.Request(BASE + path, data=json.dumps(obj).encode(),
                                 headers={"Content-Type": "application/json",
                                          **({"X-CUA-Token": token} if token else {})})
    try:
        with urllib.request.urlopen(req, timeout=10) as r:
            return r.status, json.loads(r.read() or b"{}")
    except urllib.error.HTTPError as e:
        return e.code, json.loads(e.read() or b"{}")

def call(token, name, args=None):
    _, out = post("/mcp", {"jsonrpc": "2.0", "id": 1, "method": "tools/call",
                           "params": {"name": name, "arguments": args or {}}}, token)
    if "error" in out:
        return None, out["error"]["message"]
    return json.loads(out["result"]["content"][0]["text"]), None

def main():
    home = tempfile.mkdtemp(prefix="standby-cua-test-")
    env = {**os.environ, "CUA_HOME": home, "CUA_PORT": str(PORT)}
    code = subprocess.run([sys.executable, str(ROOT / "cua-server.py"), "pair-code"],
                          env=env, capture_output=True, text=True, check=True).stdout.strip()
    assert len(code) == 6 and code.isdigit(), code
    srv = subprocess.Popen([sys.executable, str(ROOT / "cua-server.py")], env=env,
                           stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    try:
        for _ in range(50):
            try:
                with urllib.request.urlopen(BASE + "/health", timeout=2) as r:
                    health = json.loads(r.read())
                break
            except Exception:
                time.sleep(0.2)
        assert health["ok"] and health["approved"] is False, health
        status, _ = post("/pair", {"code": "000000" if code != "000000" else "111111",
                                   "agent_name": "TestAgent"})
        assert status == 401, status
        status, paired = post("/pair", {"code": code, "agent_name": "TestAgent"})
        assert status == 200 and paired["token"], paired
        token = paired["token"]
        # one-time: same code again must fail
        status, _ = post("/pair", {"code": code, "agent_name": "Again"})
        assert status == 401, status
        # locked: shell refused before approval
        _, err = call(token, "shell_run", {"command": "echo hi"})
        assert err and "LOCKED" in err, err
        status, tools = post("/mcp", {"jsonrpc": "2.0", "id": 2,
                                      "method": "tools/list"}, token)
        names = [t["name"] for t in tools["result"]["tools"]]
        assert "shell_run" in names and "screenshot" in names, names
        out, err = call(token, "session_approve_chat", {"duration_minutes": 30})
        assert out["approved"] is True, (out, err)
        out, err = call(token, "shell_run", {"command": "echo standby-ok"})
        assert out["exit"] == 0 and "standby-ok" in out["stdout"], (out, err)
        _, err = call(token, "shell_run", {"command": "sudo id"})
        assert err and "elevation blocked" in err, err
        target = str(Path(home) / "note.txt")
        out, err = call(token, "file_write", {"path": target, "content": "hello"})
        assert out["ok"], (out, err)
        out, err = call(token, "file_read", {"path": target})
        assert out["content"] == "hello", (out, err)
        out, err = call(token, "session_revoke")
        assert out["approved"] is False, (out, err)
        _, err = call(token, "shell_run", {"command": "echo hi"})
        assert err and "LOCKED" in err, err
        print("PASS: pairing, locked gate, approval, shell, files, revoke")
    finally:
        srv.terminate()
        srv.wait(timeout=5)

if __name__ == "__main__":
    main()
