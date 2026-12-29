# Approval request popup: shows agent name + purpose (Q27), duration choice
# 30m / 2h (default) / 8h / forever (Q22/Q37), default No (Enter/Esc/ignore = No).
# Reads approval-request.json written by cua-server.ps1 session_request.
# GUI language follows Windows UI culture (EN/ZH, Q41). Black/white theme.
param([int]$TimeoutMinutes = 5)
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()
$zh = [System.Globalization.CultureInfo]::CurrentUICulture.Name -like 'zh*'
function L($en,$zht) { if ($zh) { return $zht } else { return $en } }
$reqFile = Join-Path $PSScriptRoot 'approval-request.json'
$agentsFile = Join-Path $PSScriptRoot 'agents.json'
$queueFile = Join-Path $PSScriptRoot 'queue.json'
$approveFile = Join-Path $PSScriptRoot 'approved-until-cua.txt'
$req = $null
if (Test-Path $reqFile) { try { $req = Get-Content $reqFile -Raw | ConvertFrom-Json } catch {} }
$agentName = if ($req -and $req.agentName) { [string]$req.agentName } else { 'agent' }
$purpose = if ($req -and $req.purpose) { [string]$req.purpose } else { L 'see and control this PC' '查看並控制這台電腦' }
$script:done = $false
function New-DotIcon([System.Drawing.Color]$color) {
  $bmp = New-Object System.Drawing.Bitmap 16,16
  $g = [System.Drawing.Graphics]::FromImage($bmp)
  $brush = New-Object System.Drawing.SolidBrush $color
  $g.FillEllipse($brush, 1, 1, 14, 14); $g.Dispose(); $brush.Dispose()
  return [System.Drawing.Icon]::FromHandle($bmp.GetHicon())
}
function Save-Approval([string]$mode,[int]$minutes,[string]$agentMode='control') {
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
function Style-Pill($b,[bool]$primary) {
  $b.FlatStyle='Flat'; $b.FlatAppearance.BorderSize=0; $b.Cursor='Hand'
  $b.Font = New-Object System.Drawing.Font 'Segoe UI Semibold', 10
  if ($primary) { $b.BackColor=[System.Drawing.Color]::FromArgb(249,115,22); $b.ForeColor=[System.Drawing.Color]::White }
  else { $b.BackColor=[System.Drawing.Color]::FromArgb(31,41,55); $b.ForeColor=[System.Drawing.Color]::White }
  $b.Add_Resize({ Set-RoundedRegion $b ([int]($b.Height/2)) }.GetNewClosure())
}
function Show-ApprovalDialog {
  if ($script:done) { return }
  $form = New-Object System.Windows.Forms.Form
  $form.Text = 'standby-cua'
  $form.ClientSize = New-Object System.Drawing.Size 420, 380
  $form.FormBorderStyle = 'FixedDialog'; $form.MaximizeBox = $false; $form.MinimizeBox = $false
  $form.StartPosition = 'CenterScreen'; $form.TopMost = $true
  $form.Font = New-Object System.Drawing.Font 'Segoe UI', 10
  $label = New-Object System.Windows.Forms.Label
  $label.Text = (L "$agentName wants to: $purpose`n`nAllow? You can change or revoke this later in settings." "$agentName 想：$purpose`n`n批准嗎？之後可在設定更改或撤銷。")
  $label.Size = New-Object System.Drawing.Size 380, 90
  $label.Location = New-Object System.Drawing.Point 20, 16
  $form.Controls.Add($label)
  $options = @(
    @{ text=(L '30 minutes' '30 分鐘'); mode='duration'; mins=30 },
    @{ text=(L '2 hours (default)' '2 小時（預設）'); mode='duration'; mins=120 },
    @{ text=(L '8 hours' '8 小時'); mode='duration'; mins=480 },
    @{ text=(L 'Forever (until I revoke in settings)' '永遠（直到我在設定撤銷）'); mode='forever'; mins=0 }
  )
  $modeRadios = @()
  foreach ($mo in @(@{text=(L 'Guide only - AI points, I click (no click/type/shell)' '只引導 - AI 指住，我自己按'); val='guide'},
                    @{text=(L 'Control - full desktop' '控制 - 完整桌面'); val='control'})) {
    $mr = New-Object System.Windows.Forms.RadioButton
    $mr.Text = $mo.text; $mr.Tag = $mo.val; $mr.AutoSize = $true
    $mr.Location = New-Object System.Drawing.Point 24, (112 + $modeRadios.Count * 28)
    $form.Controls.Add($mr); $modeRadios += $mr
  }
  $radios = @(); $y = 176
  foreach ($o in $options) {
    $r = New-Object System.Windows.Forms.RadioButton
    $r.Text = $o.text; $r.Tag = $o; $r.AutoSize = $true
    $r.Location = New-Object System.Drawing.Point 24, $y
    if ($o.mins -eq 120) { $r.Checked = $true }
    $form.Controls.Add($r); $radios += $r; $y += 28
  }
  $yes = New-Object System.Windows.Forms.Button
  $yes.Text = L 'Yes, allow' '批准'
  $yes.Size = New-Object System.Drawing.Size 140, 40
  $yes.Location = New-Object System.Drawing.Point 70, 320
  $yes.FlatStyle = 'Flat'; $yes.FlatAppearance.BorderSize = 0
  $yes.BackColor = [System.Drawing.Color]::Black; $yes.ForeColor = [System.Drawing.Color]::White
  $yes.Font = New-Object System.Drawing.Font 'Segoe UI Semibold', 10
  $yes.DialogResult = [System.Windows.Forms.DialogResult]::Yes
  $form.Controls.Add($yes)
  $no = New-Object System.Windows.Forms.Button
  $no.Text = L 'No' '拒絕'
  $no.Size = New-Object System.Drawing.Size 140, 40
  $no.Location = New-Object System.Drawing.Point 222, 320
  $no.FlatStyle = 'Flat'; $no.FlatAppearance.BorderSize = 0
  $no.Font = New-Object System.Drawing.Font 'Segoe UI Semibold', 10
  $no.DialogResult = [System.Windows.Forms.DialogResult]::No
  $form.Controls.Add($no)
  Style-Pill $yes $true; Style-Pill $no $false
  $form.Opacity=0; $form.Add_Shown({ Set-RoundedRegion $form 18; $form.Opacity=1 })
  $form.AcceptButton = $no; $form.CancelButton = $no
  $form.Add_Shown({ $no.Focus() })
  $r = $form.ShowDialog()
  if ($r -eq [System.Windows.Forms.DialogResult]::Yes) {
    $sel = $radios | Where-Object { $_.Checked } | Select-Object -First 1
    $msel = $modeRadios | Where-Object { $_.Checked } | Select-Object -First 1
    if (-not $msel) { return }
    Save-Approval $sel.Tag.mode $sel.Tag.mins $msel.Tag
  }
  $script:done = $true
  [System.Windows.Forms.Application]::Exit()
}
$notify = New-Object System.Windows.Forms.NotifyIcon
$notify.Icon = New-DotIcon ([System.Drawing.Color]::Black)
$notify.Text = L 'standby-cua: approval requested - click to review' 'standby-cua：有批准請求，點擊查看'
$notify.Visible = $true
$menu = New-Object System.Windows.Forms.ContextMenuStrip
$review = $menu.Items.Add((L 'Review approval request...' '查看批准請求...'))
$review.Add_Click({ Show-ApprovalDialog })
$dismiss = $menu.Items.Add((L 'Dismiss (No)' '忽略（拒絕）'))
$dismiss.Add_Click({ $script:done = $true; [System.Windows.Forms.Application]::Exit() })
$notify.ContextMenuStrip = $menu
$notify.Add_BalloonTipClicked({ Show-ApprovalDialog })
$notify.Add_MouseClick({ param($sender,$e) if ($e.Button -eq [System.Windows.Forms.MouseButtons]::Left) { Show-ApprovalDialog } })
try { [System.Media.SystemSounds]::Exclamation.Play() } catch {}
$notify.ShowBalloonTip(15000, 'standby-cua',
  (L "$agentName wants: $purpose. Click to review. No answer = No." "$agentName 想：$purpose。點擊查看，不回應＝拒絕。"),
  [System.Windows.Forms.ToolTipIcon]::Warning)
$deadline = (Get-Date).AddMinutes($TimeoutMinutes)
$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = 5000
$timer.Add_Tick({ if (-not $script:done -and (Get-Date) -gt $deadline) { $script:done = $true; [System.Windows.Forms.Application]::Exit() } })
$timer.Start()
[System.Windows.Forms.Application]::Run()
$timer.Stop(); $notify.Visible = $false; $notify.Dispose()
Remove-Item $reqFile -Force -ErrorAction SilentlyContinue
