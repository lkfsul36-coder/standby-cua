# Admin approval: Windows notification (balloon) + tray icon + sound.
# Click to review the EXACT target + reason. Default No (ignore/timeout = No).
# Yes = one-time grant (10 min, single use, bound to hash) in admin-grant.json.
param([int]$TimeoutMinutes = 5)
$pendingFile = Join-Path $PSScriptRoot 'admin-pending.json'
$grantFile = Join-Path $PSScriptRoot 'admin-grant.json'
if (-not (Test-Path $pendingFile)) { exit 1 }
$p = Get-Content $pendingFile -Raw | ConvertFrom-Json
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()
$script:done = $false

function New-DotIcon([System.Drawing.Color]$color) {
  $bmp = New-Object System.Drawing.Bitmap 16,16
  $g = [System.Drawing.Graphics]::FromImage($bmp)
  $g.SmoothingMode = 'AntiAlias'
  $brush = New-Object System.Drawing.SolidBrush $color
  $g.FillEllipse($brush, 1, 1, 14, 14)
  $g.Dispose(); $brush.Dispose()
  return [System.Drawing.Icon]::FromHandle($bmp.GetHicon())
}

function Show-AdminDialog {
  if ($script:done) { return }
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
  $script:done = $true
  [System.Windows.Forms.Application]::Exit()
}

$notify = New-Object System.Windows.Forms.NotifyIcon
$notify.Icon = New-DotIcon ([System.Drawing.Color]::Firebrick)
$notify.Text = 'standby-cua: ADMINISTRATOR request - click to review'
$notify.Visible = $true
$menu = New-Object System.Windows.Forms.ContextMenuStrip
$review = $menu.Items.Add('Review administrator request...')
$review.Add_Click({ Show-AdminDialog })
$gui = $menu.Items.Add('Open status GUI')
$gui.Add_Click({
  Start-Process powershell -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-WindowStyle','Hidden','-File',(Join-Path $PSScriptRoot 'gui-cua.ps1')
})
$dismiss = $menu.Items.Add('Dismiss (No)')
$dismiss.Add_Click({ $script:done = $true; [System.Windows.Forms.Application]::Exit() })
$notify.ContextMenuStrip = $menu
$notify.Add_BalloonTipClicked({ Show-AdminDialog })
$notify.Add_MouseClick({
  param($sender, $e)
  if ($e.Button -eq [System.Windows.Forms.MouseButtons]::Left) { Show-AdminDialog }
})

try { [System.Media.SystemSounds]::Exclamation.Play() } catch {}
$notify.ShowBalloonTip(15000, 'standby-cua - ADMINISTRATOR request',
  'Your agent requests admin rights for one target. Click to review exact target. No answer = No.',
  [System.Windows.Forms.ToolTipIcon]::Warning)

$deadline = (Get-Date).AddMinutes($TimeoutMinutes)
$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = 5000
$timer.Add_Tick({
  if (-not $script:done -and (Get-Date) -gt $deadline) {
    $script:done = $true
    [System.Windows.Forms.Application]::Exit()
  }
})
$timer.Start()
[System.Windows.Forms.Application]::Run()
$timer.Stop()
$notify.Visible = $false
$notify.Dispose()
Remove-Item $pendingFile -Force -ErrorAction SilentlyContinue
