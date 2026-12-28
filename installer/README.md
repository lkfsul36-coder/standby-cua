# Installers

## EXE (recommended)
Download `standby-cua-setup.exe` from Releases, double-click.
Per-user install to `%LOCALAPPDATA%\standby-cua`, no admin needed.
Wizard asks: CUA token (required), Cloudflare Tunnel token (optional),
autostart at logon (default on, locked until you approve).

Silent:
```bat
standby-cua-setup.exe /S /CUATOKEN=<token> /TUNNELTOKEN=<token> /AUTOSTART=1
```

## MSI
```bat
msiexec /i standby-cua.msi /qn CUATOKEN=<token> TUNNELTOKEN=<token>
```
Per-user MSI, same files/tasks. Build: `wix build installer\Product.wxs -o installer\standby-cua.msi`

Tokens are never embedded in the installer; they are written only on your PC
(`CUA_TOKEN` user env var, `token.txt` in the install folder).
Uninstall removes scheduled tasks, shortcuts and files; audit logs kept unless you say no.
