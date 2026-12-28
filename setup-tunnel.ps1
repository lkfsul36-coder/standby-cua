# standby-cua one-click tunnel setup (no public IP / no port-forward needed)
# Two modes:
#   Quick  - Cloudflare Quick Tunnel: instant https://*.trycloudflare.com URL,
#            no Cloudflare account/domain. Ephemeral: URL changes every run,
#            for trying it out. Your CUA token + approval popup still gate access.
#   Named  - your own hostname via a named Cloudflare Tunnel + Access (stable,
#            recommended for daily use). Token stays only in token.txt on this PC.
# Nothing here contains or uploads any token. Never commit token.txt.
param(
  [ValidateSet('Quick','Named','Menu')][string]$Mode = 'Menu',
  [int]$Port = 18766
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

function Start-Quick {
  $cf = Get-Cloudflared
  Write-Host ""
  Write-Host "Quick Tunnel -> http://127.0.0.1:$Port"
  Write-Host 'Copy the https://*.trycloudflare.com URL below into your agent.'
  Write-Host 'Reminder: agent still needs your CUA token AND your approval popup Yes.'
  Write-Host 'This URL dies when you close this window. Ctrl+C to stop.'
  Write-Host ''
  & $cf tunnel --url "http://127.0.0.1:$Port"
}

function Start-Named {
  $cf = Get-Cloudflared
  $tokenFile = Join-Path $PSScriptRoot 'token.txt'
  if (-not (Test-Path $tokenFile)) {
    Write-Host @'
Named tunnel, one-time setup (about 3 minutes, free Cloudflare account):
  1. Cloudflare dashboard -> Zero Trust -> Networks -> Tunnels -> Create tunnel
     (Cloudflared connector). Name it e.g. standby-cua.
  2. Copy the tunnel token it shows. Paste it into a new file token.txt
     in this folder. That file is gitignored; never share/commit it.
  3. In the tunnel's Public Hostname tab add:
       Subdomain: cua   Domain: your-domain   Service: http://127.0.0.1:18766
  4. Zero Trust -> Access -> Applications -> Add self-hosted app for
     cua.your-domain. Allow only: your email + your agent's service token.
  5. Re-run:  .\setup-tunnel.ps1 -Mode Named
'@
    return
  }
  $token = (Get-Content $tokenFile -Raw).Trim()
  if (-not $token) { throw 'token.txt is empty' }
  Write-Host "Named tunnel -> http://127.0.0.1:$Port (Ctrl+C to stop)"
  & $cf tunnel run --token $token
}

if ($Mode -eq 'Menu') {
  Write-Host 'standby-cua tunnel setup'
  Write-Host '  1) Quick tunnel  - instant URL, no account (try it now)'
  Write-Host '  2) Named tunnel  - your hostname + Access (daily use)'
  $choice = Read-Host 'Choose 1 or 2'
  $Mode = if ($choice -eq '2') { 'Named' } else { 'Quick' }
}
if ($Mode -eq 'Quick') { Start-Quick } else { Start-Named }
