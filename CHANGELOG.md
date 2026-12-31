## 0.3.19
- Fix in-app update not reopening itself (Ethan 2026-12-31: "The update can't reopen its self"; tunnel stayed offline/1033). Root cause: the NSIS POSTINSTALL hook relaunched `$INSTDIR\standby-cua.exe`, but the installed GUI binary is `standby-cua-app.exe` (no `mainBinaryName` is set, so Tauri installs the Cargo binary name) — the hook Exec'd a file that does not exist and failed silently, and the app passed only `/S`, never Tauri's official silent-relaunch flag. Fix, three layers: (1) update now installs with `/S /R` so Tauri's template relaunches the app as the logged-in user (RunAsUser); (2) POSTINSTALL hook fixed to `${MAINBINARYNAME}.exe` + RunAsUser for updates started by older versions (skipped when `/R` is present, so no duplicate GUI); (3) a detached hidden relaunch helper waits for the installer to finish and reopens the GUI if it is not running (retries, logs to `update-relaunch.log`, no console window). The installer's PREINSTALL process-kill no longer matches the update launcher/helper or its own ancestor chain.
- Tunnel resumes after update/restart: if the tunnel was connected/starting and our cloudflared is not still running, the reopened app restarts the same tunnel mode (Quick gets a fresh URL, Named reconnects on the same hostname) instead of leaving it offline. Stale "Installing…" update status is cleared on startup so the Update button cannot wedge.

## 0.3.18
- Esc human takeover: owner presses Esc while an agent is approved -> AI pauses instantly (input/shell/file-write/admin/guide acting tools return PAUSED; screenshot/session_status observation still works), pill shows "paused — you have control" and a clickable "Hand back to AI" button appears under it; clicking it resumes. Esc sent by the AI itself is ignored (700ms guard). Pause clears on revoke/lock/fresh approval; session_status reports paused. Overlay is click-through everywhere except the button (WM_NCHITTEST), NOACTIVATE so it never steals focus.
- Orange AI cursor smaller (ring r16->r10, arrow ~30px->~19px tall).

## 0.3.17
- Orange frame/cursor overlay persists for the whole approval: it re-asserts topmost+visible twice a second and fully repaints once a second (other topmost windows/focus changes used to bury it with no way back), and it no longer destroys itself on a transient state-file read failure (control.json is rewritten on every tool call; a read landing mid-rename made the frame vanish). It now goes away only after ~3s of explicitly inactive state (revoke/lock/approval expiry, checked against agents.json).
- Overlay appears immediately on approval (dialog/chat) and any approved call including session_status polling re-asserts it, so switching to Control shows the frame without waiting for a tool call.
- State-file writes use per-process temp names (GUI and server write the same files; a shared temp name raced the rename).

## 0.3.16
- One-click in-app update: Update now downloads the native installer inside the app with a progress bar, installs it directly (silent), and the app closes and reopens itself on the new version. No browser, no manual download/run. Only our own GitHub release native setup.exe is fetched/executed; download is size/MZ verified and audited; errors show in the banner with Retry.

## 0.3.15
- Speed: screenshot image sent once as MCP image content (was duplicated base64 in text + structuredContent); defaults 1024px/q55; GDI+ startup + JPEG encoder cached; bilinear downscale; screen bounds cached; input tools return a verification screenshot by default (opt out return_screenshot=false), saving a round-trip; shorter click/key/poll delays; batched typing.
- Orange AI cursor actually drawn now (arrow + ring following the real pointer at ~30fps, partial repaint) plus orange frame and agent/mode pill; overlay forced topmost/shown.
- Mouse moves smooth-interpolate with ease-in-out instead of teleporting, so the owner sees where the AI goes.
- Live feedback: screenshot if_hash dedup (unchanged = no image, poll ~1/s) and GET /stream MJPEG (approved token only, changed frames only, fps/max_width/quality params) for stream-capable clients.

## 0.3.14
- Fix Telegram approval compile errors (E0521/E0061); Windows cargo check passes.

## 0.3.13
- Telegram own-bot phone approval (Guide/Control/Deny, only owner chat ID), in first-start guide + Settings + docs/TELEGRAM.md tutorial.
- Auto-update: stable channel prompt, one-click download, never silent (already in GUI, verified).
- Demo prep shot list docs/DEMO.md (Notepad, GIF+MP4, real footage only).

