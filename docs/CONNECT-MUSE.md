# Connect Muse to standby-cua (owner test)

1. Install v0.2.7+ (EXE/MSI/portable). The GUI wizard opens automatically;
   if not, Start Menu → **standby-cua**, or run `open-gui.bat` in
   `%LOCALAPPDATA%\standby-cua`. Errors go to `gui-error.log` there.
2. In the GUI: **Tunnel setup** → Quick Tunnel (trial) or Named Tunnel +
   Cloudflare Access (stable). Copy the tunnel URL shown in the GUI.
3. **Add agent** → a 6-digit pairing code appears (10 minutes, one-time).
4. Give Muse only: the tunnel URL + pairing code. Never give your
   per-agent token or Cloudflare token in chat.
5. Muse pairs: `POST <tunnel-url>/pair {"code":"123456","agent_name":"Muse"}`
   and stores the returned token privately (`X-CUA-Token` header).
   The PC is still **locked** after pairing.
6. Muse requests a session; an approval popup appears on the PC showing
   agent name + purpose. Choose **Guide** (AI points, you click) or
   **Control**, duration (default 2 hours), then Accept. Default is No;
   timeout/Esc declines.
7. Test: Guide step card + orange frame/cursor, then Control screenshot,
   then **Lock** (floating pill / GUI Revoke all). Say "stop" in chat to
   revoke immediately.
