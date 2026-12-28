# Contributing

Thanks for helping make standby-cua safer and more reliable.

## Ground rules
- Security first: never weaken the approval gate, admin one-time grant, or localhost default without discussing it in an issue first.
- No secrets in commits: tokens, `token.txt`, approval/grant files, audit logs, personal screenshots.
- Keep it dependency-light: Windows PowerShell 5.1 native is a feature.
- Real captures only for docs/screenshots; redact personal data.

## Dev loop
1. Fork, branch, edit.
2. Run `tests/Test-Syntax.ps1` and `tests/Test-Protocol.ps1` on Windows (CI does the same on windows-latest).
3. Update README/CHANGELOG when tools or approval behaviour change.
4. Open a PR describing what changed, why, and how you tested it on a real Windows machine.

## Good first issues
- Multi-monitor screenshot regions, window-relative coordinates, tray icon with lock/unlock, signed releases.
