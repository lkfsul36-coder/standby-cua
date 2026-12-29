@echo off
rem standby-cua GUI / first-run wizard.
rem Hidden launcher: no console window; logs beside this file,
rem message box only on error. Shortcuts/tasks call the .vbs directly.
start "" /b wscript.exe "%~dp0launch-hidden.vbs" gui
exit /b 0
