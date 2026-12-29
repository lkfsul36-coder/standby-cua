#!/bin/sh
# standby-cua macOS install: per-user, NO sudo/admin.
# Installs to ~/Library/Application Support/standby-cua, wrapper
# ~/.local/bin/standby-cua, autostart via LaunchAgent (locked standby).
# Usage: ./install-macos.sh [--uninstall]
set -eu
DIR="$(cd "$(dirname "$0")" && pwd)"
DATA="$HOME/Library/Application Support/standby-cua"
BIN="$HOME/.local/bin"
PLIST="$HOME/Library/LaunchAgents/com.standby-cua.plist"

if [ "${1:-}" = "--uninstall" ]; then
  launchctl bootout "gui/$(id -u)/com.standby-cua" 2>/dev/null || true
  rm -f "$PLIST" "$BIN/standby-cua"
  echo "Removed LaunchAgent + wrapper. Settings/agents kept in $DATA (delete it yourself for a full wipe)."
  exit 0
fi

command -v python3 >/dev/null || { echo "python3 required (stdlib only; Xcode CLT provides it)."; exit 1; }
mkdir -p "$DATA" "$BIN" "$HOME/Library/LaunchAgents" "$HOME/Library/Logs"
cp "$DIR/cua-server.py" "$DATA/cua-server.py"
cat > "$BIN/standby-cua" <<EOF
#!/bin/sh
exec python3 "$DATA/cua-server.py" "\$@"
EOF
chmod +x "$BIN/standby-cua"
cat > "$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>com.standby-cua</string>
  <key>ProgramArguments</key><array>
    <string>/usr/bin/env</string><string>python3</string>
    <string>$DATA/cua-server.py</string>
  </array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>StandardOutPath</key><string>$HOME/Library/Logs/standby-cua.log</string>
  <key>StandardErrorPath</key><string>$HOME/Library/Logs/standby-cua.log</string>
</dict></plist>
EOF
launchctl bootout "gui/$(id -u)/com.standby-cua" 2>/dev/null || true
launchctl bootstrap "gui/$(id -u)" "$PLIST"
echo "standby-cua installed (no sudo) and running locked on 127.0.0.1:18766."
echo "Next: standby-cua pair-code   # 6-digit code for your agent"
echo "Grant Screen Recording + Accessibility to python3 in System Settings for screenshot/input."
echo "Optional mouse control: brew install cliclick"
case ":$PATH:" in *":$BIN:"*) ;; *) echo "Note: add $BIN to PATH to use the standby-cua command.";; esac
