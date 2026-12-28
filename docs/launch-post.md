# Launch post drafts (post only after repo public + release + real demo)

## Show HN / Reddit r/selfhosted / r/mcp

**Title:** standby-cua — your AI agent on standby: it can connect any time,
but your Windows PC stays locked until you click Yes

**Body:**
Most computer-use bridges are always-on: token in hand = full desktop.
I wanted the opposite for my own agent — reachable from anywhere (I'm behind
CGNAT, no public IP, no port-forwarding), but powerless until I approve.

standby-cua is a Windows MCP server (native PowerShell 5.1, no Node/Python):
- Autostarts at logon, **locked by default**, watchdog keeps it on standby
- Agent connects over an **outbound Cloudflare Tunnel + Access** — no inbound
  ports. One-click quick tunnel to try, named tunnel for daily use
- Every session needs my **on-screen approval popup (default No)** or chat
  approval; 2h expiry, tray icon shows locked/approved, one-click revoke
- After approval: screenshot/click/type/UIA/shell/files/processes (36 tools),
  all audited locally
- **Admin is per-target, one-time**: popup shows the exact app/command +
  reason, grant is single-use, UAC still asks me. No standing admin
- EXE/MSI installer, per-user, no admin needed to install

MIT, honest limits in the README (Windows-only, UIPI/lock-screen limits,
not yet battle-tested). Demo GIF + comparison table in the repo.
Feedback on the approval model especially welcome — that's the whole point.

## X / short post

Your agent, on standby. 🔒
standby-cua: Windows computer-use MCP that autostarts locked, connects over
an outbound tunnel (no public IP needed), and does nothing until you click
Yes on your own screen. Admin = per-target one-time + UAC. MIT.
<repo link> <demo GIF>

## 中文版（社群/論壇）

**標題：** standby-cua — 讓你的 AI agent 待命：隨時可連，但你按 Yes 之前，
Windows 電腦完全鎖定

多數 computer-use 橋接是常開全權限；standby-cua 反過來：登入自動待命、
預設鎖定，agent 經 outbound Cloudflare Tunnel 連入（無公網 IP、不用
port-forward），每次 session 要你在電腦 popup（預設 No）或聊天批准，
2 小時過期，tray 圖示一眼看狀態、一鍵 revoke。批准後全權限（非管理員）
36 工具 + audit log；管理員逐個 target 一次性申請 + UAC。原生
PowerShell 5.1，EXE/MSI 安裝，MIT。
