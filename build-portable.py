#!/usr/bin/env python3
"""Build portable standby-cua archives (no install, config in folder).

Outputs dist/standby-cua-portable-windows.zip,
dist/standby-cua-portable-linux.tar.gz,
dist/standby-cua-portable-macos.tar.gz
"""
import io, tarfile, zipfile
from pathlib import Path

ROOT = Path(__file__).parent
VERSION = (ROOT / "VERSION").read_text().strip()
DIST = ROOT / "dist"; DIST.mkdir(exist_ok=True)
TOP = f"standby-cua-{VERSION}-portable"

WIN_FILES = ["cua-server.ps1","dangerous-patterns.json","native-win.ps1","gui-cua.ps1","overlay-cua.ps1","tray-cua.ps1",
 "approve-popup-cua.ps1","approve-admin-popup.ps1","approve-dangerous-popup.ps1",
 "setup-tunnel.ps1","run-cua.bat","open-gui.bat","stop-cua.bat","open-log.bat",
 "setup-tunnel.bat","launch-hidden.vbs","LICENSE","VERSION","docs/TUNNEL-TUTORIAL.md",
 "docs/AGENT-PROMPTS.md","assets/logo.ico","assets/logo.png","assets/logo.svg"]
POSIX_FILES = ["cua-server.py","bridge.py","LICENSE","VERSION",
 "docs/TUNNEL-TUTORIAL.md","docs/AGENT-PROMPTS.md","assets/logo.png","assets/logo.svg"]

WIN_README = f"""standby-cua {VERSION} portable (Windows) - no install needed
1. Unzip anywhere (USB stick works). Keep the folder writable.
2. Double-click start-portable.vbs - GUI + server start hidden (no\n   console window), locked by default.
3. In the GUI: Add agent (6-digit pairing code), set up tunnel if needed.
All config/state (agents.json, settings.json, audit log) stays in this
folder. Nothing is installed, no admin rights, no autostart.
Delete the folder to remove everything. Beta, unsigned.
"""
POSIX_README = f"""standby-cua {VERSION} portable - no install needed
1. Extract anywhere. Keep the folder writable. Needs Python 3.
2. ./run-portable.sh          start server (locked by default)
   ./run-portable.sh pair-code  print 6-digit pairing code
All config/state stays in ./data inside this folder (portable.txt marker).
Nothing is installed, no sudo, no autostart. Delete folder to remove.
"""
WIN_START = """@echo off
rem standby-cua portable: GUI + server hidden, no install, no console.
start "" /b wscript.exe "%~dp0launch-hidden.vbs" portable
exit /b 0
"""
WIN_START_VBS = """' standby-cua portable: double-click me - GUI + server, no console window.
Dim shell, fso, base
Set shell = CreateObject("WScript.Shell")
Set fso = CreateObject("Scripting.FileSystemObject")
base = fso.GetParentFolderName(WScript.ScriptFullName)
shell.Run "wscript.exe " & Chr(34) & base & "\\launch-hidden.vbs" & Chr(34) & " portable", 0, False
"""
POSIX_RUN = """#!/bin/sh
# standby-cua portable: config/state in ./data, no install, no sudo.
DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
export CUA_HOME="$DIR/data"
exec python3 "$DIR/cua-server.py" "$@"
"""

def add_zip(z, arc, data):
    z.writestr(f"{TOP}/{arc}", data)

win = DIST / "standby-cua-portable-windows.zip"
with zipfile.ZipFile(win, "w", zipfile.ZIP_DEFLATED) as z:
    for f in WIN_FILES:
        p = ROOT / f
        if p.exists(): z.write(p, f"{TOP}/{f}")
    add_zip(z, "start-portable.bat", WIN_START)
    add_zip(z, "start-portable.vbs", WIN_START_VBS)
    add_zip(z, "README-PORTABLE.txt", WIN_README)
    add_zip(z, "portable.txt", "portable: config stays in this folder\n")
print(win, win.stat().st_size)

for name in ("linux", "macos"):
    out = DIST / f"standby-cua-portable-{name}.tar.gz"
    with tarfile.open(out, "w:gz") as t:
        for f in POSIX_FILES:
            p = ROOT / f
            if p.exists(): t.add(p, f"{TOP}/{f}")
        for arc, data, mode in [("run-portable.sh", POSIX_RUN, 0o755),
                ("README-PORTABLE.txt", POSIX_README, 0o644),
                ("portable.txt", "portable: config in ./data\n", 0o644)]:
            info = tarfile.TarInfo(f"{TOP}/{arc}")
            b = data.encode(); info.size = len(b); info.mode = mode
            t.addfile(info, io.BytesIO(b))
    print(out, out.stat().st_size)
