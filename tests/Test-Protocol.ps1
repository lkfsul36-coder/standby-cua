# Protocol mock: start server locked, check /health, initialize, tools/list,
# session_status, and that a control tool is refused while locked. No approval granted.
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$env:CUA_TOKEN = 'ci-test-token-not-a-secret'
$env:CUA_PORT = '18799'
$proc = Start-Process powershell -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-File',(Join-Path $root 'cua-server.ps1') -PassThru -WindowStyle Hidden
try {
  $base = 'http://127.0.0.1:18799'
  $deadline = (Get-Date).AddSeconds(20); $health = $null
  while ((Get-Date) -lt $deadline -and -not $health) {
    try { $health = Invoke-RestMethod "$base/health" -TimeoutSec 2 } catch { Start-Sleep -Milliseconds 300 } }
  if (-not $health.ok) { throw 'health failed' }
  if ($health.approved) { throw 'must start locked' }
  $headers = @{ 'X-CUA-Token' = $env:CUA_TOKEN }
  function Rpc($method, $params) {
    $body = @{ jsonrpc='2.0'; id=1; method=$method; params=$params } | ConvertTo-Json -Depth 6
    Invoke-RestMethod "$base/mcp" -Method Post -Headers $headers -Body $body -ContentType 'application/json' }
  $init = Rpc 'initialize' @{}
  if ($init.result.serverInfo.name -ne 'standby-cua') { throw 'initialize name mismatch' }
  $tools = Rpc 'tools/list' @{}
  $names = @($tools.result.tools | ForEach-Object { $_.name })
  foreach ($need in @('screenshot','shell_run','file_read','admin_request','admin_run','session_request')) {
    if ($need -notin $names) { throw "missing tool $need" } }
  $status = Rpc 'tools/call' @{ name='session_status'; arguments=@{} }
  if ($status.result.content[0].text -notmatch 'false') { throw 'session_status should be locked' }
  $locked = Rpc 'tools/call' @{ name='screenshot'; arguments=@{} }
  if (-not $locked.error -or $locked.error.message -notmatch 'LOCKED') { throw 'screenshot must be LOCKED before approval' }
  Write-Host "Protocol mock OK: $($names.Count) tools, locked by default, version $($health.version)"
} finally {
  if ($proc -and -not $proc.HasExited) { Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue }
  Remove-Item (Join-Path $root 'cua-audit.log') -Force -ErrorAction SilentlyContinue
}