# Changelog

## 0.3.12

- Tray behaviour: closing the GUI keeps standby-cua running in the system tray; left-click the tray icon to reopen the GUI, right-click for quick options (Open, Add agent, Start Quick Tunnel, Lock all agents, Open audit log, Quit). Right-click no longer also opens the window.
- New incoming agent now also pops an OS notification (plus the approval window forced to front and the sound), so a pairing/session request is visible even when the GUI is hidden in the tray.

## 0.3.11

- Native Windows backend is now real: the Rust server implements screenshot/window_screenshot (GDI BitBlt + GDI+ JPEG, scale/quality/max_width), screen_info (virtual screen + monitors), cursor/mouse/click/drag/scroll, type_text (Unicode SendInput)/key_press/hotkey, window_list/window_focus, clipboard, process_list/process_kill, uia_tree/uia_invoke/wait_for_text (UI Automation COM), open_app, recycle-bin file_delete, dangerous-command and per-target admin popups (native, default No) with single-use grants + UAC via runas, and the orange Guide/control overlay. No more "UNSUPPORTED ... use legacy build" on Windows; all 40 tools work in the native app. return_screenshot=true now appends a JPEG after the action.
- Copy prompt "How to control" rewritten browser-agent style: observe first (screenshot + uia_tree element tree), target elements by name/bounds instead of blind coordinates, act one step at a time and verify with a fresh screenshot after every action.

## 0.3.10

- Approval popup must appear: pairing an agent now immediately pops the approval invite, and session_request waits for the owner's click in the GUI instead of returning "pending" unseen. A background watcher forces the window to the front (always-on-top while pending, centred modal) and plays a sound on every fresh approval request, even if the window was hidden in the tray. Closing the window now hides to tray (Quit in tray menu) so standby popups keep working.
- Sound notifications (Settings toggle, default on): approval request, tunnel Connected, tunnel error.
- System tray connected status: tray icon ring is green when tunnel Connected ✓, amber while starting/downloading or approval waiting, red on error, grey idle; tooltip (and macOS menu-bar title) says the exact status/URL. Tray menu: Open / Lock all agents / Quit.

## 0.3.9

- Tunnel status is now clear and verified: the Tunnel page (and Home) shows a big status card — Downloading cloudflared with a real progress bar only while it actually downloads (never when already present), Starting while waiting, green Connected ✓ only after cloudflared logs that Cloudflare registered the connection, or red Not connected with the real reason if cloudflared exits. Copy prompt now waits for verified Connected instead of trusting a saved URL. Removed the confusing "(downloading cloudflared if needed)" message.

## 0.3.8

- Removed the legacy PowerShell installer from releases: Windows downloads are now only the native Tauri `standby-cua_<version>_x64-setup.exe` / `_x64_en-US.msi`. Release workflow no longer builds/uploads `standby-cua-setup.exe`, `standby-cua.msi` or the Windows portable zip; README updated.

## 0.3.7

- Fix "cloudflared not found" on clean Windows PCs: the native app no longer assumes cloudflared is installed. On Quick/Named tunnel start it looks beside the exe, in the app data dir and on PATH, otherwise downloads the official Cloudflare cloudflared release automatically (hidden, no console window) into the app data dir and verifies it runs. Errors now show the real download/start failure instead of telling users to install cloudflared themselves.

## 0.3.6

- Uninstaller cleanup fix: stops/deletes scheduled tasks and autostart entries first, kills native sidecar + legacy PowerShell watchdog/GUI/tray/tunnel processes (twice, so respawns die too), removes Start Menu/desktop/startup shortcuts and all legacy script/log files, then asks keep/delete settings + audit log (Q44; silent keeps). Native Tauri installer also removes the legacy PowerShell install on install (NSIS hooks), so the old watchdog can no longer pop up after upgrading.

## 0.3.5

- Auto check for updates on startup (GitHub releases): GUI banner notifies when a newer version exists, one click opens the installer download. No silent install (Q20). Settings: auto-check toggle (default on) + Check now.

## 0.3.4

- Fix Tauri detection: desktop app actions no longer misreport backend errors as "browser preview is read-only". Uses isTauri()/__TAURI_INTERNALS__; only a real browser preview is read-only, desktop errors show the real cause.

## 0.3.3

