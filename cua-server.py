#!/usr/bin/env python3
"""standby-cua MCP server for Linux and macOS (Python 3 stdlib only).

Same wire protocol as the Windows PowerShell server: POST /pair exchanges a
6-digit one-time pairing code for a per-agent token (sent as X-CUA-Token),
POST /mcp is MCP-style JSON-RPC (initialize, ping, tools/list, tools/call),
GET /health reports state. DEFAULT LOCKED: tools refuse until the owner
approves (desktop dialog where available, or chat approval).

No sudo/admin needed to install or run: state lives in the user's home
(~/.local/share/standby-cua on Linux, ~/Library/Application Support/
standby-cua on macOS; override with CUA_HOME). Desktop tools use tools
already on the machine when present (screencapture/xdotool/scrot/...);
missing helpers produce a clear unsupported error, never a fake success.

Owner CLI:
  cua-server.py            run the server (127.0.0.1:18766)
  cua-server.py pair-code  print a 6-digit pairing code (10 min, one-time)
  cua-server.py agents     list paired agents
  cua-server.py revoke <name|id>
  cua-server.py approve <name|id> [30|120|480|forever]
"""
import base64, hashlib, json, os, platform, re, secrets, shutil, signal
import subprocess, sys, tempfile, threading, time
from datetime import datetime, timedelta, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

VERSION = "0.2.10"
IS_MAC = platform.system() == "Darwin"
PORT = int(os.environ.get("CUA_PORT", "18766"))
BIND = os.environ.get("CUA_BIND", "127.0.0.1")
LEGACY = os.environ.get("CUA_TOKEN")

def home():
    if os.environ.get("CUA_HOME"):
        return Path(os.environ["CUA_HOME"])
    # Portable build: portable.txt beside this script -> state in ./data
    _here = Path(__file__).resolve().parent
    if os.environ.get("CUA_PORTABLE") or (_here / "portable.txt").exists():
        return _here / "data"
    if False:
        return Path(os.environ["CUA_HOME"])
    if IS_MAC:
        return Path.home() / "Library" / "Application Support" / "standby-cua"
    return Path(os.environ.get("XDG_DATA_HOME", Path.home() / ".local" / "share")) / "standby-cua"

HOME = home()
LOCK = threading.RLock()

def now():
    return datetime.now(timezone.utc)

def iso(dt):
    return dt.astimezone(timezone.utc).isoformat()

def parse_iso(s):
    try:
        return datetime.fromisoformat(str(s).replace("Z", "+00:00"))
    except Exception:
        return None

def sha(text):
    return hashlib.sha256(text.encode()).hexdigest()

def read_json(name, default):
    try:
        return json.loads((HOME / name).read_text())
    except Exception:
        return default

def write_json(name, obj):
    HOME.mkdir(parents=True, exist_ok=True)
    p = HOME / name
    tmp = p.with_suffix(p.suffix + ".tmp")
    tmp.write_text(json.dumps(obj, indent=1))
    tmp.replace(p)

def agents():
    a = read_json("agents.json", [])
    return a if isinstance(a, list) else []

def save_agents(a):
    write_json("agents.json", a)

def settings():
    d = {"clipboardMode": "controller", "auditDays": 30,
         "dangerousPatterns": [r"rm\s+-[a-z]*r[a-z]*f?\s+(/|~|\$HOME)(\s|$)",
             r"\bmkfs\b", r"\bdd\s+.*of=/dev/", r"\bshutdown\b", r"\breboot\b",
             r"\bpoweroff\b", r"chmod\s+-R\s+777\s+/", r">\s*/dev/sd",
             r"\bdiskutil\s+(erase|partition)", r"\bcsrutil\b"]}
    s = read_json("settings.json", {})
    if isinstance(s, dict):
        d.update({k: v for k, v in s.items() if v is not None})
    return d

def audit(tool, note="", agent=None):
    try:
        HOME.mkdir(parents=True, exist_ok=True)
        f = HOME / "cua-audit.log"
        if f.exists() and f.stat().st_size > 5 * 1024 * 1024:
            f.replace(HOME / "cua-audit.log.1")
        who = f"agent={agent['name']} " if agent else ""
        with f.open("a") as fh:
            fh.write(f"{iso(now())} {tool} {who}{note}\n")
    except Exception:
        pass

def prune_audit():
    try:
        f = HOME / "cua-audit.log"
        if not f.exists():
            return
        cutoff = now() - timedelta(days=int(settings()["auditDays"]))
        kept = []
        for line in f.read_text(errors="replace").splitlines():
            t = parse_iso(line.split(" ")[0]) if line else None
            if t is None or t > cutoff:
                kept.append(line)
        f.write_text("\n".join(kept) + ("\n" if kept else ""))
    except Exception:
        pass

def agent_mode(agent):
    """Two separate modes: 'guide' (AI points, owner clicks) or
    'control' (full). Default control for pre-mode agents."""
    return "guide" if agent and agent.get("mode") == "guide" else "control"

def approved(agent):
    if not agent:
        return False
    if agent.get("approvalMode") == "forever":
        return True
    t = parse_iso(agent.get("approvedUntil"))
    return bool(t and t > now())

def resolve_agent(token):
    if not token:
        return None
    if LEGACY and secrets.compare_digest(token, LEGACY):
        return {"id": "legacy", "name": "legacy", "approvalMode": "none",
                "approvedUntil": read_json("legacy-approved.json", {}).get("until")}
    h = sha(token)
    for a in agents():
        if a.get("tokenHash") == h:
            return a
    return None

def tunnel_info():
    t = read_json("tunnel.json", None)
    if not t:
        return {"mode": "none", "url": None, "stable": False,
                "note": "No tunnel recorded. A Quick Tunnel (*.trycloudflare.com) URL may change on restart; ask the owner for the new URL or use a Named Tunnel for a stable URL."}
    stable = t.get("mode") == "named"
    return {"mode": t.get("mode"), "url": t.get("url"), "stable": stable,
            "note": "Named Tunnel: stable URL." if stable else
                    "Quick Tunnel URL may change on restart; do not hard-code it."}

def queue():
    q = read_json("queue.json", [])
    return q if isinstance(q, list) else []

def join_queue(agent_id):
    q = [e for e in queue() if e.get("agentId") != agent_id]
    q.append({"agentId": agent_id, "since": iso(now())})
    write_json("queue.json", q)
    return q

def controller_id():
    by_id = {a["id"]: a for a in agents()}
    kept = []
    for e in queue():
        a = by_id.get(e.get("agentId"))
        if e.get("agentId") == "legacy":
            if approved(resolve_agent(LEGACY) if LEGACY else None):
                kept.append(e)
        elif a and approved(a):
            kept.append(e)
    if len(kept) != len(queue()):
        write_json("queue.json", kept)
    return kept[0]["agentId"] if kept else None

def unique_name(requested, existing):
    base = (requested or "agent").strip()[:60] or "agent"
    taken = {a.get("name") for a in existing}
    if base not in taken:
        return base
    n = 2
    while f"{base} {n}" in taken:
        n += 1
    return f"{base} {n}"

def make_pairing_code():
    code = f"{secrets.randbelow(1000000):06d}"
    salt = secrets.token_hex(8)
    write_json("pairing.json", {"salt": salt, "codeHash": sha(f"{salt}:{code}"),
                                "expires": iso(now() + timedelta(minutes=10)),
                                "attempts": 0})
    return code

def set_approval(agent_id, minutes=None, forever=False, mode=None):
    if agent_id == "legacy":
        until = None if forever else iso(now() + timedelta(minutes=minutes or 120))
        write_json("legacy-approved.json", {"until": until, "forever": forever})
        return
    a_list = agents()
    for a in a_list:
        if a["id"] == agent_id:
            if mode in ("guide", "control"):
                a["mode"] = mode
            if forever:
                a["approvalMode"], a["approvedUntil"] = "forever", None
            else:
                a["approvalMode"] = "duration"
                a["approvedUntil"] = iso(now() + timedelta(minutes=minutes or 120))
    save_agents(a_list)

def revoke(agent_id):
    if agent_id == "legacy":
        write_json("legacy-approved.json", {})
    else:
        a_list = agents()
        for a in a_list:
            if a["id"] == agent_id:
                a["approvalMode"], a["approvedUntil"] = "none", None
        save_agents(a_list)
    write_json("queue.json", [e for e in queue() if e.get("agentId") != agent_id])

# ---------- desktop helpers ----------
def run(cmd, timeout=15, input_text=None):
    return subprocess.run(cmd, capture_output=True, text=True,
                          timeout=timeout, input=input_text)

def have(*names):
    for n in names:
        if shutil.which(n):
            return n
    return None

def unsupported(what, hint):
    raise RuntimeError(f"UNSUPPORTED on this machine: {what}. {hint}")

def screenshot_bytes(region=None):
    fd, path = tempfile.mkstemp(suffix=".jpg")
    os.close(fd)
    try:
        if IS_MAC:
            cmd = ["screencapture", "-x", "-t", "jpg"]
            if region:
                cmd += ["-R", f"{region[0]},{region[1]},{region[2]},{region[3]}"]
            cmd.append(path)
            r = run(cmd)
            if r.returncode != 0:
                unsupported("screenshot", "screencapture failed (Screen Recording permission?): " + r.stderr.strip()[:200])
        else:
            tool = have("gnome-screenshot", "scrot", "grim", "import")
            if not tool:
                unsupported("screenshot", "install gnome-screenshot, scrot, grim (Wayland) or ImageMagick.")
            if tool == "gnome-screenshot":
                cmd = [tool, "-f", path] + (["-a"] if region else [])
                if region:
                    unsupported("region screenshot", "gnome-screenshot area mode is interactive; use scrot/grim for regions.")
            elif tool == "scrot":
                cmd = [tool, "-o"] + (["-a", f"{region[0]},{region[1]},{region[2]},{region[3]}"] if region else []) + [path]
            elif tool == "grim":
                cmd = [tool, "-t", "jpeg"] + (["-g", f"{region[0]},{region[1]} {region[2]}x{region[3]}"] if region else []) + [path]
            else:
                cmd = [tool, "-window", "root"] + (["-crop", f"{region[2]}x{region[3]}+{region[0]}+{region[1]}"] if region else []) + [path]
            r = run(cmd)
            if r.returncode != 0:
                unsupported("screenshot", f"{tool} failed (no display?): " + (r.stderr or r.stdout).strip()[:200])
        data = Path(path).read_bytes()
        if not data:
            unsupported("screenshot", "capture produced an empty file (no display / permission?).")
        return data
    finally:
        try:
            os.unlink(path)
        except OSError:
            pass

def screen_size():
    if not IS_MAC and have("xdotool"):
        r = run(["xdotool", "getdisplaygeometry"])
        if r.returncode == 0:
            w, h = r.stdout.split()
            return int(w), int(h)
    if not IS_MAC and have("xrandr"):
        r = run(["xrandr"])
        m = re.search(r"current (\d+) x (\d+)", r.stdout)
        if m:
            return int(m.group(1)), int(m.group(2))
    if IS_MAC:
        r = run(["osascript", "-e",
                 'tell application "Finder" to get bounds of window of desktop'])
        nums = re.findall(r"-?\d+", r.stdout)
        if len(nums) >= 4:
            return int(nums[2]) - int(nums[0]), int(nums[3]) - int(nums[1])
    unsupported("screen_info", "install xdotool/xrandr (Linux) or allow Finder automation (macOS).")

def xdotool(*args):
    if IS_MAC:
        return None
    if not have("xdotool"):
        unsupported("mouse/keyboard input", "install xdotool (X11). Wayland input is not supported yet.")
    r = run(["xdotool", *args])
    if r.returncode != 0:
        raise RuntimeError("xdotool failed: " + r.stderr.strip()[:200])
    return r

def cliclick(*args):
    if not have("cliclick"):
        unsupported("mouse input on macOS", "install cliclick (brew install cliclick) and grant Accessibility permission.")
    r = run(["cliclick", *args])
    if r.returncode != 0:
        raise RuntimeError("cliclick failed (Accessibility permission?): " + r.stderr.strip()[:200])

def osa(script):
    r = run(["osascript", "-e", script])
    if r.returncode != 0:
        raise RuntimeError("osascript failed (Accessibility/Automation permission?): " + r.stderr.strip()[:300])
    return r.stdout.strip()

KEYCODES = {"enter": 36, "return": 36, "esc": 53, "escape": 53, "tab": 48,
            "space": 49, "backspace": 51, "delete": 117, "home": 115,
            "end": 119, "pageup": 116, "pagedown": 121, "up": 126,
            "down": 125, "left": 123, "right": 124,
            "f1": 122, "f2": 120, "f3": 99, "f4": 118, "f5": 96, "f6": 97,
            "f7": 98, "f8": 100, "f9": 101, "f10": 109, "f11": 103, "f12": 111}

