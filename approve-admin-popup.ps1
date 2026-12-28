# Admin approval popup: shows EXACT target + reason. Default No.
# Yes = one-time grant (10 min, single use, bound to hash) in admin-grant.json.
$pendingFile = Join-Path $PSScriptRoot 'admin-pending.json'
$grantFile = Join-Path $PSScriptRoot 'admin-grant.json'
if (-not (Test-Path $pendingFile)) { exit 1 }
$p = Get-Content $pendingFile -Raw | ConvertFrom-Json
Add-Type -AssemblyName System.Windows.Forms
$msg = "The agent requests ADMINISTRATOR rights for ONE $($p.kind):`n`n$($p.target)`n`nReason: $($p.reason)`n`nYes = one-time grant, expires in 10 minutes, UAC still asks you.`nNo = nothing runs.`n`nAllow?"
$r = [System.Windows.Forms.MessageBox]::Show($msg,
  'standby-cua - ADMINISTRATOR request',
  [System.Windows.Forms.MessageBoxButtons]::YesNo,
  [System.Windows.Forms.MessageBoxIcon]::Warning,
  [System.Windows.Forms.MessageBoxDefaultButton]::Button2)
if ($r -eq [System.Windows.Forms.DialogResult]::Yes) {
  $grant = @{ hash=$p.hash; kind=$p.kind; target=$p.target; reason=$p.reason;
    expires=(Get-Date).AddMinutes(10).ToUniversalTime().ToString('o') }
  ($grant | ConvertTo-Json -Compress) | Set-Content $grantFile -Encoding utf8
}
Remove-Item $pendingFile -Force -ErrorAction SilentlyContinue
