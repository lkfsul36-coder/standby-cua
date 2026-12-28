@echo off
rem Stop standby-cua server + tunnel (scheduled tasks stay; next logon restarts standby).
schtasks /End /TN "standby-cua" >nul 2>&1
schtasks /End /TN "standby-cua-tunnel" >nul 2>&1
powershell -NoProfile -Command "Get-CimInstance Win32_Process | Where-Object { $_.CommandLine -match 'cua-server\.ps1|run-cua\.bat|cloudflared.*tunnel run' } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }"
echo standby-cua stopped. It will start again at next logon unless uninstalled.
pause
