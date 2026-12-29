@echo off
rem Named Cloudflare Tunnel from token.txt, hidden. Token stays on this PC.
rem Hidden launcher: no console window; logs beside this file,
rem message box only on error. Shortcuts/tasks call the .vbs directly.
start "" /b wscript.exe "%~dp0launch-hidden.vbs" tunnel-run
exit /b 0
