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
