#!/usr/bin/env python3
"""Build dist/standby-cua.mcpb (MCP Registry / Smithery bundle).

Bundle = manifest.json (tools with inputSchema, from cua-server.py)
+ server/bridge.py + server/cua-server.py + icon.png.
Prints the sha256 to put in server.json fileSha256 after uploading
the exact bundle to a GitHub release.
"""
import hashlib
import importlib.util
import json
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent
VERSION = (ROOT / "VERSION").read_text().strip()

spec = importlib.util.spec_from_file_location("cua_server", ROOT / "cua-server.py")
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)

manifest = {
    "manifest_version": "0.3",
    "name": "standby-cua",
    "display_name": "standby-cua",
    "version": VERSION,
    "description": ("Approval-gated standby computer-use MCP for Windows, "
                    "Linux and macOS. Locked until the owner approves. Beta."),
    "author": {"name": "lkfsul36-coder"},
    "homepage": "https://github.com/lkfsul36-coder/standby-cua",
    "repository": {"type": "git",
                   "url": "https://github.com/lkfsul36-coder/standby-cua"},
    "license": "MIT",
    "icon": "icon.png",
    "server": {
        "type": "python",
        "entry_point": "server/bridge.py",
        "mcp_config": {
            "command": "python3",
            "args": ["${__dirname}/server/bridge.py"],
            "env": {
                "STANDBY_CUA_URL": "${user_config.server_url}",
                "STANDBY_CUA_TOKEN": "${user_config.agent_token}",
            },
        },
    },
    "user_config": {
        "server_url": {
            "type": "string", "title": "Local server URL",
            "description": "standby-cua HTTP endpoint on the owner's machine",
            "default": "http://127.0.0.1:18766/mcp", "required": False},
        "agent_token": {
            "type": "string", "title": "Agent token",
            "description": "Per-agent token from pairing (6-digit code)",
            "sensitive": True, "required": False},
    },
    "tools": [{"name": t["name"], "title": t.get("title"),
               "description": t["description"],
               "inputSchema": t["inputSchema"],
               "outputSchema": t.get("outputSchema"),
               "annotations": t.get("annotations")}
              for t in mod.tool_defs()],
    "compatibility": {"platforms": ["win32", "linux", "darwin"],
                      "runtimes": {"python": ">=3.9"}},
}

out = ROOT / "dist" / "standby-cua.mcpb"
out.parent.mkdir(exist_ok=True)
with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
    z.writestr("manifest.json", json.dumps(manifest, indent=2))
    z.write(ROOT / "bridge.py", "server/bridge.py")
    z.write(ROOT / "cua-server.py", "server/cua-server.py")
    if (ROOT / "assets" / "logo.png").exists():
        z.write(ROOT / "assets" / "logo.png", "icon.png")
print(out)
print("sha256:", hashlib.sha256(out.read_bytes()).hexdigest())
print("tools:", len(manifest["tools"]), "version:", VERSION)
