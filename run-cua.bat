@echo off
rem standby-cua server + watchdog, LOCKED until owner approves.
rem Hidden launcher: no console window; logs beside this file,
rem message box only on error. Shortcuts/tasks call the .vbs directly.
start "" /b wscript.exe "%~dp0launch-hidden.vbs" server
exit /b 0
