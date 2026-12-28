# standby-cua status GUI - clean card in the spirit of the newest WARP app:
# one big status, one glance. Offline / Locked standby / Approved.
# Auto-refreshes GET http://127.0.0.1:18766/health (no token needed, none shown).
# Approval expiry is read from the local approved-until-cua.txt only.
# Tunnel mode is inferred locally (cloudflared process / token.txt presence);
# token contents are never read or displayed.
# Run: powershell -NoProfile -ExecutionPolicy Bypass -File gui-cua.ps1
param([int]$Port = 18766)
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

$approveFile = Join-Path $PSScriptRoot 'approved-until-cua.txt'
$logFile     = Join-Path $PSScriptRoot 'cua-audit.log'
$tokenFile   = Join-Path $PSScriptRoot 'token.txt'

# --- theme: follow Windows app theme, toggle in the corner ---
function Test-LightTheme {
  try {
    $v = Get-ItemPropertyValue 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' 'AppsUseLightTheme' -ErrorAction Stop
    return ($v -eq 1)
  } catch { return $true }
}
$script:dark = -not (Test-LightTheme)

# Black-and-white theme: pure monochrome surfaces, follows Windows light/dark,
# toggle in the corner. Only the status dot keeps colour (green/red/grey).
$palettes = @{
  light = @{ bg='#F2F2F2'; card='#FFFFFF'; text='#000000'; sub='#666666'; line='#E0E0E0'; btn='#F0F0F0'; btnText='#000000'; primary='#000000'; primaryText='#FFFFFF' }
  dark  = @{ bg='#000000'; card='#111111'; text='#FFFFFF'; sub='#AAAAAA'; line='#2A2A2A'; btn='#1F1F1F'; btnText='#FFFFFF'; primary='#FFFFFF'; primaryText='#000000' }
}
$green  = [System.Drawing.ColorTranslator]::FromHtml('#22C55E')
$red    = [System.Drawing.ColorTranslator]::FromHtml('#EF4444')
$grey   = [System.Drawing.ColorTranslator]::FromHtml('#9CA3AF')

function C($hex) { return [System.Drawing.ColorTranslator]::FromHtml($hex) }
function New-RoundedPath([System.Drawing.Rectangle]$r, [int]$radius) {
  $p = New-Object System.Drawing.Drawing2D.GraphicsPath
  $d = $radius * 2
  $p.AddArc($r.X, $r.Y, $d, $d, 180, 90)
  $p.AddArc($r.Right - $d, $r.Y, $d, $d, 270, 90)
  $p.AddArc($r.Right - $d, $r.Bottom - $d, $d, $d, 0, 90)
  $p.AddArc($r.X, $r.Bottom - $d, $d, $d, 90, 90)
  $p.CloseFigure()
  return $p
}

# --- form / card ---
$form = New-Object System.Windows.Forms.Form
$form.Text = 'standby-cua'
$form.ClientSize = New-Object System.Drawing.Size 380, 520
$form.FormBorderStyle = 'FixedSingle'
$form.MaximizeBox = $false
$form.StartPosition = 'CenterScreen'
$form.Font = New-Object System.Drawing.Font 'Segoe UI', 10

$card = New-Object System.Windows.Forms.Panel
$card.Location = New-Object System.Drawing.Point 16, 16
$card.Size = New-Object System.Drawing.Size 348, 488
$card.Add_Paint({
  param($s, $e)
  $pal = if ($script:dark) { $palettes.dark } else { $palettes.light }
  $e.Graphics.SmoothingMode = 'AntiAlias'
  $rect = New-Object System.Drawing.Rectangle 0, 0, ($s.Width - 1), ($s.Height - 1)
  $path = New-RoundedPath $rect 18
  $brush = New-Object System.Drawing.SolidBrush (C $pal.card)
  $e.Graphics.FillPath($brush, $path)
  $pen = New-Object System.Drawing.Pen (C $pal.line), 1
  $e.Graphics.DrawPath($pen, $path)
  $brush.Dispose(); $pen.Dispose(); $path.Dispose()
})
$form.Controls.Add($card)

$title = New-Object System.Windows.Forms.Label
$title.Text = 'standby-cua'
$title.Font = New-Object System.Drawing.Font 'Segoe UI Semibold', 13
$title.Location = New-Object System.Drawing.Point 24, 20
$title.AutoSize = $true
$card.Controls.Add($title)