def window_list():
    if IS_MAC:
        out = osa('tell application "System Events" to get {name, unix id} of '
                  '(every process whose background only is false)')
        return {"windows": [], "apps_raw": out,
                "note": "macOS lists apps, not window bounds (no hwnd equivalent)."}
    if have("wmctrl"):
        r = run(["wmctrl", "-lG"])
        wins = []
        for line in r.stdout.splitlines():
            m = re.match(r"(\S+)\s+(-?\d+)\s+(-?\d+)\s+(-?\d+)\s+(\d+)\s+(\d+)\s+\S+\s+(.*)", line)
            if m:
                wins.append({"hwnd": int(m.group(1), 16), "x": int(m.group(3)),
                             "y": int(m.group(4)), "w": int(m.group(5)),
                             "h": int(m.group(6)), "title": m.group(7)})
        return {"windows": wins}
    unsupported("window_list", "install wmctrl (X11).")

def clipboard_get():
    if IS_MAC:
        return run(["pbpaste"]).stdout
    tool = have("wl-paste", "xclip", "xsel")
    if not tool:
        unsupported("clipboard", "install wl-clipboard (Wayland) or xclip/xsel (X11).")
    cmd = {"wl-paste": ["wl-paste", "--no-newline"],
           "xclip": ["xclip", "-selection", "clipboard", "-o"],
           "xsel": ["xsel", "--clipboard", "--output"]}[tool]
    return run(cmd).stdout

def clipboard_set(text):
    if IS_MAC:
        run(["pbcopy"], input_text=text)
        return
    tool = have("wl-copy", "xclip", "xsel")
    if not tool:
        unsupported("clipboard", "install wl-clipboard (Wayland) or xclip/xsel (X11).")
    cmd = {"wl-copy": ["wl-copy"], "xclip": ["xclip", "-selection", "clipboard"],
           "xsel": ["xsel", "--clipboard", "--input"]}[tool]
    run(cmd, input_text=text)

ORANGE_HEX = "#f97316"; GUIDE_BLUE = "#2563eb"; LOCKED_GREY = "#9ca3af"
def reduce_animations():
    """Settings > General > Reduce animations (config.json), else OS
    reduce-motion where exposed. Default: animations on."""
    try:
        cfg = read_json("config.json", {})
        if isinstance(cfg, dict) and "reduceAnimations" in cfg:
            return bool(cfg["reduceAnimations"])
    except Exception: pass
    try:
        if IS_MAC:
            return "1" in run(["defaults","read","com.apple.universalaccess","reduceMotion"]).stdout
        out = run(["gsettings","get","org.gnome.desktop.interface","enable-animations"]).stdout
        if "false" in out: return True
    except Exception: pass
    return False

def is_dark():
    """Auto dark/light where the platform exposes it; default dark card."""
    try:
        if IS_MAC:
            return "Dark" in run(["defaults","read","-g","AppleInterfaceStyle"]).stdout
        out = run(["gsettings","get","org.gnome.desktop.interface","color-scheme"]).stdout
        if "dark" in out: return True
        if "light" in out: return False
    except Exception: pass
    return True

def tk_approval(agent, purpose, timeout=90):
    """Game friend-invite style card: slides/fades in bottom-right, avatar
    with mode colour ring (Guide blue / Control orange), Accept/Decline
    pills, countdown ring, auto-decline on timeout. Default No.
    Returns (choice, mode) or None to fall back to native dialogs."""
    try:
        import tkinter as tk
        if not IS_MAC and not os.environ.get("DISPLAY") and not os.environ.get("WAYLAND_DISPLAY"):
            return None
    except Exception:
        return None
    dark = is_dark(); bg = "#111827" if dark else "#ffffff"
    fg = "white" if dark else "#111827"; sub = "#9ca3af" if dark else "#6b7280"
    chip = "#1f2937" if dark else "#f3f4f6"
    result = [None, "guide"]; mins = [120]
    try:
        root = tk.Tk()
    except Exception:
        return None
    root.overrideredirect(True); root.attributes("-topmost", True)
    try: root.attributes("-alpha", 0.0)
    except Exception: pass
    root.configure(bg=bg)
    W,H = 400,300; sw,sh = root.winfo_screenwidth(), root.winfo_screenheight()
    # stack above other pending invites
    slot = 0
    try:
        slots = read_json("approval-slots.json", [])
        slots = [x for x in slots if x.get("pid") != os.getpid()]
        used = {x.get("slot") for x in slots}
        while slot in used: slot += 1
        slots.append({"pid": os.getpid(), "slot": slot}); write_json("approval-slots.json", slots)
    except Exception: pass
    tx, ty = sw-W-16, sh-H-16-slot*(H+12)
    root.geometry(f"{W}x{H}{sw+20:+d}{ty:+d}")
    tk.Frame(root, bg=ORANGE_HEX, height=6).pack(fill="x")
    top = tk.Frame(root, bg=bg); top.pack(fill="x", padx=20, pady=(14,4))
    ring = tk.Canvas(top, width=60, height=60, bg=bg, highlightthickness=0); ring.pack(side="left")
    def draw_avatar():
        ring.delete("all"); c = GUIDE_BLUE if result[1]=="guide" else ORANGE_HEX
        ring.create_oval(3,3,57,57, outline=c, width=4)
        ring.create_oval(9,9,51,51, fill=c, outline="")
        ring.create_text(30,30, text=(agent["name"][:1] or "A").upper(), fill="white", font=("TkDefaultFont",20,"bold"))
    draw_avatar()
    txt = tk.Frame(top, bg=bg); txt.pack(side="left", padx=12)
    tk.Label(txt, text=f"{agent['name']} wants to connect", bg=bg, fg=fg, font=("TkDefaultFont",14,"bold")).pack(anchor="w")
    tk.Label(txt, text=purpose, bg=bg, fg=sub, wraplength=270, justify="left").pack(anchor="w")
    mode_btns, dur_btns = {}, {}
    def paint():
        for k,b in mode_btns.items(): b.configure(bg=(GUIDE_BLUE if k=="guide" else ORANGE_HEX) if result[1]==k else chip, fg="white" if result[1]==k else fg)
        for m,b in dur_btns.items(): b.configure(bg="#111827" if mins[0]==m else chip, fg="white" if mins[0]==m else fg)
        draw_avatar()
    row = tk.Frame(root, bg=bg); row.pack(fill="x", padx=20, pady=8)
    for k,label in [("guide","Guide · AI points, I click"),("control","Control · full desktop")]:
        b = tk.Button(row, text=label, relief="flat", bd=0, padx=10, pady=8, command=lambda k=k:(result.__setitem__(1,k),paint()))
        b.pack(side="left", expand=True, fill="x", padx=3); mode_btns[k]=b
    row2 = tk.Frame(root, bg=bg); row2.pack(fill="x", padx=20)
    for m,label in [(30,"30m"),(120,"2h"),(480,"8h"),(0,"Forever")]:
        b = tk.Button(row2, text=label, relief="flat", bd=0, padx=10, pady=7, command=lambda m=m:(mins.__setitem__(0,m),paint()))
        b.pack(side="left", expand=True, fill="x", padx=3); dur_btns[m]=b
    paint()
    # countdown ring + Accept/Decline
    bottom = tk.Frame(root, bg=bg); bottom.pack(fill="x", padx=20, pady=14)
    cring = tk.Canvas(bottom, width=44, height=44, bg=bg, highlightthickness=0); cring.pack(side="left")
    def close(choice):
        result[0] = choice
        def slide(i=0):
            if reduce_animations(): root.destroy(); return
            p = min(1, i/14); root.geometry(f"{W}x{H}{int(tx+(sw+20-tx)*p*p):+d}{ty:+d}")
            try: root.attributes("-alpha", 1-p)
            except Exception: pass
            if p < 1: root.after(15, slide, i+1)
            else: root.destroy()
        slide()
    dec = tk.Button(bottom, text="Decline", relief="flat", bd=0, padx=18, pady=12, bg=chip, fg=fg, command=lambda: close(None))
    dec.pack(side="left", expand=True, fill="x", padx=(10,4))
    tk.Button(bottom, text="Accept", relief="flat", bd=0, padx=18, pady=12, bg=ORANGE_HEX, fg="white",
              command=lambda: close("forever" if mins[0]==0 else mins[0])).pack(side="left", expand=True, fill="x", padx=4)
    root.bind("<Escape>", lambda e: close(None)); root.bind("<Return>", lambda e: close(None))
    dec.focus_set()
    t0 = time.time()
    def tick():
        left = timeout - (time.time()-t0)
        if left <= 0: close(None); return
        cring.delete("all"); cring.create_oval(4,4,40,40, outline=chip, width=4)
        cring.create_arc(4,4,40,40, start=90, extent=-360*left/timeout, outline=ORANGE_HEX, width=4, style="arc")
        cring.create_text(22,22, text=str(int(left)), fill=fg, font=("TkDefaultFont",10,"bold"))
        root.after(200, tick)
    if reduce_animations():
        root.geometry(f"{W}x{H}{tx:+d}{ty:+d}")
        try: root.attributes("-alpha", 0.96)
        except Exception: pass
    def slide_in(i=0):
        if reduce_animations(): return
        p = min(1, i/26); e = 1-(1-p)**3
        root.geometry(f"{W}x{H}{int(sw+20+(tx-sw-20)*e):+d}{ty:+d}")
        try: root.attributes("-alpha", 0.96*e)  # frosted-ish translucency
        except Exception: pass
        if p < 1: root.after(15, slide_in, i+1)
    try: root.bell()
    except Exception: pass
    slide_in(); tick(); root.mainloop()
    try:
        slots = [x for x in read_json("approval-slots.json", []) if x.get("pid") != os.getpid()]
        write_json("approval-slots.json", slots)
    except Exception: pass
    return result[0], result[1]


def approval_dialog(agent, purpose):
    """Returns (minutes/forever/None/'pending', mode). Owner chooses
    Guide only vs Control, then duration. Default No."""
    tk_res = tk_approval(agent, purpose)
    if tk_res is not None:
        return tk_res
    text = (f"standby-cua: agent '{agent['name']}' wants access.\n"
            f"Purpose: {purpose}\nGuide only = AI points, you click "
            f"(no click/type/shell). Control = full desktop.")
    try:
        if IS_MAC:
            out = osa(f'display dialog {json.dumps(text)} with title "standby-cua" '
                      'buttons {"No", "Guide only", "Control"} '
                      'default button "No" giving up after 90')
            if "gave up:true" in out or "button returned:No" in out:
                return None, agent_mode(agent)
            mode = "guide" if "button returned:Guide only" in out else "control"
            out = osa('display dialog "Approve for how long?" with title "standby-cua" '
                      'buttons {"30 min", "2 hours", "8 hours", "Forever"} '
                      'default button "2 hours" giving up after 90')
            if "gave up:true" in out:
                return None, mode
            for label, val in [("30 min", 30), ("2 hours", 120),
                               ("8 hours", 480), ("Forever", "forever")]:
                if f"button returned:{label}" in out:
                    return val, mode
            return None, mode
        if have("zenity"):
            r = run(["zenity", "--list", "--radiolist", "--title=standby-cua",
                     f"--text={text}", "--column=", "--column=Mode",
                     "FALSE", "Guide only (2 hours)", "FALSE",
                     "Control (2 hours)", "--timeout=90"], timeout=100)
            if r.returncode != 0:
                return None, agent_mode(agent)
            return 120, ("guide" if "Guide" in r.stdout else "control")
        if have("kdialog"):
            r = run(["kdialog", "--title", "standby-cua", "--radiolist", text,
                     "guide", "Guide only (2 hours)", "off",
                     "control", "Control (2 hours)", "off"], timeout=100)
            if r.returncode != 0:
                return None, agent_mode(agent)
            return 120, ("guide" if r.stdout.strip() == "guide" else "control")
    except Exception:
        return None, agent_mode(agent)
    return "pending", agent_mode(agent)

def dangerous_dialog(agent, command):
    text = (f"standby-cua: agent '{agent['name']}' wants to run a dangerous "
            f"command:\n\n{command}\n\nAllow this once?")
    try:
        if IS_MAC:
            out = osa(f'display dialog {json.dumps(text)} with title "standby-cua" '
                      'buttons {"No", "Allow once"} default button "No" giving up after 90')
            return "button returned:Allow once" in out
        if have("zenity"):
            r = run(["zenity", "--question", "--title=standby-cua",
                     f"--text={text}", "--ok-label=Allow once",
                     "--cancel-label=No", "--timeout=90"], timeout=100)
            return r.returncode == 0
        if have("kdialog"):
            r = run(["kdialog", "--title", "standby-cua", "--yesno", text], timeout=100)
            return r.returncode == 0
    except Exception:
        return False
    return False

SYSTEM_PREFIXES = ("/usr", "/bin", "/sbin", "/etc", "/System", "/Library",
                   "/Applications")

def assert_not_system(path):
    full = str(Path(path).expanduser().resolve())
    if any(full == p or full.startswith(p + "/") for p in SYSTEM_PREFIXES):
        raise RuntimeError("system path blocked in file tools; owner must do this themselves (no admin flow on Linux/macOS yet)")


