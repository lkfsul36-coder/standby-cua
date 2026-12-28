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

## What every client needs

- URL: `https://cua.your-domain.com/mcp` (named tunnel) or the Quick Tunnel
  `https://<random>.trycloudflare.com/mcp`, or locally
  `http://127.0.0.1:18766/mcp`
- Headers (placeholders — use your secret store / env vars, never commit):
  - `X-CUA-Token: <your CUA token>`
  - Named tunnel + Cloudflare Access only:
    `CF-Access-Client-Id: <service-token-id>` and
    `CF-Access-Client-Secret: <service-token-secret>`

## Copy-paste system prompt (all agents)

Put this in your agent's rules file (`CLAUDE.md`, `.cursor/rules/`,
`.clinerules`, `.roo/rules/`, `AGENTS.md`, system prompt, …):

```text
You can control my Windows PC through the standby-cua MCP server.
Rules, no exceptions:
1. First call session_status. If not approved, call session_request and
   WAIT for me to click Yes on the popup (or approve in chat). Never try
   to bypass the lock; locked means locked.
2. After approval, screenshot first, then act. Prefer batch_actions so
   each round trip returns a fresh screenshot (act -> see loop).
3. Passwords, OTPs and payment details: I type them myself. Stop at
   those screens and hand over; never ask me to paste secrets in chat.
4. Admin/elevated actions need a separate admin_request with the exact
   target and reason; wait for my one-time approval + UAC. No standing
   admin, no elevation tricks.
5. If I say stop, immediately call session_revoke and stop acting.
6. Approval expires after 2 hours; re-request instead of retrying.
7. Report what you did; everything is audit-logged on my PC anyway.
```

## Per-agent config

### Muse / generic MCP client
Add a remote MCP server with the URL and the three headers above
(Settings → Connectors / MCP servers, exact UI varies). Then paste the
system prompt into the agent's instructions.

### Claude Code
```bash
claude mcp add --transport http --scope user standby-cua https://cua.your-domain.com/mcp \
  --header "X-CUA-Token: <token>" \
  --header "CF-Access-Client-Id: <id>" \
  --header "CF-Access-Client-Secret: <secret>"
claude mcp list   # add does not test the token
```
Rules file: `CLAUDE.md`.

### Cursor (`~/.cursor/mcp.json`, user scope — tokens must not go in a committed project file)
```json
{ "mcpServers": { "standby-cua": {
  "url": "https://cua.your-domain.com/mcp",
  "headers": { "X-CUA-Token": "<token>",
               "CF-Access-Client-Id": "<id>",
               "CF-Access-Client-Secret": "<secret>" } } } }
```

### Windsurf (`~/.codeium/windsurf/mcp_config.json`)
Same as Cursor but the URL field is `serverUrl` in classic Windsurf
(newer builds also accept `url`):
```json
{ "mcpServers": { "standby-cua": {
  "serverUrl": "https://cua.your-domain.com/mcp",
  "headers": { "X-CUA-Token": "<token>",
               "CF-Access-Client-Id": "<id>",
               "CF-Access-Client-Secret": "<secret>" } } } }
```

### Cline (`cline_mcp_settings.json`)
Note camelCase `streamableHttp`:
```json
{ "mcpServers": { "standby-cua": {
  "url": "https://cua.your-domain.com/mcp", "type": "streamableHttp",
  "headers": { "X-CUA-Token": "<token>",
               "CF-Access-Client-Id": "<id>",
               "CF-Access-Client-Secret": "<secret>" } } } }
```

### Roo Code (`.roo/mcp.json` or global `mcp_settings.json`)
Note hyphenated `streamable-http` (different from Cline):
```json
{ "mcpServers": { "standby-cua": {
  "url": "https://cua.your-domain.com/mcp", "type": "streamable-http",
  "headers": { "X-CUA-Token": "<token>",
               "CF-Access-Client-Id": "<id>",
               "CF-Access-Client-Secret": "<secret>" } } } }
```

### Codex / ChatGPT (`~/.codex/config.toml`)
ChatGPT web does not read local Codex config; Codex CLI / IDE / desktop do.
Use env vars for secrets where possible:
```toml
[mcp_servers.standby-cua]
url = "https://cua.your-domain.com/mcp"
http_headers = { "X-CUA-Token" = "<token>", "CF-Access-Client-Id" = "<id>", "CF-Access-Client-Secret" = "<secret>" }
```

### Gemini CLI (`~/.gemini/settings.json`)
Use `httpUrl` — plain `url` is SSE-only in Gemini CLI:
```json
{ "mcpServers": { "standby-cua": {
  "httpUrl": "https://cua.your-domain.com/mcp",
  "headers": { "X-CUA-Token": "<token>",
               "CF-Access-Client-Id": "<id>",
               "CF-Access-Client-Secret": "<secret>" } } } }
```

### OpenHands
`config.toml`:
```toml
[mcp]
shttp_servers = ["https://cua.your-domain.com/mcp"]
```
Header support varies by version; if custom headers are unavailable in
your build, use the stdio bridge below or a local-only endpoint.

### Generic / stdio-only clients (bridge)
```json
{ "mcpServers": { "standby-cua": {
  "command": "npx", "args": ["-y", "mcp-remote",
    "https://cua.your-domain.com/mcp",
    "--header", "X-CUA-Token: <token>",
    "--header", "CF-Access-Client-Id: <id>",
    "--header", "CF-Access-Client-Secret: <secret>"] } } }
```

## Not clients: UI-TARS / UFO
UI-TARS Desktop and Microsoft UFO are standalone computer-use agents with
their own model loop, not MCP clients for standby-cua. Pick one approach:
your existing agent + standby-cua (approval-gated, tunnel-friendly), or a
built-in agent running on the PC. Don't stack both controlling one desktop.
