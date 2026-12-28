# standby-cua v0.1.0 (draft release notes)

First public release: standby computer-use MCP for Windows.

## Highlights
- Standby on logon (watchdog + single-instance mutex), default locked.
- Owner approval per session: PC popup (default No) or chat approval, 2h expiry, revocable.
- 36 MCP tools: screenshot/mouse/keyboard/UIA/clipboard, batch act->see loop, full non-admin shell/files/processes.
- Admin per-target one-time grant (exact target+reason popup, hash-bound, 10 min, single use) + UAC. No standing admin.
- Audit log with rotation; generic CUA_* config; GET /health.

## Known limits
- Windows only; elevated windows may refuse input (UIPI); lock/UAC screens not capturable.
- Admin shell output not captured.
- Demo screenshots pending first on-device capture (see docs/screenshots/).

## Install
See README 60-second quickstart. Never expose the port directly; use a tunnel + access control.