# ---------- guide mode (AI points, user clicks) ----------
# guide_show draws a colored box + label + ghost cursor + step card on the
# owner's screen, one step at a time. The guide NEVER clicks: the owner
# clicks themselves (click inside the box where click-detection is
# available, the card's Next button, or Ctrl+Shift+Space). Requires an
# approved agent, same as screenshot (the steps reveal screen layout).
GUIDE_ACTIONS = {"click": "#2563eb", "copy": "#16a34a", "paste": "#ca8a04",
                 "drag": "#ea580c", "type": "#9333ea", "look": "#6b7280"}

def validate_guide_steps(a):
    steps = a.get("steps")
    if not isinstance(steps, list) or not (1 <= len(steps) <= 50):
        raise RuntimeError("steps must be a list of 1-50 steps")
    out = []
    for i, st in enumerate(steps):
        if not isinstance(st, dict):
            raise RuntimeError(f"step {i+1} must be an object")
        try:
            x, y, w, h = (int(st[k]) for k in ("x", "y", "w", "h"))
        except Exception:
            raise RuntimeError(f"step {i+1} needs integer x,y,w,h")
        if w <= 0 or h <= 0 or w > 10000 or h > 10000:
            raise RuntimeError(f"step {i+1} w/h must be 1-10000")
        action = str(st.get("action") or "click").lower()
        if action not in GUIDE_ACTIONS:
            raise RuntimeError(f"step {i+1} action must be one of {sorted(GUIDE_ACTIONS)}")
        label = str(st.get("label") or st.get("title") or action)[:120]
        out.append({"x": x, "y": y, "w": w, "h": h, "label": label,
                    "action": action, "why": str(st.get("why") or "")[:300],
                    "dangerous": bool(st.get("dangerous")),
                    "until_key": str(st.get("until_key") or "")[:30]})
    return out

def guide_show(a, agent):
    steps = validate_guide_steps(a)
    gid = secrets.token_hex(6)
    headless = os.environ.get("CUA_GUIDE_HEADLESS") == "1"
    state = {"id": gid, "agentId": agent["id"], "agentName": agent["name"],
             "title": str(a.get("title") or "Guide")[:120],
             "steps": steps, "headless": headless, "created": iso(now())}
    write_json("guide.json", state)
    write_json("guide-command.json", {"id": gid, "seq": 0, "action": "show"})
    if headless:
        # Protocol-test mode only: no overlay is drawn.
        write_json("guide-progress.json", {"id": gid, "index": 0,
                                           "total": len(steps), "status": "showing"})
    else:
        try:
            import tkinter  # noqa: F401
        except Exception:
            unsupported("guide_show", "tkinter not available; install python3-tk (Linux) or use the python.org build (macOS).")
        if not IS_MAC and not os.environ.get("DISPLAY") and not os.environ.get("WAYLAND_DISPLAY"):
            unsupported("guide_show", "no DISPLAY/WAYLAND_DISPLAY; guide overlay needs a desktop session.")
        log = open(HOME / "guide-overlay.log", "ab")
        proc = subprocess.Popen([sys.executable, str(Path(__file__).resolve()),
                                 "guide-overlay"],
                                stdout=log, stderr=log,
                                stdin=subprocess.DEVNULL, start_new_session=True)
        for _ in range(20):
            prog = read_json("guide-progress.json", {})
            if prog.get("id") == gid and prog.get("status") == "showing":
                break
            if proc.poll() is not None:
                tail = ""
                try:
                    tail = (HOME / "guide-overlay.log").read_text(errors="replace")[-300:]
                except Exception:
                    pass
                unsupported("guide_show", "overlay exited early: " + tail.strip())
            time.sleep(0.1)
    audit("guide_show", f"{len(steps)} steps", agent)
    return {"ok": True, "guide_id": gid, "index": 0, "total": len(steps),
            "note": "guide only shows; owner clicks themselves (box click where supported, Next button, or Ctrl+Shift+Space). Poll guide_status."}

def guide_command(action, agent):
    state = read_json("guide.json", {})
    if not state.get("id"):
        raise RuntimeError("no active guide")
    prog = read_json("guide-progress.json", {})
    if prog.get("id") == state["id"] and prog.get("status") in ("done", "closed"):
        return {"ok": True, "status": prog["status"], "index": prog.get("index"),
                "total": len(state.get("steps", []))}
    if state.get("headless"):
        idx = int(prog.get("index") or 0)
        total = len(state["steps"])
        if action == "close":
            prog = {"id": state["id"], "index": idx, "total": total, "status": "closed"}
        elif idx + 1 >= total:
            prog = {"id": state["id"], "index": total, "total": total, "status": "done"}
        else:
            prog = {"id": state["id"], "index": idx + 1, "total": total, "status": "showing"}
        write_json("guide-progress.json", prog)
        return {"ok": True, **prog}
    cmd = read_json("guide-command.json", {})
    seq = int(cmd.get("seq") or 0) + 1 if cmd.get("id") == state["id"] else 1
    write_json("guide-command.json", {"id": state["id"], "seq": seq, "action": action})
    audit("guide_" + action, "", agent)
    return {"ok": True, "sent": action, "note": "overlay applies it; poll guide_status"}

def guide_status():
    state = read_json("guide.json", {})
    prog = read_json("guide-progress.json", {})
    if not state.get("id"):
        return {"active": False}
    return {"active": prog.get("status") == "showing",
            "guide_id": state["id"], "agent": state.get("agentName"),
            "index": prog.get("index", 0), "total": len(state.get("steps", [])),
            "status": prog.get("status", "unknown")}

def run_guide_overlay():
    """Tkinter overlay: border strips around the target (interior stays
    click-through because no window covers it), label, ghost cursor and a
    step card with Next/Close. Never clicks for the owner."""
    import tkinter as tk
    state = read_json("guide.json", {})
    steps, gid = state.get("steps", []), state.get("id")
    if not steps:
        return
    root = tk.Tk()
    root.withdraw()
    idx = [0]
    seq = [0]
    wins = []
    ghost_from = [None]
    halo = [None]; checking = [False]

    def clear():
        for w in wins:
            try:
                w.destroy()
            except Exception:
                pass
        wins.clear()

    def progress(status):
        write_json("guide-progress.json",
                   {"id": gid, "index": idx[0], "total": len(steps), "status": status})

    def finish(status):
        progress(status)
        clear()
        root.destroy()

    def advance():
        if checking[0]:
            return
        checking[0] = True
        # completion check animation over the target, then advance
        try:
            st = steps[idx[0]]
            chk = tk.Toplevel(root); chk.overrideredirect(True); chk.attributes("-topmost", True)
            tk.Label(chk, text="✓", fg="#16a34a", font=("TkDefaultFont", 44, "bold")).pack()
            chk.wm_geometry(f"{st['x']+st['w']//2-24:+d}{st['y']+st['h']//2-30:+d}")
            wins.append(chk)
        except Exception:
            pass
        root.after(0 if reduce_animations() else 550, _advance_now)
    def _advance_now():
        checking[0] = False
        if idx[0] + 1 >= len(steps):
            idx[0] = len(steps)
            finish("done")
        else:
            idx[0] += 1
            draw()

    def strip(x, y, w, h, color):
        win = tk.Toplevel(root)
        win.overrideredirect(True)
        win.attributes("-topmost", True)
        win.configure(bg=color)
        win.wm_geometry(f"{max(w,1)}x{max(h,1)}{x:+d}{y:+d}")
        wins.append(win)
        return win

    def draw():
        clear()
        # orange frame around the whole screen (AI is guiding)
        sw, sh = root.winfo_screenwidth(), root.winfo_screenheight()
        for (fx, fy, fw, fh) in [(0, 0, sw, 5), (0, sh - 5, sw, 5),
                                 (0, 0, 5, sh), (sw - 5, 0, 5, sh)]:
            strip(fx, fy, fw, fh, ORANGE)
        st = steps[idx[0]]
        color = GUIDE_ACTIONS[st["action"]]
        x, y, w, h, t = st["x"], st["y"], st["w"], st["h"], 4
        strip(x - t, y - t, w + 2 * t, t, color)
        strip(x - t, y + h, w + 2 * t, t, color)
        strip(x - t, y, t, h, color)
        strip(x + w, y, t, h, color)
        # breathing halo: expanding/fading outline around the target
        halo_wins = []
        def breathe(i=0):
            for hw in halo_wins:
                try: hw.destroy()
                except Exception: pass
            halo_wins.clear()
            if checking[0] or idx[0] >= len(steps):
                return
            import math
            pad = 12 if reduce_animations() else int(10 + 6 * (0.5 + 0.5 * math.sin(i / 6.0)))
            for (hx, hy, hw_, hh) in [(x-pad, y-pad, w+2*pad, 3), (x-pad, y+h+pad-3, w+2*pad, 3),
                                      (x-pad, y-pad, 3, h+2*pad), (x+w+pad-3, y-pad, 3, h+2*pad)]:
                win = tk.Toplevel(root); win.overrideredirect(True); win.attributes("-topmost", True)
                try: win.attributes("-alpha", 0.45 + 0.35 * (0.5 + 0.5 * math.sin(i / 6.0)))
                except Exception: pass
                win.configure(bg=color); win.wm_geometry(f"{max(hw_,1)}x{max(hh,1)}{hx:+d}{hy:+d}")
                halo_wins.append(win); wins.append(win)
            if not reduce_animations(): root.after(90, breathe, i+1)
        breathe()
        # label above the box (below if no room)
        lab = tk.Toplevel(root)
        lab.overrideredirect(True)
        lab.attributes("-topmost", True)
        tk.Label(lab, text=f"{idx[0]+1}. {st['label']}", bg=color, fg="white",
                 font=("TkDefaultFont", 13, "bold"), padx=14, pady=6).pack()
        lab.update_idletasks()
        ly = y - t - lab.winfo_reqheight() if y > 60 else y + h + t
        lab.wm_geometry(f"{x:+d}{ly:+d}")
        wins.append(lab)
        # step card, bottom centre of the primary screen
        card = tk.Toplevel(root)
        card.overrideredirect(True)
        card.attributes("-topmost", True)
        card.configure(bg="#111827")
        why = ("\nWhy: " + st["why"]) if st.get("why") else ""
        tk.Label(card, text=f"{state.get('title','Guide')} · Step {idx[0]+1}/{len(steps)} — {st['label']} "
                            f"({st['action']}). You click; the guide only shows.{why}",
                 bg="#111827", fg="white", font=("TkDefaultFont", 12),
                 justify="left", padx=18, pady=12).pack(side="left")
        def help_pressed():
            write_json("guide-progress.json",
                       {"id": gid, "index": idx[0], "total": len(steps),
                        "status": "help_requested", "step": st})
        def do_step():
            # Owner pressed "Do this step": guide/control switch. Orange AUTO.
            # Dangerous/irreversible steps are never pressed by the guide.
            if st.get("dangerous"):
                return
            cx, cy = st["x"] + st["w"] // 2, st["y"] + st["h"] // 2
            try:
                if IS_MAC:
                    cliclick(f"c:{cx},{cy}")
                else:
                    xdotool("mousemove", str(cx), str(cy), "click", "1")
            except Exception:
                return
            root.after(400, advance)
        tk.Button(card, text="Help", command=help_pressed, relief="flat", bd=0, padx=16, pady=8, bg="#1f2937", fg="white", activebackground="#374151").pack(side="left", padx=4, pady=8)
        do_btn = tk.Button(card, text="🔒 Do this step" if st.get("dangerous") else "Do this step",
                           command=do_step, relief="flat", bd=0, padx=16, pady=8,
                           bg="#1f2937", fg="white", activebackground="#374151",
                           state="disabled" if st.get("dangerous") else "normal")
        do_btn.pack(side="left", padx=4, pady=4)
        tk.Button(card, text="Next", command=advance, relief="flat", bd=0, padx=20, pady=8, bg=ORANGE, fg="white", activebackground="#ea580c").pack(side="left", padx=4, pady=8)
        tk.Button(card, text="Close", command=lambda: finish("closed"), relief="flat", bd=0, padx=16, pady=8, bg="#1f2937", fg="white", activebackground="#374151").pack(side="left", padx=4, pady=8)
        card.update_idletasks()
        cw, ch = card.winfo_reqwidth(), card.winfo_reqheight()
        card.wm_geometry(f"{(root.winfo_screenwidth()-cw)//2:+d}"
                         f"{root.winfo_screenheight()-ch-24:+d}")
        card.bind("<Control-Shift-space>", lambda e: advance())
        card.bind("<Escape>", lambda e: finish("closed"))
        wins.append(card)
        # ghost cursor glides to the box centre (shows, never clicks)
        ghost = tk.Toplevel(root)
        ghost.overrideredirect(True)
        ghost.attributes("-topmost", True)
        tk.Label(ghost, text="➤", fg=ORANGE, font=("TkDefaultFont", 22, "bold")).pack()
        wins.append(ghost)
        cx, cy = x + w // 2, y + h // 2
        start = ghost_from[0] or (cx - 160, cy + 120)
        ghost_from[0] = (cx, cy)
        frames = 1 if reduce_animations() else 24
        def glide(i=0):
            if ghost not in wins:
                return
            k = 1 - (1 - i / frames) ** 3  # ease-out cubic, smooth glide
            gx = int(start[0] + (cx - start[0]) * k)
            gy = int(start[1] + (cy - start[1]) * k)
            try:
                ghost.wm_geometry(f"{gx:+d}{gy:+d}")
            except Exception:
                return
            if i < frames:
                root.after(16, glide, i + 1)
        glide()
        progress("showing")

    def poll():
        cmd = read_json("guide-command.json", {})
        if cmd.get("id") == gid and int(cmd.get("seq") or 0) > seq[0]:
            seq[0] = int(cmd["seq"])
            if cmd.get("action") == "next":
                advance()
                if idx[0] >= len(steps):
                    return
            elif cmd.get("action") == "close":
                finish("closed")
                return
        root.after(200, poll)

    # Optional click-in-box detection if pynput happens to be installed.
    try:
        from pynput import mouse as _mouse
        def on_click(px, py, button, pressed):
            if not pressed or idx[0] >= len(steps):
                return
            st = steps[idx[0]]
            if st["x"] <= px <= st["x"] + st["w"] and st["y"] <= py <= st["y"] + st["h"]:
                root.after(0, advance)
        _mouse.Listener(on_click=on_click, daemon=True).start()
    except Exception:
        pass
    draw()
    poll()
    root.mainloop()


