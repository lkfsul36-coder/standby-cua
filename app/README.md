# standby-cua GUI — Tauri v2 + React + shadcn/ui

Modern desktop GUI replacing the WinForms GUI (which Ethan rejected).
Design follows the MIT [kitlib/tauri-app-template](https://github.com/kitlib/tauri-app-template)
concepts (Tauri v2 + React + TypeScript + shadcn/ui + Tailwind, tray-ready,
dark/light) with our own WARP-like status screen and orange accent.
No template code was copied; components are standard shadcn/ui patterns.

## Screens
- **Home**: big Locked/Controlling status, 1-2-3 wizard cards
  (Add agent → Tunnel → Approve), tunnel summary, Lock all.
- **Agents**: pairing code (6-digit, 10 min, one-time), agent cards with
  Guide (blue) / Control (orange) rings, rename, lock, remove (confirm).
- **Tunnel**: Quick vs Named cards (no wall-of-text textbox), token paste,
  current URL + copy, numbered Named Tunnel steps.
- **Settings**: reduce animations, audit log, lock all.
- **Approval invite**: game friend-invite card, bottom-right slide-up,
  avatar mode ring, Guide/Control segmented pill, 30m/2h/8h/Forever pills,
  countdown ring, 90s auto-Decline, Decline is the default focus.

## Backend integration
`src-tauri/src/lib.rs` reads/writes the same state files as the Rust
server (`rust/src/main.rs`) and legacy builds in the app data dir
(`%LOCALAPPDATA%\standby-cua` / `~/Library/Application Support/standby-cua`
/ `~/.local/share/standby-cua`, or `$CUA_HOME`):
`agents.json`, `pairing.json`, `queue.json`, `tunnel.json`, `config.json`,
`approval-request.json`, `cua-audit.log`. Tokens are never shown in the UI;
only their hashes exist in `agents.json`.

## Develop / build
```sh
npm install
npm run build          # frontend only (tsc + vite) — verified in CI-less VM
npm run tauri dev      # needs Rust + platform webview deps
npm run tauri build    # installer bundles (needs Rust; macOS needs a real .icns)
```

## No console windows (Windows)
Release builds use `windows_subsystem = "windows"` (`src/main.rs`), and
child console tools (cloudflared) are spawned with `CREATE_NO_WINDOW`
(`hide_console` in `src-tauri/src/lib.rs`), so no cmd/console window
ever pops up. Errors surface in the UI / audit log only. Keep this
when adding new child processes.
