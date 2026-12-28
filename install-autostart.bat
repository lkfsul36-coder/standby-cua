@echo off
rem Standby on logon: computer-use MCP (watchdog) + tunnel auto-start, LOCKED
rem until the owner approves each session (PC popup Yes, or approve in the agent chat). 2h each.
setlocal
cd /d "%~dp0"
echo Sets CUA_TOKEN as user environment variable (this PC only).
set /p TOK=Enter computer-use token you chose (same one the agent has in your secret store): 
if "%TOK%"=="" (echo No token, exit. & pause & exit /b 1)
setx CUA_TOKEN "%TOK%" >nul
setx CUA_TOKEN "%TOK%" >nul
set CUA_TOKEN=%TOK%
schtasks /Create /F /TN "standby-cua" /SC ONLOGON /TR "cmd.exe /c start /min \"\" \"%~dp0run-cua.bat\""
schtasks /Create /F /TN "standby-cua-tunnel" /SC ONLOGON /TR "\"%~dp0start-tunnel.bat\""
echo Done. Standby starts at next logon (locked).
set /p RUN=Start both now (Y/N): 
if /I "%RUN%"=="Y" (start "" /min "%~dp0run-cua.bat" & start "" /min "%~dp0start-tunnel.bat")
pause
