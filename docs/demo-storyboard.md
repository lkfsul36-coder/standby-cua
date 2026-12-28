# Demo GIF storyboard (real capture only, ~20 seconds)

Goal: a visitor gets the whole idea before reading a word — *agent on standby,
owner approves, agent acts, owner revokes.* Record after first real install +
approval on the owner's PC. No mockups, no faked popups.

| # | Shot (2-4s each) | On-screen caption |
|---|---|---|
| 1 | Tray icon red (locked). Agent chat: "connecting to your PC…" | `Standby. Locked by default.` |
| 2 | Approval popup appears, cursor hovers **No** (default), then clicks **Yes** | `Nothing happens until you say yes.` |
| 3 | Tray icon turns green. Agent takes a screenshot, clicks an app, types one line — act→see in one round trip | `Full non-admin control, audited.` |
| 4 | Admin request popup showing exact target + reason; owner clicks **No** | `Admin is per-target. No is a real answer.` |
| 5 | Right-click tray → **Revoke approval**; icon back to red; agent's next call refused | `Revoke any time. Back to standby.` |

Capture checklist:
- [ ] Redact token, username, personal paths, chat content before export
- [ ] 1280px wide max, < 5 MB GIF (or MP4 + GIF fallback), loop cleanly
- [ ] Save as `docs/screenshots/demo.gif`, uncomment the README Demo image line
- [ ] Also grab stills: `approval-popup.png`, `admin-popup.png`, `tray-states.png`
