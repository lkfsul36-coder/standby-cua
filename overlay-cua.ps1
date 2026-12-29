# standby-cua overlay: guide mode + AI-control indicator.
# Guide: orange frame around the screen, orange AI (ghost) cursor, ring/box
# around the target, step card (title, step, why, Help / Do this step /
# Next / Close). The guide only shows; the owner clicks themselves.
# A step completes on click inside the box, Next, or Ctrl+Shift+Space.
# "Do this step" (owner-pressed guide/control switch) clicks the target
# centre once with an orange AUTO pill; dangerous steps are locked (red).
# Control: orange frame + orange AI cursor ring following the pointer +
# agent pill while an agent is approved/controlling; disappears on
# lock/revoke/expiry (polls control.json / agents.json).
param([ValidateSet('guide','control')][string]$Mode = 'guide')
$ErrorActionPreference = 'SilentlyContinue'
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
Add-Type @'
using System;
using System.Runtime.InteropServices;
public class OverlayWin {
  [DllImport("user32.dll")] public static extern int GetWindowLong(IntPtr h, int i);
  [DllImport("user32.dll")] public static extern int SetWindowLong(IntPtr h, int i, int v);
  [DllImport("user32.dll")] public static extern short GetAsyncKeyState(int vk);
  [DllImport("user32.dll")] public static extern bool GetCursorPos(out POINT p);
  [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
  [DllImport("user32.dll")] public static extern void mouse_event(uint f, uint dx, uint dy, uint d, IntPtr e);
  public struct POINT { public int X; public int Y; }
}
'@
$Orange = [System.Drawing.Color]::FromArgb(249,115,22)
$GuideBlue = [System.Drawing.Color]::FromArgb(37,99,235)
$script:reduceAnim = $false
try { $cfg = Get-Content (Join-Path $PSScriptRoot 'config.json') -Raw | ConvertFrom-Json; if ($null -ne $cfg.reduceAnimations) { $script:reduceAnim = [bool]$cfg.reduceAnimations } } catch {}

function Set-RoundedRegion($ctrl,[int]$radius) {
  if ($ctrl.Width -le 0 -or $ctrl.Height -le 0) { return }
  $path = New-Object System.Drawing.Drawing2D.GraphicsPath; $d = $radius * 2
  $path.AddArc(0,0,$d,$d,180,90); $path.AddArc($ctrl.Width-$d,0,$d,$d,270,90)
  $path.AddArc($ctrl.Width-$d,$ctrl.Height-$d,$d,$d,0,90); $path.AddArc(0,$ctrl.Height-$d,$d,$d,90,90)
  $path.CloseFigure(); $ctrl.Region = New-Object System.Drawing.Region $path
}
function Style-Pill($b,[bool]$primary) {
  $b.FlatStyle='Flat'; $b.FlatAppearance.BorderSize=0; $b.Cursor='Hand'
  $b.Font = New-Object System.Drawing.Font 'Segoe UI Semibold', 10
  if ($primary) { $b.BackColor=$Orange; $b.ForeColor=[System.Drawing.Color]::White }
  else { $b.BackColor=[System.Drawing.Color]::FromArgb(31,41,55); $b.ForeColor=[System.Drawing.Color]::White }
  $b.Add_Resize({ Set-RoundedRegion $b ([int]($b.Height/2)) }.GetNewClosure())
}
$guideFile = Join-Path $PSScriptRoot 'guide.json'
$progressFile = Join-Path $PSScriptRoot 'guide-progress.json'
$commandFile = Join-Path $PSScriptRoot 'guide-command.json'
$controlFile = Join-Path $PSScriptRoot 'control.json'
$agentsFile = Join-Path $PSScriptRoot 'agents.json'
function Read-Json($path) {
  if (Test-Path $path) { try { return (Get-Content $path -Raw | ConvertFrom-Json) } catch {} }
  return $null
}
function Write-Json($path,$obj) { ($obj | ConvertTo-Json -Depth 8) | Set-Content $path -Encoding utf8 }
function New-ClickThroughForm($bounds) {
  $form = New-Object System.Windows.Forms.Form
  $form.FormBorderStyle = 'None'; $form.ShowInTaskbar = $false
  $form.TopMost = $true; $form.StartPosition = 'Manual'
  $form.Bounds = $bounds
  $form.BackColor = [System.Drawing.Color]::Magenta
  $form.TransparencyKey = [System.Drawing.Color]::Magenta
  $form.Add_Shown({
    $ex = [OverlayWin]::GetWindowLong($this.Handle, -20)
    # WS_EX_LAYERED | WS_EX_TRANSPARENT | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE
    [void][OverlayWin]::SetWindowLong($this.Handle, -20, $ex -bor 0x80000 -bor 0x20 -bor 0x80 -bor 0x8000000)
  })
  return $form
}
$vs = [System.Windows.Forms.SystemInformation]::VirtualScreen

if ($Mode -eq 'control') {
  $ctl = Read-Json $controlFile
  $agentName = if ($ctl -and $ctl.agentName) { [string]$ctl.agentName } else { 'agent' }
  $form = New-ClickThroughForm $vs
  $script:cursor = New-Object System.Drawing.Point 0,0
  $form.Add_Paint({
    $g = $_.Graphics
    $pen = New-Object System.Drawing.Pen $Orange, 5
    $g.SmoothingMode='AntiAlias'
    $g.DrawRectangle($pen, 2, 2, $form.Width - 5, $form.Height - 5)
    $pen.Dispose()
    # orange AI cursor ring + arrow near the real pointer
    $cx = $script:cursor.X - $vs.X; $cy = $script:cursor.Y - $vs.Y
    $pen2 = New-Object System.Drawing.Pen $Orange, 3
    $g.DrawEllipse($pen2, $cx + 12, $cy + 12, 22, 22)
    $brush = New-Object System.Drawing.SolidBrush $Orange
    $pts = @((New-Object System.Drawing.Point ($cx+16),($cy+16)),
             (New-Object System.Drawing.Point ($cx+16),($cy+32)),
             (New-Object System.Drawing.Point ($cx+28),($cy+27)))
    $g.FillPolygon($brush, $pts)
    $pen2.Dispose(); $brush.Dispose()
  })
  # top floating pill: who is controlling + remaining + one-click Lock
  $pillForm = New-Object System.Windows.Forms.Form
  $pillForm.FormBorderStyle='None'; $pillForm.ShowInTaskbar=$false; $pillForm.TopMost=$true
  $pillForm.StartPosition='Manual'; $pillForm.BackColor=$Orange; $pillForm.Opacity=0.96
  $pillForm.ClientSize = New-Object System.Drawing.Size 430, 44
  $primary = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
  $pillForm.Location = New-Object System.Drawing.Point ([int]($primary.X + ($primary.Width-430)/2)), ($primary.Y + 10)
  $pillLabel = New-Object System.Windows.Forms.Label
  $pillLabel.ForeColor=[System.Drawing.Color]::White; $pillLabel.AutoSize=$false
  $pillLabel.Size = New-Object System.Drawing.Size 320, 44
  $pillLabel.Location = New-Object System.Drawing.Point 16, 0
  $pillLabel.TextAlign = 'MiddleLeft'
  $pillLabel.Font = New-Object System.Drawing.Font 'Segoe UI Semibold', 11
  $pillForm.Controls.Add($pillLabel)
  $lockBtn = New-Object System.Windows.Forms.Button
  $lockBtn.Text='Lock'; $lockBtn.Size = New-Object System.Drawing.Size 76, 32
  $lockBtn.Location = New-Object System.Drawing.Point 340, 6
  $lockBtn.FlatStyle='Flat'; $lockBtn.FlatAppearance.BorderSize=0; $lockBtn.Cursor='Hand'
  $lockBtn.BackColor=[System.Drawing.Color]::FromArgb(17,24,39); $lockBtn.ForeColor=[System.Drawing.Color]::White
  $lockBtn.Font = New-Object System.Drawing.Font 'Segoe UI Semibold', 10
  $lockBtn.Add_Click({
    try {
      $agents = @(Get-Content $agentsFile -Raw | ConvertFrom-Json)
      foreach ($ag in $agents) { $ag.approvalMode='none'; $ag.approvedUntil=$null }
      ($agents | ConvertTo-Json -Depth 8) | Set-Content $agentsFile -Encoding utf8
    } catch {}
    '[]' | Set-Content (Join-Path $PSScriptRoot 'queue.json') -Encoding utf8
    Remove-Item (Join-Path $PSScriptRoot 'approved-until-cua.txt') -Force -ErrorAction SilentlyContinue
    Remove-Item $controlFile -Force -ErrorAction SilentlyContinue
    $pillForm.Close(); $form.Close()
  })
  $pillForm.Controls.Add($lockBtn)
  $pillForm.Add_Shown({ Set-RoundedRegion $pillForm 22; Set-RoundedRegion $lockBtn 16 })
  $pillForm.Show()
  $timer = New-Object System.Windows.Forms.Timer
  $timer.Interval = 50
  $timer.Add_Tick({
    $c = Read-Json $controlFile
    if (-not $c) { $pillForm.Close(); $form.Close(); return }
    $remain = if ($c.forever) { 'forever' } elseif ($c.approvedUntil) {
      $mins = [int]([datetime]::Parse([string]$c.approvedUntil).ToUniversalTime() - (Get-Date).ToUniversalTime()).TotalMinutes
      "$([Math]::Max(0,$mins))m left" } else { '' }
    $pillLabel.Text = "$([char]0x25CF) $($c.agentName) controlling - $remain"
    if ($c.approvedUntil -and -not $c.forever) {
      try { if ([datetime]::Parse([string]$c.approvedUntil).ToUniversalTime() -le (Get-Date).ToUniversalTime()) { $form.Close(); return } } catch {}
    }
    $p = New-Object OverlayWin+POINT
    [void][OverlayWin]::GetCursorPos([ref]$p)
    $script:cursor = New-Object System.Drawing.Point ([int]($script:cursor.X + ($p.X-$script:cursor.X)*0.45)), ([int]($script:cursor.Y + ($p.Y-$script:cursor.Y)*0.45))
    $form.Invalidate()
  })
  $timer.Start()
  [System.Windows.Forms.Application]::Run($form)
  exit 0
}

# ---- guide mode ----
$guide = Read-Json $guideFile
if (-not $guide -or -not $guide.steps) { exit 0 }
$steps = @($guide.steps)
$script:index = 0
$script:seq = 0
$script:ghost = $null
$script:ghostFrom = $null
$script:ghostFrame = 24
$script:auto = $false
$script:wasDown = $false
$script:wasHotkey = $false
$actionColors = @{
  click = [System.Drawing.Color]::FromArgb(37,99,235)
  copy  = [System.Drawing.Color]::FromArgb(22,163,74)
  paste = [System.Drawing.Color]::FromArgb(202,138,4)
  drag  = [System.Drawing.Color]::FromArgb(234,88,12)
  type  = [System.Drawing.Color]::FromArgb(147,51,234)
  look  = [System.Drawing.Color]::FromArgb(107,114,128)
}
function Save-Progress([string]$status) {
  Write-Json $progressFile @{ id=$guide.id; index=$script:index; total=$steps.Count; status=$status }
}
$form = New-ClickThroughForm $vs
# step card (clickable, separate form)
$card = New-Object System.Windows.Forms.Form
$card.FormBorderStyle = 'None'; $card.ShowInTaskbar = $false; $card.TopMost = $true
$card.StartPosition = 'Manual'; $card.BackColor = [System.Drawing.Color]::FromArgb(17,24,39)
$card.Font = New-Object System.Drawing.Font 'Segoe UI', 11
$cardLabel = New-Object System.Windows.Forms.Label
$cardLabel.ForeColor = [System.Drawing.Color]::White
$cardLabel.AutoSize = $false
$card.Controls.Add($cardLabel)
$btnHelp = New-Object System.Windows.Forms.Button; $btnHelp.Text = 'Help'
$btnDo = New-Object System.Windows.Forms.Button; $btnDo.Text = 'Do this step'
$btnNext = New-Object System.Windows.Forms.Button; $btnNext.Text = 'Next'
$btnClose = New-Object System.Windows.Forms.Button; $btnClose.Text = 'Close'
foreach ($b in @($btnHelp,$btnDo,$btnNext,$btnClose)) {
  $b.Size = New-Object System.Drawing.Size 110, 36
  Style-Pill $b ($b -eq $btnNext)
  $card.Controls.Add($b)
}
$card.Add_Shown({ Set-RoundedRegion $card 20 })
function Update-Card {
  $st = $steps[$script:index]
  $why = if ($st.why) { "`nWhy: $($st.why)" } else { '' }
  $auto = if ($script:auto) { ' [AUTO]' } else { '' }
  $cardLabel.Text = "$($guide.title) - Step $($script:index+1)/$($steps.Count): $($st.label) ($($st.action))$auto`nYou click; the guide only shows.$why"
  if ($st.dangerous) { $btnDo.Text = 'Locked: yours to press'; $btnDo.Enabled = $false; $btnDo.BackColor = [System.Drawing.Color]::FromArgb(185,28,28) }
  else { $btnDo.Text = 'Do this step'; $btnDo.Enabled = $true; $btnDo.BackColor = [System.Drawing.SystemColors]::Control }
  $card.ClientSize = New-Object System.Drawing.Size 720, 118; Set-RoundedRegion $card 20
  $cardLabel.Location = New-Object System.Drawing.Point 12, 8
  $cardLabel.Size = New-Object System.Drawing.Size 696, 58
  $x = 12
  foreach ($b in @($btnHelp,$btnDo,$btnNext,$btnClose)) {
    $b.Location = New-Object System.Drawing.Point $x, 70; $x += 118
  }
  $primary = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
  $card.Location = New-Object System.Drawing.Point ([int]($primary.X + ($primary.Width - 720) / 2)), ($primary.Y + $primary.Height - 140)
}
$script:checking = $false
function Advance {
  if ($script:checking) { return }
  $script:checking = $true; $form.Invalidate()
  $delay = if ($script:reduceAnim) { 0 } else { 550 }
  Start-Sleep -Milliseconds $delay
  $script:checking = $false
  if ($script:index + 1 -ge $steps.Count) {
    $script:index = $steps.Count
    Save-Progress 'done'
    $card.Close(); $form.Close()
  } else {
    $script:index++
    $script:auto = $false
    $script:ghostFrame = 0
    Save-Progress 'showing'
    Update-Card
    $form.Invalidate()
  }
}
$btnNext.Add_Click({ Advance })
$btnClose.Add_Click({ Save-Progress 'closed'; $card.Close(); $form.Close() })
$btnHelp.Add_Click({
  Write-Json $progressFile @{ id=$guide.id; index=$script:index; total=$steps.Count; status='help_requested'; step=$steps[$script:index] }
})
$btnDo.Add_Click({
  $st = $steps[$script:index]
  if ($st.dangerous) { return }
  $script:auto = $true
  Update-Card
  $cx = [int]$st.x + [int]($st.w / 2); $cy = [int]$st.y + [int]($st.h / 2)
  [void][OverlayWin]::SetCursorPos($cx, $cy)
  Start-Sleep -Milliseconds 150
  [OverlayWin]::mouse_event(0x0002,0,0,0,[IntPtr]::Zero)
  Start-Sleep -Milliseconds 60
  [OverlayWin]::mouse_event(0x0004,0,0,0,[IntPtr]::Zero)
  Advance
})
$form.Add_Paint({
  if ($script:index -ge $steps.Count) { return }
  $g = $_.Graphics
  $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
  # orange frame around the whole screen: AI is guiding
  $framePen = New-Object System.Drawing.Pen $Orange, 5
  $g.DrawRectangle($framePen, 2, 2, $form.Width - 5, $form.Height - 5)
  $framePen.Dispose()
  $st = $steps[$script:index]
  $color = $actionColors[[string]$st.action]
  if (-not $color) { $color = $actionColors['click'] }
  $x = [int]$st.x - $vs.X; $y = [int]$st.y - $vs.Y
  $pen = New-Object System.Drawing.Pen $color, 4
  $g.DrawRectangle($pen, $x, $y, [int]$st.w, [int]$st.h)
  $pen.Dispose()
  # breathing halo (static outline when reduce animations)
  $phase = if ($script:reduceAnim) { 0.5 } else { 0.5 + 0.5 * [Math]::Sin([DateTime]::Now.TimeOfDay.TotalMilliseconds / 450) }
  $pad = [int](10 + 6 * $phase)
  $haloColor = [System.Drawing.Color]::FromArgb([int](90 + 110 * $phase), $color)
  $haloPen = New-Object System.Drawing.Pen $haloColor, 3
  $g.DrawRectangle($haloPen, $x-$pad, $y-$pad, [int]$st.w+2*$pad, [int]$st.h+2*$pad)
  $haloPen.Dispose()
  if ($script:checking) {
    $cf = New-Object System.Drawing.Font 'Segoe UI', 44, ([System.Drawing.FontStyle]::Bold)
    $g.DrawString([string][char]0x2713, $cf, (New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(22,163,74))), ($x + [int]($st.w/2) - 24), ($y + [int]($st.h/2) - 32))
    $cf.Dispose()
  }
  # label above the box
  $font = New-Object System.Drawing.Font 'Segoe UI', 13, ([System.Drawing.FontStyle]::Bold)
  $text = "$($script:index+1). $($st.label)"
  $size = $g.MeasureString($text, $font)
  $ly = if ($y -gt 50) { $y - 34 } else { $y + [int]$st.h + 6 }
  $brush = New-Object System.Drawing.SolidBrush $color
  $g.FillRectangle($brush, $x, $ly, [int]$size.Width + 14, 30)
  $g.DrawString($text, $font, [System.Drawing.Brushes]::White, $x + 7, $ly + 4)
  $brush.Dispose(); $font.Dispose()
  # orange AI (ghost) cursor gliding to the box centre; never clicks
  $cx = $x + [int]($st.w / 2); $cy = $y + [int]($st.h / 2)
  if (-not $script:ghostFrom) { $script:ghostFrom = New-Object System.Drawing.Point ($cx - 160), ($cy + 120) }
  $t = [Math]::Min($script:ghostFrame, 24) / 24.0
  $gx = [int]($script:ghostFrom.X + ($cx - $script:ghostFrom.X) * $t)
  $gy = [int]($script:ghostFrom.Y + ($cy - $script:ghostFrom.Y) * $t)
  if ($script:ghostFrame -ge 24) { $script:ghostFrom = New-Object System.Drawing.Point $cx, $cy }
  $orangeBrush = New-Object System.Drawing.SolidBrush $Orange
  $pts = @((New-Object System.Drawing.Point $gx,$gy),
           (New-Object System.Drawing.Point $gx,($gy + 30)),
           (New-Object System.Drawing.Point ($gx + 22),($gy + 22)),
           (New-Object System.Drawing.Point ($gx + 13),($gy + 13)))
  $g.FillPolygon($orangeBrush, $pts)
  $orangePen = New-Object System.Drawing.Pen $Orange, 3
  $g.DrawEllipse($orangePen, $gx - 6, $gy - 6, 36, 36)
  $orangeBrush.Dispose(); $orangePen.Dispose()
})
$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = 40
$timer.Add_Tick({
  if ($script:index -ge $steps.Count) { return }
  if ($script:reduceAnim) { $script:ghostFrame = 24 }
  if ($script:ghostFrame -lt 24) { $script:ghostFrame++ }
  if (-not $script:reduceAnim) { $form.Invalidate() }
  # agent commands (guide_next / guide_close)
  $cmd = Read-Json $commandFile
  if ($cmd -and $cmd.id -eq $guide.id -and [int]$cmd.seq -gt $script:seq) {
    $script:seq = [int]$cmd.seq
    if ($cmd.action -eq 'next') { Advance; return }
    if ($cmd.action -eq 'close') { Save-Progress 'closed'; $card.Close(); $form.Close(); return }
  }
  # auto-complete: owner click inside the box
  $down = ([OverlayWin]::GetAsyncKeyState(0x01) -band 0x8000) -ne 0
  if ($down -and -not $script:wasDown) {
    $p = New-Object OverlayWin+POINT
    [void][OverlayWin]::GetCursorPos([ref]$p)
    $st = $steps[$script:index]
    if ($p.X -ge [int]$st.x -and $p.X -le ([int]$st.x + [int]$st.w) -and
        $p.Y -ge [int]$st.y -and $p.Y -le ([int]$st.y + [int]$st.h)) {
      $script:wasDown = $down
      Advance
      return
    }
  }
  $script:wasDown = $down
  # Ctrl+Shift+Space = next, Esc = close, until_key completes the step
  $hot = (([OverlayWin]::GetAsyncKeyState(0x11) -band 0x8000) -ne 0) -and
         (([OverlayWin]::GetAsyncKeyState(0x10) -band 0x8000) -ne 0) -and
         (([OverlayWin]::GetAsyncKeyState(0x20) -band 0x8000) -ne 0)
  if ($hot -and -not $script:wasHotkey) { $script:wasHotkey = $hot; Advance; return }
  $script:wasHotkey = $hot
  if (([OverlayWin]::GetAsyncKeyState(0x1B) -band 0x8000) -ne 0) {
    Save-Progress 'closed'; $card.Close(); $form.Close(); return
  }
  $st = $steps[$script:index]
  if ($st.until_key) {
    $vkMap = @{ esc=0x1B; enter=0x0D; space=0x20; tab=0x09 }
    $vk = $vkMap[[string]$st.until_key.ToLower()]
    if ($vk -and (([OverlayWin]::GetAsyncKeyState($vk) -band 0x8000) -ne 0)) { Advance; return }
  }
})
Save-Progress 'showing'
Update-Card
$form.Show()
$card.Show()
$timer.Start()
[System.Windows.Forms.Application]::Run($form)
