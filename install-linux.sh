#!/bin/sh
# standby-cua Linux install: per-user, NO sudo/admin.
# Installs to ~/.local/share/standby-cua, wrapper ~/.local/bin/standby-cua,
# autostart via systemd user service (locked standby). Usage:
#   ./install-linux.sh            install + start
#   ./install-linux.sh --uninstall
set -eu
DIR="$(cd "$(dirname "$0")" && pwd)"
DATA="${XDG_DATA_HOME:-$HOME/.local/share}/standby-cua"
BIN="$HOME/.local/bin"
UNIT_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"

if [ "${1:-}" = "--uninstall" ]; then
  systemctl --user disable --now standby-cua.service 2>/dev/null || true
  rm -f "$UNIT_DIR/standby-cua.service" "$BIN/standby-cua"
  systemctl --user daemon-reload 2>/dev/null || true
  echo "Removed service + wrapper. Settings/agents kept in $DATA (delete it yourself for a full wipe)."
  exit 0
fi

command -v python3 >/dev/null || { echo "python3 required (stdlib only, no pip packages)."; exit 1; }
mkdir -p "$DATA" "$BIN" "$UNIT_DIR"
cp "$DIR/cua-server.py" "$DATA/cua-server.py"
cat > "$BIN/standby-cua" <<EOF
#!/bin/sh
exec python3 "$DATA/cua-server.py" "\$@"
EOF
chmod +x "$BIN/standby-cua"
cat > "$UNIT_DIR/standby-cua.service" <<EOF
[Unit]
Description=standby-cua MCP server (locked standby)
After=graphical-session.target

[Service]
ExecStart=/usr/bin/env python3 $DATA/cua-server.py
Restart=on-failure
RestartSec=3

[Install]
WantedBy=default.target
EOF
if systemctl --user daemon-reload 2>/dev/null; then
  systemctl --user enable --now standby-cua.service
  echo "standby-cua installed (no sudo) and running locked on 127.0.0.1:18766."
else
  echo "standby-cua installed (no sudo). No systemd user session found; start it with: standby-cua"
fi
echo "Next: standby-cua pair-code   # 6-digit code for your agent"
echo "Desktop helpers (optional): xdotool wmctrl scrot/gnome-screenshot xclip zenity"
case ":$PATH:" in *":$BIN:"*) ;; *) echo "Note: add $BIN to PATH to use the standby-cua command.";; esac
