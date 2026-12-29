@echo off
rem standby-cua GUI launcher. STA is required for WinForms.
rem Console stays minimized (not hidden) so errors are visible/logged.
cd /d "%~dp0"
title standby-cua GUI
powershell -STA -NoProfile -ExecutionPolicy Bypass -File "%~dp0gui-cua.ps1" >>"%~dp0gui-error.log" 2>&1
if errorlevel 1 (
  echo standby-cua GUI failed. See gui-error.log
  start "" notepad "%~dp0gui-error.log"
  pause
)
