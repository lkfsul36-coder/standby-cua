@echo off
rem Tunnel setup, hidden (output in tunnel.log). No args = Quick Tunnel.
rem Examples: setup-tunnel.bat -Mode Named -Hostname cua.example.com
if "%~1"=="" (
  start "" /b wscript.exe "%~dp0launch-hidden.vbs" tunnel-quick
) else (
  start "" /b wscript.exe "%~dp0launch-hidden.vbs" tunnel %*
)
exit /b 0
