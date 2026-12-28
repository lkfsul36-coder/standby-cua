@echo off
rem standby-cua MCP launcher + watchdog. LOCKED until the owner approves.
rem Restarts server 3s after any exit; single-instance mutex prevents duplicates.
setlocal
cd /d "%~dp0"
if "%CUA_TOKEN%"=="" set CUA_TOKEN=%CUA_TOKEN%
if "%CUA_TOKEN%"=="" set /p CUA_TOKEN=Enter computer-use token (local only): 
if "%CUA_TOKEN%"=="" (echo No token, exit. & pause & exit /b 1)
:loop
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0cua-server.ps1"
echo Server exited (%date% %time%), restarting in 3s... Ctrl+C to stop.
timeout /t 3 /nobreak >nul
goto loop
