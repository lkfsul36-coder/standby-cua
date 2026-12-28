@echo off
rem One-click tunnel: Quick (instant URL, no account) or Named (your hostname + Access).
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0setup-tunnel.ps1" %*
pause
