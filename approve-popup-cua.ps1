# Approval request popup - game friend-invite style (v0.2.3).
# Rounded card slides/fades in from bottom-right with ease-out, orange accent,
# agent avatar + name + purpose, Guide/Control segmented choice, duration
# pills, Accept/Decline pills, countdown bar, sound. Multiple requests stack
# upward (slot file). Default No: Decline focused, Enter/Esc/timeout = No,
# Accept is never the default button. GUI language follows Windows (EN/ZH).
param([int]$TimeoutSeconds = 90)
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()
$zh = [System.Globalization.CultureInfo]::CurrentUICulture.Name -like 'zh*'
function L($en,$zht) { if ($zh) { return $zht } else { return $en } }
$reqFile = Join-Path $PSScriptRoot 'approval-request.json'
$agentsFile = Join-Path $PSScriptRoot 'agents.json'
$queueFile = Join-Path $PSScriptRoot 'queue.json'
$approveFile = Join-Path $PSScriptRoot 'approved-until-cua.txt'
$slotsFile = Join-Path $PSScriptRoot 'approval-slots.json'
$req = $null
if (Test-Path $reqFile) { try { $req = Get-Content $reqFile -Raw | ConvertFrom-Json } catch {} }
$agentName = if ($req -and $req.agentName) { [string]$req.agentName } else { 'agent' }
$purpose = if ($req -and $req.purpose) { [string]$req.purpose } else { L 'see and control this PC' '查看並控制這台電腦' }
$orange = [System.Drawing.Color]::FromArgb(249,115,22)
$guideBlue = [System.Drawing.Color]::FromArgb(37,99,235)
# auto dark/light (Windows AppsUseLightTheme) + frosted translucency
$lightTheme = $true
try { $lightTheme = ((Get-ItemPropertyValue 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' 'AppsUseLightTheme' -ErrorAction Stop) -eq 1) } catch {}
$cardBg = if ($lightTheme) { [System.Drawing.Color]::White } else { [System.Drawing.Color]::FromArgb(17,24,39) }
$dark = if ($lightTheme) { [System.Drawing.Color]::FromArgb(17,24,39) } else { [System.Drawing.Color]::White }
$muted = [System.Drawing.Color]::FromArgb(107,114,128)
$chipBg = if ($lightTheme) { $chipBg } else { [System.Drawing.Color]::FromArgb(31,41,55) }
# Reduce animations: settings config.json, else OS client-area animation off
$script:reduceAnim = $false
try { $cfg = Get-Content (Join-Path $PSScriptRoot 'config.json') -Raw | ConvertFrom-Json; if ($null -ne $cfg.reduceAnimations) { $script:reduceAnim = [bool]$cfg.reduceAnimations } } catch {}
if (-not $script:reduceAnim) {
  try {
    Add-Type -Namespace CuaAnim -Name Native -MemberDefinition '[DllImport("user32.dll")] public static extern bool SystemParametersInfo(uint a,uint b,ref bool v,uint f);'
    $animOn = $true; [void][CuaAnim.Native]::SystemParametersInfo(0x1042,0,[ref]$animOn,0)
    if (-not $animOn) { $script:reduceAnim = $true }
  } catch {}
}
$script:result = 'decline'; $script:mode = 'guide'; $script:mins = 120; $script:forever = $false

# --- stacking: claim a slot so simultaneous invites stack upward ---
$script:slot = 0
try {
  $slots = @(); if (Test-Path $slotsFile) { $slots = @(Get-Content $slotsFile -Raw | ConvertFrom-Json) }
  $slots = @($slots | Where-Object { $_ -and (Get-Process -Id $_.pid -ErrorAction SilentlyContinue) })
  $used = @($slots | ForEach-Object { [int]$_.slot })
  while ($used -contains $script:slot) { $script:slot++ }
  $slots += [pscustomobject]@{ pid = $PID; slot = $script:slot }
  ($slots | ConvertTo-Json -Depth 3) | Set-Content $slotsFile -Encoding utf8
} catch {}
function Release-Slot {
  try {
    $slots = @(Get-Content $slotsFile -Raw | ConvertFrom-Json | Where-Object { $_.pid -ne $PID })
    ($slots | ConvertTo-Json -Depth 3) | Set-Content $slotsFile -Encoding utf8
  } catch {}
}

function Save-Approval([string]$mode,[int]$minutes,[string]$agentMode='guide') {
  if ($req -and $req.agentId -and $req.agentId -ne 'legacy' -and (Test-Path $agentsFile)) {
    $agents = @(Get-Content $agentsFile -Raw | ConvertFrom-Json)
    foreach ($ag in $agents) { if ($ag.id -eq $req.agentId) {
      $ag | Add-Member -NotePropertyName approvalMode -NotePropertyValue $mode -Force
      $until = if ($mode -eq 'forever') { $null } else { (Get-Date).AddMinutes($minutes).ToUniversalTime().ToString('o') }
      $ag | Add-Member -NotePropertyName approvedUntil -NotePropertyValue $until -Force
      $ag | Add-Member -NotePropertyName mode -NotePropertyValue $agentMode -Force } }
    ($agents | ConvertTo-Json -Depth 8) | Set-Content $agentsFile -Encoding utf8
    $q = @(); if (Test-Path $queueFile) { try { $q = @(Get-Content $queueFile -Raw | ConvertFrom-Json) } catch {} }
    $q = @($q | Where-Object { $_.agentId -ne $req.agentId })
    if ($agentMode -eq 'control') { $q += [pscustomobject]@{ agentId=$req.agentId; since=(Get-Date).ToUniversalTime().ToString('o') } }
    ($q | ConvertTo-Json -Depth 4) | Set-Content $queueFile -Encoding utf8
  } else {
    $until = (Get-Date).AddMinutes($minutes).ToUniversalTime().ToString('o')
    Set-Content -Path $approveFile -Value $until -Encoding ascii
  }
}
function Set-RoundedRegion($ctrl,[int]$radius) {
  if ($ctrl.Width -le 0 -or $ctrl.Height -le 0) { return }
  $path = New-Object System.Drawing.Drawing2D.GraphicsPath; $d = $radius * 2
  $path.AddArc(0,0,$d,$d,180,90); $path.AddArc($ctrl.Width-$d,0,$d,$d,270,90)
  $path.AddArc($ctrl.Width-$d,$ctrl.Height-$d,$d,$d,0,90); $path.AddArc(0,$ctrl.Height-$d,$d,$d,90,90)
  $path.CloseFigure(); $ctrl.Region = New-Object System.Drawing.Region $path
}
function New-Pill($text,$x,$y,$w,$h) {
  $b = New-Object System.Windows.Forms.Button
  $b.Text = $text; $b.Size = New-Object System.Drawing.Size $w,$h
  $b.Location = New-Object System.Drawing.Point $x,$y
  $b.FlatStyle = 'Flat'; $b.FlatAppearance.BorderSize = 0; $b.Cursor = 'Hand'
  $b.Font = New-Object System.Drawing.Font 'Segoe UI Semibold', 10
  $b.Add_Resize({ Set-RoundedRegion $b ([int]($b.Height/2)) }.GetNewClosure())
  return $b
}

$form = New-Object System.Windows.Forms.Form
$form.Text = 'standby-cua'; $form.ClientSize = New-Object System.Drawing.Size 400, 300
$form.FormBorderStyle = 'None'; $form.ShowInTaskbar = $false; $form.TopMost = $true
$form.BackColor = $cardBg
$form.Font = New-Object System.Drawing.Font 'Segoe UI', 10
$wa = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
$targetX = $wa.Right - $form.Width - 16
$targetY = $wa.Bottom - $form.Height - 16 - ($script:slot * ($form.Height + 12))
$form.StartPosition = 'Manual'
$form.Location = New-Object System.Drawing.Point ($wa.Right + 20), $targetY
$form.Opacity = 0

# orange accent bar
$bar = New-Object System.Windows.Forms.Panel
$bar.Size = New-Object System.Drawing.Size 400, 6; $bar.Location = New-Object System.Drawing.Point 0,0
$bar.BackColor = $orange; $form.Controls.Add($bar)
# avatar: logo if present, else orange circle with initial
$avatar = New-Object System.Windows.Forms.PictureBox
$avatar.Size = New-Object System.Drawing.Size 56,56; $avatar.Location = New-Object System.Drawing.Point 20,22
$avatar.SizeMode = 'Zoom'
$logoPath = Join-Path $PSScriptRoot 'assets\logo.png'
if (Test-Path $logoPath) { try { $avatar.Image = [System.Drawing.Image]::FromFile($logoPath) } catch {} }
if (-not $avatar.Image) {
  $bmp = New-Object System.Drawing.Bitmap 112,112; $g = [System.Drawing.Graphics]::FromImage($bmp)
  $g.SmoothingMode = 'AntiAlias'
  $g.FillEllipse((New-Object System.Drawing.SolidBrush $orange), 2,2,108,108)
  $initial = $agentName.Substring(0,1).ToUpper()
  $f = New-Object System.Drawing.Font 'Segoe UI Semibold', 44
  $sf = New-Object System.Drawing.StringFormat; $sf.Alignment='Center'; $sf.LineAlignment='Center'
  $g.DrawString($initial, $f, [System.Drawing.Brushes]::White, (New-Object System.Drawing.RectangleF 0,0,112,112), $sf)
  $g.Dispose(); $avatar.Image = $bmp
}
$ring = New-Object System.Windows.Forms.Panel
$ring.Size = New-Object System.Drawing.Size 64,64; $ring.Location = New-Object System.Drawing.Point 16,18
$ring.BackColor = $guideBlue
$ring.Add_Resize({ Set-RoundedRegion $ring 32 }.GetNewClosure())
$form.Controls.Add($ring); $form.Controls.Add($avatar); $avatar.BringToFront()
$title = New-Object System.Windows.Forms.Label
$title.Text = L "$agentName wants to connect" "$agentName 想連接"
$title.Font = New-Object System.Drawing.Font 'Segoe UI Semibold', 14
$title.ForeColor = $dark; $title.AutoSize = $true
$title.Location = New-Object System.Drawing.Point 90, 24; $form.Controls.Add($title)
$sub = New-Object System.Windows.Forms.Label
$sub.Text = $purpose; $sub.ForeColor = $muted; $sub.AutoSize = $false
$sub.Size = New-Object System.Drawing.Size 290, 44
$sub.Location = New-Object System.Drawing.Point 90, 54; $form.Controls.Add($sub)

# mode segmented pills (Guide default = safer)
$modeBtns = @{}
$guideBtn = New-Pill (L 'Guide - AI points, I click' '引導 - AI 指住，我按') 20 112 180 38
$controlBtn = New-Pill (L 'Control - full desktop' '控制 - 完整桌面') 208 112 172 38
$modeBtns['guide'] = $guideBtn; $modeBtns['control'] = $controlBtn
function Paint-Modes {
  $ring.BackColor = if ($script:mode -eq 'guide') { $guideBlue } else { $orange }
  foreach ($k in $modeBtns.Keys) {
    if ($k -eq $script:mode) { $modeBtns[$k].BackColor = $orange; $modeBtns[$k].ForeColor = [System.Drawing.Color]::White }
    else { $modeBtns[$k].BackColor = $chipBg; $modeBtns[$k].ForeColor = $dark }
  }
}
$guideBtn.Add_Click({ $script:mode = 'guide'; Paint-Modes })
$controlBtn.Add_Click({ $script:mode = 'control'; Paint-Modes })
$form.Controls.Add($guideBtn); $form.Controls.Add($controlBtn); Paint-Modes

# duration pills
$durBtns = @()
$durations = @(@{t='30m';m=30}, @{t='2h';m=120}, @{t='8h';m=480}, @{t=(L 'Forever' '永久');m=0})
$x = 20
foreach ($d in $durations) {
  $b = New-Pill $d.t $x 162 86 34; $b.Tag = $d.m; $x += 94
  $b.Add_Click({ $script:mins = [int]$this.Tag; $script:forever = ($script:mins -eq 0); Paint-Durations }.GetNewClosure())
  $form.Controls.Add($b); $durBtns += $b
}
function Paint-Durations {
  foreach ($b in $durBtns) {
    $sel = ([int]$b.Tag -eq $script:mins)
    if ($sel) { $b.BackColor = $dark; $b.ForeColor = [System.Drawing.Color]::White }
    else { $b.BackColor = $chipBg; $b.ForeColor = $dark }
  }
}
Paint-Durations

$decline = New-Pill (L 'Decline' '拒絕') 20 216 176 46
$decline.BackColor = $chipBg; $decline.ForeColor = $dark
$accept = New-Pill (L 'Accept' '接受') 204 216 176 46
$accept.BackColor = $orange; $accept.ForeColor = [System.Drawing.Color]::White
$form.Controls.Add($decline); $form.Controls.Add($accept)
$form.AcceptButton = $decline; $form.CancelButton = $decline

# countdown bar
$countBg = New-Object System.Windows.Forms.Panel
$countBg.Size = New-Object System.Drawing.Size 360, 5; $countBg.Location = New-Object System.Drawing.Point 20, 278
$countBg.BackColor = [System.Drawing.Color]::FromArgb(229,231,235); $form.Controls.Add($countBg)
$countFill = New-Object System.Windows.Forms.Panel
$countFill.Size = New-Object System.Drawing.Size 360, 5; $countFill.Location = New-Object System.Drawing.Point 0,0
$countFill.BackColor = $orange; $countBg.Controls.Add($countFill)
$script:countLeft = $TimeoutSeconds
$cring = New-Object System.Windows.Forms.Panel
$cring.Size = New-Object System.Drawing.Size 44,44; $cring.Location = New-Object System.Drawing.Point 336, 206
$cring.BackColor = $cardBg
$cring.Add_Paint({
  $g = $_.Graphics; $g.SmoothingMode = 'AntiAlias'
  $bgPen = New-Object System.Drawing.Pen $chipBg, 4; $g.DrawEllipse($bgPen, 3,3,36,36); $bgPen.Dispose()
  $pen = New-Object System.Drawing.Pen $orange, 4
  $g.DrawArc($pen, 3,3,36,36, -90, [single](-360 * $script:countLeft / $TimeoutSeconds)); $pen.Dispose()
  $f = New-Object System.Drawing.Font 'Segoe UI Semibold', 9
  $sf = New-Object System.Drawing.StringFormat; $sf.Alignment='Center'; $sf.LineAlignment='Center'
  $brush = New-Object System.Drawing.SolidBrush $dark
  $g.DrawString([string][int]$script:countLeft, $f, $brush, (New-Object System.Drawing.RectangleF 0,0,44,44), $sf)
  $f.Dispose(); $brush.Dispose()
}.GetNewClosure())
$form.Controls.Add($cring); $cring.BringToFront()

$script:closing = $false; $script:t0 = Get-Date
function Start-Close([string]$res) {
  if ($script:closing) { return }; $script:closing = $true; $script:result = $res
  if ($script:reduceAnim) { $form.Close(); return }
  $out = New-Object System.Windows.Forms.Timer; $out.Interval = 15; $script:step = 0
  $out.Add_Tick({
    $script:step++; $p = [Math]::Min(1, $script:step / 14)
    $form.Left = $targetX + [int](($wa.Right + 20 - $targetX) * $p * $p)
    $form.Opacity = 1 - $p
    if ($p -ge 1) { $out.Stop(); $form.Close() }
  }.GetNewClosure())
  $out.Start()
}
$accept.Add_Click({ Start-Close 'accept' })
$decline.Add_Click({ Start-Close 'decline' })
$form.Add_KeyDown({ if ($_.KeyCode -eq 'Escape') { Start-Close 'decline' } })

# slide/fade in, ease-out cubic; countdown tick
$anim = New-Object System.Windows.Forms.Timer; $anim.Interval = 15; $script:frame = 0
$startX = $wa.Right + 20
$anim.Add_Tick({
  $script:frame++; $p = [Math]::Min(1, $script:frame / 26)
  $ease = 1 - [Math]::Pow(1 - $p, 3)
  $form.Left = $startX + [int](($targetX - $startX) * $ease)
  $form.Opacity = 0.96 * $ease
  if ($p -ge 1) { $anim.Stop() }
}.GetNewClosure())
$count = New-Object System.Windows.Forms.Timer; $count.Interval = 200
$count.Add_Tick({
  $left = $TimeoutSeconds - ((Get-Date) - $script:t0).TotalSeconds
  if ($left -le 0) { $count.Stop(); Start-Close 'decline'; return }
  $countFill.Width = [int](360 * $left / $TimeoutSeconds)
  $script:countLeft = $left; $cring.Invalidate()
}.GetNewClosure())
$form.Add_Shown({
  Set-RoundedRegion $form 22
  foreach ($b in @($guideBtn,$controlBtn,$decline,$accept) + $durBtns) { Set-RoundedRegion $b ([int]($b.Height/2)) }
  try { [System.Media.SystemSounds]::Exclamation.Play() } catch {}
  $decline.Focus(); $count.Start()
  if ($script:reduceAnim) { $form.Left = $targetX; $form.Opacity = 0.96 } else { $anim.Start() }
})
[void]$form.ShowDialog()
$count.Stop(); $anim.Stop(); Release-Slot
if ($script:result -eq 'accept') {
  if ($script:forever) { Save-Approval 'forever' 0 $script:mode }
  else { Save-Approval 'duration' $script:mins $script:mode }
}
Remove-Item $reqFile -Force -ErrorAction SilentlyContinue
