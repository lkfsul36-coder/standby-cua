@echo off
rem Open the audit log in Notepad.
rem Hidden launcher: no console window; logs beside this file,
rem message box only on error. Shortcuts/tasks call the .vbs directly.
start "" /b wscript.exe "%~dp0launch-hidden.vbs" open-log
exit /b 0
