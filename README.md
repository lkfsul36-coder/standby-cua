# standby-cua

### Your agent is on standby. Your PC stays locked until you say yes.

**Standby computer-use MCP for Windows** — an AI agent can connect any time, but sees and controls nothing until you approve on your screen (Windows notification + tray icon with sound; click to review, default **No**) or in chat. Full non-admin access after approval; administrator rights are per-target, one-time, and still go through UAC.

[![CI](https://github.com/lkfsul36-coder/standby-cua/actions/workflows/ci.yml/badge.svg)](https://github.com/lkfsul36-coder/standby-cua/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
[![Windows](https://img.shields.io/badge/platform-Windows%2010%2F11-0078D6.svg)](#install)
[![PowerShell](https://img.shields.io/badge/PowerShell-5.1%2B-5391FE.svg)](#install)
[![MCP](https://img.shields.io/badge/protocol-MCP%20over%20HTTP-black.svg)](#tools-36)

## Why standby-cua?

Most computer-use projects put the agent **on** your PC with its own model, or give it a sandbox. standby-cua is the missing bridge: **your existing agent, remote, on standby, approval-gated.**

| | standby-cua | UI-TARS Desktop | Microsoft UFO |
|---|---|---|---|
| Where the agent runs | Anywhere (your agent connects in) | On your PC (own VLM) | On your PC |
| Standby / autostart | ✅ logon standby, watchdog | ❌ launch per task | ❌ launch per task |
| Owner approval per session | ✅ notification + tray, click to review, default No / chat, 2h expiry | ❌ | ❌ |
| Admin rights | ✅ per-target one-time grant + UAC | OS-level | OS-level |
| Shell / files / processes | ✅ non-admin, audited | GUI only | GUI + APIs |
| Install | PowerShell 5.1 native, no Node/Python | App + model/API | Python env |
| Protocol | MCP over HTTP (any MCP agent) | Built-in agent | Built-in agent |

*Comparison based on public project descriptions; corrections welcome via issue/PR.*

## 60-second quickstart

```bat
:: 1. Download this repo to C:\standby-cua\
:: 2. Pick a long random token, give it to your agent via a secret store (never chat/commit)
:: 3. Run:
install-autostart.bat
:: 4. Agent connects: POST http://127.0.0.1:18766/mcp  header X-CUA-Token: <token>
:: 5. Agent calls session_request -> popup on your screen -> you click Yes (or approve in chat)
```

## Remote access: Quick vs Named (stable) tunnel

Run `setup-tunnel.bat`:

| | Quick Tunnel | Named Tunnel + Access (stable, recommended) |
|---|---|---|
| URL | `https://*.trycloudflare.com`, changes every run | `https://cua.your-domain.com`, permanent |
| Account/domain | none | free Cloudflare account + your domain on Cloudflare DNS |
| Auth | CUA token + approval popup | Cloudflare Access (your email + agent service token) **plus** CUA token + approval popup |
| Autostart | no | yes, logon standby task |

Named setup (script prints the same guide): Zero Trust → Networks → Tunnels → Create → copy tunnel token into local `token.txt` (gitignored, never share/commit) → Public Hostname `cua.your-domain.com` → `http://127.0.0.1:18766` → Access self-hosted app: Allow your email + **Service Auth** policy for an agent service token. Agent sends headers `CF-Access-Client-Id`, `CF-Access-Client-Secret`, `X-CUA-Token` to `https://cua.your-domain.com/mcp`. Then `setup-tunnel.ps1 -Mode InstallAutostart` for logon standby and `-Mode Health -Hostname cua.your-domain.com` to verify (public 302/401 = Access protecting it). Rotate tunnel/service tokens in the dashboard if leaked.

Remote access, one click: run `setup-tunnel.bat` → **Quick Tunnel** gives an instant `https://*.trycloudflare.com` URL (no account/domain; ephemeral), or **Named tunnel** walks you through your own hostname + Cloudflare Access for daily use. Token + approval popup still gate every session. **Never expose the port directly.**

Tray status: run `tray-cua.ps1` — grey offline, red locked, green approved; right-click to revoke instantly or open the audit log.

Approval notification: a request plays a sound and shows a Windows notification plus a small tray icon — click either to open the approval dialog (Enter/Esc/ignore/timeout = No). Right-click the tray icon for Open status GUI / Dismiss (No). Admin requests notify the same way and still show the exact target + reason.

Status GUI: run `open-gui.bat` (or left-click the tray icon) — a clean WARP-style card with one big status (Offline / Locked standby / Approved), tunnel mode, approval countdown, and Request approval / Revoke / Audit log / Setup tunnel buttons. Black-and-white theme that follows your Windows light/dark setting (toggle in the corner); only the status dot is coloured, auto-refreshes `/health` every 2s, and never reads or shows any token.

<!-- After capture: ![Status GUI](docs/screenshots/gui-status.png) -->

## Use it from your agent

Muse, Claude Code, Cursor, Windsurf, Cline, Roo Code, Codex, Gemini CLI,
OpenHands and generic MCP clients can all connect — per-agent config
snippets and a copy-paste approval-rules prompt:
[docs/AGENT-PROMPTS.md](docs/AGENT-PROMPTS.md)

## No public IP? That's the point.

Most people can't port-forward: CGNAT, dorm/school networks, no inbound IP. standby-cua is designed for an **outbound-only Cloudflare Tunnel** — your PC dials out, nothing listens on the internet, and Cloudflare Access decides who reaches the MCP endpoint (you + your agent's service token). No inbound ports, no public IP, no router config.

Similar projects prove the demand for tunnel-reachable MCP/computer-use. Checked 2026-12-28 (stars that day in brackets):

| | **standby-cua** | [computer-use-mini](https://github.com/joenayer/computer-use-mini) (8★) | [PortaMCP](https://github.com/TNLegend/PortaMCP) (4★) | [starmux](https://github.com/cookyecat/starmux) (4★) | [ChatToComputerMCP](https://github.com/jingzhao-l/ChatToComputerMCP) (0★) |
|---|---|---|---|---|---|
| Focus | Approval-gated standby desktop | Signed-in Chrome + desktop, one Rust binary | Scoped desktop Control Center | All-in-one MCP gateway + host tools | Cloud-chat → local workspace bridge |
| Platforms | Windows | Win/Linux/macOS | Windows/Linux | Linux/Jetson/macOS/Windows | macOS/Windows |
| Install | EXE/MSI or zero-install PowerShell 5.1 | Single ~8 MB binary, many package managers | Portable exe / Python stack | Node 22+ (`npx starmux`) | Node 24+ plus Xcode CLT or .NET 8 SDK |
| Tunnel | ✅ one-click Quick Tunnel + named tunnel/Access guide | ✅ built-in Quick Tunnel | Bring your own HTTPS/tunnel | Bring your own tunnel/proxy | OpenAI Secure MCP Tunnel / Cloudflare |
| Auth | Token + Access + **per-session owner approval** | Capability URL, per-agent tool gates | OAuth/Bearer, scoped fs, emergency deny | Bearer/OAuth, read-only default mode | Tunnel credentials, approved workspaces |
| Standby autostart | ✅ logon + watchdog, **locked by default** | Launch Control Center | Launch Control Center | Daemon (`starmux up`) | Launch per use |
| Owner popup per session | ✅ default **No**, 2h expiry, tray revoke | Take-control pill during tasks | ❌ (presets/scopes instead) | ❌ (mode switch instead) | ❌ (workspace approval instead) |
| Admin rights | ✅ per-target one-time grant + UAC | OS-level | Preset-scoped | Mode-scoped | Opt-in terminal |
| Tools | 36 (screen/input/UIA/shell/files/process/admin) | 21 (browser/desktop/PTY/FS) | ~75 (files/shell/UI/browser/Git) | 25+ host tools + gateway | Files/Git/terminal, concurrent jobs |
| Audit | ✅ local log, rotation | ✅ audit.jsonl | ✅ optional local audit | ✅ activity logs | Receipts |

And the demand proof at scale: [obsidian-web-mcp](https://github.com/jimprosser/obsidian-web-mcp) (198★) — not computer-use, but a tunnel+OAuth MCP server people actually star, because "reach my machine from anywhere, no inbound ports" is a real need. standby-cua brings that reachability to the whole Windows desktop, with an approval gate none of the above have.

*Honest comparison: feature-level, from public READMEs/listings on 2026-12-28; star counts move. The others are better if you need macOS/Linux, signed-in Chrome automation, an MCP gateway, or OAuth today. Corrections welcome via issue/PR.*

## Architecture

```mermaid
flowchart LR
    A[Your AI agent] -->|HTTPS + token| T[Tunnel + Access<br/>your hostname]
    T -->|localhost only| S[standby-cua MCP server<br/>127.0.0.1:18766]
    S -->|locked by default| G{Owner approved?<br/>popup / chat, 2h}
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
- **Session approval:** popup on your PC (default No) or approve in agent chat → unlock for 2 hours (`CUA_APPROVAL_MINUTES`), then auto-lock. Revoke any time (`session_revoke`).
- **Full access except administrator:** shell/files/processes run as your normal user. Elevation attempts inside `shell_run` are blocked.
- **Admin is per-target, one-time:** `admin_request {kind: app|shell, target, reason}` pops up the exact target + reason (default No). Yes (or chat approval for that exact target) creates a single-use grant, 10-minute expiry, bound to a hash of kind+target. `admin_run` consumes it and launches with `-Verb RunAs` — UAC still asks you. No standing admin.
- Passwords: you type them yourself; the agent should avoid password screens.
- Audit log `cua-audit.log` (rotates at 5 MB): every tool call; typed text logged by length only, shell commands logged in full.

## Install

**EXE (recommended):** download `standby-cua-setup.exe` from Releases and double-click.
Per-user install (`%LOCALAPPDATA%\standby-cua`), no admin. Wizard asks CUA token,
optional Cloudflare Tunnel token, autostart at logon (standby, locked until you approve).
Silent: `standby-cua-setup.exe /S /CUATOKEN=<token> /TUNNELTOKEN=<token> /AUTOSTART=1`

**MSI:** `msiexec /i standby-cua.msi /qn CUATOKEN=<token> TUNNELTOKEN=<token>`

**Manual:**


1. Download this repo to one folder, e.g. `C:\standby-cua\`.
2. Choose a long random token. Give it to your agent through a secret store — never paste it in chat or commit it.
3. Optional tunnel: copy `start-tunnel.example.bat` to `start-tunnel.bat`, put your tunnel token in `token.txt` (gitignored), point your hostname at `http://127.0.0.1:18766`, and protect it with access control (only you + your agent's service token).
4. Run `install-autostart.bat`, enter the token. It sets `CUA_TOKEN` (user env), creates logon tasks, and can start now.
5. Agent connects with header `X-CUA-Token: <token>` to `POST /mcp`; `GET /health` returns version/approval state.

Config env vars: `CUA_TOKEN` (required), `CUA_PORT` (18766), `CUA_BIND` (127.0.0.1), `CUA_APPROVAL_MINUTES` (120).

## Tools (36)

Session: `session_status`, `session_request`, `session_approve_chat`, `session_revoke`
Screen/input: `screen_info`, `screenshot`, `window_screenshot`, `cursor_pos`, `mouse_move`, `click`, `drag`, `scroll`, `type_text`, `key_press`, `hotkey`, `wait`, `batch_actions`, `wait_for_text`, `wait_for_window`
Windows/UIA: `window_list`, `window_focus`, `uia_tree`, `uia_invoke`, `clipboard_get`, `clipboard_set`, `open_app`
Full non-admin: `shell_run` (timeout ≤120 s, output ≤20 000 chars, audited), `file_list`, `file_read` (text ≤1 MB), `file_write` (≤1 MB), `file_delete` (Recycle Bin by default), `process_list`, `process_kill`
Admin (per-target one-time): `admin_request`, `admin_approve_chat`, `admin_run`

Writes/deletes under `Windows\` and `Program Files\` are blocked in the file tools — use the admin flow. Action tools return a screenshot in the same response by default (`return_screenshot`), browser-style act→see in one round trip; coordinates accept pixels or `coord_space:"norm1000"`.

## Limits

- Windows only; elevated (admin) windows may not accept input from this non-admin server (UIPI); lock screen / UAC desktop cannot be captured.
- Admin shell output is not captured (separate elevated window).
- Not yet battle-tested; first approved session should start with `screenshot`.

## 中文說明

**standby-cua**：Windows 待命式 computer-use MCP。Agent 隨時可連，但未經你批准（電腦 popup 預設 No，或聊天批准）看不到也控不了任何東西；批准一次 2 小時，過期自動鎖。原生 PowerShell 5.1，免裝 Node/Python，預設只綁 `127.0.0.1:18766`，請放在你自己的 tunnel + Access 後面（例如 `cua.example.com`），**不要直接暴露上網**。

- 批准後是**全權限（非管理員）**：截圖/滑鼠/鍵盤/shell/檔案/process。Shell 內的提權（RunAs/sudo）會被封鎖。
- **管理員逐個請求**：`admin_request` popup 顯示確切 app/shell target + reason，預設 No；Yes 或聊天批准該 target 後得一次性 10 分鐘 grant（綁 hash），`admin_run` 消耗後 RunAs，UAC 仍要你按。無長期管理員。
- 密碼自己打；審計 log `cua-audit.log`（5MB 輪替，打字只記長度，shell 記 command）。
- 安裝：下載到同一資料夾 → 定長 token（經 secret store 給 agent，不要貼聊天/commit）→ 需要 tunnel 就複製 `start-tunnel.example.bat` 並把 tunnel token 放 `token.txt` → 跑 `install-autostart.bat`。之後登入自動 standby（watchdog 重啟、single-instance mutex）。
- 工具共 36 個，見上方英文清單。`Windows\`/`Program Files\` 寫入刪除封鎖，要走管理員流程。

## FAQ / troubleshooting

**No public IP / CGNAT / dorm network?** That's the design case: outbound tunnel only, nothing inbound. Quick Tunnel needs no account at all.
**Quick Tunnel URL changed?** Yes — ephemeral by design, new URL each run. Use a named tunnel + Access for a stable hostname.
**Agent connects but everything is refused?** It's locked: approve the popup (or in chat). Check `GET /health` → `approved`, or the tray icon colour.
**Popup never appears?** Server must run in your interactive desktop session (the logon task does; a Windows Service would not). Check the audit log.
**SmartScreen warns on the EXE?** Unsigned installer: More info → Run anyway. Or use the manual PowerShell install — same code, fully readable.
**Clicks don't work in an admin app?** UIPI: a non-admin server can't drive elevated windows. Use the per-target admin flow, or run that app non-elevated.
**Token leaked?** Change `CUA_TOKEN`, restart the task, revoke approval from the tray. Tunnel token lives only in local `token.txt` (gitignored).
**Why PowerShell, not a binary?** Zero install on every Windows 10/11, and you can read every line that can control your PC before trusting it.

If standby-cua saves you from port-forwarding or always-on remote access, a ⭐ helps other CGNAT/dorm-network users find it.

## License

MIT — see [LICENSE](LICENSE).
