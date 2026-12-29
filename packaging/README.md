# Packaging status (honest)

| Channel | Status |
|---|---|
| GitHub Releases EXE/MSI | Available (see Releases; unsigned, check SHA256) |
| Linux/macOS curl + install script | Available from this repo (below) |
| winget | **Draft manifest only** (`winget/`), not submitted to winget-pkgs yet |
| Homebrew | **Draft formula only** (`homebrew/`), no tap published yet |
| Glama | Listed: https://glama.ai/mcp/servers/lkfsul36-coder/standby-cua |
| Smithery / MCP Registry | Prep ready, see `docs/REGISTRIES.md`; not published until .mcpb is attached to a release |

One-line installs that work today (per-user, no admin/sudo):

```sh
# Linux
git clone https://github.com/lkfsul36-coder/standby-cua && cd standby-cua && ./install-linux.sh
# macOS
git clone https://github.com/lkfsul36-coder/standby-cua && cd standby-cua && ./install-macos.sh
```

Windows: download EXE/MSI from Releases. Future (after submission):
`winget install lkfsul36-coder.standby-cua` / `brew install lkfsul36-coder/tap/standby-cua` — not live yet.
