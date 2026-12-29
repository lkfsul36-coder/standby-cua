# Use standby-cua from your agent

standby-cua is a plain **MCP-over-HTTP** server. Any agent with a remote
(Streamable HTTP) MCP client can drive it — Muse, Claude Code, Cursor,
Windsurf, Cline, Roo Code, Codex, Gemini CLI, OpenHands, and generic MCP
clients. Agents that ship their own computer-use (UI-TARS, Microsoft UFO)
are alternatives, not clients; see the note at the end.

> Compatibility honesty: client config dialects differ (`url` vs `httpUrl`
> vs `serverUrl`, `streamableHttp` vs `streamable-http`) and change between
> versions. Snippets below follow each client's documented form at time of
> writing; if a flag is rejected, check that client's `--help`/docs.
> stdio-only clients need a bridge such as `mcp-remote` (see Generic).

## Pair first, then connect

There is no shared token to copy from the installer. Each agent pairs
once and gets its own permanent per-agent token:

1. Ask the owner to open the standby-cua GUI, choose **Add agent**, and
   give you the 6-digit one-time pairing code it shows. The code expires
   after 10 minutes and becomes invalid after 5 wrong attempts, so use
   it promptly and do not guess.
2. Exchange the code for your token (base URL is the tunnel hostname, or
   `http://127.0.0.1:18766` locally):

   ```http
   POST https://cua.example.com/pair
   Content-Type: application/json
   CF-Access-Client-Id: <service-token-id>
   CF-Access-Client-Secret: <service-token-secret>

   {"code": "<6-digit-code>", "agent_name": "<your-agent-name>"}
   ```

   The two `CF-Access-*` headers are only needed behind a Named Tunnel
   with Cloudflare Access; omit them for a Quick Tunnel or a local
   connection.
   Your reported `agent_name` is kept; duplicates are auto-numbered
   (`Muse`, `Muse 2`). The owner can rename you in GUI settings.
   There is no limit on paired agents. The response also reports the
   current tunnel mode/URL: a Quick Tunnel URL may change on restart -
   do not hard-code it; check `session_status` for the current URL and
   prefer a Named Tunnel for a stable URL.
3. Store the token from the response in your secret store. Never echo it
   in chat, print it in logs, or commit it. If it is lost or revoked,
   ask the owner for a new pairing code and pair again.
4. Connect to the MCP endpoint with the token on every request.

## What every client needs

- URL: `https://cua.example.com/mcp` (named tunnel; `example.com` is a
  placeholder for the owner's domain) or the Quick Tunnel
  `https://<random>.trycloudflare.com/mcp`, or locally
  `http://127.0.0.1:18766/mcp`
- Headers (placeholders — use your secret store / env vars, never commit):
  - `X-CUA-Token: <per-agent-token>` (from pairing, above)
  - Named tunnel + Cloudflare Access only:
    `CF-Access-Client-Id: <service-token-id>` and
    `CF-Access-Client-Secret: <service-token-secret>`

A static MCP config cannot pair by itself: do the `/pair` exchange first
(with any HTTP tool), then put the returned token into the client config
below via a secret store or env var where the client supports it, or a
user-level (never committed project) config file.

## Copy-paste system prompt (all agents)

Put this in your agent's rules file (`CLAUDE.md`, `.cursor/rules/`,
`.clinerules`, `.roo/rules/`, `AGENTS.md`, system prompt, …):

