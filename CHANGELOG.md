# Changelog

## Unreleased
- Approval via Windows notification + tray icon + sound (session and admin): click to review, default No preserved (ignore/timeout = No), tray menu opens status GUI or dismisses.
- Status GUI (`gui-cua.ps1` / `open-gui.bat`): WARP-style card, big Offline/Locked/Approved status, tunnel mode, approval countdown, request/revoke/log/tunnel buttons, light/dark. Tray left-click opens it. No token read or shown.
- One-click tunnel setup (`setup-tunnel.bat`): Cloudflare Quick Tunnel (instant URL, no account) or named tunnel + Access guide.
- Tray icon (`tray-cua.ps1`): offline/locked/approved status, one-click revoke, audit log shortcut.
- README: named-competitor comparison table, FAQ/troubleshooting; demo storyboard and launch drafts in `docs/`.

## 1.1.0
- Full non-admin access: shell_run, file_list/read/write/delete, process_list/kill.
- Admin per-target one-time flow: admin_request popup (exact target+reason, default No), admin_approve_chat (hash-bound), admin_run consumes grant + RunAs/UAC.
- Hardening: single-instance mutex, watchdog restart loop, audit log rotation, per-request error isolation, GET /health, generic CUA_* config env vars.

## 1.0.0
- Initial standby computer-use MCP: approval-gated screenshot/mouse/keyboard/UIA/clipboard, browser-style act->see responses, autostart on logon.
