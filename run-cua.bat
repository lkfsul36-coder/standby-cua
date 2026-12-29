@echo off
rem standby-cua MCP launcher + watchdog. LOCKED until owner approves.
setlocal EnableDelayedExpansion
cd /d "%~dp0"
set FAILS=0
:loop
powershell -NoProfile -ExecutionPolicy RemoteSigned -File "%~dp0cua-server.ps1"
set /a FAILS+=1
echo Server exited (%date% %time%), failure !FAILS!/5. Ctrl+C to stop.
if !FAILS! GEQ 5 (
  echo Server keeps failing - Defender AMSI may be blocking a script.
  echo See gui-error.log / cua-audit.log, or update standby-cua.
  pause
  exit /b 1
)
timeout /t 5 /nobreak >nul
goto loop
