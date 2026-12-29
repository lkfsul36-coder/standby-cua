# Dangerous-command extra approval (Q34): scrollable list of ALL command
# lines, Approve-all / No, per-agent "don't ask again" (permanent Q35,
# revocable in GUI settings). Default No; ignore/timeout = No.
param([int]$TimeoutMinutes = 2)
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()
$zh = [System.Globalization.CultureInfo]::CurrentUICulture.Name -like 'zh*'
function L($en,$zht) { if ($zh) { return $zht } else { return $en } }
$pendFile = Join-Path $PSScriptRoot 'dangerous-pending.json'
$grantFile = Join-Path $PSScriptRoot 'dangerous-grant.json'
$agentsFile = Join-Path $PSScriptRoot 'agents.json'
if (-not (Test-Path $pendFile)) { exit 1 }
$p = Get-Content $pendFile -Raw | ConvertFrom-Json
$form = New-Object System.Windows.Forms.Form
$form.Text = L 'standby-cua - dangerous command' 'standby-cua - 危險指令'
$form.ClientSize = New-Object System.Drawing.Size 560, 420
$form.FormBorderStyle = 'FixedDialog'; $form.MaximizeBox = $false; $form.MinimizeBox = $false
$form.StartPosition = 'CenterScreen'; $form.TopMost = $true
$form.Font = New-Object System.Drawing.Font 'Segoe UI', 10
$label = New-Object System.Windows.Forms.Label
$label.Text = L "$($p.agentName) wants to run a dangerous command (matched: $($p.pattern)). Review ALL lines, then approve all or refuse:" "$($p.agentName) 想執行危險指令（命中：$($p.pattern)）。請查看全部行數，再一次批准全部或拒絕："
$label.Size = New-Object System.Drawing.Size 520, 48
$label.Location = New-Object System.Drawing.Point 20, 14
$form.Controls.Add($label)
$box = New-Object System.Windows.Forms.TextBox
$box.Multiline = $true; $box.ReadOnly = $true; $box.ScrollBars = 'Both'; $box.WordWrap = $false
$box.Text = [string]$p.command
$box.Font = New-Object System.Drawing.Font 'Consolas', 9
$box.Size = New-Object System.Drawing.Size 520, 240
$box.Location = New-Object System.Drawing.Point 20, 66
$form.Controls.Add($box)
$dontAsk = New-Object System.Windows.Forms.CheckBox
$dontAsk.Text = L "Don't ask again for this agent (permanent; revoke in settings)" '此 agent 不要再問（永久；可在設定撤銷）'
$dontAsk.AutoSize = $true
$dontAsk.Location = New-Object System.Drawing.Point 20, 318
$form.Controls.Add($dontAsk)
$yes = New-Object System.Windows.Forms.Button
$yes.Text = L 'Approve all' '一次批准全部'
$yes.Size = New-Object System.Drawing.Size 160, 40
$yes.Location = New-Object System.Drawing.Point 150, 352
$yes.FlatStyle = 'Flat'; $yes.FlatAppearance.BorderSize = 0
$yes.BackColor = [System.Drawing.Color]::Black; $yes.ForeColor = [System.Drawing.Color]::White
$yes.Font = New-Object System.Drawing.Font 'Segoe UI Semibold', 10
$yes.DialogResult = [System.Windows.Forms.DialogResult]::Yes
$form.Controls.Add($yes)
$no = New-Object System.Windows.Forms.Button
$no.Text = L 'No' '拒絕'
$no.Size = New-Object System.Drawing.Size 160, 40
$no.Location = New-Object System.Drawing.Point 322, 352
$no.FlatStyle = 'Flat'; $no.FlatAppearance.BorderSize = 0
$no.Font = New-Object System.Drawing.Font 'Segoe UI Semibold', 10
$no.DialogResult = [System.Windows.Forms.DialogResult]::No
$form.Controls.Add($no)
$form.AcceptButton = $no; $form.CancelButton = $no
$form.Add_Shown({ $no.Focus() })
$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = $TimeoutMinutes * 60000
$timer.Add_Tick({ $timer.Stop(); $form.DialogResult = [System.Windows.Forms.DialogResult]::No; $form.Close() })
$timer.Start()
$r = $form.ShowDialog()
$timer.Stop()
$approved = ($r -eq [System.Windows.Forms.DialogResult]::Yes)
if ($approved -and $dontAsk.Checked -and (Test-Path $agentsFile)) {
  $agents = @(Get-Content $agentsFile -Raw | ConvertFrom-Json)
  foreach ($ag in $agents) { if ($ag.id -eq $p.agentId) {
    $ag | Add-Member -NotePropertyName dangerousDontAsk -NotePropertyValue $true -Force } }
  ($agents | ConvertTo-Json -Depth 8) | Set-Content $agentsFile -Encoding utf8
}
(@{ hash=$p.hash; approved=$approved } | ConvertTo-Json -Compress) | Set-Content $grantFile -Encoding utf8
