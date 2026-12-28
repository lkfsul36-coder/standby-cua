# Approval popup for computer-use. Default No. Yes = unlock 2 hours.
param([int]$Minutes = 120)
Add-Type -AssemblyName System.Windows.Forms
$r = [System.Windows.Forms.MessageBox]::Show(
  "The agent wants to see and control this computer screen (screenshot / mouse / keyboard) for $Minutes minutes.`n`nAllow?",
  'standby-cua - approve the agent?',
  [System.Windows.Forms.MessageBoxButtons]::YesNo,
  [System.Windows.Forms.MessageBoxIcon]::Question,
  [System.Windows.Forms.MessageBoxDefaultButton]::Button2)
if ($r -eq [System.Windows.Forms.DialogResult]::Yes) {
  $until = (Get-Date).AddMinutes($Minutes).ToUniversalTime().ToString('o')
  Set-Content -Path (Join-Path $PSScriptRoot 'approved-until-cua.txt') -Value $until -Encoding ascii
}
