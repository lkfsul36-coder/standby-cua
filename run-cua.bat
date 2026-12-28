@echo off
rem standby-cua MCP launcher + watchdog. LOCKED until the owner approves.
rem No token needed: the server starts in pairing mode until an agent is
rem paired in the GUI first-run wizard.
rem Restarts server 3s after any exit; single-instance mutex prevents duplicates.
setlocal
cd /d "%~dp0"
:loop
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0cua-server.ps1"
echo Server exited (%date% %time%), restarting in 3s... Ctrl+C to stop.
timeout /t 3 /nobreak >nul
goto loop
