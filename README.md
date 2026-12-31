# standby-cua

<p align="center"><img src="assets/logo.svg" alt="standby-cua logo" width="128"></p>

### Your agent is on standby. Your PC stays locked until you say yes.

**Standby computer-use MCP for Windows, Linux and macOS** — an AI agent can connect any time, but sees and controls nothing until you approve on your screen (Windows notification + tray icon with sound; click to review, default **No**) or in chat. The approval popup shows the agent name and purpose, and you choose the duration: 30 minutes, 2 hours, 8 hours, or forever. Full non-admin access after approval; administrator rights are per-target, one-time, and still go through UAC.

Current version: **v0.3.8** (beta). This is an AI-assisted project; Windows and macOS on-device testing is still pending (Linux protocol-tested in CI), so treat the first approved session as a test. **No admin needed to install on any platform** (see Install). The Windows GUI follows your display language (English / Chinese) and uses a black-and-white theme.

On Windows, standby-cua runs with **no console/cmd windows**: the server, GUI, tray and tunnel start hidden (`launch-hidden.vbs`), write logs (`server.log`, `gui-error.log`, `tunnel.log`) in the install folder, and only show a message box if something fails to start.
[![CI](https://github.com/lkfsul36-coder/standby-cua/actions/workflows/ci.yml/badge.svg)](https://github.com/lkfsul36-coder/standby-cua/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
[![Platform](https://img.shields.io/badge/platform-Windows%20%7C%20Linux%20%7C%20macOS-0078D6.svg)](#install)
[![No admin](https://img.shields.io/badge/install-no%20admin%20needed-green.svg)](#install)
[![MCP](https://img.shields.io/badge/protocol-MCP%20over%20HTTP-black.svg)](#tools-40)
[![lkfsul36-coder/standby-cua MCP server](https://glama.ai/mcp/servers/lkfsul36-coder/standby-cua/badges/score.svg)](https://glama.ai/mcp/servers/lkfsul36-coder/standby-cua)


**▶ [Try the interactive UI demo](https://lkfsul36-coder.github.io/standby-cua/demo/)** — mock data in your browser, no PC connected. Also listed on [Glama](https://glama.ai/mcp/servers/lkfsul36-coder/standby-cua).

Stdio clients/registries: `python3 bridge.py` (env `STANDBY_CUA_URL`, `STANDBY_CUA_TOKEN`) lists the 40 tools and forwards to your local server; `python3 build-mcpb.py` builds the `.mcpb` bundle for MCP Registry/Smithery.

## Install → Pair → Approve

```mermaid
flowchart LR
    A["1. Install<br/>EXE/MSI or script<br/>no admin, no token fields"] --> B["2. Pair<br/>GUI Add agent<br/>6-digit one-time code"]
    B --> C["3. Approve<br/>popup: Guide or Control<br/>default No, you choose duration"]
    C --> D["Agent works<br/>orange cursor + frame<br/>Lock any time"]
```

| 1 Install | 2 Pair | 3 Approve |
|---|---|---|
| Per-user, locked standby autostart | Agent gets its own token; pairing does not unlock | Nothing runs until you click Yes |

中文版：[README.zh-CN.md](README.zh-CN.md)

## Two modes: Guide vs Control

Separate per agent, chosen in the approval popup (default No) and
switchable any time in GUI settings; `session_status` shows `mode`.

- **Guide only** — AI points, you click. Guide overlay + screenshot
  only; click/type/shell/file-write/admin are blocked server-side.
- **Control** — full desktop after approval (orange AI cursor + frame).


## Why standby-cua?

Most computer-use projects put the agent **on** your PC with its own model, or give it a sandbox. standby-cua is the missing bridge: **your existing agent, remote, on standby, approval-gated.**

Other projects show the demand for agent computer-use; standby-cua's
angle is different: your existing agent, remote, on standby, and nothing
runs until you approve. Highlights:

- **Standby / autostart:** logon standby on Windows, Linux and macOS, locked by default
- **Owner approval per session:** popup/dialog (default No) or chat, 30m/2h/8h/forever
- **Install:** no admin needed on any platform; native Tauri/Rust app on Windows (no PowerShell), Python 3 stdlib on Linux/macOS
- **Updates:** one click in the app downloads the native `standby-cua_<version>_x64-setup.exe`, installs it silently, and the app reopens itself on the new version (GUI, tray and tunnel resume automatically)
- **Protocol:** MCP over HTTP, any MCP agent, outbound tunnel friendly (no public IP)
- **Guide mode:** AI points, you click — orange frame + orange AI cursor, step card with why/Help/Do-this-step, same session as full control

## Quickstart

1. Download `standby-cua_<version>_x64-setup.exe` (or the `_x64_en-US.msi`) from Releases and install
   it. The installer has no token fields; installation succeeds with
   nothing to fill in.
2. Open the standby-cua GUI. The first-run wizard walks you through
   autostart, tunnel choice, and adding your first agent.
3. In the wizard, choose **Add agent**. The GUI shows a 6-digit one-time
   pairing code (10-minute expiry, invalid after 5 wrong attempts). Give
   it to your agent; the agent exchanges it at `POST /pair`
   `{"code": "...", "agent_name": "..."}` for its own permanent
   per-agent token, stores that token in its secret store, and then
   sends it as the `X-CUA-Token` header.
4. The agent calls `session_request` with its name and purpose → popup
   on your screen → you approve (or approve in chat) and pick a duration
   of 30 minutes, 2 hours, 8 hours, or forever. Until then the PC stays
   locked.

## Remote access: Quick vs Named (stable) tunnel

First start shows a guide page: **Try it (Quick Tunnel)** or **Long-term (Named Tunnel)** — your choice is marked down, auto-started before Copy prompt, and Copy prompt is blocked (never a placeholder) until a real URL is ready. See [docs/FIRST-START.md](docs/FIRST-START.md).

The GUI wizard offers both tunnel options:

| | Quick Tunnel | Named Tunnel + Access (stable, recommended) |
|---|---|---|
| URL | `https://*.trycloudflare.com`, changes every run | `https://cua.example.com` (your domain), permanent |
| Account/domain | none | Cloudflare account + your domain on Cloudflare DNS |
| Auth | per-agent pairing token + approval popup | Cloudflare Access (your email + agent service token) **plus** per-agent token + approval popup |
| Autostart | no | yes, starts at logon, locked |

No domain? The tutorial covers free cc.cd (DNSHE) and dpdns.org
(DigitalPlat) domains side by side: register, delegate NS to Cloudflare,
then Named Tunnel + Access. Quick Tunnel URL changes are shown in the
GUI, notified in Windows, and reported to agents with a may-change
warning; the GUI suggests a long-term Named Tunnel on every start.
Video tutorial: TODO, link slot reserved pending a real recording.

Full step-by-step instructions in English and Chinese:
[docs/TUNNEL-TUTORIAL.md](docs/TUNNEL-TUTORIAL.md). In short, for a named
tunnel: create the tunnel in Zero Trust → Networks → Tunnels →
Cloudflared, paste the tunnel token into the GUI wizard (not the
installer), add public hostname `cua.example.com` → HTTP
`127.0.0.1:18766`, then protect it with an Access self-hosted app (Allow
your email + a **Service Auth** policy for the agent's service token).
The agent sends `CF-Access-Client-Id`, `CF-Access-Client-Secret`, and
`X-CUA-Token` (its per-agent token from pairing) to
`https://cua.example.com/mcp`. **Never expose the port directly.**

Tray status: run `tray-cua.ps1` — grey offline, red locked, green approved; right-click to revoke instantly or open the audit log.

Approval request: a game friend-invite style card slides in from the bottom-right with the agent avatar (Guide blue / Control orange ring), name, purpose, Guide/Control + duration pills, Accept/Decline, a countdown ring that auto-declines on timeout, and sound; multiple requests stack. Default No (Enter/Esc/timeout = No). While controlling, a top floating pill shows who + remaining time with one-click Lock; guide targets have a breathing halo and completion check; the tray dot breathes while approval is pending. Settings > General > Reduce animations turns motion off (OS reduce-motion respected). Admin requests still show the exact target + reason.

Status GUI: run `open-gui.bat` (or left-click the tray icon) — a clean WARP-style card with one big status (Offline / Locked standby / Approved), tunnel mode, approval countdown, and Request approval / Revoke / Audit log / Setup tunnel buttons. The first-run wizard handles autostart, tunnel setup, and **Add agent** pairing; settings let you change or revoke approvals and agents. The GUI follows your Windows display language (English / Chinese) with a black-and-white theme that follows your Windows light/dark setting; only the status dot is coloured, and it auto-refreshes `/health` every 2s.

<!-- After capture: ![Status GUI](docs/screenshots/gui-status.png) -->


## Guide mode: AI points, you click

Not every task should be done *for* you. With `guide_show`, your agent
(remote, over your tunnel — it does not need to be on this PC) draws a
step-by-step guide on your screen: an **orange frame** around the screen
and an **orange AI cursor** (distinct from your own cursor), a coloured
ring/box around each target with a label, and a step card showing the
step, *why* it is the right one, and **Help / Do this step / Next /
Close**. You click yourself; a step completes when you click inside the
box, press Next, or press Ctrl+Shift+Space. Stuck? **Help** flags the
agent (`guide_status` → `help_requested`) so it can explain or re-guide.
Want it done for you instead? **Do this step** switches from guide to
control for that one step (orange AUTO); dangerous/irreversible steps
are locked and always yours to press. Guide and control live in the
same approved session — "guide me" vs "do it for me" is one switch, not
two tools. Guide mode is approval-gated like screenshot, works on
Windows, Linux and macOS, respects the multi-agent queue, and is
written to the audit log.

**Esc = human takeover:** while an agent is approved, press **Esc** any time to pause the AI instantly and take the computer back — acting tools return `PAUSED`, the pill shows "paused — you have control", and a **Hand back to AI** button appears under it. Click it when you are ready for the AI to continue. (Esc sent by the AI itself does not trigger the pause.)

The same orange frame + orange AI cursor also show whenever an agent is
approved and controlling, so you can always see at a glance that the AI
is in; they disappear the moment you lock/revoke or approval expires.

## Use it from your agent

Muse, Claude Code, Cursor, Windsurf, Cline, Roo Code, Codex, Gemini CLI,
OpenHands and generic MCP clients can all connect — per-agent config
snippets and a copy-paste approval-rules prompt:
[docs/AGENT-PROMPTS.md](docs/AGENT-PROMPTS.md)

## No public IP? That's the point.

Most people can't port-forward: CGNAT, dorm/school networks, no inbound IP. standby-cua is designed for an **outbound-only Cloudflare Tunnel** — your PC dials out, nothing listens on the internet, and Cloudflare Access decides who reaches the MCP endpoint (you + your agent's service token). No inbound ports, no public IP, no router config.

Other projects show the demand for tunnel-reachable MCP/computer-use: reaching your own machine from anywhere, with no inbound ports, is a real need. standby-cua brings that reachability to the whole Windows desktop, with an approval gate:

- **Focus:** approval-gated standby desktop (Windows, Linux, macOS)
- **Install:** no admin needed — EXE/MSI per-user on Windows, `install-linux.sh` / `install-macos.sh` per-user elsewhere
- **Tunnel:** one-click Quick Tunnel, plus a named tunnel + Cloudflare Access guide
- **Auth:** per-agent pairing token + Access + **per-session owner approval**
- **Standby autostart:** logon + watchdog, **locked by default**
- **Owner popup per session:** default **No**, agent name + purpose, 30m/2h/8h/forever, tray revoke
- **Admin rights:** per-target one-time grant, still through UAC
- **Tools:** 40 (screen/input/UIA/shell/files/process/admin)
- **Audit:** local text log with rotation, 30-day retention

## Architecture

```mermaid
flowchart LR
    A[Your AI agent] -->|HTTPS + per-agent token| T[Tunnel + Access<br/>your hostname]
    T -->|localhost only| S[standby-cua MCP server<br/>127.0.0.1:18766]
    S -->|locked by default| G{Owner approved?<br/>popup / chat, 30m-forever}
    G -->|No| X[Refused]
    G -->|Yes| D[Desktop: screen / mouse / keyboard / UIA]
    G -->|Yes| F[Non-admin shell / files / processes]
    S -->|admin_request| P[Popup: exact target + reason<br/>default No]
    P -->|Yes: one-time grant| U[RunAs + UAC<br/>owner confirms]
```

## Demo

Real captures will be added after first on-device install + approval — no mockups, no faked screenshots. Planned shots live in [`docs/screenshots/`](docs/screenshots/README.md): approval popup, admin request popup, act→see screenshot loop, audit log.

<!-- After capture: ![Approval popup](docs/screenshots/approval-popup.png) -->

## Topics

`computer-use` · `mcp` · `windows` · `ai-agent` · `powershell` · `automation` · `human-in-the-loop` · `remote-control`

---
## Approval model

- **Standby:** autostart on logon (watchdog restarts the server if it exits), **default locked**.
- **Pairing:** each agent pairs once with a 6-digit one-time code from the GUI (**Add agent**; 10-minute expiry, invalid after 5 wrong attempts) and receives its own permanent per-agent token via `POST /pair`. Pairing identifies the agent; it does not unlock anything. Revoke an agent any time in GUI settings.
- **Session approval:** `session_request` carries the agent name and purpose; the popup on your PC (default No) or chat approval unlocks for the duration you choose — 30 minutes, 2 hours, 8 hours, or forever — then auto-locks unless you picked forever. Change or revoke approvals any time in settings (`session_revoke` also works).
- **Queue:** if several approved agents are connected, one controls the desktop at a time and the others wait in a FIFO queue with read-only / screenshot / shell access. You can jump an agent to the front of the queue from the GUI (5-second cooldown).
- **Clipboard:** by default only the controlling agent can use the clipboard; this is configurable in settings.
- **Full access except administrator:** shell/files/processes run as your normal user. Elevation attempts inside `shell_run` are blocked.
- **Dangerous shell commands** need extra approval: a scrollable list shows the commands, with approve-all, and a per-agent "don't ask again" option that is permanent until you revoke it in settings.
- **Admin is per-target, one-time:** `admin_request {kind: app|shell, target, reason}` pops up the exact target + reason (default No; 5-second cooldown by default). Yes (or chat approval for that exact target) creates a single-use grant, 10-minute expiry, bound to a hash of kind+target. `admin_run` consumes it and launches with `-Verb RunAs` — UAC still asks you. No standing admin.
- Passwords: you type them yourself; the agent should avoid password screens.
- **Audit:** text-only audit log kept for 30 days; every tool call is recorded, typed text by length only, shell commands in full.

## Install

**One-line install (works today, no admin/sudo):**

```sh
# Linux
git clone https://github.com/lkfsul36-coder/standby-cua && cd standby-cua && ./install-linux.sh
# macOS
git clone https://github.com/lkfsul36-coder/standby-cua && cd standby-cua && ./install-macos.sh
```

Windows: native Tauri EXE/MSI from Releases below (the old PowerShell installer is removed). winget/Homebrew manifests are
drafts in [`packaging/`](packaging/README.md) — not submitted/published
yet, so `winget install` / `brew install` do not work yet.

Current version: **v0.3.8** (beta; AI-assisted; Windows/macOS on-device
test pending, Linux protocol-tested). **No admin needed to install on
any platform** — every installer is per-user.

**EXE (recommended):** download `standby-cua_<version>_x64-setup.exe` from
Releases and double-click. Native Tauri/Rust app, per-user install, no
admin, no PowerShell. The installer has **no token fields**.

**MSI:** `standby-cua_<version>_x64_en-US.msi` — native per-user package,
no admin, no token fields.

**Linux (no sudo):** `./install-linux.sh` — installs to
`~/.local/share/standby-cua`, wrapper in `~/.local/bin`, autostart via a
systemd **user** service. Then `standby-cua pair-code`.

**macOS (no sudo):** `./install-macos.sh` — installs to
`~/Library/Application Support/standby-cua`, autostart via a per-user
LaunchAgent. Then `standby-cua pair-code`. Grant Screen Recording +
Accessibility to python3 for screenshot/input.

**Portable (no install):** download from Releases —
`standby-cua-portable-linux.tar.gz` / `standby-cua-portable-macos.tar.gz`
(extract, `./run-portable.sh`; state in `./data`, needs Python 3).
Delete the folder to remove everything. Build them yourself with
`python3 build-portable.py`.

The installers are **unsigned**, so Windows SmartScreen may warn on first
run (More info → Run anyway). Before running, compare the file's SHA256
hash with the SHA256 published on the release page; do not run the
installer if they differ.

### VirusTotal

Per-release VirusTotal report links will be listed here once the scan of
each release installer completes — no clean verdict is claimed until a
real report is linked:

- `standby-cua_<version>_x64-setup.exe`: report pending
- `standby-cua_<version>_x64_en-US.msi`: report pending

**After installing**, open the standby-cua GUI. The first-run wizard sets
up autostart (standby, locked until you approve), the tunnel (Quick
Tunnel for a trial, or a Named Tunnel — see
[docs/TUNNEL-TUTORIAL.md](docs/TUNNEL-TUTORIAL.md)), and your first agent
via **Add agent** pairing. There is no token to invent or type in: the
agent exchanges the 6-digit pairing code at `POST /pair` for its own
per-agent token and sends it as the `X-CUA-Token` header to `POST /mcp`.
`GET /health` returns version/approval state.

**Manual:** download this repo to one folder, e.g. `C:\standby-cua\`, run
`install-autostart.bat` to create the logon tasks, then open the GUI
(`open-gui.bat`) and use the same first-run wizard for tunnel setup and
agent pairing.

Optional config env vars: `CUA_PORT` (18766), `CUA_BIND` (127.0.0.1).

## Platform support

| Capability | Windows | Linux | macOS |
|---|---|---|---|
| Pairing, approval gate, queue, audit | ✅ GUI popup | ✅ zenity/kdialog dialog or chat/CLI | ✅ native dialog or chat/CLI |
| Shell / files / processes / clipboard | ✅ | ✅ (clipboard: wl-clipboard/xclip/xsel) | ✅ (pbcopy/pbpaste) |
| Screenshot | ✅ | ✅ gnome-screenshot/scrot/grim/ImageMagick | ✅ screencapture |
| Mouse / keyboard | ✅ | ✅ xdotool (X11; Wayland input not yet) | keyboard ✅ AppleScript; mouse needs cliclick |
| Window list/focus | ✅ | ✅ wmctrl (X11) | apps only, no bounds |
| UIA tree/invoke, per-target admin | ✅ | ❌ clear unsupported error | ❌ clear unsupported error |
| Install without admin | ✅ EXE + MSI per-user | ✅ per-user script + systemd user service | ✅ per-user script + LaunchAgent |

Linux/macOS server is `cua-server.py` (Python 3 standard library only, no
pip packages) speaking the same protocol as the Windows server.

## Tools (36)

Session: `session_status`, `session_request`, `session_approve_chat`, `session_revoke`
Screen/input: `screen_info`, `screenshot`, `window_screenshot`, `cursor_pos`, `mouse_move`, `click`, `drag`, `scroll`, `type_text`, `key_press`, `hotkey`, `wait`, `batch_actions`, `wait_for_text`, `wait_for_window`
Windows/UIA: `window_list`, `window_focus`, `uia_tree`, `uia_invoke`, `clipboard_get`, `clipboard_set`, `open_app`
Full non-admin: `shell_run` (timeout ≤120 s, output ≤20 000 chars, audited), `file_list`, `file_read` (text ≤1 MB), `file_write` (≤1 MB), `file_delete` (Recycle Bin by default), `process_list`, `process_kill`
Admin (per-target one-time): `admin_request`, `admin_approve_chat`, `admin_run`

Writes/deletes under `Windows\` and `Program Files\` are blocked in the file tools — use the admin flow. Action tools return a screenshot in the same response by default (`return_screenshot`), browser-style act→see in one round trip; coordinates accept pixels or `coord_space:"norm1000"`.

## Limits

- Windows: elevated (admin) windows may not accept input from this non-admin server (UIPI); lock screen / UAC desktop cannot be captured.
- Linux: input/window tools need X11 helpers (xdotool/wmctrl); Wayland screenshot works via grim, Wayland input is not supported yet.
- macOS: untested on a real Mac yet; mouse needs cliclick + Accessibility, screenshot needs Screen Recording permission.
- Admin shell output is not captured (separate elevated window).
- Not yet battle-tested; first approved session should start with `screenshot`.

## 中文說明

**standby-cua**（v0.3.1，beta，AI 輔助開發，Windows/macOS 實機測試待完成，Linux 已通過 protocol 測試）：Windows／Linux／macOS 待命式 computer-use MCP。**三個平台安裝都不需要管理員權限**（Windows EXE/MSI 都是 per-user 裝到 `%LOCALAPPDATA%`；Linux `./install-linux.sh`、macOS `./install-macos.sh` 都是 per-user＋用戶級 autostart）。Agent 隨時可連，但未經你批准（電腦 popup 預設 No，或聊天批准）看不到也控不了任何東西；popup 顯示 agent 名稱和用途，批准時長可選 30 分鐘／2 小時／8 小時／永久，之後可在設定更改或撤銷。Windows 原生 PowerShell 5.1；Linux/macOS 用 Python 3 標準庫（`cua-server.py`，免 pip 套件），預設只綁 `127.0.0.1:18766`，請放在你自己的 tunnel + Access 後面（例如 `cua.example.com`），**不要直接暴露上網**。GUI 跟隨 Windows 顯示語言（英文／中文），黑白主題。

- 安裝：EXE／MSI 安裝程式沒有 token 欄位，不填也能安裝成功（未簽名，SmartScreen 可能警告；運行前先核對 Release 頁公布的 SHA256）。安裝後打開 GUI，第一次執行精靈設定自動啟動、隧道（Quick Tunnel 試用或 Named Tunnel，見 [docs/TUNNEL-TUTORIAL.md](docs/TUNNEL-TUTORIAL.md)）和 agent 配對。
- 配對：在 GUI 選 **Add agent** 得到 6 位數一次性配對碼（10 分鐘過期，錯 5 次失效），agent 以 `POST /pair` 換取自己的永久 per-agent token，之後以 `X-CUA-Token` 標頭連接。配對只是識別身份，不會解鎖。
- 批准後是**全權限（非管理員）**：截圖/滑鼠/鍵盤/shell/檔案/process。Shell 內的提權（RunAs/sudo）會被封鎖。多個 agent 同時連接時只有一個控制桌面，其他在 FIFO 佇列中等待（唯讀／截圖／shell），你可在 GUI 讓某個 agent 插隊（5 秒冷卻）。剪貼簿預設只有控制中的 agent 可用，可在設定更改。
- 危險 shell 指令需要額外批准：可捲動清單顯示指令，可全部批准；逐個 agent 的「不再詢問」是永久的，可在設定撤銷。
- **管理員逐個請求**：`admin_request` popup 顯示確切 app/shell target + reason，預設 No（預設 5 秒冷卻）；Yes 或聊天批准該 target 後得一次性 10 分鐘 grant（綁 hash），`admin_run` 消耗後 RunAs，UAC 仍要你按。無長期管理員。
- 密碼自己打；審計為純文字 log，保留 30 天（打字只記長度，shell 記 command）。
- 工具共 36 個，見上方英文清單。`Windows\`/`Program Files\` 寫入刪除封鎖，要走管理員流程。

## FAQ / troubleshooting

**Is it safe? Can the agent spy on me?** Locked by default: a paired agent
sees/controls nothing until you approve that session on-screen (default
No) or in chat. Guide-only agents cannot click/type/run shell. Control
shows an orange cursor + frame and a floating pill with one-click Lock.
Audit log is local text only (30 days), no screenshots stored. It is
beta and unsigned — verify SHA256, read the source, first session test.
**How do I revoke?** Tray/GUI Revoke locks instantly; GUI settings revoke
an agent's token or change Guide/Control + duration; `session_revoke`
works from the agent side. Uninstall asks keep-or-delete settings.
**Privacy:** no telemetry by default (opt-in only if added); server binds
127.0.0.1, reach it only via your own tunnel + Access. Never expose the
port directly and never publish your personal tunnel URL.

**No public IP / CGNAT / dorm network?** That's the design case: outbound tunnel only, nothing inbound. Quick Tunnel needs no account at all.
**Quick Tunnel URL changed?** Yes — ephemeral by design, new URL each run. Use a named tunnel + Access for a stable hostname.
**Agent connects but everything is refused?** It's locked: approve the popup (or in chat). Check `GET /health` → `approved`, or the tray icon colour.
**Popup never appears?** Server must run in your interactive desktop session (the logon task does; a Windows Service would not). Check the audit log.
**SmartScreen warns on the EXE?** The installer is unsigned: first compare its SHA256 with the hash published on the release page, then More info → Run anyway.
**Clicks don't work in an admin app?** UIPI: a non-admin server can't drive elevated windows. Use the per-target admin flow, or run that app non-elevated.
**Pairing code rejected?** It expires after 10 minutes, works once, and becomes invalid after 5 wrong attempts. Generate a new code with **Add agent** in the GUI.
**Agent token leaked?** Revoke that agent in GUI settings and pair it again; other agents keep their own tokens. If a tunnel token or Access service-token secret leaked, rotate it in the Cloudflare dashboard (see the [tunnel tutorial](docs/TUNNEL-TUTORIAL.md)).
**Why a native binary?** No PowerShell scripts for antivirus/AMSI to block; the Rust/Tauri app is a normal signed-pending exe with its own icon and tray.

If standby-cua saves you from port-forwarding or always-on remote access, a ⭐ helps other CGNAT/dorm-network users find it.

## Code signing policy

Free code signing provided by SignPath.io, certificate by SignPath Foundation.

Windows installers (`standby-cua_<version>_x64-setup.exe`, `standby-cua_<version>_x64_en-US.msi`) are built
from this repository by GitHub Actions. Signing is applied for via the
SignPath Foundation free open-source program; until approval, releases are
unsigned — verify the SHA256 on the release page before running.
Team roles: Author/Reviewer/Approver — lkfsul36-coder (sole maintainer).
Every signed release requires manual approval by the maintainer.
Privacy: standby-cua collects no telemetry by default; see FAQ above.

## License

MIT — see [LICENSE](LICENSE).

- 📱 **Telegram phone approval** (your own bot): [docs/TELEGRAM.md](docs/TELEGRAM.md)
