# standby-cua tunnel setup (no public IP / no port-forward needed)
# Two modes:
#   Quick - Cloudflare Quick Tunnel: instant https://*.trycloudflare.com URL,
#           no account/domain. URL changes every run; for trying it out.
#   Named - real Cloudflare Tunnel on your own hostname + Cloudflare Access:
#           stable URL for daily/stable users, autostart at logon.
# Security: tunnel token lives ONLY in token.txt beside this script
# (gitignored, pasted in GUI wizard, never in installer). Never commit/share it. Per-agent pairing token + owner approval popup
# still gate every session. Never expose port 18766 directly.
param(
  [ValidateSet('Quick','Named','Menu','Health','InstallAutostart','RemoveAutostart')]
  [string]$Mode = 'Menu',
  [int]$Port = 18766,
  [string]$Hostname = ''
)
$ErrorActionPreference = 'Stop'
Set-Location $PSScriptRoot

function Get-Cloudflared {
  $exe = Join-Path $PSScriptRoot 'cloudflared.exe'
  if (Test-Path $exe) { return $exe }
  $cmd = Get-Command cloudflared -ErrorAction SilentlyContinue
  if ($cmd) { return $cmd.Source }
  Write-Host 'Downloading cloudflared (official Cloudflare release)...'
  Invoke-WebRequest 'https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-windows-amd64.exe' -OutFile $exe
  return $exe
}

function Test-Health {
  try {
    $r = Invoke-RestMethod "http://127.0.0.1:$Port/health" -TimeoutSec 5
    Write-Host "Local MCP server: OK version=$($r.version) approved=$($r.approved)"
  } catch {
    Write-Host "Local MCP server: NOT responding on 127.0.0.1:$Port (start standby-cua first)"
  }
  if ($Hostname) {
    try {
      $resp = Invoke-WebRequest "https://$Hostname/health" -TimeoutSec 10 -UseBasicParsing
      Write-Host "Public https://$Hostname/health -> HTTP $($resp.StatusCode)"
    } catch {
      $code = $_.Exception.Response.StatusCode.value__
      if ($code -eq 302 -or $code -eq 401 -or $code -eq 403) {
        Write-Host "Public https://$Hostname -> HTTP $code (Access login/challenge: tunnel up, protected. Good.)"
      } else {
        Write-Host "Public https://$Hostname -> failed ($($_.Exception.Message)). Check tunnel + DNS + Access."
      }
    }
  }
}

$tunnelFile = Join-Path $PSScriptRoot 'tunnel.json'
function Save-TunnelState($mode,$url) {
  $prev=$null; try { $prev=(Get-Content $tunnelFile -Raw | ConvertFrom-Json) } catch {}
  @{ mode=$mode; url=$url; updated=(Get-Date).ToUniversalTime().ToString('o') } |
    ConvertTo-Json | Set-Content $tunnelFile -Encoding utf8
  if ($mode -eq 'quick' -and $url -and $prev.url -ne $url) {
    # Windows notification + GUI reads tunnel.json; agents get it via
    # session_status / pairing / initialize (Q53).
    try {
      Add-Type -AssemblyName System.Windows.Forms, System.Drawing
      $ni=New-Object System.Windows.Forms.NotifyIcon
      $ni.Icon=[System.Drawing.SystemIcons]::Information; $ni.Visible=$true
      $ni.ShowBalloonTip(8000,'standby-cua Quick Tunnel URL changed',
        "$url  (temporary; use a Named Tunnel for a stable URL)",'Info')
      Start-Sleep -Seconds 2; $ni.Dispose()
    } catch {}
  }
}
function Start-Quick {
  $cf = Get-Cloudflared
  Test-Health
  Write-Host ""
  Write-Host "Quick Tunnel -> http://127.0.0.1:$Port"
  Write-Host 'Copy the https://*.trycloudflare.com URL below into your agent.'
  Write-Host 'Agent: pair first in GUI (Add agent, 6-digit code), then header X-CUA-Token: <per-agent token>'
  Write-Host 'Reminder: agent still needs pairing token AND approval popup Yes.'
  Write-Host 'URL is unstable and dies when this window closes. Ctrl+C to stop.'
  Write-Host 'For a stable URL use -Mode Named (own domain + Access).'
  Write-Host ''
  # Parse cloudflared output so the current URL is recorded/notified.
  & $cf tunnel --url "http://127.0.0.1:$Port" 2>&1 | ForEach-Object {
    Write-Host $_
    if ("$_" -match 'https://[a-z0-9-]+\.trycloudflare\.com') { Save-TunnelState 'quick' $Matches[0] }
  }
}

