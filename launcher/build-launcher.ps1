# Compile launcher\StandbyCua.cs -> standby-cua.exe with embedded logo icon.
# Uses the .NET Framework csc.exe that ships with Windows (no SDK needed).
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$csc = @("$env:WINDIR\Microsoft.NET\Framework64\v4.0.30319\csc.exe",
         "$env:WINDIR\Microsoft.NET\Framework\v4.0.30319\csc.exe") |
       Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $csc) { throw 'csc.exe (.NET Framework) not found' }
& "$root\assets\make-logo.ps1"
& $csc /nologo /target:winexe "/win32icon:$root\assets\logo.ico" `
  "/out:$root\standby-cua.exe" /reference:System.Windows.Forms.dll `
  "$PSScriptRoot\StandbyCua.cs"
if ($LASTEXITCODE -ne 0) { throw "csc failed: $LASTEXITCODE" }
Write-Host "Built $root\standby-cua.exe"
