@echo off
rem standby-cua status GUI (WARP-style card). No token is read or shown.
start "" powershell -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "%~dp0gui-cua.ps1"