ORANGE = "#f97316"
def ensure_control_overlay(agent):
    """Orange frame + orange AI cursor while an agent is approved/controlling.
    Disappears on revoke/expiry (overlay polls control.json)."""
    if os.environ.get("CUA_GUIDE_HEADLESS") == "1":
        write_json("control.json", {"agentName": agent["name"], "headless": True})
        return
    write_json("control.json", {"agentName": agent["name"],
                                "approvedUntil": agent.get("approvedUntil"),
                                "forever": agent.get("approvalMode") == "forever"})
    pid_file = HOME / "control-overlay.pid"
    try:
        pid = int(pid_file.read_text().strip())
        os.kill(pid, 0)
        return
    except Exception:
        pass
    try:
        import tkinter  # noqa: F401
    except Exception:
        return
    if not IS_MAC and not os.environ.get("DISPLAY") and not os.environ.get("WAYLAND_DISPLAY"):
        return
    log = open(HOME / "control-overlay.log", "ab")
    proc = subprocess.Popen([sys.executable, str(Path(__file__).resolve()),
                             "control-overlay"],
                            stdout=log, stderr=log, stdin=subprocess.DEVNULL,
                            start_new_session=True)
    pid_file.write_text(str(proc.pid))

def stop_control_overlay():
    try:
        (HOME / "control.json").unlink()
    except Exception:
        pass

def run_control_overlay():
    """Orange border around the screen + orange AI cursor ring following the
    pointer + agent pill, while approved. Click-through strips only."""
    import tkinter as tk
    root = tk.Tk()
    root.withdraw()
    sw, sh = root.winfo_screenwidth(), root.winfo_screenheight()
    t = 5
    for (x, y, w, h) in [(0, 0, sw, t), (0, sh - t, sw, t),
                         (0, 0, t, sh), (sw - t, 0, t, sh)]:
        win = tk.Toplevel(root)
        win.overrideredirect(True)
        win.attributes("-topmost", True)
        win.configure(bg=ORANGE)
        win.wm_geometry(f"{w}x{h}{x:+d}{y:+d}")
    pill = tk.Toplevel(root)
    pill.overrideredirect(True)
    pill.attributes("-topmost", True)
    ctl = read_json("control.json", {})
    pill.configure(bg=ORANGE)
    pill_label = tk.Label(pill, text=f"● AI controlling: {ctl.get('agentName','agent')}",
             bg=ORANGE, fg="white", font=("TkDefaultFont", 11, "bold"),
             padx=8, pady=2)
    pill_label.pack(side="left")
    def lock_now():
        # one-click Lock: revoke every approval, overlay disappears
        try:
            agents = read_json("agents.json", [])
            for a in agents: a["approvalMode"], a["approvedUntil"] = "none", None
            write_json("agents.json", agents); write_json("queue.json", [])
            write_json("legacy-approved.json", {})
        except Exception: pass
        stop_control_overlay(); root.destroy()
    tk.Button(pill, text="Lock", command=lock_now, relief="flat", bd=0,
              bg="#111827", fg="white", padx=12, pady=2).pack(side="left", padx=4, pady=3)
    pill.update_idletasks()
    pill.wm_geometry(f"{(sw-pill.winfo_reqwidth())//2:+d}{8:+d}")
    cursor = tk.Toplevel(root)
    cursor.overrideredirect(True)
    cursor.attributes("-topmost", True)
    tk.Label(cursor, text="➤", fg=ORANGE,
             font=("TkDefaultFont", 20, "bold")).pack()
    def tick():
        ctl = read_json("control.json", {})
        if not ctl:
            root.destroy()
            return
        until = parse_iso(ctl.get("approvedUntil"))
        remain = "forever" if ctl.get("forever") else (
            f"{max(0,int((until-now()).total_seconds())//60)}m left" if until else "")
        try: pill_label.configure(text=f"● {ctl.get('agentName','agent')} controlling · {remain}")
        except Exception: pass
        if until and not ctl.get("forever") and until <= now():
            root.destroy()
            return
        try:
            px, py = root.winfo_pointerxy()
            cursor.wm_geometry(f"{px+14:+d}{py+14:+d}")
        except Exception:
            pass
        root.after(50, tick)
    tick()
    root.mainloop()

# ---------- tools ----------
FREE = {"session_status", "session_request", "session_approve_chat", "session_revoke"}
INPUT_TOOLS = {"mouse_move", "click", "drag", "scroll", "type_text",
               "key_press", "hotkey", "window_focus", "open_app", "clipboard_set"}

