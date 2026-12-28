# Approval request: Windows notification (balloon) + tray icon + sound.
# Click the notification / tray icon to open the approval dialog.
# Safety unchanged: default No (Enter/Esc/ignore/timeout = No), Yes = unlock.
param([int]$Minutes = 120, [int]$TimeoutMinutes = 5)
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()
$approveFile = Join-Path $PSScriptRoot 'approved-until-cua.txt'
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

function Show-ApprovalDialog {
  if ($script:done) { return }
  $form = New-Object System.Windows.Forms.Form
  $form.Text = 'standby-cua - approve the agent?'
  $form.ClientSize = New-Object System.Drawing.Size 380, 190
  $form.FormBorderStyle = 'FixedDialog'
  $form.MaximizeBox = $false; $form.MinimizeBox = $false
  $form.StartPosition = 'CenterScreen'
  $form.TopMost = $true
  $form.Font = New-Object System.Drawing.Font 'Segoe UI', 10

  $label = New-Object System.Windows.Forms.Label
  $label.Text = "The agent wants to see and control this computer screen (screenshot / mouse / keyboard) for $Minutes minutes.`n`nAllow?"
  $label.Size = New-Object System.Drawing.Size 340, 80
  $label.Location = New-Object System.Drawing.Point 20, 18
  $form.Controls.Add($label)

  $yes = New-Object System.Windows.Forms.Button
  $yes.Text = 'Yes, allow'
  $yes.Size = New-Object System.Drawing.Size 130, 38
  $yes.Location = New-Object System.Drawing.Point 70, 122
  $yes.FlatStyle = 'Flat'; $yes.FlatAppearance.BorderSize = 0
  $yes.BackColor = [System.Drawing.ColorTranslator]::FromHtml('#F6821F')
  $yes.ForeColor = [System.Drawing.Color]::White
  $yes.Font = New-Object System.Drawing.Font 'Segoe UI Semibold', 10
  $yes.DialogResult = [System.Windows.Forms.DialogResult]::Yes
  $form.Controls.Add($yes)

  $no = New-Object System.Windows.Forms.Button
  $no.Text = 'No'
  $no.Size = New-Object System.Drawing.Size 130, 38
  $no.Location = New-Object System.Drawing.Point 212, 122
  $no.FlatStyle = 'Flat'; $no.FlatAppearance.BorderSize = 0
  $no.Font = New-Object System.Drawing.Font 'Segoe UI Semibold', 10
  $no.DialogResult = [System.Windows.Forms.DialogResult]::No
  $form.Controls.Add($no)

  # Default No: Enter and Esc both refuse.
  $form.AcceptButton = $no
  $form.CancelButton = $no
  $form.Add_Shown({ $no.Focus() })
  $r = $form.ShowDialog()
  if ($r -eq [System.Windows.Forms.DialogResult]::Yes) {
    $until = (Get-Date).AddMinutes($Minutes).ToUniversalTime().ToString('o')
    Set-Content -Path $approveFile -Value $until -Encoding ascii
  }
  $script:done = $true
  [System.Windows.Forms.Application]::Exit()
}

$notify = New-Object System.Windows.Forms.NotifyIcon
$notify.Icon = New-DotIcon ([System.Drawing.Color]::DarkOrange)
$notify.Text = 'standby-cua: approval requested - click to review'
$notify.Visible = $true

$menu = New-Object System.Windows.Forms.ContextMenuStrip
$review = $menu.Items.Add('Review approval request...')
$review.Add_Click({ Show-ApprovalDialog })
$gui = $menu.Items.Add('Open status GUI')
$gui.Add_Click({
  Start-Process powershell -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-WindowStyle','Hidden','-File',(Join-Path $PSScriptRoot 'gui-cua.ps1')
})
$dismiss = $menu.Items.Add('Dismiss (No)')
$dismiss.Add_Click({ $script:done = $true; [System.Windows.Forms.Application]::Exit() })
$notify.ContextMenuStrip = $menu

$notify.Add_BalloonTipClicked({ Show-ApprovalDialog })
$notify.Add_MouseClick({
  param($sender, $e)
  if ($e.Button -eq [System.Windows.Forms.MouseButtons]::Left) { Show-ApprovalDialog }
})

# Sound + Windows notification balloon. Ignoring it = No.
try { [System.Media.SystemSounds]::Exclamation.Play() } catch {}
$notify.ShowBalloonTip(15000, 'standby-cua - approval requested',
  "Your agent wants screen control for $Minutes minutes. Click to review. No answer = No.",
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
