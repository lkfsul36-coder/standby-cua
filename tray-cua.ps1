# standby-cua tray icon: see locked/approved at a glance, revoke in one click.
# Grey = server not reachable, Red = locked (standby), Green = approved session.
# Revoke deletes the local approval file - the server locks immediately.
# Run: powershell -NoProfile -ExecutionPolicy RemoteSigned -File tray-cua.ps1
param([int]$Port = 18766)
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
$approveFile = Join-Path $PSScriptRoot 'approved-until-cua.txt'
$logFile = Join-Path $PSScriptRoot 'cua-audit.log'

function New-DotIcon([System.Drawing.Color]$color) {
  $bmp = New-Object System.Drawing.Bitmap 16,16
  $g = [System.Drawing.Graphics]::FromImage($bmp)
  $g.SmoothingMode = 'AntiAlias'
  $brush = New-Object System.Drawing.SolidBrush $color
  $g.FillEllipse($brush, 1, 1, 14, 14)
  $g.Dispose(); $brush.Dispose()
  return [System.Drawing.Icon]::FromHandle($bmp.GetHicon())
}
$icons = @{
  offline  = New-DotIcon ([System.Drawing.Color]::Gray)
  locked   = New-DotIcon ([System.Drawing.Color]::Firebrick)
  approved = New-DotIcon ([System.Drawing.Color]::ForestGreen)
}

$notify = New-Object System.Windows.Forms.NotifyIcon
$notify.Visible = $true
$notify.Text = 'standby-cua: starting...'
$menu = New-Object System.Windows.Forms.ContextMenuStrip
$statusItem = $menu.Items.Add('standby-cua')
$statusItem.Enabled = $false
$guiItem = $menu.Items.Add('Open status GUI')
$guiItem.Add_Click({
  Start-Process powershell -ArgumentList '-NoProfile','-ExecutionPolicy','RemoteSigned','-WindowStyle','Hidden','-File',(Join-Path $PSScriptRoot 'gui-cua.ps1')
})
$notify.Add_MouseClick({
  param($sender, $e)
  if ($e.Button -eq [System.Windows.Forms.MouseButtons]::Left) {
    Start-Process powershell -ArgumentList '-NoProfile','-ExecutionPolicy','RemoteSigned','-WindowStyle','Hidden','-File',(Join-Path $PSScriptRoot 'gui-cua.ps1')
  }
})
$revokeItem = $menu.Items.Add('Revoke approval (lock now)')
$revokeItem.Add_Click({
  Remove-Item $approveFile -Force -ErrorAction SilentlyContinue
  $agentsFile = Join-Path $PSScriptRoot 'agents.json'
  if (Test-Path $agentsFile) {
    $agents = @(Get-Content $agentsFile -Raw | ConvertFrom-Json)
    foreach ($ag in $agents) { $ag.approvalMode='none'; $ag.approvedUntil=$null }
    ($agents | ConvertTo-Json -Depth 8) | Set-Content $agentsFile -Encoding utf8
  }
  '[]' | Set-Content (Join-Path $PSScriptRoot 'queue.json') -Encoding utf8
  $notify.ShowBalloonTip(2000, 'standby-cua', 'Locked. Agent can no longer see or control this PC.', 'Info')
})
$logItem = $menu.Items.Add('Open audit log')
$logItem.Add_Click({ if (Test-Path $logFile) { Start-Process notepad $logFile } })
$exitItem = $menu.Items.Add('Exit tray (server keeps running)')
$exitItem.Add_Click({ $notify.Visible = $false; [System.Windows.Forms.Application]::Exit() })
$notify.ContextMenuStrip = $menu

# breathing orange dot while an approval request is pending
$script:reduceAnim = $false
try { $cfg = Get-Content (Join-Path $PSScriptRoot 'config.json') -Raw | ConvertFrom-Json; if ($null -ne $cfg.reduceAnimations) { $script:reduceAnim = [bool]$cfg.reduceAnimations } } catch {}
$script:breath = 0
$breathTimer = New-Object System.Windows.Forms.Timer
$breathTimer.Interval = 140
$breathTimer.Add_Tick({
  if (Test-Path (Join-Path $PSScriptRoot 'approval-request.json')) {
    $script:breath++
    $phase = if ($script:reduceAnim) { 0.7 } else { 0.5 + 0.5 * [Math]::Sin($script:breath / 3.0) }
    $a = [int](120 + 135 * $phase)
    $notify.Icon = New-DotIcon ([System.Drawing.Color]::FromArgb($a, 249, 115, 22))
    $notify.Text = 'standby-cua: approval requested - click to review'
  }
})
$breathTimer.Start()
$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = 3000
$update = {
  try {
    $h = Invoke-RestMethod "http://127.0.0.1:$Port/health" -TimeoutSec 2
    if ($h.approved) {
      $notify.Icon = $icons.approved
      $notify.Text = "standby-cua v$($h.version): APPROVED session"
      $statusItem.Text = 'Approved - agent can control (right-click to revoke)'
    } else {
      $notify.Icon = $icons.locked
      $notify.Text = "standby-cua v$($h.version): locked (standby)"
      $statusItem.Text = 'Locked - waiting for your approval'
    }
  } catch {
    $notify.Icon = $icons.offline
    $notify.Text = 'standby-cua: server not reachable'
    $statusItem.Text = 'Offline - is the standby task running?'
  }
}
$timer.Add_Tick($update)
& $update
$timer.Start()
[System.Windows.Forms.Application]::Run()