```text
You can control my Windows PC through the standby-cua MCP server.
Rules, no exceptions:
1. If you have no standby-cua token yet, ask me to open the GUI, choose
   Add agent, and give you the 6-digit pairing code. Exchange it at
   POST /pair {"code": "...", "agent_name": "<your name>"} for your own
   per-agent token, store that token in your secret store, and never
   echo it back. The code expires in 10 minutes; do not guess codes.
2. First call session_status. If not approved, call session_request
   with your agent_name and a clear purpose, and WAIT for me to approve
   on the popup (or in chat). I choose the duration (30m/2h/8h/forever).
   Never try to bypass the lock; locked means locked. If another agent
   is controlling the desktop you may be queued (read-only/screenshot/
   shell only) until it is your turn.
3. After approval, screenshot first, then act. Prefer batch_actions so
   each round trip returns a fresh screenshot (act -> see loop).
4. Passwords, OTPs and payment details: I type them myself. Stop at
   those screens and hand over; never ask me to paste secrets in chat.
5. Dangerous shell commands need my extra approval from the popup list;
   wait for it instead of working around it.
6. Admin/elevated actions need a separate admin_request with the exact
   target and reason; wait for my one-time approval + UAC. No standing
   admin, no elevation tricks.
7. If I say stop, immediately call session_revoke and stop acting.
8. When approval expires, re-request with session_request instead of
   retrying refused calls.
9. Report what you did; everything is audit-logged on my PC anyway.
```

## Per-agent config

### Muse / generic MCP client
Add a remote MCP server with the URL and the three headers above
(Settings → Connectors / MCP servers, exact UI varies). Then paste the
system prompt into the agent's instructions.

### Claude Code
```bash
claude mcp add --transport http --scope user standby-cua https://cua.example.com/mcp \
  --header "X-CUA-Token: <per-agent-token>" \
  --header "CF-Access-Client-Id: <id>" \
  --header "CF-Access-Client-Secret: <secret>"
claude mcp list   # add does not test the token
```
Rules file: `CLAUDE.md`.

### Cursor (`~/.cursor/mcp.json`, user scope — tokens must not go in a committed project file)
```json
{ "mcpServers": { "standby-cua": {
  "url": "https://cua.example.com/mcp",
  "headers": { "X-CUA-Token": "<per-agent-token>",
               "CF-Access-Client-Id": "<id>",
               "CF-Access-Client-Secret": "<secret>" } } } }
```

### Windsurf (`~/.codeium/windsurf/mcp_config.json`)
Same as Cursor but the URL field is `serverUrl` in classic Windsurf
(newer builds also accept `url`):
```json
{ "mcpServers": { "standby-cua": {
  "serverUrl": "https://cua.example.com/mcp",
  "headers": { "X-CUA-Token": "<per-agent-token>",
               "CF-Access-Client-Id": "<id>",
               "CF-Access-Client-Secret": "<secret>" } } } }
```

### Cline (`cline_mcp_settings.json`)
Note camelCase `streamableHttp`:
```json
{ "mcpServers": { "standby-cua": {
  "url": "https://cua.example.com/mcp", "type": "streamableHttp",
  "headers": { "X-CUA-Token": "<per-agent-token>",
               "CF-Access-Client-Id": "<id>",
               "CF-Access-Client-Secret": "<secret>" } } } }
```

### Roo Code (`.roo/mcp.json` or global `mcp_settings.json`)
Note hyphenated `streamable-http` (different from Cline):
```json
{ "mcpServers": { "standby-cua": {
  "url": "https://cua.example.com/mcp", "type": "streamable-http",
  "headers": { "X-CUA-Token": "<per-agent-token>",
               "CF-Access-Client-Id": "<id>",
               "CF-Access-Client-Secret": "<secret>" } } } }
```

### Codex / ChatGPT (`~/.codex/config.toml`)
ChatGPT web does not read local Codex config; Codex CLI / IDE / desktop do.
Use env vars for secrets where possible:
```toml
[mcp_servers.standby-cua]
url = "https://cua.example.com/mcp"
http_headers = { "X-CUA-Token" = "<per-agent-token>", "CF-Access-Client-Id" = "<id>", "CF-Access-Client-Secret" = "<secret>" }
```

