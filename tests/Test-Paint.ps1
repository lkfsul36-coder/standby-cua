# Paint regression test (Windows): the exact gradient construction the GUI
# uses, rendered to a bitmap + PNG. Catches constructor-overload errors
# (LinearGradientBrush angle/Single) that syntax parsing cannot.
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing, System.Windows.Forms
$bmp = New-Object System.Drawing.Bitmap 320,200
$g = [System.Drawing.Graphics]::FromImage($bmp)
$g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
$brush = [System.Drawing.Drawing2D.LinearGradientBrush]::new(
  [System.Drawing.Point]::new(0,0), [System.Drawing.Point]::new(0,200),
  [System.Drawing.ColorTranslator]::FromHtml('#FB923C'),
  [System.Drawing.ColorTranslator]::FromHtml('#F97316'))
$g.FillRectangle($brush, 0, 0, 320, 200); $brush.Dispose()
$badge = [System.Drawing.Drawing2D.LinearGradientBrush]::new(
  [System.Drawing.Point]::new(10,10), [System.Drawing.Point]::new(10,58),
  [System.Drawing.Color]::Orange, [System.Drawing.Color]::DarkOrange)
$g.FillEllipse($badge, 10, 10, 48, 48); $badge.Dispose()
$out = Join-Path $PSScriptRoot 'paint-test.png'
$bmp.Save($out, [System.Drawing.Imaging.ImageFormat]::Png)
$g.Dispose(); $bmp.Dispose()
# Fail if any GUI script reintroduces the ambiguous New-Object gradient form.
$bad = Select-String -Path (Join-Path (Split-Path $PSScriptRoot -Parent) '*.ps1') `
  -Pattern 'New-Object\s+System\.Drawing\.Drawing2D\.LinearGradientBrush'
if ($bad) { throw "Ambiguous LinearGradientBrush constructor: $($bad.Path):$($bad.LineNumber)" }
Write-Host "Paint test PASS -> $out"
