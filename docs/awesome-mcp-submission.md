# awesome-mcp-servers submission draft

Target lists (submit after repo is public + first release + real demo GIF;
some lists gate on stars — check each list's rules first, never fake metrics):

- punkpeye/awesome-mcp-servers (category: 🔒 Security / 🖥️ Desktop Automation — pick per current taxonomy)
- Official MCP Registry (server.json, namespace io.github.lkfsul36-coder/standby-cua)
- Glama / Smithery / mcp.so listings (auto-index from GitHub in some cases)

## One-line entry

```markdown
- [lkfsul36-coder/standby-cua](https://github.com/lkfsul36-coder/standby-cua) 🏠 🪟 - Standby computer-use MCP for Windows: your agent connects any time over an outbound Cloudflare Tunnel (no public IP/port-forward), but the PC stays locked until you approve on-screen (popup default No) or in chat; full non-admin control after approval, per-target one-time admin grants + UAC, audit log, native PowerShell 5.1, EXE/MSI installer with logon standby.
```

## PR description draft

> Adds standby-cua: a Windows computer-use MCP server built around human
> approval. Unlike always-on desktop bridges, it autostarts locked at logon;
> every session needs an on-screen popup (default No) or chat approval with
> 2h expiry, administrator rights are per-target one-time grants that still
> go through UAC, and remote reachability is outbound-only (Cloudflare
> Tunnel + Access) for users without a public IP. 36 tools, MIT, native
> PowerShell 5.1 (no Node/Python), EXE/MSI installer.