function Show-NamedGuide {
  Write-Host @'
Named (real) tunnel - stable hostname, one-time setup (~5 min, free plan OK):
You need: a Cloudflare account + a domain on Cloudflare DNS.

 1. dash.cloudflare.com -> Zero Trust -> Networks -> Tunnels -> Create a tunnel
    -> Cloudflared -> name it standby-cua -> Save.
 2. On the install screen copy ONLY the tunnel token (long eyJ... string).
    Paste it into token.txt in this folder (create the file, one line).
    token.txt is gitignored. Never commit, share, or paste it in chat.
 3. Next screen / tunnel -> Public Hostname -> Add a public hostname:
      Subdomain: cua        Domain: your-domain.com
      Type: HTTP            URL: 127.0.0.1:18766
    Save. DNS record is created automatically (proxied CNAME).
 4. Zero Trust -> Access -> Applications -> Add an application
    -> Self-hosted -> name standby-cua, domain cua.your-domain.com.
    Policy 1 (you): Allow -> Emails -> your email.
    Policy 2 (agent): create a Service Token first
      (Access -> Service Auth -> Create service token, name standby-agent),
      then policy Action: Service Auth -> Service Token -> standby-agent.
    NOTE: service-token policies must use "Service Auth", not "Allow".
 5. Give your agent (via secret store, never chat):
      URL: https://cua.your-domain.com/mcp
      Headers: CF-Access-Client-Id: <service token id>
               CF-Access-Client-Secret: <service token secret>
               X-CUA-Token: <your standby-cua token>
 6. Run:  .\setup-tunnel.ps1 -Mode Named -Hostname cua.your-domain.com
 7. Autostart at logon (standby):  .\setup-tunnel.ps1 -Mode InstallAutostart
 8. Verify: .\setup-tunnel.ps1 -Mode Health -Hostname cua.your-domain.com
    Expect local OK + public HTTP 302/401 (Access challenge = protected).

Security warnings:
 - Anyone with tunnel token can run your tunnel; anyone with service token
   + CUA token can reach the approval gate. Rotate in dashboard if leaked.
 - Access is the outer wall, CUA token + approval popup are inner walls.
   Keep all three. Never point the hostname at anything else on this PC.
'@
}

function Start-Named {
  $cf = Get-Cloudflared
  $tokenFile = Join-Path $PSScriptRoot 'token.txt'
  if (-not (Test-Path $tokenFile)) { Show-NamedGuide; return }
  $token = (Get-Content $tokenFile -Raw).Trim()
  if (-not $token) { throw 'token.txt is empty - see guide: run without token.txt' }
  Test-Health
  Write-Host "Named tunnel -> http://127.0.0.1:$Port (Ctrl+C to stop)"
  if ($Hostname) { Write-Host "Stable URL: https://$Hostname/mcp"; Save-TunnelState 'named' "https://$Hostname" } else { Save-TunnelState 'named' $null }
  & $cf tunnel run --token $token
}

function Install-Autostart {
  $tokenFile = Join-Path $PSScriptRoot 'token.txt'
  if (-not (Test-Path $tokenFile)) { Show-NamedGuide; throw 'token.txt missing' }
  $cf = Get-Cloudflared
  $runner = Join-Path $PSScriptRoot 'run-tunnel.bat'
  @"
@echo off
rem standby-cua named tunnel (autostart). Token read from token.txt only.
set /p TUNNELTOKEN=<"%~dp0token.txt"
"$cf" tunnel run --token %TUNNELTOKEN%
"@ | Set-Content -Encoding ASCII $runner
  schtasks /Create /F /TN standby-cua-tunnel /SC ONLOGON /TR "cmd.exe /c start /min `"`" `"$runner`"" | Out-Null
  Write-Host 'Autostart task standby-cua-tunnel created (ONLOGON). Starting now...'
  Start-Process cmd.exe -ArgumentList "/c start /min `"`" `"$runner`""
  Start-Sleep 3
  Test-Health
}

function Remove-Autostart {
  schtasks /Delete /F /TN standby-cua-tunnel 2>$null
  Write-Host 'Autostart task standby-cua-tunnel removed.'
}

if ($Mode -eq 'Menu') {
  Write-Host 'standby-cua tunnel setup'
  Write-Host '  1) Quick tunnel  - instant URL, no account (try it, unstable)'
  Write-Host '  2) Named tunnel  - stable hostname + Access (recommended)'
  Write-Host '  3) Health check'
  Write-Host '  4) Install named-tunnel autostart (logon standby)'
  $choice = Read-Host 'Choose 1-4'
  $Mode = switch ($choice) { '2' {'Named'} '3' {'Health'} '4' {'InstallAutostart'} default {'Quick'} }
}
switch ($Mode) {
  'Quick'            { Start-Quick }
  'Named'            { Start-Named }
  'Health'           { Test-Health }
  'InstallAutostart' { Install-Autostart }
  'RemoveAutostart'  { Remove-Autostart }
}
