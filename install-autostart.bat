@echo off
rem Standby at logon (locked) + start now, hidden. No token asked here.
rem Hidden launcher: no console window; logs beside this file,
rem message box only on error. Shortcuts/tasks call the .vbs directly.
start "" /b wscript.exe "%~dp0launch-hidden.vbs" install-autostart
exit /b 0