### Gemini CLI (`~/.gemini/settings.json`)
Use `httpUrl` — plain `url` is SSE-only in Gemini CLI:
```json
{ "mcpServers": { "standby-cua": {
  "httpUrl": "https://cua.example.com/mcp",
  "headers": { "X-CUA-Token": "<per-agent-token>",
               "CF-Access-Client-Id": "<id>",
               "CF-Access-Client-Secret": "<secret>" } } } }
```

### OpenHands
`config.toml`:
```toml
[mcp]
shttp_servers = ["https://cua.example.com/mcp"]
```
Header support varies by version; if custom headers are unavailable in
your build, use the stdio bridge below or a local-only endpoint.

### Generic / stdio-only clients (bridge)
```json
{ "mcpServers": { "standby-cua": {
  "command": "npx", "args": ["-y", "mcp-remote",
    "https://cua.example.com/mcp",
    "--header", "X-CUA-Token: <per-agent-token>",
    "--header", "CF-Access-Client-Id: <id>",
    "--header", "CF-Access-Client-Secret: <secret>"] } } }
```

## Not clients: UI-TARS / UFO
UI-TARS Desktop and Microsoft UFO are standalone computer-use agents with
their own model loop, not MCP clients for standby-cua. Pick one approach:
your existing agent + standby-cua (approval-gated, tunnel-friendly), or a
built-in agent running on the PC. Don't stack both controlling one desktop.

## How to control

- Observe first: call session_status, then session_request (owner approves Guide = you point, they click; Control = you operate). You start locked. Then screenshot BEFORE any action and screen_info/window_list to know the layout. Never click from memory of a previous screen.
- Target elements, not pixels: prefer uia_tree to read the foreground window's element tree (name/type/bounds, like a DOM/accessibility tree) and uia_invoke by element name; use window_list/window_focus by title; wait_for_window/wait_for_text instead of fixed sleeps. Fall back to click coordinates only when no element matches, using the centre of the element bounds from uia_tree or the latest screenshot.
- Act one step at a time: click/type_text/key_press/hotkey/scroll/drag, input tools return a verification screenshot by default (return_screenshot=false to opt out) — check it before the next step. Cursor moves are smooth/interpolated and the orange AI cursor/frame + agent pill show the owner where you act; use visible cursor/keyboard, not shell, when the owner should see it. For live feedback poll screenshot about once a second passing if_hash=<last frame_hash> (unchanged frames return no image), or GET /stream?fps=5 MJPEG with your token header if your client can consume a stream. If the screen did not change as expected, re-observe (screenshot + uia_tree) and re-target; do not repeat the same blind click.
- Typing: click/focus the field first, screenshot to confirm focus, type_text, then verify the text landed before pressing Enter.
- Tools (40): session_status/session_request/session_revoke, screenshot/window_screenshot/screen_info/cursor_pos, mouse_move/click/drag/scroll/type_text/key_press/hotkey/wait, window_list/window_focus, uia_tree/uia_invoke, guide_show/guide_next/guide_close/guide_status, clipboard_get/clipboard_set, batch_actions, wait_for_text/wait_for_window, open_app, shell_run, file_list/file_read/file_write/file_delete, process_list/process_kill, admin_request/admin_approve_chat/admin_run. Call tools/list for exact schemas.
- Guide vs Control: Guide = guide_show highlights the target with an orange box + step card, the owner clicks, you advance with guide_next and poll guide_status. Control = you operate directly. Ask for the mode you need; the owner can switch/lock any time, or press Esc to pause you and take over (acting tools then return PAUSED — poll session_status and wait for the owner to click 'Hand back to AI').
- Approval: nothing runs until the owner approves on the PC (your name + purpose shown, default No; default 2h). Admin actions need separate one-time approval per exact target; dangerous shell commands need extra approval. Orange frame/cursor shows where you act and disappears when locked.
- Audit/revoke: every action is logged (text only, 30 days) under your agent name. Owner can lock/revoke instantly; call session_revoke when finished. If a call returns LOCKED, stop and ask the owner to approve again.