- First-start guide page: choose Try it (Quick Tunnel) or Long-term (Named Tunnel); choice is marked down in config.json and auto-started before Copy prompt. Copy prompt / MCP config / MCP URL are blocked with a warning until a real tunnel URL is ready — never copies a placeholder. Quick Tunnel URL is now captured from cloudflared into tunnel.json; Named Tunnel asks for hostname so its URL is filled in. Docs: docs/FIRST-START.md.

## 0.3.2

- Add Agent main button is now Copy prompt (pairing code + tunnel URL + connection instructions in one paste); Copy code is secondary. Tauri and Windows GUI.

## 0.3.1

- Add Agent UX: pairing code pre-generates when the Agents tab opens, instant Generating/Copied toast feedback (no silent copy), and copy-paste onboarding: Copy agent prompt (pair + MCP URL + approval flow, tunnel URL filled in), Copy MCP config for Claude/Cursor, Copy MCP URL. Windows GUI copy buttons now show Copied! and include Copy agent prompt.

## 0.3.0

- Native Rust release: Tauri GUI (own exe/icon/tray, no PowerShell console) bundles the Rust MCP server as a sidecar and starts it locked by default. Windows NSIS/MSI installers built in CI with the native server included.

## 0.3.0

- Server watchdog no longer treats a clean exit (already running) as a failure or shows the antivirus message box. Built-in extra-approval command patterns moved out of the PowerShell script into `dangerous-patterns.json`, reducing script-scanner surface; settings overrides still work.

## 0.3.0

- Fix Windows GUI paint crash: LinearGradientBrush now uses the LinearGradientMode enum instead of a string (red-X paint errors). GUI windows now ShowInTaskbar (taskbar/Alt+Tab visible).

## 0.2.11
- No console windows: server watchdog, GUI, tray and tunnel now
  start hidden via `launch-hidden.vbs` (wscript, window style 0);
  installer finish/start, logon tasks and Start Menu shortcuts call
  it directly instead of `cmd /c start /min *.bat`. Output goes to
  `server.log` / `gui-error.log` / `tray-error.log` / `tunnel.log`
  beside the app; a message box appears only on failure. Approval
  popups and overlay also launch `-STA -WindowStyle Hidden`.
  Portable: double-click `start-portable.vbs`.
- Tauri GUI (branch): note + `CREATE_NO_WINDOW` for cloudflared
  child processes so no console flashes there either.

## 0.2.10
- Windows GUI redesign: soft light/dark palette (no pure-black
  rectangle), logo header with status pill, rounded step cards
  (1 Add agent / 2 Tunnel / 3 Approve) in the setup wizard, and
  custom-painted rounded buttons/cards with hover states in the
  wizard, main status, pairing, tunnel and settings windows.
  Buttons previously rendered as flat rectangles because rounding
  was only applied on resize.

## 0.2.9
- Fix garbled Chinese / parse errors on Windows PowerShell 5.1:
  `gui-cua.ps1`, `approve-popup-cua.ps1`, `approve-admin-popup.ps1`
  and `approve-dangerous-popup.ps1` now carry a UTF-8 BOM (PS 5.1
  reads BOM-less files as ANSI; pwsh 7 hid this in CI).
  `tests/Test-Syntax.ps1` now fails CI if any .ps1 has non-ASCII
  bytes without a BOM, and parses every .ps1 recursively.

## 0.2.8
- Defender AMSI fix: removed `-EncodedCommand`/base64 command execution
  (shell/admin now run a temp .ps1 file), replaced
  `-ExecutionPolicy Bypass` with `RemoteSigned` everywhere, split user32
  P/Invoke into `native-win.ps1` loaded guarded (an AMSI block there no
  longer kills the server/GUI; input tools report unavailable), removed
  `GetAsyncKeyState`/`mouse_event` from the overlay (WinForms mouse/
  modifier state; Do-this-step click delegated to the server), and the
  watchdog stops after 5 failures instead of restarting forever.
  Long-term fix remains the Rust binary (no PowerShell/AMSI surface).

