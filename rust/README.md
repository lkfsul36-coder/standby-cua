# standby-cua — Rust rewrite (branch: rust-rewrite)

Full Rust conversion: server + stdio bridge + egui GUI + game-invite
approval popup + orange control frame/cursor overlay + guide step card +
tray (Windows/macOS). Same wire protocol and state files as legacy
(`agents.json`, `pairing.json`, `queue.json`, `guide.json`, audit log),
40 tools with identical definitions (`src/tools.json`, generated from the
legacy single source of truth).

## Build
```sh
cargo build --release              # server + bridge + CLI (single binary)
cargo build --release --features gui   # + egui GUI/overlay/popup/tray
cargo test
python3 tests/protocol_test.py target/debug/standby-cua
```

## Run
```sh
standby-cua serve        # 127.0.0.1:18766, LOCKED by default
standby-cua pair-code    # 6-digit, 10 min, one-time, 5 wrong attempts
standby-cua bridge       # stdio MCP bridge (Glama/Docker/.mcpb)
standby-cua gui          # egui main window (gui feature)
standby-cua approve <agent> [30|120|480|forever] [guide|control]
```

## Parity status
Done: pairing, Guide/Control enforcement, approval (popup/native/chat/CLI,
default No, 90s auto-decline), queue, clipboard modes, dangerous-command
dialog, audit, tunnel status, guide state machine, shell/file/process,
screenshot/input/clipboard via OS helpers (xdotool/cliclick/screencapture…).
Pending before merging to main: Windows native backend (screenshot/input/
UIA/admin via windows crate — currently clear UNSUPPORTED), real-device
GUI/overlay test on Windows/macOS, installer packaging of the Rust binary.
Legacy Python/PowerShell stays on main until parity tests pass on device.
