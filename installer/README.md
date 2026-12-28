# Installers

No tokens are asked for at install time, and install succeeds with none.
Setup happens after install in the GUI first-run wizard: pair your agent
with a pairing code, and optionally set up the Cloudflare tunnel there
(see `docs/TUNNEL-TUTORIAL.md` in the install folder). The GUI follows
your Windows language (English / Chinese).

## EXE (recommended)
Download `standby-cua-setup.exe` from Releases, double-click.
Per-user install to `%LOCALAPPDATA%\standby-cua`, no admin needed.
The only option page is autostart at logon (default on, locked until you
approve). The finish page can open the GUI to run the first-run wizard.

Silent (only these flags):
```bat
standby-cua-setup.exe /S
standby-cua-setup.exe /S /AUTOSTART=0
standby-cua-setup.exe /S /AUTOSTART=1
```

## MSI
```bat
msiexec /i standby-cua.msi /qn
```
Per-user MSI, same files and autostart task; no token properties.
Build: `wix build installer\Product.wxs -o installer\standby-cua.msi`

## Uninstall
Removes the scheduled tasks, shortcuts and program files, then asks
whether to keep your settings (pairing, settings and audit log) for a
future reinstall, or delete them too. Silent uninstall keeps them.
