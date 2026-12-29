# Parse every .ps1 in the repo; fail on any syntax error.
# Also fail if a .ps1 contains non-ASCII bytes without a UTF-8 BOM:
# Windows PowerShell 5.1 reads BOM-less files as ANSI, so UTF-8 Chinese
# garbles and breaks parsing (pwsh 7 defaults to UTF-8 and hides this).
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$failed = $false
Get-ChildItem $root -Filter *.ps1 -Recurse | ForEach-Object {
  $bytes = [System.IO.File]::ReadAllBytes($_.FullName)
  $hasBom = $bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF
  $hasNonAscii = $false
  foreach ($b in $bytes) { if ($b -gt 127) { $hasNonAscii = $true; break } }
  if ($hasNonAscii -and -not $hasBom) {
    $failed = $true
    Write-Host "FAIL $($_.Name): non-ASCII without UTF-8 BOM (PS 5.1 will garble it)"
    return
  }
  $tokens = $null; $errors = $null
  [void][System.Management.Automation.Language.Parser]::ParseFile($_.FullName, [ref]$tokens, [ref]$errors)
  if ($errors -and $errors.Count -gt 0) {
    $failed = $true
    Write-Host "FAIL $($_.Name): $($errors[0].Message)"
  } else { Write-Host "OK   $($_.Name)" }
}
if ($failed) { exit 1 }

# No console windows: launchers must stay hidden (Ethan: cmd popups).
# Fail if a .bat/.nsi/.wxs/build script reintroduces minimized cmd,
# pause, or a visible PowerShell Start-Process.
$scanFiles = @()
$scanFiles += Get-ChildItem $root -Filter *.bat
$scanFiles += Get-ChildItem (Join-Path $root 'installer') -Include *.nsi,*.wxs -Recurse
$scanFiles += Get-Item (Join-Path $root 'build-portable.py')
foreach ($f in $scanFiles) {
  $text = Get-Content $f.FullName -Raw
  if ($text -match 'start\s+/min|cmd\.exe\s+/c\s+start|(?m)^\s*pause\b') {
    $failed = $true
    Write-Host "FAIL $($f.Name): visible/minimized console launcher (use launch-hidden.vbs)"
  }
}
Get-ChildItem $root -Filter *.ps1 | ForEach-Object {
  foreach ($line in (Get-Content $_.FullName)) {
    if ($line -match 'Start-Process\s+(powershell|cmd)' -and
        $line -notmatch 'WindowStyle Hidden') {
      $failed = $true
      Write-Host "FAIL $($_.Name): Start-Process without -WindowStyle Hidden: $line"
    }
  }
}
if (-not (Test-Path (Join-Path $root 'launch-hidden.vbs'))) {
  $failed = $true; Write-Host 'FAIL launch-hidden.vbs missing'
}
if ($failed) { exit 1 }
Write-Host 'OK   hidden-launch checks'
