@echo off
rem Standby on logon: computer-use MCP server (watchdog) only, LOCKED until
rem the owner approves each session (PC popup Yes, or approve in the agent
rem chat). 2h each. No token is asked for here: pairing happens in the GUI
rem first-run wizard, and the tunnel task is created later by the GUI /
rem setup-tunnel if you want remote access.
setlocal
cd /d "%~dp0"
schtasks /Create /F /TN "standby-cua" /SC ONLOGON /TR "cmd.exe /c start /min \"\" \"%~dp0run-cua.bat\""
echo Done. Standby starts at next logon (locked, pairing mode until paired).
set /p RUN=Start standby now (Y/N):
if /I "%RUN%"=="Y" start "" /min "%~dp0run-cua.bat"
pause
