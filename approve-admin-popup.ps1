# Admin approval: exact target + reason + agent name, default No,
# Yes button disabled for 5-second cooldown (Q30/Q39, anti-misclick).
# Yes = one-time grant (10 min, single use, bound to hash) in admin-grant.json.
param([int]$TimeoutMinutes = 5)
$pendingFile = Join-Path $PSScriptRoot 'admin-pending.json'
$grantFile = Join-Path $PSScriptRoot 'admin-grant.json'
if (-not (Test-Path $pendingFile)) { exit 1 }
$p = Get-Content $pendingFile -Raw | ConvertFrom-Json
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()
$zh = [System.Globalization.CultureInfo]::CurrentUICulture.Name -like 'zh*'
function L($en,$zht) { if ($zh) { return $zht } else { return $en } }
$script:done = $false
function New-DotIcon([System.Drawing.Color]$color) {
  $bmp = New-Object System.Drawing.Bitmap 16,16
  $g = [System.Drawing.Graphics]::FromImage($bmp)
  $brush = New-Object System.Drawing.SolidBrush $color
  $g.FillEllipse($brush, 1, 1, 14, 14); $g.Dispose(); $brush.Dispose()
  return [System.Drawing.Icon]::FromHandle($bmp.GetHicon())
}
function Show-AdminDialog {
  if ($script:done) { return }
  $form = New-Object System.Windows.Forms.Form
  $form.Text = L 'standby-cua - ADMINISTRATOR request' 'standby-cua - 管理員權限請求'
  $form.ClientSize = New-Object System.Drawing.Size 520, 360
  $form.FormBorderStyle = 'FixedDialog'; $form.MaximizeBox = $false; $form.MinimizeBox = $false
  $form.StartPosition = 'CenterScreen'; $form.TopMost = $true
  $form.Font = New-Object System.Drawing.Font 'Segoe UI', 10
  $agentName = if ($p.agentName) { [string]$p.agentName } else { 'agent' }
  $label = New-Object System.Windows.Forms.Label
  $label.Text = L "$agentName requests ADMINISTRATOR rights for ONE $($p.kind):`n`nReason: $($p.reason)`n`nYes = one-time grant, expires in 10 minutes, UAC still asks you. No = nothing runs." "$agentName 請求一個 $($p.kind) 的管理員權限：`n`n原因：$($p.reason)`n`n批准＝一次性授權，10 分鐘過期，UAC 仍會問你。拒絕＝甚麼都不執行。"
  $label.Size = New-Object System.Drawing.Size 480, 110
  $label.Location = New-Object System.Drawing.Point 20, 14
  $form.Controls.Add($label)
  $box = New-Object System.Windows.Forms.TextBox
  $box.Multiline = $true; $box.ReadOnly = $true; $box.ScrollBars = 'Both'; $box.WordWrap = $false
  $box.Text = [string]$p.target
  $box.Font = New-Object System.Drawing.Font 'Consolas', 9
  $box.Size = New-Object System.Drawing.Size 480, 120
  $box.Location = New-Object System.Drawing.Point 20, 130
  $form.Controls.Add($box)
  $yes = New-Object System.Windows.Forms.Button
  $yes.Size = New-Object System.Drawing.Size 180, 40
  $yes.Location = New-Object System.Drawing.Point 110, 290
  $yes.FlatStyle = 'Flat'; $yes.FlatAppearance.BorderSize = 0
  $yes.BackColor = [System.Drawing.Color]::Black; $yes.ForeColor = [System.Drawing.Color]::White
  $yes.Font = New-Object System.Drawing.Font 'Segoe UI Semibold', 10
  $yes.DialogResult = [System.Windows.Forms.DialogResult]::Yes
  $yes.Enabled = $false
  $form.Controls.Add($yes)
  $no = New-Object System.Windows.Forms.Button
  $no.Text = L 'No' '拒絕'
  $no.Size = New-Object System.Drawing.Size 180, 40
  $no.Location = New-Object System.Drawing.Point 302, 290
  $no.FlatStyle = 'Flat'; $no.FlatAppearance.BorderSize = 0
  $no.Font = New-Object System.Drawing.Font 'Segoe UI Semibold', 10
  $no.DialogResult = [System.Windows.Forms.DialogResult]::No
  $form.Controls.Add($no)
  $form.AcceptButton = $no; $form.CancelButton = $no
  $form.Add_Shown({ $no.Focus() })
  # 5-second cooldown before Yes can be clicked.
  $script:cooldown = 5
  $yes.Text = (L 'Yes, allow' '批准') + " ($script:cooldown)"
  $ct = New-Object System.Windows.Forms.Timer
  $ct.Interval = 1000
  $ct.Add_Tick({
    $script:cooldown--
    if ($script:cooldown -le 0) { $ct.Stop(); $yes.Enabled = $true; $yes.Text = L 'Yes, allow' '批准' }
    else { $yes.Text = (L 'Yes, allow' '批准') + " ($script:cooldown)" }
  })
  $ct.Start()
  $r = $form.ShowDialog()
  $ct.Stop()
  if ($r -eq [System.Windows.Forms.DialogResult]::Yes) {
    $grant = @{ hash=$p.hash; kind=$p.kind; target=$p.target; reason=$p.reason;
      expires=(Get-Date).AddMinutes(10).ToUniversalTime().ToString('o') }
    ($grant | ConvertTo-Json -Compress) | Set-Content $grantFile -Encoding utf8
  }
  $script:done = $true
  [System.Windows.Forms.Application]::Exit()
}
$notify = New-Object System.Windows.Forms.NotifyIcon
$notify.Icon = New-DotIcon ([System.Drawing.Color]::Black)
$notify.Text = L 'standby-cua: ADMINISTRATOR request - click to review' 'standby-cua：管理員請求，點擊查看'
$notify.Visible = $true
$menu = New-Object System.Windows.Forms.ContextMenuStrip
$review = $menu.Items.Add((L 'Review administrator request...' '查看管理員請求...'))
$review.Add_Click({ Show-AdminDialog })
$dismiss = $menu.Items.Add((L 'Dismiss (No)' '忽略（拒絕）'))
$dismiss.Add_Click({ $script:done = $true; [System.Windows.Forms.Application]::Exit() })
$notify.ContextMenuStrip = $menu
$notify.Add_BalloonTipClicked({ Show-AdminDialog })
$notify.Add_MouseClick({ param($sender,$e) if ($e.Button -eq [System.Windows.Forms.MouseButtons]::Left) { Show-AdminDialog } })
try { [System.Media.SystemSounds]::Exclamation.Play() } catch {}
$notify.ShowBalloonTip(15000, 'standby-cua',
  (L 'Agent requests admin rights for one target. Click to review exact target. No answer = No.' 'Agent 請求一個目標的管理員權限，點擊查看，不回應＝拒絕。'),
  [System.Windows.Forms.ToolTipIcon]::Warning)
$deadline = (Get-Date).AddMinutes($TimeoutMinutes)
$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = 5000
$timer.Add_Tick({ if (-not $script:done -and (Get-Date) -gt $deadline) { $script:done = $true; [System.Windows.Forms.Application]::Exit() } })
$timer.Start()
[System.Windows.Forms.Application]::Run()
$timer.Stop(); $notify.Visible = $false; $notify.Dispose()
Remove-Item $pendingFile -Force -ErrorAction SilentlyContinue