def call_tool(name, a, agent):
    a = a or {}
    if name not in FREE and not approved(agent):
        raise RuntimeError("LOCKED: owner approval required for this agent (session_request dialog showing agent name+purpose, default No)")
    GUIDE_ALLOWED = FREE | {"guide_show", "guide_next", "guide_close",
                            "guide_status", "screenshot", "window_screenshot",
                            "screen_info", "cursor_pos", "window_list", "wait"}
    if agent_mode(agent) == "guide" and name not in GUIDE_ALLOWED:
        raise RuntimeError("GUIDE MODE: this agent is Guide only (AI points, owner clicks); "
                           f"{name} is blocked. Owner can switch it to Control mode in settings/GUI.")
    if name not in FREE:
        ensure_control_overlay(agent)
    if name in INPUT_TOOLS:
        ctl = controller_id()
        if not ctl:
            join_queue(agent["id"])
            ctl = controller_id()
        if ctl != agent["id"]:
            raise RuntimeError(f"QUEUED: another agent controls the desktop; read-only/screenshot/shell allowed while waiting (controller={ctl})")
    if name in ("clipboard_get", "clipboard_set"):
        mode = settings()["clipboardMode"]
        if mode == "controller" and controller_id() != agent["id"]:
            raise RuntimeError("CLIPBOARD: only the controlling agent may use the clipboard (owner can change in settings.json)")
        if mode == "ask" and name == "clipboard_get":
            raise RuntimeError("CLIPBOARD: owner setting requires per-read approval; ask owner to change clipboardMode")

    if name == "session_status":
        return {"approved": approved(agent), "agent": agent["name"],
                "mode": agent_mode(agent),
                "platform": platform.system(), "controller": controller_id(),
                "queue": [e["agentId"] for e in queue()], "tunnel": tunnel_info()}
    if name == "session_request":
        purpose = str(a.get("purpose") or "see and control this computer")[:300]
        write_json("approval-request.json",
                   {"agentId": agent["id"], "agentName": agent["name"],
                    "purpose": purpose, "requested": iso(now())})
        choice, mode = approval_dialog(agent, purpose)
        if choice == "pending":
            return {"pending": True, "approved": approved(agent),
                    "note": "no desktop dialog available (install zenity/kdialog on Linux); owner can approve in chat or run: cua-server.py approve " + agent["name"]}
        if choice is None:
            audit(name, "dialog No/timeout", agent)
            return {"pending": False, "approved": approved(agent),
                    "note": "owner said No or dialog timed out (default No)"}
        set_approval(agent["id"], minutes=None if choice == "forever" else choice,
                     forever=(choice == "forever"), mode=mode)
        if mode == "control":
            join_queue(agent["id"])
        audit(name, f"dialog approved {choice} mode={mode}", agent)
        return {"pending": False, "approved": True, "duration": choice, "mode": mode}
    if name == "session_approve_chat":
        mode = a.get("mode") or agent_mode(agent)
        if mode not in ("guide", "control"):
            raise RuntimeError("mode must be guide or control")
        if a.get("forever"):
            set_approval(agent["id"], forever=True, mode=mode)
        else:
            mins = int(a.get("duration_minutes") or 120)
            if mins not in (30, 120, 480):
                raise RuntimeError("duration_minutes must be 30, 120 or 480 (or forever=true)")
            set_approval(agent["id"], minutes=mins, mode=mode)
        if mode == "control":
            join_queue(agent["id"])
        audit(name, f"chat-approved mode={mode}", agent)
        return {"approved": True, "forever": bool(a.get("forever")), "mode": mode}
    if name == "session_revoke":
        revoke(agent["id"])
        stop_control_overlay()
        audit(name, "", agent)
        return {"approved": False}
    if name == "guide_show":
        return guide_show(a, agent)
    if name == "guide_next":
        return guide_command("next", agent)
    if name == "guide_close":
        return guide_command("close", agent)
    if name == "guide_status":
        return guide_status()
    if name == "screen_info":
        w, h = screen_size()
        return {"x": 0, "y": 0, "width": w, "height": h,
                "monitors": [{"x": 0, "y": 0, "width": w, "height": h, "primary": True}]}
    if name == "screenshot":
        region = None
        if a.get("w") and a.get("h"):
            region = (int(a.get("x") or 0), int(a.get("y") or 0),
                      int(a["w"]), int(a["h"]))
        return {"image": base64.b64encode(screenshot_bytes(region)).decode(),
                "mime": "image/jpeg"}
    if name == "window_screenshot":
        if IS_MAC:
            unsupported("window_screenshot", "use screenshot (full/region) on macOS.")
        for w in window_list()["windows"]:
            if w["hwnd"] == int(a["hwnd"]):
                return {"image": base64.b64encode(
                    screenshot_bytes((w["x"], w["y"], w["w"], w["h"]))).decode(),
                    "mime": "image/jpeg", "window": w}
        raise RuntimeError("window not found")
    if name == "cursor_pos":
        if IS_MAC:
            unsupported("cursor_pos", "install cliclick and use screenshot coordinates.")
        out = xdotool("getmouselocation", "--shell").stdout
        m = dict(re.findall(r"(\w+)=(-?\d+)", out))
        return {"x": int(m["X"]), "y": int(m["Y"])}
    if name == "mouse_move":
        x, y = int(a["x"]), int(a["y"])
        cliclick(f"m:{x},{y}") if IS_MAC else xdotool("mousemove", str(x), str(y))
        return {"ok": True}
    if name == "click":
        btn = str(a.get("button") or "left")
        if btn not in ("left", "right", "middle"):
            raise RuntimeError("button left/right/middle")
        n = 2 if a.get("double") else 1
        if IS_MAC:
            pos = f":{int(a['x'])},{int(a['y'])}" if a.get("x") is not None else ""
            verb = {"left": "dc" if n == 2 else "c", "right": "rc", "middle": "c"}[btn]
            if btn == "middle":
                unsupported("middle click on macOS", "cliclick has no middle click.")
            cliclick(f"{verb}{pos}")
        else:
            if a.get("x") is not None:
                xdotool("mousemove", str(int(a["x"])), str(int(a["y"])))
            xdotool("click", "--repeat", str(n),
                    {"left": "1", "middle": "2", "right": "3"}[btn])
        return {"ok": True, "button": btn, "double": bool(a.get("double"))}
    if name == "drag":
        x1, y1, x2, y2 = (int(a[k]) for k in ("x1", "y1", "x2", "y2"))
        if IS_MAC:
            cliclick(f"dd:{x1},{y1}", f"du:{x2},{y2}")
        else:
            xdotool("mousemove", str(x1), str(y1), "mousedown", "1",
                    "mousemove", str(x2), str(y2), "mouseup", "1")
        return {"ok": True}
    if name == "scroll":
        amount = int(a["amount"])
        if a.get("x") is not None and not IS_MAC:
            xdotool("mousemove", str(int(a["x"])), str(int(a["y"])))
        if IS_MAC:
            unsupported("scroll on macOS", "use key_press pageup/pagedown or drag the scrollbar.")
        xdotool("click", "--repeat", str(abs(amount)), "4" if amount > 0 else "5")
        return {"ok": True}
    if name == "type_text":
        text = str(a["text"])[:2000]
        if IS_MAC:
            osa(f'tell application "System Events" to keystroke {json.dumps(text)}')
        else:
            xdotool("type", "--delay", "10", "--", text)
        audit(name, f"len={len(text)}", agent)
        return {"ok": True}
    if name == "key_press":
        key = str(a["key"]).lower()
        if IS_MAC:
            if key in KEYCODES:
                osa(f'tell application "System Events" to key code {KEYCODES[key]}')
            elif len(key) == 1:
                osa(f'tell application "System Events" to keystroke {json.dumps(key)}')
            else:
                raise RuntimeError(f"unknown key: {key}")
        else:
            xdotool("key", {"esc": "Escape", "enter": "Return",
                            "space": "space"}.get(key, key))
        return {"ok": True}
    if name == "hotkey":
        keys = [str(k).lower() for k in a["keys"]]
        if IS_MAC:
            mods = {"ctrl": "control down", "control": "control down",
                    "alt": "option down", "option": "option down",
                    "shift": "shift down", "cmd": "command down",
                    "command": "command down", "win": "command down"}
            main = [k for k in keys if k not in mods]
            using = ", ".join(mods[k] for k in keys if k in mods)
            if len(main) != 1:
                raise RuntimeError("hotkey needs exactly one non-modifier key")
            osa(f'tell application "System Events" to keystroke '
                f'{json.dumps(main[0])} using {{{using}}}')
        else:
            xdotool("key", "+".join({"ctrl": "ctrl", "win": "super"}.get(k, k)
                                    for k in keys))
        return {"ok": True}
    if name == "wait":
        time.sleep(min(int(a["ms"]), 30000) / 1000)
        return {"ok": True}
    if name == "window_list":
        return window_list()
    if name == "window_focus":
        if IS_MAC:
            unsupported("window_focus", "use open_app with the app path/name on macOS.")
        if have("wmctrl"):
            run(["wmctrl", "-i", "-a", hex(int(a["hwnd"]))])
        else:
            xdotool("windowactivate", str(int(a["hwnd"])))
        return {"ok": True}
    if name in ("uia_tree", "uia_invoke", "wait_for_text"):
        unsupported(name, "UI Automation is Windows-only; use screenshot + coordinates.")
    if name == "clipboard_get":
        return {"text": clipboard_get()}
    if name == "clipboard_set":
        clipboard_set(str(a["text"])[:10000])
        return {"ok": True}
    if name == "batch_actions":
        results = []
        for act in a["actions"]:
            if act.get("tool") in ("batch_actions", "session_approve_chat",
                                   "session_request", "guide_show", "admin_request",
                                   "admin_approve_chat", "admin_run"):
                raise RuntimeError("nested/session/admin tool not allowed in batch")
            results.append(call_tool(act["tool"], act.get("arguments") or {}, agent))
        return {"results": results}
    if name == "wait_for_window":
        title, timeout = str(a["title"]).lower(), min(int(a.get("timeout_ms") or 10000), 60000)
        end = time.time() + timeout / 1000
        while time.time() < end:
            try:
                for w in window_list().get("windows", []):
                    if title in w["title"].lower():
                        return {"found": True, "window": w}
            except Exception:
                break
            time.sleep(0.5)
        return {"found": False}
    if name == "open_app":
        path = str(a["path"])
        cmd = ["open", path] if IS_MAC else ["xdg-open", path]
        subprocess.Popen(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        audit(name, path, agent)
        return {"ok": True}
    if name == "shell_run":
        cmd = str(a["command"])
        if re.search(r"(^|[;&|]\s*)(sudo|doas)\b", cmd):
            raise RuntimeError("elevation blocked in shell_run; owner types sudo themselves in their terminal (no admin flow on Linux/macOS yet)")
        dangerous = any(re.search(p, cmd) for p in settings()["dangerousPatterns"])
        if dangerous and not agent.get("dangerousDontAsk"):
            if not dangerous_dialog(agent, cmd):
                raise RuntimeError("dangerous command refused: owner said No / no dialog available")
            audit(name, "dangerous approved once", agent)
        timeout = min(int(a.get("timeout_ms") or 60000), 120000) / 1000
        audit(name, cmd, agent)
        try:
            r = subprocess.run(["/bin/sh", "-c", cmd], capture_output=True,
                               text=True, timeout=timeout,
                               cwd=a.get("cwd") or None)
            return {"exit": r.returncode, "stdout": r.stdout[:20000],
                    "stderr": r.stderr[:20000]}
        except subprocess.TimeoutExpired as e:
            return {"exit": None, "timeout": True,
                    "stdout": (e.stdout or b"").decode(errors="replace")[:20000] if isinstance(e.stdout, bytes) else (e.stdout or "")[:20000]}
    if name == "file_list":
        p = Path(str(a["path"])).expanduser()
        entries = [{"name": e.name, "dir": e.is_dir(),
                    "size": e.stat().st_size if e.is_file() else None}
                   for e in sorted(p.iterdir())[:500]]
        return {"path": str(p), "entries": entries}
    if name == "file_read":
        p = Path(str(a["path"])).expanduser()
        data = p.read_bytes()[:min(int(a.get("max_bytes") or 1000000), 1000000)]
        if b"\x00" in data:
            raise RuntimeError("binary file refused")
        return {"path": str(p), "content": data.decode(errors="replace")}
    if name == "file_write":
        assert_not_system(a["path"])
        p = Path(str(a["path"])).expanduser()
        content = str(a["content"])[:1000000]
        if a.get("create_parent"):
            p.parent.mkdir(parents=True, exist_ok=True)
        with p.open("a" if a.get("append") else "w") as fh:
            fh.write(content)
        audit(name, str(p), agent)
        return {"ok": True, "path": str(p)}
    if name == "file_delete":
        assert_not_system(a["path"])
        p = Path(str(a["path"])).expanduser()
        if a.get("permanent"):
            p.unlink() if p.is_file() else shutil.rmtree(p)
        else:
            trash = Path.home() / (".Trash" if IS_MAC else ".local/share/Trash/files")
            trash.mkdir(parents=True, exist_ok=True)
            dest = trash / p.name
            n = 1
            while dest.exists():
                dest = trash / f"{p.name}.{n}"
                n += 1
            shutil.move(str(p), str(dest))
        audit(name, str(p), agent)
        return {"ok": True}
    if name == "process_list":
        r = run(["ps", "-axo", "pid=,rss=,comm="])
        procs = []
        for line in r.stdout.splitlines():
            m = re.match(r"\s*(\d+)\s+(\d+)\s+(.*)", line)
            if m:
                procs.append({"pid": int(m.group(1)),
                              "rss_kb": int(m.group(2)), "name": m.group(3)})
        return {"processes": sorted(procs, key=lambda x: -x["rss_kb"])[:500]}
    if name == "process_kill":
        pid = int(a["pid"])
        if pid <= 1 or pid == os.getpid():
            raise RuntimeError("refusing to kill pid<=1 or the server itself")
        os.kill(pid, signal.SIGTERM)
        audit(name, str(pid), agent)
        return {"ok": True}
    if name in ("admin_request", "admin_approve_chat", "admin_run"):
        unsupported(name, "per-target admin flow is Windows-only for now; owner runs sudo themselves in their terminal.")
    raise RuntimeError(f"unknown tool: {name}")

def tool_defs():
    """MCP tool definitions shared by Linux/macOS server, stdio bridge
    (Glama/Docker/.mcpb) and, as embedded JSON, the Windows server.
    Every description states purpose, when to use / not use, safety and
    side effects, and the return shape; every parameter is described."""
    def p(type_, desc, **kw):
        d = {"type": type_, "description": desc}
        d.update(kw)
        return d
    def out(props, required=None):
        s = {"type": "object", "properties": props}
        if required:
            s["required"] = required
        return s
    def t(name, title, desc, props=None, required=None, output=None,
          read_only=False, destructive=False, idempotent=False):
        s = {"type": "object", "properties": props or {},
             "additionalProperties": False}
        if required:
            s["required"] = required
        d = {"name": name, "title": title, "description": desc,
             "inputSchema": s,
             "annotations": {"title": title, "readOnlyHint": read_only,
                             "destructiveHint": destructive,
                             "idempotentHint": idempotent,
                             "openWorldHint": False}}
        if output:
            d["outputSchema"] = output
        return d
    OK = out({"ok": p("boolean", "True when the action completed.")}, ["ok"])
    X = p("integer", "Horizontal pixel coordinate in the virtual screen (origin top-left; may be negative on multi-monitor Windows). Get bounds from screen_info first.")
    Y = p("integer", "Vertical pixel coordinate in the virtual screen (origin top-left; may be negative on multi-monitor Windows). Get bounds from screen_info first.")
    COORD = p("string", "Coordinate space for x/y fields on Windows: 'pixel' (default) or 'norm1000' (0-1000 scaled to the virtual screen). Ignored on Linux/macOS, which always use pixels.",
              enum=["pixel", "norm1000"], default="pixel")
    SHOT = p("boolean", "Windows only: append a JPEG screenshot after the action so you can verify the result (default true). Set false to save tokens when chaining actions; ignored on Linux/macOS.",
             default=True)
    HWND = p("integer", "Window handle id from window_list (hwnd field). Handles are only valid for the current desktop session; re-list windows if this fails.")
    PATH = p("string", "Absolute path on the owner's machine (e.g. C:\\Users\\owner\\notes.txt on Windows, /home/owner/notes.txt on Linux, /Users/owner/notes.txt on macOS). '~' is expanded on Linux/macOS.")
    TIMEOUT = p("integer", "Maximum time to wait in milliseconds before giving up (default 10000, capped at 60000).",
                minimum=0, maximum=60000, default=10000)
    return [
        t("session_status", "Check approval status",
          "Report whether this agent is currently approved, its mode (guide = AI points and owner clicks, control = full input/shell/files), platform, desktop-controller queue and tunnel state. Use first in every session and whenever a call returns LOCKED, to decide between session_request and proceeding. Read-only, no approval needed, never changes state; do not use it to request approval (that is session_request). Returns {approved, agent, mode, platform, controller, queue, tunnel}. Example: {} -> {\"approved\": false, \"mode\": \"control\", ...}.",
          output=out({"approved": p("boolean", "Whether the owner has approved this agent and approval has not expired."),
                      "agent": p("string", "This agent's paired name."),
                      "mode": p("string", "Approval mode: guide or control.", enum=["guide", "control"]),
                      "controller": p("string", "Id of the agent currently allowed desktop input, or null."),
                      "queue": p("array", "Agent ids waiting for desktop control, first-come first-served.", items={"type": "string"}),
                      "tunnel": p("object", "Tunnel mode/url info; the Quick Tunnel URL may change on restart.")},
                     ["approved", "agent", "mode"]),
          read_only=True, idempotent=True),
        t("session_request", "Request owner approval",
          "Ask the owner to approve this agent: shows an on-screen popup with the agent name and purpose, where the owner picks Guide-only or Control plus a duration (30m/2h/8h/forever); default is No and timeout means No. Use when session_status shows approved=false and the owner is at the machine; do not call repeatedly or to extend a live approval. Side effect: interrupts the owner with a popup and audit-logs the decision; grants nothing until the owner clicks Yes. Returns {pending, approved, note} or {pending:false, approved:true, duration, mode}. Example: {\"purpose\": \"organise Downloads folder\"}.",
          {"purpose": p("string", "Short plain-language reason shown to the owner in the popup, e.g. 'fix the printer settings'. Max 300 characters; be specific, the owner decides from this text.",
                        maxLength=300, examples=["organise the Downloads folder"])},
          output=out({"pending": p("boolean", "True if the popup is shown / no dialog was available and approval is still outstanding."),
                      "approved": p("boolean", "Whether this agent is approved after the request."),
                      "note": p("string", "Human-readable next step, e.g. owner said No or approve in chat."),
                      "mode": p("string", "Granted mode when approved: guide or control.", enum=["guide", "control"])}),
          idempotent=False),
        t("session_approve_chat", "Record chat approval",
          "Record an approval the owner already gave in chat (outside this server), granting this agent guide or control mode for 30/120/480 minutes or forever. Use only after the owner explicitly approved in the conversation, quoting their chosen duration/mode; never call it to approve yourself or as a substitute for session_request when the owner is present. Side effect: unlocks tools for this agent and audit-logs a chat approval; revocable any time via session_revoke or the GUI. Returns {approved:true, forever, mode}. Example: {\"duration_minutes\": 120, \"mode\": \"guide\"}.",
          {"duration_minutes": p("integer", "Approval length in minutes; only 30, 120 or 480 are accepted (default 120). Ignored when forever=true.",
                                 enum=[30, 120, 480], default=120),
           "forever": p("boolean", "True for a permanent trusted approval until the owner revokes it in settings (default false). Only use if the owner explicitly chose forever.", default=False),
           "mode": p("string", "guide = AI points, owner clicks, input/shell/file-write blocked; control = full access. Defaults to the agent's current mode.",
                     enum=["guide", "control"])},
          output=out({"approved": p("boolean", "Always true on success."),
                      "forever": p("boolean", "Whether the approval is permanent."),
                      "mode": p("string", "Granted mode: guide or control.", enum=["guide", "control"])},
                     ["approved", "mode"])),
        t("session_revoke", "Revoke approval and lock",
          "Immediately revoke this agent's approval and lock the desktop (orange frame/cursor disappear, queued control is released). Use when the task is finished, the owner says stop, or anything looks wrong; it is the safe exit and needs no approval itself. Side effect: all non-session tools return LOCKED until a new approval; does not unpair the agent or delete its token. Idempotent: revoking twice is harmless. Returns {approved:false}. Example: {}.",
          output=out({"approved": p("boolean", "Always false after revoking.")}, ["approved"]),
          idempotent=True),
        t("screen_info", "Get screen size and monitors",
          "Return the virtual-screen bounds and each monitor's rectangle so coordinates for screenshot/click/guide_show are correct, including negative origins on multi-monitor Windows. Use once before the first coordinate-based action and after display changes; not a substitute for screenshot (it shows no pixels). Read-only; requires approval (allowed in guide mode). Returns {x, y, width, height, monitors:[{x,y,width,height,primary}]}. Example: {} -> {\"width\": 1920, \"height\": 1080, ...}.",
          output=out({"x": p("integer", "Virtual-screen left edge in pixels."),
                      "y": p("integer", "Virtual-screen top edge in pixels."),
                      "width": p("integer", "Virtual-screen width in pixels."),
                      "height": p("integer", "Virtual-screen height in pixels."),
                      "monitors": p("array", "Per-monitor rectangles with primary flag.", items={"type": "object"})},
                     ["width", "height"]),
          read_only=True, idempotent=True),
        t("guide_show", "Show on-screen guide steps",
          "Show a step-by-step on-screen guide: the AI points with a coloured box, label, orange AI cursor and step card, and the owner clicks themselves (click = blue, copy = green, paste = yellow, drag = orange, type = purple, look = grey). Use in guide mode, or in control mode when the owner should perform sensitive steps personally; do not use for actions you are approved to do directly (click/type_text are faster). Safety: requires approval like screenshot, never clicks by itself except a single owner-pressed 'Do this step', and steps marked dangerous can never be auto-clicked. Poll guide_status for progress/help requests. Returns {ok, guide_id, total, index, status}. Example: {\"title\":\"Save the file\",\"steps\":[{\"x\":100,\"y\":50,\"w\":80,\"h\":30,\"label\":\"Click Save\",\"action\":\"click\",\"why\":\"writes the document\"}]}.",
          {"title": p("string", "Short guide title shown on the step card, e.g. 'Connect the printer'."),
           "steps": p("array", "Ordered steps shown one at a time. Coordinates are pixels from screenshot/screen_info; keep boxes tight around the target control.",
                      minItems=1,
                      items={"type": "object", "additionalProperties": False,
                             "properties": {
                                 "x": p("integer", "Left edge of the highlight box in pixels."),
                                 "y": p("integer", "Top edge of the highlight box in pixels."),
                                 "w": p("integer", "Highlight box width in pixels; must be > 0.", minimum=1),
                                 "h": p("integer", "Highlight box height in pixels; must be > 0.", minimum=1),
                                 "label": p("string", "Instruction shown to the owner, e.g. 'Click Save'."),
                                 "action": p("string", "What the owner does: click, copy, paste, drag, type or look (sets the box colour).",
                                             enum=["click", "copy", "paste", "drag", "type", "look"], default="click"),
                                 "why": p("string", "Optional one-line reason shown under the label, e.g. 'so the file is not lost'."),
                                 "dangerous": p("boolean", "True for destructive/irreversible steps: 'Do this step' is disabled and only the owner can click (default false).", default=False),
                                 "until_key": p("string", "Optional key name (e.g. 'enter') that also completes this step when the owner presses it.")},
                             "required": ["x", "y", "w", "h"]})},
          ["steps"],
          output=out({"ok": p("boolean", "True when the guide overlay is showing."),
                      "guide_id": p("string", "Id of this guide instance."),
                      "total": p("integer", "Number of steps."),
                      "index": p("integer", "Current step index, 0-based."),
                      "status": p("string", "showing, done, closed or help_requested.")})),
        t("guide_next", "Advance guide to next step",
          "Advance the active guide to the next step, or finish it after the last step. Use when the owner says they did the step but auto-detection missed it, or to skip a step; do not use to rush the owner past a dangerous step they have not confirmed. Side effect: changes only the overlay, never clicks anything. Requires approval. Returns {ok, index, total, status} where status becomes done at the end. Example: {}.",
          output=out({"ok": p("boolean", "True when advanced."),
                      "index": p("integer", "New current step index, 0-based."),
                      "total": p("integer", "Number of steps."),
                      "status": p("string", "showing or done.")})),
        t("guide_close", "Close the guide overlay",
          "Close the active guide overlay and remove its box, cursor and step card. Use when the owner asks to stop, the task changed, or before showing a replacement guide. Side effect: overlay only, no desktop input; safe and idempotent (closing with no guide active is fine). Requires approval. Returns {ok, status}. Example: {}.",
          output=out({"ok": p("boolean", "True when closed."),
                      "status": p("string", "closed or unknown.")}),
          idempotent=True),
        t("guide_status", "Check guide progress",
          "Report guide progress: whether a guide is active, current step index/total, and status (showing, done, closed, or help_requested when the owner pressed Help on a step). Use to poll after guide_show instead of guessing, and react to help_requested by explaining or re-guiding that step. Read-only; requires approval (allowed in guide mode). Returns {active, index, total, status, guide_id}. Example: {} -> {\"active\": true, \"index\": 1, \"total\": 3, \"status\": \"showing\"}.",
          output=out({"active": p("boolean", "Whether a guide is currently showing."),
                      "index": p("integer", "Current step index, 0-based."),
                      "total": p("integer", "Number of steps."),
                      "status": p("string", "showing, done, closed, help_requested or unknown.")}),
          read_only=True, idempotent=True),
        t("screenshot", "Take a screenshot",
          "Capture a JPEG screenshot of the full virtual screen or one rectangular region, returned as base64 image content. Use to see the desktop before acting and to verify results; prefer a tight region (x/y/w/h) or window_screenshot to save tokens, and uia_tree on Windows when you need exact control names instead of pixels. Privacy: requires approval (allowed in guide mode) and shows whatever is on screen, so do not capture more than the task needs. Returns image/jpeg content plus {mime}. Example: {\"x\":0,\"y\":0,\"w\":1280,\"h\":720} for the top-left region; {} for full screen.",
          {"x": p("integer", "Region left edge in pixels; omit x/y/w/h for the full screen."),
           "y": p("integer", "Region top edge in pixels."),
           "w": p("integer", "Region width in pixels; must be > 0 when given.", minimum=1),
           "h": p("integer", "Region height in pixels; must be > 0 when given.", minimum=1),
           "scale": p("number", "Windows only: resize factor 0.1-2.0 applied to the capture (default: fit max_width). Ignored on Linux/macOS.",
                      minimum=0.1, maximum=2),
           "quality": p("integer", "Windows only: JPEG quality 1-100 (default 70). Ignored on Linux/macOS.",
                        minimum=1, maximum=100, default=70),
           "max_width": p("integer", "Windows only: downscale so width is at most this many pixels (default 1280). Ignored on Linux/macOS.",
                          minimum=1, default=1280)},
          output=out({"mime": p("string", "Image MIME type, image/jpeg."),
                      "image": p("string", "Base64 JPEG data (also delivered as image content).")}),
          read_only=True),
        t("window_screenshot", "Screenshot one window",
          "Capture a JPEG screenshot of a single window identified by its hwnd from window_list. Use when one app matters and a full screenshot would waste tokens or expose unrelated windows; use screenshot for regions/menus/popups outside that window. Not available on macOS (use screenshot region there). Privacy: requires approval (allowed in guide mode). Returns image/jpeg content plus {mime, window}. Example: {\"hwnd\": 123456}.",
          {"hwnd": HWND,
           "scale": p("number", "Windows only: resize factor 0.1-2.0 (default: fit max_width).", minimum=0.1, maximum=2),
           "quality": p("integer", "Windows only: JPEG quality 1-100 (default 70).", minimum=1, maximum=100, default=70),
           "max_width": p("integer", "Windows only: downscale to at most this width in pixels (default 1280).", minimum=1, default=1280)},
          ["hwnd"],
          output=out({"mime": p("string", "Image MIME type, image/jpeg."),
                      "window": p("object", "The captured window's title/process/bounds.")}),
          read_only=True),
        t("cursor_pos", "Get cursor position",
          "Return the current mouse cursor position in pixels. Use to confirm where the pointer ended up after mouse_move/drag, or to avoid fighting the owner for the mouse; screenshot is better when you need visual context. Read-only; requires approval (allowed in guide mode). Not available on macOS. Returns {x, y}. Example: {} -> {\"x\": 640, \"y\": 360}.",
          output=out({"x": p("integer", "Cursor x in pixels."), "y": p("integer", "Cursor y in pixels.")},
                     ["x", "y"]),
          read_only=True),
        t("mouse_move", "Move the mouse cursor",
          "Move the mouse cursor to pixel coordinates without clicking, e.g. to hover a menu or position before scroll. Use click with x/y instead when the goal is a click. Control mode only, requires approval and desktop-controller turn (another agent controlling returns QUEUED); the orange AI cursor/frame shows while controlling. Returns {ok:true}. Example: {\"x\": 640, \"y\": 360}.",
          {"x": X, "y": Y, "coord_space": COORD, "return_screenshot": SHOT},
          ["x", "y"], output=OK),
        t("click", "Click the mouse",
          "Click left/right/middle mouse button, optionally moving to x/y first and optionally double-clicking. Use for buttons, links and selecting items after locating them with screenshot or uia_tree; use uia_invoke on Windows for named controls when coordinates are unreliable, and guide_show when the owner should click. Control mode only, requires approval and controller turn; a click can trigger destructive actions in the target app, so verify the target first. Returns {ok, button, double}. Example: {\"x\": 640, \"y\": 360, \"button\": \"left\"} or {\"x\": 200, \"y\": 100, \"double\": true} to open a file.",
          {"x": p("integer", "Click x in pixels; omit both x and y to click at the current cursor position."),
           "y": p("integer", "Click y in pixels; omit both x and y to click at the current cursor position."),
           "button": p("string", "Mouse button to click (default left). Middle click is unavailable on macOS.",
                       enum=["left", "right", "middle"], default="left"),
           "double": p("boolean", "True for a double-click, e.g. opening files/icons (default false).", default=False),
           "coord_space": COORD, "return_screenshot": SHOT},
          output=out({"ok": p("boolean", "True when the click was sent."),
                      "button": p("string", "Button clicked.", enum=["left", "right", "middle"]),
                      "double": p("boolean", "Whether it was a double-click.")}, ["ok"])),
        t("drag", "Drag with the mouse",
          "Press the left mouse button at (x1,y1), move to (x2,y2) and release: drag files, sliders, selections and window edges. Use click for simple activation and scroll for page scrolling. Control mode only, requires approval and controller turn; dropping can move/delete items in the target app, so screenshot before and after. Returns {ok:true}. Example: {\"x1\": 100, \"y1\": 200, \"x2\": 400, \"y2\": 200}.",
          {"x1": p("integer", "Drag start x in pixels."), "y1": p("integer", "Drag start y in pixels."),
           "x2": p("integer", "Drag end x in pixels."), "y2": p("integer", "Drag end y in pixels."),
           "coord_space": COORD, "return_screenshot": SHOT},
          ["x1", "y1", "x2", "y2"], output=OK),
        t("scroll", "Scroll the mouse wheel",
          "Scroll the mouse wheel by a number of notches at the cursor or at x/y: positive scrolls up, negative down. Use to reveal off-screen content before screenshot; use key_press pageup/pagedown where wheel scrolling does not work (and on macOS, where scroll is unsupported). Control mode only, requires approval and controller turn. Returns {ok:true}. Example: {\"amount\": -5, \"x\": 640, \"y\": 400} scrolls down 5 notches over that point.",
          {"amount": p("integer", "Wheel notches: positive = up, negative = down, e.g. -5. Must be non-zero."),
           "x": p("integer", "Optional x to hover before scrolling; omit to scroll at the current cursor."),
           "y": p("integer", "Optional y to hover before scrolling."),
           "coord_space": COORD, "return_screenshot": SHOT},
          ["amount"], output=OK),
        t("type_text", "Type text",
          "Type Unicode text into the focused control as keystrokes (max 2000 characters per call). Use for form fields, documents and search boxes after click/window_focus puts focus in the right place; use clipboard_set + hotkey ctrl+v for long text, and shell_run/file_write for file contents instead of typing them. Control mode only, requires approval and controller turn; text goes to whatever has focus, so verify focus first and never type passwords the owner has not provided for this task. Audit-logged by length only. Returns {ok:true}. Example: {\"text\": \"hello world\"}.",
          {"text": p("string", "Exact text to type, including punctuation and newlines. Max 2000 characters.",
                     maxLength=2000, examples=["hello world"]),
           "return_screenshot": SHOT},
          ["text"], output=OK),
        t("key_press", "Press one key",
          "Press and release a single key such as enter, esc, tab, space, arrows, f5 or a single character. Use for confirming dialogs, navigation and shortcuts that are one key; use hotkey for modifier combinations and type_text for strings. Control mode only, requires approval and controller turn; enter/esc can confirm or cancel dialogs, so screenshot first when unsure. Returns {ok:true}. Example: {\"key\": \"enter\"}.",
          {"key": p("string", "Key name, case-insensitive: enter, esc, tab, space, backspace, delete, up/down/left/right, home, end, pageup, pagedown, f1-f12, or one character like 'a'.",
                    examples=["enter", "esc", "f5"]),
           "return_screenshot": SHOT},
          ["key"], output=OK),
        t("hotkey", "Press a key combination",
          "Press a modifier key combination such as Ctrl+C, Ctrl+V, Alt+Tab or Cmd+S (win maps to Super/Command). Use for app shortcuts; use key_press for a single key and type_text for literal text. Control mode only, requires approval and controller turn; combinations like Ctrl+W/Alt+F4 close things, so check focus first. Returns {ok:true}. Example: {\"keys\": [\"ctrl\", \"c\"]} copies the selection.",
          {"keys": p("array", "Keys pressed together: modifiers (ctrl, alt, shift, cmd/win) plus exactly one main key, 1-5 items total.",
                     minItems=1, maxItems=5, items={"type": "string"}, examples=[["ctrl", "c"]]),
           "return_screenshot": SHOT},
          ["keys"], output=OK),
        t("wait", "Wait",
          "Pause for a number of milliseconds (max 30000) to let an app load, an animation finish or a dialog appear. Prefer wait_for_window/wait_for_text when waiting for a specific thing, since they return as soon as it appears; use wait only for fixed short delays. No desktop side effect; requires approval (allowed in guide mode). Returns {ok:true} after the delay. Example: {\"ms\": 1500}.",
          {"ms": p("integer", "Delay in milliseconds, 0-30000.", minimum=0, maximum=30000, examples=[1500])},
          ["ms"], output=OK, idempotent=True),
        t("window_list", "List open windows",
          "List visible windows (Windows/Linux) or running apps (macOS) with title, process, hwnd and bounds. Use to find the hwnd for window_focus/window_screenshot and to check whether an app is already open before open_app. Read-only; requires approval (allowed in guide mode). Returns {windows:[{hwnd,title,process,x,y,w,h}]}. Example: {} -> {\"windows\": [{\"hwnd\": 123456, \"title\": \"Notepad\", ...}]}.",
          output=out({"windows": p("array", "Visible windows/apps with hwnd, title, process and bounds.",
                                   items={"type": "object"})}, ["windows"]),
          read_only=True),
        t("window_focus", "Focus a window",
          "Bring the window with the given hwnd (from window_list) to the foreground and give it keyboard focus. Use before type_text/key_press/hotkey so input lands in the right app; on macOS this is unsupported, use open_app with the app path instead. Control mode only, requires approval and controller turn. Returns {ok:true}, or an error if the window no longer exists (re-list windows). Example: {\"hwnd\": 123456}.",
          {"hwnd": HWND, "return_screenshot": SHOT},
          ["hwnd"], output=OK),
        t("uia_tree", "Inspect UI Automation tree (Windows)",
          "Windows only: return the UI Automation element tree of the foreground window (names, control types, bounds) up to a depth. Use to find exact control names for uia_invoke/wait_for_text when screenshot coordinates are ambiguous; on Linux/macOS it returns an unsupported error, use screenshot + coordinates there. Read-only; requires approval. Returns a nested {name, type, bounds, children} tree. Example: {\"depth\": 4}.",
          {"depth": p("integer", "Maximum tree depth, 1-6 (default 4). Deeper is slower and noisier.",
                      minimum=1, maximum=6, default=4)},
          output=out({"name": p("string", "Foreground window / root element name."),
                      "children": p("array", "Child UI elements, nested.", items={"type": "object"})}),
          read_only=True),
        t("uia_invoke", "Invoke a UI element by name (Windows)",
          "Windows only: invoke (activate) the UI Automation element with the exact name in the foreground window, falling back to clicking its centre. Use for named buttons/menu items from uia_tree when pixel coordinates may shift; use click for unnamed/canvas UI. Control mode only, requires approval and controller turn; invoking can trigger destructive actions, so confirm the element name first. On Linux/macOS returns unsupported. Returns {ok, via: invoke|click}. Example: {\"name\": \"Save\"}.",
          {"name": p("string", "Exact accessible name of the element, as shown by uia_tree, e.g. 'Save'. Case-sensitive.",
                     examples=["Save"]),
           "return_screenshot": SHOT},
          ["name"],
          output=out({"ok": p("boolean", "True when invoked."),
                      "via": p("string", "invoke (UIA pattern) or click (centre-click fallback).", enum=["invoke", "click"])}, ["ok"])),
        t("clipboard_get", "Read clipboard text",
          "Return the current clipboard text. Use after hotkey ctrl+c to read a selection, or to check what the owner copied for you; do not use it to snoop unrelated clipboard contents. Privacy: requires approval, control mode, and by owner setting usually only the controlling agent may read it; contents may be sensitive and are not audit-logged. Returns {text}. Example: {} -> {\"text\": \"copied text\"}.",
          output=out({"text": p("string", "Clipboard text, empty string if none/non-text.")}, ["text"]),
          read_only=True),
        t("clipboard_set", "Set clipboard text",
          "Replace the clipboard contents with text (max 10000 characters), typically followed by hotkey ctrl+v to paste. Use for long or exact text that type_text would mangle; remember it overwrites whatever the owner had copied. Control mode only, requires approval and controller turn, subject to the owner's clipboard setting. Returns {ok:true}. Example: {\"text\": \"https://example.com\"}.",
          {"text": p("string", "Text to place on the clipboard. Max 10000 characters.", maxLength=10000)},
          ["text"], output=OK),
        t("batch_actions", "Run a sequence of actions",
          "Run 1-50 tool calls in order in one request (e.g. click, type_text, key_press) and return all results, with a final screenshot on Windows. Use for predictable multi-step input to save round-trips; use single calls when each step depends on seeing the previous result. Safety: every action is checked as if called directly (approval, guide mode, controller turn); session, guide_show, admin and nested batch_actions are refused inside a batch, and a failure stops the sequence. Returns {results:[...]} in action order. Example: {\"actions\":[{\"tool\":\"click\",\"arguments\":{\"x\":100,\"y\":50}},{\"tool\":\"type_text\",\"arguments\":{\"text\":\"hi\"}}]}.",
          {"actions": p("array", "Ordered actions, each {tool, arguments} using this server's tool names. 1-50 items.",
                        minItems=1, maxItems=50,
                        items={"type": "object", "additionalProperties": False,
                               "properties": {
                                   "tool": p("string", "Tool name to call, e.g. click. Session/admin/guide_show/batch_actions are not allowed."),
                                   "arguments": p("object", "Arguments object for that tool, same schema as a direct call.")},
                               "required": ["tool"]}),
           "return_screenshot": p("boolean", "Windows only: append a screenshot after the last action (default true).", default=True)},
          ["actions"],
          output=out({"results": p("array", "Per-action results in order.", items={"type": "object"})}, ["results"])),
        t("wait_for_text", "Wait for UI text (Windows)",
          "Windows only: poll the foreground window's UI Automation tree until an element with the exact name appears or the timeout expires. Use after opening a dialog/menu instead of a fixed wait; use wait_for_window for new windows and screenshot polling on Linux/macOS (unsupported there). Read-only; requires approval. Returns {found, name} or {found:false} on timeout (not an error). Example: {\"text\": \"Save\", \"timeout_ms\": 5000}.",
          {"text": p("string", "Exact accessible element name to wait for, e.g. 'Save'.", examples=["Save"]),
           "timeout_ms": TIMEOUT},
          ["text"],
          output=out({"found": p("boolean", "Whether the element appeared before timeout.")}, ["found"]),
          read_only=True),
        t("wait_for_window", "Wait for a window title",
          "Poll the window list until a window whose title contains the given text appears or the timeout expires. Use after open_app or an action that opens a dialog, instead of a fixed wait; use wait_for_text (Windows) for controls inside a window. Read-only; requires approval. Returns {found:true, window} or {found:false} on timeout (not an error). Example: {\"title\": \"Notepad\", \"timeout_ms\": 10000}.",
          {"title": p("string", "Case-insensitive substring of the window title, e.g. 'Notepad'.", examples=["Notepad"]),
           "timeout_ms": TIMEOUT},
          ["title"],
          output=out({"found": p("boolean", "Whether a matching window appeared before timeout."),
                      "window": p("object", "The matched window (hwnd/title/process/bounds) when found.")}, ["found"]),
          read_only=True),
        t("open_app", "Open an app or file",
          "Open an application or file by absolute path with the OS default handler (no shell involved), e.g. launching Notepad or a document. Use window_list first to avoid duplicate instances, and shell_run when you need command-line arguments or output. Control mode only, requires approval and controller turn; audit-logged; opening executables runs code as the owner (non-admin), so only open paths the task calls for. Returns {ok:true} once launched (use wait_for_window to confirm). Example: {\"path\": \"C:\\\\Windows\\\\System32\\\\notepad.exe\"}.",
          {"path": PATH, "return_screenshot": SHOT},
          ["path"], output=OK),
        t("shell_run", "Run a shell command",
          "Run a non-admin shell command (PowerShell on Windows, /bin/sh on Linux/macOS) and return exit code, stdout and stderr. Use for system info, file operations and CLI tools; prefer file_* tools for simple file access and open_app for GUI apps. Safety: control mode + approval required, audit-logged, elevation (sudo/RunAs) is blocked (use the admin_* flow on Windows), and commands matching the owner's dangerous-pattern list need extra on-screen approval unless the owner set don't-ask-again for this agent. Output is capped at 20000 characters per stream. Returns {exit, stdout, stderr} or {exit:null, timeout:true, stdout}. Example: {\"command\": \"Get-Date\"} on Windows, {\"command\": \"ls ~/Documents\"} on Linux/macOS.",
          {"command": p("string", "Complete command line for the platform shell. Quote paths with spaces. No sudo/elevation; dangerous patterns trigger an owner approval popup.",
                        examples=["ls ~/Documents", "Get-ChildItem $HOME\\Documents"]),
           "timeout_ms": p("integer", "Kill the command after this many milliseconds (default 60000, capped at 120000).",
                           minimum=0, maximum=120000, default=60000),
           "cwd": p("string", "Working directory for the command; defaults to the server's directory. Use an absolute path.")},
          ["command"],
          output=out({"exit": p("integer", "Process exit code, null on timeout."),
                      "stdout": p("string", "Standard output, capped at 20000 characters."),
                      "stderr": p("string", "Standard error, capped at 20000 characters."),
                      "timeout": p("boolean", "True if the command was killed for exceeding timeout_ms.")}),
          destructive=True),
        t("file_list", "List a directory",
          "List up to 500 entries of a directory with name, type, size and modified time. Use to explore before file_read/file_write and to confirm a file exists; use shell_run only for recursive search or filtering. Read-only; requires approval, control mode. Returns {path, entries:[{name, dir/type, size}]}. Example: {\"path\": \"/home/owner/Documents\"}.",
          {"path": PATH},
          ["path"],
          output=out({"path": p("string", "Directory that was listed."),
                      "entries": p("array", "Entries (max 500) with name, dir/type and size.", items={"type": "object"})},
                     ["entries"]),
          read_only=True, idempotent=True),
        t("file_read", "Read a text file",
          "Read a text file (up to 1 MB) and return its content; binary files are refused. Use for configs, notes and logs; use file_list first if unsure of the name, and shell_run for searching inside many files. Read-only; requires approval, control mode; contents may be private, read only what the task needs. Returns {path, content}. Example: {\"path\": \"/home/owner/notes.txt\"}.",
          {"path": PATH,
           "max_bytes": p("integer", "Read at most this many bytes from the start (default and cap 1000000).",
                          minimum=1, maximum=1000000, default=1000000)},
          ["path"],
          output=out({"path": p("string", "File that was read."),
                      "content": p("string", "File text (truncated at max_bytes).")}, ["content"]),
          read_only=True, idempotent=True),
        t("file_write", "Write a text file",
          "Write or append text to a file (max 1 MB per call), creating parent folders only when create_parent=true. Use for notes, configs and generated documents; read the file first before overwriting, and prefer append for logs. Safety: control mode + approval, audit-logged, system directories (Windows/Program Files, /etc, /usr, ...) are blocked and need the admin flow; overwriting is destructive and not undoable. Returns {ok, path}. Example: {\"path\": \"/home/owner/notes.txt\", \"content\": \"hello\\n\", \"append\": true}.",
          {"path": PATH,
           "content": p("string", "Exact text to write. Max 1000000 characters; split larger content into appends.", maxLength=1000000),
           "append": p("boolean", "True to append to the existing file, false (default) to replace it entirely.", default=False),
           "create_parent": p("boolean", "True to create missing parent directories (default false, missing parents error).", default=False)},
          ["path", "content"],
          output=out({"ok": p("boolean", "True when written."), "path": p("string", "File written.")}, ["ok"]),
          destructive=True),
        t("file_delete", "Delete a file or folder",
          "Delete a file or folder to the Recycle Bin/Trash by default, or permanently when permanent=true. Use only for paths the owner asked to remove; verify with file_list first and prefer the trash (recoverable) over permanent. Safety: control mode + approval, audit-logged, system directories are blocked; permanent deletion is irreversible. Returns {ok:true}. Example: {\"path\": \"/home/owner/Downloads/old.zip\"}.",
          {"path": PATH,
           "permanent": p("boolean", "False (default) moves to Recycle Bin/Trash; true deletes permanently and cannot be undone.", default=False)},
          ["path"], output=OK, destructive=True),
        t("process_list", "List processes",
          "List up to 500 running processes sorted by memory use, with pid, name and memory. Use to check whether an app is running or hung before process_kill/open_app; use window_list for visible windows. Read-only; requires approval, control mode. Returns {processes:[{pid, name, rss_kb/memory}]}. Example: {}.",
          output=out({"processes": p("array", "Processes (max 500) sorted by memory, with pid and name.",
                                     items={"type": "object"})}, ["processes"]),
          read_only=True),
        t("process_kill", "Kill a process",
          "Terminate a non-admin process by pid from process_list (SIGTERM on Linux/macOS). Use only for hung/unwanted apps the owner wants closed; prefer closing the window normally so the app can save. Safety: control mode + approval, audit-logged, critical system processes and the server itself are refused; unsaved work in the target may be lost. Returns {ok:true}. Example: {\"pid\": 4321}.",
          {"pid": p("integer", "Process id from process_list. Must be > 1 and not the standby-cua server itself.",
                    minimum=2, examples=[4321])},
          ["pid"], output=OK, destructive=True),
        t("admin_request", "Request one-time admin (Windows)",
          "Windows only: request one-time administrator rights for one exact app path or one exact shell command. Shows the owner a popup with target + reason (default No, 5-second cooldown before Yes); a Yes creates a single-use grant bound to that exact target, valid 10 minutes, consumed by admin_run, and the owner still presses the UAC prompt. Use only when a task truly needs elevation and shell_run/open_app (non-admin) cannot do it; never request broad or vague targets. On Linux/macOS returns unsupported (owner runs sudo themselves). Returns {granted, hash, expires, single_use} or pending/denied note. Example: {\"kind\":\"app\",\"target\":\"C:\\\\Tools\\\\setup.exe\",\"reason\":\"install the printer driver\"}.",
          {"kind": p("string", "app = run one executable elevated; shell = run one PowerShell command elevated.", enum=["app", "shell"]),
           "target": p("string", "Exact absolute app path (kind=app) or exact command line (kind=shell). The grant only works for this exact string."),
           "reason": p("string", "Plain-language reason shown to the owner in the popup, e.g. 'install the printer driver'.")},
          ["kind", "target", "reason"],
          output=out({"granted": p("boolean", "Whether a one-time grant was created."),
                      "hash": p("string", "Grant hash binding kind+target, needed for admin_approve_chat."),
                      "expires": p("string", "Grant expiry time (10 minutes)."),
                      "pending": p("boolean", "True while waiting for the owner popup decision.")})),
        t("admin_approve_chat", "Record chat admin approval (Windows)",
          "Windows only: record that the owner approved this exact admin target in chat, creating the same single-use 10-minute grant as the admin_request popup. Use only after admin_request returned a hash and the owner explicitly approved that exact kind+target in conversation; never to approve yourself. The owner still presses UAC in admin_run. On Linux/macOS returns unsupported. Returns {granted:true, hash, expires, single_use:true}. Example: {\"kind\":\"app\",\"target\":\"C:\\\\Tools\\\\setup.exe\",\"hash\":\"<from admin_request>\"}.",
          {"kind": p("string", "Must match the admin_request kind.", enum=["app", "shell"]),
           "target": p("string", "Must match the exact admin_request target string."),
           "hash": p("string", "Hash returned by admin_request for this kind+target."),
           "reason": p("string", "Optional reason recorded in the audit log.")},
          ["kind", "target", "hash"],
          output=out({"granted": p("boolean", "True when the grant was created."),
                      "hash": p("string", "Grant hash."),
                      "expires": p("string", "Grant expiry time (10 minutes)."),
                      "single_use": p("boolean", "Always true; grant is consumed by one admin_run.")})),
        t("admin_run", "Run with one-time admin grant (Windows)",
          "Windows only: consume a one-time admin grant (from admin_request popup Yes or admin_approve_chat) to run that exact app/command elevated via RunAs; the owner still sees and presses the Windows UAC prompt, and the grant is deleted whether or not UAC is accepted. Use immediately after a grant is created (10-minute expiry) with the identical kind+target; use open_app/shell_run for anything non-admin. On Linux/macOS returns unsupported. Returns {ok, kind, target, note}. Example: {\"kind\":\"app\",\"target\":\"C:\\\\Tools\\\\setup.exe\"}.",
          {"kind": p("string", "Must match the granted kind.", enum=["app", "shell"]),
           "target": p("string", "Must match the granted exact app path or command line.")},
          ["kind", "target"],
          output=out({"ok": p("boolean", "True when the elevated launch was started (UAC still the owner's)."),
                      "kind": p("string", "app or shell.", enum=["app", "shell"]),
                      "target": p("string", "Target that was launched."),
                      "note": p("string", "Reminder that UAC is the owner's and the grant was consumed.")}, ["ok"]),
          destructive=True),
    ]


# ---------- HTTP ----------
class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def send_json(self, obj, code=200):
        body = json.dumps(obj).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        if self.path == "/health":
            self.send_json({"ok": True, "version": VERSION,
                            "platform": platform.system(),
                            "approved": any(approved(a) for a in agents()),
                            "tunnel": tunnel_info()})
        else:
            self.send_json({"error": "GET /health, POST /pair or /mcp"}, 404)

    def do_POST(self):
        length = int(self.headers.get("Content-Length") or 0)
        raw = self.rfile.read(length) if length else b"{}"
        try:
            payload = json.loads(raw or b"{}")
        except Exception:
            return self.send_json({"error": "bad JSON"}, 400)
        with LOCK:
            if self.path == "/pair":
                return self.pair(payload)
            if self.path != "/mcp":
                return self.send_json({"error": "POST /mcp or /pair only"}, 404)
            agent = resolve_agent(self.headers.get("X-CUA-Token"))
            if not agent:
                return self.send_json(
                    {"error": "bad token: pair first (owner runs cua-server.py pair-code -> POST /pair)"}, 401)
            method = payload.get("method", "")
            if method.startswith("notifications/"):
                self.send_response(202)
                self.end_headers()
                return
            try:
                if method == "initialize":
                    ti = tunnel_info()
                    result = {"protocolVersion": "2025-03-26",
                              "capabilities": {"tools": {}},
                              "serverInfo": {"name": "standby-cua", "version": VERSION},
                              "instructions": (f"Locked until owner approves. Platform={platform.system()}. "
                                               f"Tunnel mode={ti['mode']} url={ti['url']}. {ti['note']}")}
                elif method == "ping":
                    result = {}
                elif method == "tools/list":
                    result = {"tools": tool_defs()}
                elif method == "tools/call":
                    name = payload["params"]["name"]
                    args = payload["params"].get("arguments") or {}
                    audit(name, "", agent)
                    r = call_tool(name, args, agent)
                    if isinstance(r, dict) and "image" in r:
                        content = [{"type": "image", "data": r["image"],
                                    "mimeType": r.get("mime", "image/jpeg")},
                                   {"type": "text", "text": json.dumps(
                                       {k: v for k, v in r.items() if k != "image"})}]
                    else:
                        content = [{"type": "text", "text": json.dumps(r)}]
                    result = {"content": content}
                else:
                    raise RuntimeError(f"unknown method: {method}")
                self.send_json({"jsonrpc": "2.0", "id": payload.get("id"),
                                "result": result})
            except Exception as e:
                self.send_json({"jsonrpc": "2.0", "id": payload.get("id"),
                                "error": {"code": -32000, "message": str(e)}})

    def pair(self, payload):
        code, name = str(payload.get("code") or ""), str(payload.get("agent_name") or "")
        if not re.fullmatch(r"\d{6}", code):
            return self.send_json({"error": "code must be 6 digits"}, 400)
        if not name or len(name) > 60:
            return self.send_json({"error": "agent_name required, cap 60"}, 400)
        pair = read_json("pairing.json", None)
        if not pair:
            return self.send_json({"error": "no pairing code active: owner runs cua-server.py pair-code"}, 401)
        if (parse_iso(pair.get("expires")) or now()) <= now():
            (HOME / "pairing.json").unlink(missing_ok=True)
            return self.send_json({"error": "pairing code expired (10 min)"}, 401)
        if sha(f"{pair['salt']}:{code}") != pair["codeHash"]:
            pair["attempts"] = int(pair.get("attempts", 0)) + 1
            if pair["attempts"] >= 5:
                (HOME / "pairing.json").unlink(missing_ok=True)
                audit("pair", f"code invalidated after 5 wrong attempts (name={name})")
                return self.send_json({"error": "pairing code invalidated after 5 wrong attempts"}, 401)
            write_json("pairing.json", pair)
            return self.send_json({"error": f"wrong pairing code (attempt {pair['attempts']}/5)"}, 401)
        (HOME / "pairing.json").unlink(missing_ok=True)
        token = secrets.token_hex(32)
        a_list = agents()
        name = unique_name(name, a_list)
        agent = {"id": secrets.token_hex(6), "name": name,
                 "tokenHash": sha(token), "created": iso(now()),
                 "approvalMode": "none", "approvedUntil": None,
                 "adminAlways": False, "dangerousDontAsk": False}
        a_list.append(agent)
        save_agents(a_list)
        audit("pair", f"agent paired name={name} id={agent['id']}")
        self.send_json({"ok": True, "agent_id": agent["id"], "agent_name": name,
                        "token": token,
                        "note": "store token in secret store; send as X-CUA-Token; still LOCKED until owner approves session_request",
                        "tunnel": tunnel_info()})

def find_agent(key):
    for a in agents():
        if key in (a["id"], a["name"]):
            return a
    return None

def main(argv):
    if argv[:1] == ["guide-overlay"]:
        run_guide_overlay()
        return
    if argv[:1] == ["control-overlay"]:
        run_control_overlay()
        return
    HOME.mkdir(parents=True, exist_ok=True)
    if argv and argv[0] == "pair-code":
        print(make_pairing_code())
        print("Give this 6-digit code to your agent (10 min, one-time). "
              "Pairing does not unlock anything.", file=sys.stderr)
        return 0
    if argv and argv[0] == "agents":
        for a in agents():
            print(f"{a['id']}  {a['name']}  approved={approved(a)} mode={agent_mode(a)}")
        return 0
    if argv and argv[0] == "reduce-animations":
        cfg = read_json("config.json", {})
        if len(argv) > 1 and argv[1] in ("on", "off"):
            cfg["reduceAnimations"] = argv[1] == "on"; write_json("config.json", cfg)
        print("reduceAnimations:", reduce_animations()); return
    if argv and argv[0] in ("revoke", "approve") and len(argv) > 1:
        a = find_agent(argv[1])
        if not a:
            print("agent not found", file=sys.stderr)
            return 1
        if argv[0] == "revoke":
            revoke(a["id"])
            print(f"revoked {a['name']}")
        else:
            choice = argv[2] if len(argv) > 2 else "120"
            mode = argv[3] if len(argv) > 3 and argv[3] in ("guide", "control") else None
            if choice == "forever":
                set_approval(a["id"], forever=True, mode=mode)
            elif choice in ("30", "120", "480"):
                set_approval(a["id"], minutes=int(choice), mode=mode)
            else:
                print("duration: 30|120|480|forever", file=sys.stderr)
                return 1
            join_queue(a["id"])
            print(f"approved {a['name']} ({choice})")
        return 0
    if argv and argv[0] == "mode" and len(argv) > 2 and argv[2] in ("guide", "control"):
        a = find_agent(argv[1])
        if not a:
            print("agent not found", file=sys.stderr); return 1
        lst = agents()
        for x in lst:
            if x["id"] == a["id"]:
                x["mode"] = argv[2]
        save_agents(lst)
        print(f"{a['name']} mode={argv[2]}")
        return 0
    if argv and argv[0] in ("-h", "--help"):
        print(__doc__)
        return 0
    prune_audit()
    server = ThreadingHTTPServer((BIND, PORT), Handler)
    print(f"standby-cua MCP v{VERSION} ({platform.system()}) on "
          f"http://{BIND}:{PORT}/mcp (LOCKED until the owner approves)")
    audit("server_start", f"v{VERSION} port={PORT}")
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    return 0

if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
