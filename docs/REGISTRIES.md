# Smithery / MCP Registry — ready to publish

Status: prep complete, **not yet published**. Blocker is only attaching the
built `.mcpb` to a GitHub release and filling its real sha256.

## Build bundle
```sh
python3 build-mcpb.py   # writes dist/standby-cua.mcpb, prints sha256 + tool count (40)
```

## MCP Registry
1. Attach `dist/standby-cua.mcpb` to the matching GitHub release (v0.2.11).
2. Put the printed sha256 into `server.json` `packages[0].fileSha256`
   (currently a REPLACE placeholder) and confirm the download URL/version.
3. Install `mcp-publisher`, run `mcp-publisher login github`, then
   `mcp-publisher publish` in repo root. Namespace: `io.github.lkfsul36-coder/standby-cua`.

## Smithery
1. Sign in at smithery.ai with GitHub, create/claim namespace (check actual
   namespace after login; do not assume it equals the GitHub handle).
2. Publish the same `.mcpb` bundle (local MCPB flow), or point Smithery at
   the release asset. Never publish a personal tunnel URL as a public server.
3. User config: `server_url` (default http://127.0.0.1:18766/mcp) and
   sensitive `agent_token` from pairing — already declared in the bundle manifest.

## Glama thumbnail
Use `assets/logo.png` (1024x1024 PNG, in repo) as the listing thumbnail:
Glama listing admin -> thumbnail/image upload -> select that file.
The file is prepared in-repo; uploading it needs the Glama web admin (browser).
