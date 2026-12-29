# Protocol mock: start server locked, check /health, initialize, tools/list,
# session_status, and that a control tool is refused while locked. No approval granted.
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$env:CUA_TOKEN = 'ci-test-token-not-a-secret'
$env:CUA_PORT = '18799'
$proc = Start-Process powershell -ArgumentList '-NoProfile','-ExecutionPolicy','RemoteSigned','-File',(Join-Path $root 'cua-server.ps1') -PassThru -WindowStyle Hidden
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
  if ($names.Count -ne 40) { throw "expected 40 tools, got $($names.Count)" }
  foreach ($t in $tools.result.tools) { if (-not $t.description -or $t.description.Length -lt 100) { throw "tool $($t.name) description truncated" } }
  $status = Rpc 'tools/call' @{ name='session_status'; arguments=@{} }
  if ($status.result.content[0].text -notmatch 'false') { throw 'session_status should be locked' }
  $locked = Rpc 'tools/call' @{ name='screenshot'; arguments=@{} }
  if (-not $locked.error -or $locked.error.message -notmatch 'LOCKED') { throw 'screenshot must be LOCKED before approval' }
  # Pairing: GUI-style pairing.json, wrong code counts, right code exchanges
  # for per-agent token, paired agent still locked until approval.
  function Sha256Hex([string]$t){ $sha=[System.Security.Cryptography.SHA256]::Create()
    return ([BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($t)))).Replace('-','').ToLower() }
  $salt='testsalt'
  @{salt=$salt;codeHash=(Sha256Hex ($salt+':123456'));expires=(Get-Date).AddMinutes(10).ToUniversalTime().ToString('o');attempts=0} |
    ConvertTo-Json | Set-Content (Join-Path $root 'pairing.json') -Encoding utf8
  try { Invoke-RestMethod "$base/pair" -Method Post -Body (@{code='000000';agent_name='TestAgent'}|ConvertTo-Json) -ContentType 'application/json'; throw 'wrong code must fail' } catch { if ($_.Exception.Message -match 'must fail') { throw } }
  $pair = Invoke-RestMethod "$base/pair" -Method Post -Body (@{code='123456';agent_name='TestAgent'}|ConvertTo-Json) -ContentType 'application/json'
  if (-not $pair.token -or $pair.token.Length -lt 32) { throw 'pairing must return per-agent token' }
  $headers2=@{'X-CUA-Token'=$pair.token}
  $body2=@{jsonrpc='2.0';id=2;method='tools/call';params=@{name='session_status';arguments=@{}}}|ConvertTo-Json -Depth 6
  $st2=Invoke-RestMethod "$base/mcp" -Method Post -Headers $headers2 -Body $body2 -ContentType 'application/json'
  if ($st2.result.content[0].text -notmatch 'false') { throw 'paired agent must start locked' }
  if (-not $pair.tunnel.note) { throw 'pairing must report tunnel URL may-change note' }
  @{salt=$salt;codeHash=(Sha256Hex ($salt+':123456'));expires=(Get-Date).AddMinutes(10).ToUniversalTime().ToString('o');attempts=0} |
    ConvertTo-Json | Set-Content (Join-Path $root 'pairing.json') -Encoding utf8
  $pair2 = Invoke-RestMethod "$base/pair" -Method Post -Body (@{code='123456';agent_name='TestAgent'}|ConvertTo-Json) -ContentType 'application/json'
  if ($pair2.agent_name -ne 'TestAgent 2') { throw "duplicate name must auto-number, got $($pair2.agent_name)" }
  Write-Host "Pairing OK: wrong-code rejected, per-agent token issued, locked by default"
  Write-Host "Protocol mock OK: $($names.Count) tools, locked by default, version $($health.version)"
} finally {
  if ($proc -and -not $proc.HasExited) { Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue }
  Remove-Item (Join-Path $root 'cua-audit.log'),(Join-Path $root 'agents.json'),(Join-Path $root 'pairing.json'),(Join-Path $root 'queue.json') -Force -ErrorAction SilentlyContinue
}
