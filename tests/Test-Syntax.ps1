# Parse every .ps1 in repo root; fail on any syntax error.
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$failed = $false
Get-ChildItem $root -Filter *.ps1 | ForEach-Object {
  $tokens = $null; $errors = $null
  [void][System.Management.Automation.Language.Parser]::ParseFile($_.FullName, [ref]$tokens, [ref]$errors)
  if ($errors -and $errors.Count -gt 0) {
    $failed = $true
    Write-Host "FAIL $($_.Name): $($errors[0].Message)"
  } else { Write-Host "OK   $($_.Name)" }
}
if ($failed) { exit 1 }