$themeBtn = New-Object System.Windows.Forms.Button
$themeBtn.Text = 'Dark'
$themeBtn.Size = New-Object System.Drawing.Size 64, 28
$themeBtn.Location = New-Object System.Drawing.Point 260, 18
$themeBtn.FlatStyle = 'Flat'
$themeBtn.FlatAppearance.BorderSize = 0
$themeBtn.Cursor = 'Hand'
$card.Controls.Add($themeBtn)

# Big status dot (custom paint, soft ring like a toggle)
$script:dotColor = $grey
$dot = New-Object System.Windows.Forms.Panel
$dot.Size = New-Object System.Drawing.Size 120, 120
$dot.Location = New-Object System.Drawing.Point 114, 64
$dot.Add_Paint({
  param($s, $e)
  $e.Graphics.SmoothingMode = 'AntiAlias'
  $ring = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(36, $script:dotColor))
  $e.Graphics.FillEllipse($ring, 0, 0, 119, 119)
  $core = New-Object System.Drawing.SolidBrush $script:dotColor
  $e.Graphics.FillEllipse($core, 22, 22, 76, 76)
  $ring.Dispose(); $core.Dispose()
})
$card.Controls.Add($dot)

$status = New-Object System.Windows.Forms.Label
$status.Text = 'Checking...'
$status.Font = New-Object System.Drawing.Font 'Segoe UI Semibold', 20
$status.TextAlign = 'MiddleCenter'
$status.Size = New-Object System.Drawing.Size 348, 36
$status.Location = New-Object System.Drawing.Point 0, 196
$card.Controls.Add($status)

$subtitle = New-Object System.Windows.Forms.Label
$subtitle.Text = ''
$subtitle.Font = New-Object System.Drawing.Font 'Segoe UI', 10
$subtitle.TextAlign = 'MiddleCenter'
$subtitle.Size = New-Object System.Drawing.Size 324, 40
$subtitle.Location = New-Object System.Drawing.Point 12, 234
$card.Controls.Add($subtitle)

# detail rows: tunnel / approval / version
$rows = @{}
$y = 286
foreach ($key in @('Tunnel', 'Approval', 'Version')) {
  $k = New-Object System.Windows.Forms.Label
  $k.Text = $key
  $k.Font = New-Object System.Drawing.Font 'Segoe UI', 9
  $k.Location = New-Object System.Drawing.Point 24, $y
  $k.AutoSize = $true
  $card.Controls.Add($k)
  $v = New-Object System.Windows.Forms.Label
  $v.Text = '-'
  $v.Font = New-Object System.Drawing.Font 'Segoe UI Semibold', 9
  $v.TextAlign = 'MiddleRight'
  $v.Size = New-Object System.Drawing.Size 190, 20
  $v.Location = New-Object System.Drawing.Point 134, ($y - 2)
  $card.Controls.Add($v)
  $rows[$key] = @{ k = $k; v = $v }
  $y += 26
}

function New-ActionButton([string]$text, [int]$x, [int]$y, [int]$w, [bool]$primary) {
  $b = New-Object System.Windows.Forms.Button
  $b.Text = $text
  $b.Size = New-Object System.Drawing.Size $w, 38
  $b.Location = New-Object System.Drawing.Point $x, $y
  $b.FlatStyle = 'Flat'
  $b.FlatAppearance.BorderSize = 0
  $b.Font = New-Object System.Drawing.Font 'Segoe UI Semibold', 10
  $b.Cursor = 'Hand'
  $b.Tag = $primary
  $card.Controls.Add($b)
  return $b
}
$approveBtn = New-ActionButton 'Request approval' 24 378 148 $true
$revokeBtn  = New-ActionButton 'Revoke' 180 378 144 $false
$logBtn     = New-ActionButton 'Audit log' 24 426 148 $false
$tunnelBtn  = New-ActionButton 'Setup tunnel' 180 426 144 $false
$allBtns = @($approveBtn, $revokeBtn, $logBtn, $tunnelBtn, $themeBtn)

