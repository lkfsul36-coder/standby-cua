@echo off
rem Tunnel: Quick (instant, unstable) or Named (stable hostname + Access, autostart).
powershell -NoProfile -ExecutionPolicy RemoteSigned -File "%~dp0setup-tunnel.ps1" %*
pause
