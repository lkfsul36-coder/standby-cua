@echo off
rem Stop standby-cua server + tunnel (next logon restarts standby).
rem Hidden launcher: no console window; logs beside this file,
rem message box only on error. Shortcuts/tasks call the .vbs directly.
start "" /b wscript.exe "%~dp0launch-hidden.vbs" stop
exit /b 0