function Apply-Theme {
  $pal = if ($script:dark) { $palettes.dark } else { $palettes.light }
  $form.BackColor = C $pal.bg
  $card.BackColor = C $pal.bg
  foreach ($lbl in @($title, $status)) { $lbl.ForeColor = C $pal.text; $lbl.BackColor = C $pal.card }
  $subtitle.ForeColor = C $pal.sub; $subtitle.BackColor = C $pal.card
  $dot.BackColor = C $pal.card
  foreach ($key in $rows.Keys) {
    $rows[$key].k.ForeColor = C $pal.sub; $rows[$key].k.BackColor = C $pal.card
    $rows[$key].v.ForeColor = C $pal.text; $rows[$key].v.BackColor = C $pal.card
  }
  foreach ($b in $allBtns) {
    if ($b.Tag -eq $true) { $b.BackColor = C $pal.primary; $b.ForeColor = C $pal.primaryText }
    else { $b.BackColor = C $pal.btn; $b.ForeColor = C $pal.btnText }
  }
  $themeBtn.Text = if ($script:dark) { 'Light' } else { 'Dark' }
  $card.Invalidate(); $dot.Invalidate()
}
$themeBtn.Add_Click({ $script:dark = -not $script:dark; Apply-Theme })

# --- state ---
function Get-ApprovalUntil {
  if (-not (Test-Path $approveFile)) { return $null }
  try { return [datetime]::Parse((Get-Content $approveFile -Raw).Trim()).ToUniversalTime() } catch { return $null }
}
function Get-TunnelMode {
  # Classify only; never surface the command line (it can carry a token).
  try {
    $procs = Get-CimInstance Win32_Process -Filter "Name='cloudflared.exe'" -ErrorAction Stop
    foreach ($p in $procs) {
      if ($p.CommandLine -match '--url') { return 'Quick Tunnel (temporary URL)' }
      if ($p.CommandLine -match 'tunnel') { return 'Named tunnel (stable)' }
    }
    if ($procs) { return 'cloudflared running' }
  } catch {}
  if (Test-Path $tokenFile) { return 'Named tunnel configured, not running' }
  return 'Not set up (local only)'
}

$script:busy = $false
function Update-Status {
  if ($script:busy) { return }
  $script:busy = $true
  try {
    $until = Get-ApprovalUntil
    $now = (Get-Date).ToUniversalTime()
    $rows['Tunnel'].v.Text = Get-TunnelMode
    try {
      $h = Invoke-RestMethod "http://127.0.0.1:$Port/health" -TimeoutSec 2
      $rows['Version'].v.Text = "v$($h.version) - 127.0.0.1:$Port"
      if ($h.approved -and $until -and $until -gt $now) {
        $left = $until - $now
        $script:dotColor = $green
        $status.Text = 'Approved'
        $subtitle.Text = 'Your agent can see and control this PC.'
        $rows['Approval'].v.Text = ('{0}h {1:00}m left' -f [int]$left.TotalHours, $left.Minutes)
        $approveBtn.Enabled = $false; $revokeBtn.Enabled = $true
      } else {
        $script:dotColor = $red
        $status.Text = 'Locked standby'
        $subtitle.Text = 'Agent may connect, but sees and controls nothing until you approve.'
        $rows['Approval'].v.Text = 'Not approved'
        $approveBtn.Enabled = $true; $revokeBtn.Enabled = $false
      }
    } catch {
      $script:dotColor = $grey
      $status.Text = 'Offline'
      $subtitle.Text = 'Standby server not reachable. Is the logon task running?'
      $rows['Version'].v.Text = "127.0.0.1:$Port"
      $rows['Approval'].v.Text = '-'
      $approveBtn.Enabled = $false; $revokeBtn.Enabled = $false
    }
    $dot.Invalidate()
  } finally { $script:busy = $false }
}

$approveBtn.Add_Click({
  # Same popup the agent triggers: default No, Yes unlocks for 2 hours.
  Start-Process powershell -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-File',(Join-Path $PSScriptRoot 'approve-popup-cua.ps1')
})
$revokeBtn.Add_Click({
  Remove-Item $approveFile -Force -ErrorAction SilentlyContinue
  Update-Status
})
$logBtn.Add_Click({
  if (Test-Path $logFile) { Start-Process notepad $logFile }
  else { [void][System.Windows.Forms.MessageBox]::Show('No audit log yet.', 'standby-cua') }
})
$tunnelBtn.Add_Click({
  $bat = Join-Path $PSScriptRoot 'setup-tunnel.bat'
  if (Test-Path $bat) { Start-Process cmd -ArgumentList '/c', "`"$bat`"" }
})

Apply-Theme
Update-Status
$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = 2000
$timer.Add_Tick({ Update-Status })
$timer.Start()
$form.Add_FormClosed({ $timer.Stop() })
[void]$form.ShowDialog()