## 0.2.7
- Fix GUI not opening after install: GUI windows no longer start at
  Opacity 0 (fade timer could leave them invisible); `open-gui.bat`
  runs PowerShell with `-STA` (required for WinForms), minimized instead
  of hidden, logging errors to `gui-error.log` with a message box on
  failure; GUI is single-instance (mutex). EXE installer opens the GUI
  wizard at end of install even if the finish-page box is unchecked;
  MSI now launches the GUI after install too; Start Menu shortcut
  renamed to "standby-cua" with logo icon; portable start uses the same
  launcher.

## 0.2.6

- Portable builds: `standby-cua-portable-windows.zip` (unzip, run
  `start-portable.bat`, config stays in folder, no install/autostart)
  and `standby-cua-portable-linux.tar.gz` / `-macos.tar.gz`
  (`./run-portable.sh`, state in `./data`). Build with
  `python3 build-portable.py`.

## 0.2.5
- Fix Windows tools/list: splice raw tool-definitions JSON instead of
  ConvertTo-Json (depth truncation broke CI protocol test on v0.2.4);
  set ContentLength on MCP responses.

## 0.2.4
- Tool definitions rewritten for agent tool selection (Glama TDQS):
  all 40 tools now state purpose, when to use / not use (including
  sibling-tool disambiguation), safety and side effects, approval/mode
  and platform limits, return shape and an example call. Every
  parameter has a description with type constraints, enums, defaults
  and caps; tools carry title, MCP annotations (read-only/destructive/
  idempotent hints) and outputSchema. One shared definition set:
  `cua-server.py` tool_defs() feeds the Linux/macOS server, stdio
  bridge (Glama/Docker/.mcpb) and, embedded as identical JSON, the
  Windows PowerShell server.

## 0.2.3
- Game friend-invite approval popup: rounded card slides/fades in from
  bottom-right (ease-out), avatar with mode colour ring (Guide blue /
  Control orange / locked grey), agent name + purpose, Guide/Control and
  duration pills, Accept/Decline pills, countdown ring + bar with
  auto-decline on timeout, sound, multiple requests stack upward.
  Default No (Decline focused, Enter/Esc/timeout = No). Windows WinForms;
  Linux/macOS tkinter card with native-dialog fallback.
- Top floating pill while controlling: agent + remaining time + one-click
  Lock. Guide target breathing halo + completion check animation.
  Tray breathing orange dot while approval is pending.
- Auto dark/light + frosted translucent cards where the platform allows.
- Settings > General > Reduce animations toggle (default animations on;
  OS reduce-motion respected when unset): instant popup, static halo/dot.

## 0.2.3
- Smoother/rounder UI: pill buttons, rounded windows/step card, fade-in, hover, orange accent (black-white theme kept), smoothed AI cursor, ease-out ghost-cursor glide.
- Two separate modes per agent: Guide only (AI points, owner clicks; click/type/shell-write blocked) vs Control (full), chosen in approval popup, GUI toggle, session_status.mode.
- Promotion/registry engineering: `glama.json`, stdio bridge
  (`bridge.py`, Python stdlib, lists the real 40 tools and forwards to
  the owner's local server; clear locked/unavailable error when it is
  not running/paired), `Dockerfile` for Glama scoring, and
  `build-mcpb.py` + `server.json` for MCP Registry / Smithery
  (.mcpb bundle; fill fileSha256 from the uploaded release asset).

## 0.2.1

- Guide mode (`guide_show`/`guide_next`/`guide_close`/`guide_status`):
  remote, approval-gated on-screen guide — orange frame around the
  screen, orange AI (ghost) cursor, coloured target ring/box + label,
  step card with title/step/why and Help / Do this step / Next / Close.
  Owner clicks themselves; step auto-completes on click in the box,
  Next, or Ctrl+Shift+Space; Help flags the agent; Do this step is the
  guide/control switch for one step, dangerous steps locked. Windows
  WinForms click-through overlay; Linux/macOS tkinter overlay.
- Orange AI-control indicator: orange screen frame + orange AI cursor +
  agent pill while an agent is approved/controlling; disappears on
  lock/revoke/expiry.
- Tools: 36 → 40.


