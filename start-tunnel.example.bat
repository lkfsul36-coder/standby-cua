@echo off
rem Example: Cloudflare Tunnel carrying standby-cua (18766). Replace with your own tunnel/hostname.
rem Token stays ONLY in token.txt on this PC. Never put token.txt in Drive/chat/git.
setlocal
cd /d "%~dp0"
if not exist token.txt (
  echo Missing token.txt - copy your tunnel token from your provider dashboard into token.txt here.
  pause & exit /b 1
)
if not exist cloudflared.exe (
  echo Downloading cloudflared...
  powershell -NoProfile -Command "Invoke-WebRequest https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-windows-amd64.exe -OutFile cloudflared.exe"
)
set /p TUNNEL_TOKEN=<token.txt
cloudflared.exe tunnel run --token %TUNNEL_TOKEN%
pause
