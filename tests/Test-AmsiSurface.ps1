# Fail if high-signal script-scanner literals return to shipped .ps1 files.
$root = Split-Path $PSScriptRoot -Parent
$bad = @('EncodedCommand','ExecutionPolicy Bypass','DownloadString','Invoke-Expression','GetAsyncKeyState','VirtualAlloc','CreateRemoteThread','Format-Volume','Clear-Disk','Initialize-Disk','diskpart','bcdedit','Stop-Computer','Restart-Computer')
$hits = @()
Get-ChildItem $root -Filter *.ps1 -File | ForEach-Object {
  $text = Get-Content $_.FullName -Raw
  foreach ($b in $bad) { if ($text -match [regex]::Escape($b)) { $hits += "$($_.Name): $b" } }
}
if ($hits.Count) { $hits | ForEach-Object { Write-Host "AMSI-surface hit: $_" }; exit 1 }
if (-not (Test-Path (Join-Path $root 'dangerous-patterns.json'))) { Write-Host 'missing dangerous-patterns.json'; exit 1 }
Write-Host 'AMSI surface test PASS'