## 0.2.0
- Linux and macOS support: `cua-server.py` (Python 3 standard library only) speaks the same protocol as Windows (pairing, locked-by-default approval dialog/chat/CLI, queue, audit, shell/files/processes/clipboard, screenshot, input where helpers exist; UIA and per-target admin return clear unsupported errors). `install-linux.sh` (systemd user service) and `install-macos.sh` (LaunchAgent) install per-user with no sudo. Linux protocol test in CI (`tests/test_protocol.py`); macOS not yet tested on a real Mac.
- No admin needed to install on any platform, verified in the installers: NSIS `RequestExecutionLevel user` + `%LOCALAPPDATA%`, WiX MSI `Scope="perUser"` + LocalAppDataFolder, Linux/macOS per-user scripts.
- README: platform support table; other projects referred to generically only.

## 0.1.7
- Logo: `assets/logo.png` / `logo.svg` / multi-size `logo.ico`, shown at the top of the README, used as the NSIS installer/uninstaller icon, MSI product icon (ARPPRODUCTICON) and GUI window icon. Tray keeps its coloured status dot (offline/locked/approved).

## 0.1.6
- Agent names: agent reports its own name at pairing; duplicates auto-numbered (Muse, Muse 2); owner can edit agent names in GUI settings. Unlimited paired agents. Revoking/removing an agent now asks for confirmation.
- Quick Tunnel URL changes: recorded to tunnel.json, shown in GUI, Windows balloon notification on change, and reported to agents in pairing response, session_status and MCP initialize instructions with a may-change warning. GUI suggests a long-term Named Tunnel on every start until one is set up.
- Tutorial: free-domain routes cc.cd (DNSHE) and dpdns.org (DigitalPlat) side by side in docs/TUNNEL-TUTORIAL.md (EN+ZH) and the in-app wizard - register, delegate NS to Cloudflare, then Named Tunnel + Access. Video tutorial link slot marked TODO pending a real recording.

## 0.1.5
- Beta release. AI-assisted project; Windows on-device testing still pending.
- Installer (EXE/MSI) no longer has any token fields; installation succeeds with nothing to fill in. Setup moved to the GUI first-run wizard.
- Agent pairing: GUI **Add agent** shows a 6-digit one-time pairing code (10-minute expiry, invalid after 5 wrong attempts); the agent exchanges it at `POST /pair` `{code, agent_name}` for its own permanent per-agent token, sent afterwards as `X-CUA-Token`. Per-agent tokens are hashed at rest and individually revocable in settings.
- Approval popup shows agent name + purpose; owner chooses 30 minutes / 2 hours / 8 hours / forever. Approvals can be changed or revoked in settings. Locked by default.
- Multi-agent queue: one agent controls the desktop, others wait FIFO with read-only / screenshot / shell access; owner can queue-jump an agent (5-second cooldown). Clipboard is controlling-agent only by default, configurable in settings.
- Dangerous shell commands need extra approval via a scrollable list with approve-all; per-agent "don't ask again" is permanent and revocable in settings.
- Admin approval remains per-target and one-time, with a 5-second cooldown by default.
- Audit log is text-only and kept for 30 days.
- Tunnel setup in the GUI wizard: Quick Tunnel by default for trials (no account, temporary `trycloudflare.com` URL), or Named Tunnel + Cloudflare Access for a stable hostname. New step-by-step guide in English and Chinese: `docs/TUNNEL-TUTORIAL.md`.
- GUI follows the Windows display language (English / Chinese) with a black-and-white theme.
- Approval via Windows notification + tray icon + sound (session and admin): click to review, default No preserved (ignore/timeout = No), tray menu opens status GUI or dismisses.
- Status GUI (`gui-cua.ps1` / `open-gui.bat`): WARP-style card, big Offline/Locked/Approved status, tunnel mode, approval countdown, request/revoke/log/tunnel buttons, light/dark. Tray left-click opens it.
- Tray icon (`tray-cua.ps1`): offline/locked/approved status, one-click revoke, audit log shortcut.
- README: feature overview, FAQ/troubleshooting; demo storyboard and launch drafts in `docs/`.

## 1.1.0
- Full non-admin access: shell_run, file_list/read/write/delete, process_list/kill.
- Admin per-target one-time flow: admin_request popup (exact target+reason, default No), admin_approve_chat (hash-bound), admin_run consumes grant + RunAs/UAC.
- Hardening: single-instance mutex, watchdog restart loop, audit log rotation, per-request error isolation, GET /health, generic CUA_* config env vars.

## 1.0.0
- Initial standby computer-use MCP: approval-gated screenshot/mouse/keyboard/UIA/clipboard, browser-style act->see responses, autostart on logon.
