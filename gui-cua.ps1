# standby-cua GUI: status card + first-run wizard + pairing + settings.
# No tokens at install: wizard here sets up pairing code + tunnel (Q42/Q43).
# Language follows Windows UI culture EN/ZH (Q41). Black/white theme,
# follows Windows light/dark with toggle. Token contents never displayed.
param([int]$Port = 18766, [switch]$Wizard)
# Single instance: installer + finish page + shortcut may all launch us.
$script:guiMutex = New-Object System.Threading.Mutex($false, 'Local\standby-cua-gui')
if (-not $script:guiMutex.WaitOne(0)) { exit 0 }
trap {
  try { "$(Get-Date -Format o) GUI ERROR: $($_.Exception.Message)`n$($_.ScriptStackTrace)" | Add-Content (Join-Path $PSScriptRoot 'gui-error.log') } catch {}
  try { Add-Type -AssemblyName System.Windows.Forms; [void][System.Windows.Forms.MessageBox]::Show("standby-cua GUI error: $($_.Exception.Message)`nSee gui-error.log in the install folder.", 'standby-cua') } catch {}
  exit 1
}
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()
$script:AppIcon = $null
try { $icoPath = Join-Path $PSScriptRoot 'assets\logo.ico'; if (Test-Path $icoPath) { $script:AppIcon = New-Object System.Drawing.Icon($icoPath) } } catch {}
function Set-FormIcon($form) { if ($script:AppIcon) { $form.Icon = $script:AppIcon } }
$zh = [System.Globalization.CultureInfo]::CurrentUICulture.Name -like 'zh*'
function L($en,$zht) { if ($zh) { return $zht } else { return $en } }
$agentsFile = Join-Path $PSScriptRoot 'agents.json'
$settingsFile = Join-Path $PSScriptRoot 'settings.json'
$pairingFile = Join-Path $PSScriptRoot 'pairing.json'
$queueFile = Join-Path $PSScriptRoot 'queue.json'
$logFile = Join-Path $PSScriptRoot 'cua-audit.log'
$tokenFile = Join-Path $PSScriptRoot 'token.txt'
$tunnelFile = Join-Path $PSScriptRoot 'tunnel.json'
function Read-Json($path,$default) {
  if (-not (Test-Path $path)) { return $default }
  try { return (Get-Content $path -Raw | ConvertFrom-Json) } catch { return $default }
}
function Write-Json($path,$obj) { (ConvertTo-Json -InputObject $obj -Depth 8) | Set-Content $path -Encoding utf8 }
function Get-Sha256Hex([string]$text) {
  $sha=[System.Security.Cryptography.SHA256]::Create()
  return ([BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($text)))).Replace('-','').ToLower()
}
function Test-LightTheme {
  try { return ((Get-ItemPropertyValue 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' 'AppsUseLightTheme' -ErrorAction Stop) -eq 1) }
  catch { return $true }
}
$script:dark = -not (Test-LightTheme)
$palettes = @{
  light = @{ bg='#F2F2F2'; card='#FFFFFF'; text='#000000'; sub='#666666'; line='#E0E0E0'; btn='#F0F0F0'; btnText='#000000'; primary='#F97316'; primaryText='#FFFFFF' }
  dark  = @{ bg='#000000'; card='#111111'; text='#FFFFFF'; sub='#AAAAAA'; line='#2A2A2A'; btn='#1F1F1F'; btnText='#FFFFFF'; primary='#F97316'; primaryText='#000000' }
}
function C($hex) { return [System.Drawing.ColorTranslator]::FromHtml($hex) }
function Pal { if ($script:dark) { return $palettes.dark } else { return $palettes.light } }

# Rounded/smooth UI: pill buttons, rounded windows, fade-in, soft hover.
function Set-RoundedRegion($ctrl,[int]$radius) {
  if ($ctrl.Width -le 0 -or $ctrl.Height -le 0) { return }
  $path = New-Object System.Drawing.Drawing2D.GraphicsPath
  $d = $radius * 2
  $path.AddArc(0,0,$d,$d,180,90); $path.AddArc($ctrl.Width-$d,0,$d,$d,270,90)
  $path.AddArc($ctrl.Width-$d,$ctrl.Height-$d,$d,$d,0,90); $path.AddArc(0,$ctrl.Height-$d,$d,$d,90,90)
  $path.CloseFigure()
  $ctrl.Region = New-Object System.Drawing.Region $path
}
function Enable-SmoothForm($form) {
  $form.Opacity = 1
  $form.Add_Shown({
    Set-RoundedRegion $form 18
    $fade = New-Object System.Windows.Forms.Timer; $fade.Interval = 16
    $fade.Add_Tick({ $form.Opacity = 1; if ($form.Opacity -ge 1) { $fade.Stop(); $fade.Dispose() } }.GetNewClosure())
    $fade.Start()
  }.GetNewClosure())
}
function Style-Button($b,[bool]$primary) {
  $pal = Pal
  $b.FlatStyle='Flat'; $b.FlatAppearance.BorderSize=0; $b.Cursor='Hand'
  $b.Font = New-Object System.Drawing.Font 'Segoe UI Semibold', 10
  if ($primary) { $b.BackColor=C $pal.primary; $b.ForeColor=C $pal.primaryText }
  else { $b.BackColor=C $pal.btn; $b.ForeColor=C $pal.btnText }
  $b.Add_Resize({ Set-RoundedRegion $b ([int]($b.Height/2)) }.GetNewClosure())
  $base = $b.BackColor
  $b.Add_MouseEnter({ $b.BackColor = [System.Drawing.Color]::FromArgb(255,[Math]::Min(255,$base.R+18),[Math]::Min(255,$base.G+18),[Math]::Min(255,$base.B+18)) }.GetNewClosure())
  $b.Add_MouseLeave({ $b.BackColor = $base }.GetNewClosure())
}

# ---------- pairing ----------
function New-PairingCode {
  $rng=[System.Security.Cryptography.RandomNumberGenerator]::Create()
  $buf=New-Object byte[] 4; $rng.GetBytes($buf)
  $code = '{0:000000}' -f ([BitConverter]::ToUInt32($buf,0) % 1000000)
  $salt = [guid]::NewGuid().ToString('N')
  Write-Json $pairingFile @{ salt=$salt; codeHash=(Get-Sha256Hex ($salt+':'+$code));
    expires=(Get-Date).AddMinutes(10).ToUniversalTime().ToString('o'); attempts=0 }
  return $code
}
function Show-Pairing {
  $code = New-PairingCode
  $f = New-Object System.Windows.Forms.Form
  Set-FormIcon $f; Enable-SmoothForm $f
  $f.Text = L 'Add agent - pairing code' '新增 agent - 配對碼'
  $f.ClientSize = New-Object System.Drawing.Size 460, 340
  $f.FormBorderStyle='FixedDialog'; $f.MaximizeBox=$false; $f.StartPosition='CenterScreen'; $f.TopMost=$true
  $f.BackColor = C (Pal).bg
  $big = New-Object System.Windows.Forms.Label
  $big.Text = $code
  $big.Font = New-Object System.Drawing.Font 'Segoe UI Semibold', 44
  $big.TextAlign='MiddleCenter'; $big.Size=New-Object System.Drawing.Size 420,80
  $big.Location=New-Object System.Drawing.Point 20,20; $big.ForeColor=C (Pal).text; $big.BackColor=C (Pal).bg
  $f.Controls.Add($big)
  $info = New-Object System.Windows.Forms.Label
  $info.Text = L "Give this code to your agent within 10 minutes. One-time use; invalid after 5 wrong attempts.`n`nAgent: POST /pair {`"code`":`"$code`",`"agent_name`":`"MyAgent`"} to this PC's standby-cua URL, store the returned token, send it as X-CUA-Token. Still locked until you approve." "10 分鐘內把配對碼給你的 agent。一次性，錯 5 次失效。`n`nAgent：POST /pair {`"code`":`"$code`",`"agent_name`":`"MyAgent`"} 到這台電腦的 standby-cua URL，保存回傳 token，以 X-CUA-Token 發送。批准前仍鎖定。"
  $info.Size=New-Object System.Drawing.Size 420,140; $info.Location=New-Object System.Drawing.Point 20,110
  $info.ForeColor=C (Pal).text; $info.BackColor=C (Pal).bg
  $f.Controls.Add($info)
  $copy = New-Object System.Windows.Forms.Button
  $copy.Text = L 'Copy code' '複製配對碼'; $copy.Size=New-Object System.Drawing.Size 160,40
  $copy.Location=New-Object System.Drawing.Point 70,272; Style-Button $copy $true
  $copy.Add_Click({ [System.Windows.Forms.Clipboard]::SetText($code) })
  $f.Controls.Add($copy)
  $close = New-Object System.Windows.Forms.Button
  $close.Text = L 'Close' '關閉'; $close.Size=New-Object System.Drawing.Size 160,40
  $close.Location=New-Object System.Drawing.Point 242,272; Style-Button $close $false
  $close.DialogResult=[System.Windows.Forms.DialogResult]::OK
  $f.Controls.Add($close)
  [void]$f.ShowDialog()
}

# ---------- tunnel tutorial / setup ----------
function Show-TunnelWizard {
  $f = New-Object System.Windows.Forms.Form
  Set-FormIcon $f; Enable-SmoothForm $f
  $f.Text = L 'Tunnel setup' 'Tunnel 設定'
  $f.ClientSize = New-Object System.Drawing.Size 640, 560
  $f.FormBorderStyle='FixedDialog'; $f.MaximizeBox=$false; $f.StartPosition='CenterScreen'
  $f.BackColor = C (Pal).bg
  $box = New-Object System.Windows.Forms.TextBox
  $box.Multiline=$true; $box.ReadOnly=$true; $box.ScrollBars='Vertical'; $box.WordWrap=$true
  $box.Font = New-Object System.Drawing.Font 'Segoe UI', 10
  $box.Size=New-Object System.Drawing.Size 600,330; $box.Location=New-Object System.Drawing.Point 20,16
  $box.Text = L @"
QUICK TUNNEL (default, try it): no Cloudflare account, instant temporary https://*.trycloudflare.com URL. Click 'Start Quick Tunnel', copy the URL from the window to your agent. URL changes every run.

NAMED TUNNEL + ACCESS (stable, recommended):
1. Create a free Cloudflare account and add your domain (DNS on Cloudflare).
2. dash.cloudflare.com -> Zero Trust -> Networks -> Tunnels -> Create a tunnel -> Cloudflared -> name: standby-cua -> Save.
3. Copy ONLY the tunnel token (long eyJ... string) and paste it in the box below, then 'Save + start named tunnel'. Never share it.
4. Tunnel -> Public Hostname -> Add: Subdomain cua, Domain your-domain.com, Type HTTP, URL 127.0.0.1:18766. Save.
5. Zero Trust -> Access -> Applications -> Add self-hosted app for cua.your-domain.com. Policy: Allow your email. For the agent: Access -> Service Auth -> create service token, add policy Action=Service Auth with that token.
6. Agent URL: https://cua.your-domain.com/mcp with CF-Access-Client-Id/Secret headers + X-CUA-Token (per-agent token from pairing).
No domain? Free options side by side (full steps in the guide):
- cc.cd (DNSHE, dnshe.com): register free xxx.cc.cd, delegate its NS to Cloudflare.
- dpdns.org (DigitalPlat, domain.digitalplat.org): register free xxx.dpdns.org, delegate its NS to Cloudflare.
Then add the domain in Cloudflare (Free plan) and continue at step 2.
Video tutorial: TODO - link slot reserved, real recording pending (not a fake video).
Full guide: docs\TUNNEL-TUTORIAL.md in the install folder / on GitHub.
"@ @"
QUICK TUNNEL（預設試用）：不用 Cloudflare 帳號，立即有臨時 https://*.trycloudflare.com URL。按「啟動 Quick Tunnel」，把窗口顯示的 URL 給 agent。每次重啟 URL 會變。

NAMED TUNNEL + ACCESS（穩定，推薦）：
1. 註冊免費 Cloudflare 帳號，把你的域名 DNS 放到 Cloudflare。
2. dash.cloudflare.com -> Zero Trust -> Networks -> Tunnels -> Create a tunnel -> Cloudflared -> 名稱 standby-cua -> Save。
3. 只複製 tunnel token（eyJ... 長字串），貼到下面欄位，按「保存並啟動 Named Tunnel」。不要分享它。
4. Tunnel -> Public Hostname -> Add：Subdomain cua、Domain your-domain.com、Type HTTP、URL 127.0.0.1:18766。Save。
5. Zero Trust -> Access -> Applications -> 新增 self-hosted app（cua.your-domain.com）。Policy：Allow 你的 email。Agent 用：Access -> Service Auth 建立 service token，加 Action=Service Auth 的 policy。
6. Agent URL：https://cua.your-domain.com/mcp，加 CF-Access-Client-Id/Secret + X-CUA-Token（配對得到的 per-agent token）。
沒有域名？免費選項並列（完整步驟見教學）：
- cc.cd（DNSHE，dnshe.com）：免費註冊 xxx.cc.cd，把 NS 委派到 Cloudflare。
- dpdns.org（DigitalPlat，domain.digitalplat.org）：免費註冊 xxx.dpdns.org，把 NS 委派到 Cloudflare。
之後在 Cloudflare 加入域名（Free plan），再續步驟 2。
影片教學：TODO - 連結位置預留，真實錄影待完成（不是假影片）。
完整教學：安裝目錄 docs\TUNNEL-TUTORIAL.md／GitHub。
"@
  $f.Controls.Add($box)
  $lbl = New-Object System.Windows.Forms.Label
  $lbl.Text = L 'Named tunnel token (paste here, stored only on this PC):' 'Named Tunnel token（貼在這裡，只存在這台電腦）：'
  $lbl.AutoSize=$true; $lbl.Location=New-Object System.Drawing.Point 20,358; $lbl.ForeColor=C (Pal).text; $lbl.BackColor=C (Pal).bg
  $f.Controls.Add($lbl)
  $tok = New-Object System.Windows.Forms.TextBox
  $tok.UseSystemPasswordChar=$true; $tok.Size=New-Object System.Drawing.Size 600,28
  $tok.Location=New-Object System.Drawing.Point 20,384
  $f.Controls.Add($tok)
  $quick = New-Object System.Windows.Forms.Button
  $quick.Text=L 'Start Quick Tunnel' '啟動 Quick Tunnel'; $quick.Size=New-Object System.Drawing.Size 190,42
  $quick.Location=New-Object System.Drawing.Point 20,428; Style-Button $quick $true
  $quick.Add_Click({ Start-Process powershell -ArgumentList '-NoProfile','-ExecutionPolicy','RemoteSigned','-File',(Join-Path $PSScriptRoot 'setup-tunnel.ps1'),'-Mode','Quick' })
  $f.Controls.Add($quick)
  $named = New-Object System.Windows.Forms.Button
  $named.Text=L 'Save + start named tunnel' '保存並啟動 Named Tunnel'; $named.Size=New-Object System.Drawing.Size 220,42
  $named.Location=New-Object System.Drawing.Point 222,428; Style-Button $named $false
  $named.Add_Click({
    if (-not $tok.Text.Trim()) { [void][System.Windows.Forms.MessageBox]::Show((L 'Paste the tunnel token first (step 3).' '請先貼上 tunnel token（步驟 3）。'),'standby-cua'); return }
    Set-Content $tokenFile $tok.Text.Trim() -Encoding ascii
    Start-Process powershell -ArgumentList '-NoProfile','-ExecutionPolicy','RemoteSigned','-File',(Join-Path $PSScriptRoot 'setup-tunnel.ps1'),'-Mode','InstallAutostart'
  })
  $f.Controls.Add($named)
  $dash = New-Object System.Windows.Forms.Button
  $dash.Text=L 'Open Cloudflare dashboard' '開啟 Cloudflare 控制台'; $dash.Size=New-Object System.Drawing.Size 190,42
  $dash.Location=New-Object System.Drawing.Point 454,428; Style-Button $dash $false
  $dash.Add_Click({ Start-Process 'https://dash.cloudflare.com/' })
  $f.Controls.Add($dash)
  $close = New-Object System.Windows.Forms.Button
  $close.Text=L 'Close' '關閉'; $close.Size=New-Object System.Drawing.Size 140,40
  # General: Reduce animations (default off = animations on; OS reduce-motion respected when unset)
  $genLbl = New-Object System.Windows.Forms.Label
  $genLbl.Text=L 'General:' '一般：'; $genLbl.AutoSize=$true
  $genLbl.Location=New-Object System.Drawing.Point 20,486; $genLbl.ForeColor=C (Pal).text; $genLbl.BackColor=C (Pal).bg
  $f.Controls.Add($genLbl)
  $reduce = New-Object System.Windows.Forms.CheckBox
  $reduce.Text=L 'Reduce animations' '減少動畫'; $reduce.AutoSize=$true
  $reduce.Location=New-Object System.Drawing.Point 110,484
  $reduce.ForeColor=C (Pal).text; $reduce.BackColor=C (Pal).bg
  $configFile = Join-Path $PSScriptRoot 'config.json'
  $cfg = Read-Json $configFile $null
  $reduce.Checked = [bool]$cfg.reduceAnimations
  $reduce.Add_CheckedChanged({
    $c = Read-Json $configFile ([pscustomobject]@{})
    if (-not $c) { $c = [pscustomobject]@{} }
    $c | Add-Member -NotePropertyName reduceAnimations -NotePropertyValue $reduce.Checked -Force
    Write-Json $configFile $c
  }.GetNewClosure())
  $f.Controls.Add($reduce)
  $close.Location=New-Object System.Drawing.Point 250,540; Style-Button $close $false
  $close.DialogResult=[System.Windows.Forms.DialogResult]::OK
  $f.Controls.Add($close)
  [void]$f.ShowDialog()
}

# ---------- settings / agents / queue ----------
function Show-Settings {
  $f = New-Object System.Windows.Forms.Form
  Set-FormIcon $f; Enable-SmoothForm $f
  $f.Text = L 'Settings - agents, queue, clipboard' '設定 - agents、排隊、剪貼簿'
  $f.ClientSize = New-Object System.Drawing.Size 640, 620
  $f.FormBorderStyle='FixedDialog'; $f.MaximizeBox=$false; $f.StartPosition='CenterScreen'
  $f.BackColor = C (Pal).bg
  $list = New-Object System.Windows.Forms.ListBox
  $list.Size=New-Object System.Drawing.Size 600,240; $list.Location=New-Object System.Drawing.Point 20,16
  $list.Font = New-Object System.Drawing.Font 'Segoe UI', 10
  $f.Controls.Add($list)
  function Refresh-List {
    $list.Items.Clear()
    $agents=@(Read-Json $agentsFile @())
    $q=@(Read-Json $queueFile @())
    foreach ($ag in $agents) {
      $pos = -1; for ($i=0;$i -lt $q.Count;$i++) { if ($q[$i].agentId -eq $ag.id) { $pos=$i } }
      $state = if ($ag.approvalMode -eq 'forever') { L 'forever' '永遠' }
               elseif ($ag.approvedUntil) { "$($ag.approvedUntil)" } else { L 'locked' '鎖定' }
      $queueTxt = if ($pos -eq 0) { L 'CONTROLLING' '控制中' } elseif ($pos -gt 0) { (L 'queue #' '排隊 #') + ($pos+1) } else { '-' }
      [void]$list.Items.Add("$($ag.name)  [$queueTxt]  mode=$(if($ag.mode -eq 'guide'){'guide'}else{'control'}) approval=$state  adminAlways=$($ag.adminAlways)  dangerousDontAsk=$($ag.dangerousDontAsk)  id=$($ag.id)")
    }
    if ($list.Items.Count -eq 0) { [void]$list.Items.Add((L 'No agents yet - use Add agent pairing.' '未有 agent，請用新增 agent 配對。')) }
  }
  Refresh-List
  function Selected-Agent {
    if ($list.SelectedIndex -lt 0) { return $null }
    $agents=@(Read-Json $agentsFile @())
    if ($list.SelectedIndex -ge $agents.Count) { return $null }
    return $agents[$list.SelectedIndex]
  }
  function Update-Agent($mutate) {
    $sel = Selected-Agent; if (-not $sel) { return }
    $agents=@(Read-Json $agentsFile @())
    foreach ($ag in $agents) { if ($ag.id -eq $sel.id) { & $mutate $ag } }
    Write-Json $agentsFile $agents; Refresh-List
  }
  $btns = @(
    @{ t=(L 'Revoke approval' '撤銷批准'); x=20; y=272; a={ Update-Agent { param($ag) $ag.approvalMode='none'; $ag.approvedUntil=$null } } },
    @{ t=(L 'Approve forever' '永遠批准'); x=222; y=272; a={ Update-Agent { param($ag) $ag.approvalMode='forever'; $ag.approvedUntil=$null } } },
    @{ t=(L 'Approve 2 hours' '批准 2 小時'); x=424; y=272; a={ Update-Agent { param($ag) $ag.approvalMode='duration'; $ag.approvedUntil=(Get-Date).AddHours(2).ToUniversalTime().ToString('o') } } },
    @{ t=(L 'Toggle Guide/Control mode' '切換 Guide/Control 模式'); x=20; y=434; a={ Update-Agent { param($ag) $m = if ($ag.mode -eq 'guide') { 'control' } else { 'guide' }; $ag | Add-Member -NotePropertyName mode -NotePropertyValue $m -Force } } },
    @{ t=(L 'Toggle admin-always' '切換管理員永遠允許'); x=20; y=326; a={ Update-Agent { param($ag) $ag.adminAlways = -not [bool]$ag.adminAlways } } },
    @{ t=(L 'Toggle dangerous dont-ask' '切換危險指令不要再問'); x=222; y=326; a={ Update-Agent { param($ag) $ag.dangerousDontAsk = -not [bool]$ag.dangerousDontAsk } } },
    @{ t=(L 'Edit agent name' '編輯 agent 名稱'); x=424; y=326; a={
        $sel=Selected-Agent; if ($sel) {
          Add-Type -AssemblyName Microsoft.VisualBasic
          $new=[Microsoft.VisualBasic.Interaction]::InputBox((L 'Agent name (duplicates auto-numbered):' 'Agent 名稱（重名自動編號）：'),'standby-cua',$sel.name)
          if ($new -and $new.Trim()) {
            $agents=@(Read-Json $agentsFile @()); $base=$new.Trim()
            $taken=@($agents | Where-Object { $_.id -ne $sel.id } | ForEach-Object { [string]$_.name })
            $final=$base; $n=2; while ($final -in $taken) { $final="$base $n"; $n++ }
            foreach ($ag in $agents) { if ($ag.id -eq $sel.id) { $ag.name=$final } }
            Write-Json $agentsFile $agents; Refresh-List } } } },
    @{ t=(L 'Revoke agent (remove)' '撤銷 agent（移除）'); x=424; y=380; a={
        $sel=Selected-Agent; if ($sel) {
          $r=[System.Windows.Forms.MessageBox]::Show((L "Revoke agent '$($sel.name)'? Its token stops working and it must pair again." "撤銷 agent「$($sel.name)」？其 token 即失效，須重新配對。"),'standby-cua','YesNo','Warning','Button2')
          if ($r -ne 'Yes') { return }
          Write-Json $agentsFile @(@(Read-Json $agentsFile @()) | Where-Object { $_.id -ne $sel.id })
          Write-Json $queueFile @(@(Read-Json $queueFile @()) | Where-Object { $_.agentId -ne $sel.id })
          Refresh-List } } }
  )
  foreach ($bd in $btns) {
    $b = New-Object System.Windows.Forms.Button
    $b.Text=$bd.t; $b.Size=New-Object System.Drawing.Size 196,42
    $b.Location=New-Object System.Drawing.Point $bd.x,$bd.y; Style-Button $b $false
    $act=$bd.a; $b.Add_Click($act)
    $f.Controls.Add($b)
  }
  # Queue-jump with 5-second cooldown confirm (Q30)
  $jump = New-Object System.Windows.Forms.Button
  $jump.Text=L 'Queue-jump selected to front (5s cooldown)' '插隊：選取的 agent 到最前（5 秒冷卻）'
  $jump.Size=New-Object System.Drawing.Size 392,42; $jump.Location=New-Object System.Drawing.Point 20,380
  Style-Button $jump $true
  $jump.Add_Click({
    $sel=Selected-Agent; if (-not $sel) { return }
    $jump.Enabled=$false; $script:cd=5; $base=$jump.Text
    $jump.Text = $base + " ($script:cd)"
    $t=New-Object System.Windows.Forms.Timer; $t.Interval=1000
    $t.Add_Tick({
      $script:cd--
      if ($script:cd -gt 0) { $jump.Text = $base + " ($script:cd)"; return }
      $t.Stop()
      $r=[System.Windows.Forms.MessageBox]::Show((L "Move $($sel.name) to front of control queue?" "把 $($sel.name) 移到控制隊列最前？"),'standby-cua','YesNo','Warning','Button2')
      if ($r -eq 'Yes') {
        $q=@(@(Read-Json $queueFile @()) | Where-Object { $_.agentId -ne $sel.id })
        $newQ=@([pscustomobject]@{agentId=$sel.id;since=(Get-Date).ToUniversalTime().ToString('o')}) + $q
        Write-Json $queueFile $newQ; Refresh-List
      }
      $jump.Text=$base; $jump.Enabled=$true
    })
    $t.Start()
  })
  $f.Controls.Add($jump)
  $clipLbl = New-Object System.Windows.Forms.Label
  $clipLbl.Text=L 'Clipboard:' '剪貼簿：'; $clipLbl.AutoSize=$true
  $clipLbl.Location=New-Object System.Drawing.Point 20,442; $clipLbl.ForeColor=C (Pal).text; $clipLbl.BackColor=C (Pal).bg
  $f.Controls.Add($clipLbl)
  $clip = New-Object System.Windows.Forms.ComboBox
  $clip.DropDownStyle='DropDownList'; $clip.Size=New-Object System.Drawing.Size 360,28
  $clip.Location=New-Object System.Drawing.Point 110,438
  [void]$clip.Items.Add((L 'Controlling agent only (default)' '只有控制中 agent（預設）'))
  [void]$clip.Items.Add((L 'All approved agents may read' '所有批准 agent 可讀'))
  [void]$clip.Items.Add((L 'Ask per read' '每次讀取要批准'))
  $settings = Read-Json $settingsFile $null
  $clip.SelectedIndex = switch ([string]$settings.clipboardMode) { 'all-approved' {1} 'ask' {2} default {0} }
  $clip.Add_SelectedIndexChanged({
    $s = Read-Json $settingsFile ([pscustomobject]@{})
    $mode = @('controller','all-approved','ask')[$clip.SelectedIndex]
    $s | Add-Member -NotePropertyName clipboardMode -NotePropertyValue $mode -Force
    Write-Json $settingsFile $s
  })
  $f.Controls.Add($clip)
  $close = New-Object System.Windows.Forms.Button
  $close.Text=L 'Close' '關閉'; $close.Size=New-Object System.Drawing.Size 140,40
  # General: Reduce animations (default off = animations on; OS reduce-motion respected when unset)
  $genLbl = New-Object System.Windows.Forms.Label
  $genLbl.Text=L 'General:' '一般：'; $genLbl.AutoSize=$true
  $genLbl.Location=New-Object System.Drawing.Point 20,486; $genLbl.ForeColor=C (Pal).text; $genLbl.BackColor=C (Pal).bg
  $f.Controls.Add($genLbl)
  $reduce = New-Object System.Windows.Forms.CheckBox
  $reduce.Text=L 'Reduce animations' '減少動畫'; $reduce.AutoSize=$true
  $reduce.Location=New-Object System.Drawing.Point 110,484
  $reduce.ForeColor=C (Pal).text; $reduce.BackColor=C (Pal).bg
  $configFile = Join-Path $PSScriptRoot 'config.json'
  $cfg = Read-Json $configFile $null
  $reduce.Checked = [bool]$cfg.reduceAnimations
  $reduce.Add_CheckedChanged({
    $c = Read-Json $configFile ([pscustomobject]@{})
    if (-not $c) { $c = [pscustomobject]@{} }
    $c | Add-Member -NotePropertyName reduceAnimations -NotePropertyValue $reduce.Checked -Force
    Write-Json $configFile $c
  }.GetNewClosure())
  $f.Controls.Add($reduce)
  $close.Location=New-Object System.Drawing.Point 250,540; Style-Button $close $false
  $close.DialogResult=[System.Windows.Forms.DialogResult]::OK
  $f.Controls.Add($close)
  [void]$f.ShowDialog()
}

# ---------- first-run wizard ----------
function Show-Wizard {
  $f = New-Object System.Windows.Forms.Form
  Set-FormIcon $f; Enable-SmoothForm $f
  $f.Text = L 'standby-cua setup wizard' 'standby-cua 設定精靈'
  $f.ClientSize = New-Object System.Drawing.Size 560, 440
  $f.FormBorderStyle='FixedDialog'; $f.MaximizeBox=$false; $f.StartPosition='CenterScreen'
  $f.BackColor = C (Pal).bg
  $label = New-Object System.Windows.Forms.Label
  $label.Text = L "Welcome. No tokens were needed to install.`n`nStep 1: Add your agent (6-digit pairing code).`nStep 2: Set up a tunnel if the agent is not on this PC (Quick Tunnel default, Named Tunnel stable).`nStep 3: Agent connects locked; you approve name+purpose and duration.`n`nLanguage follows Windows. Settings can change everything later." "歡迎。安裝不用任何 token。`n`n步驟 1：新增 agent（6 位配對碼）。`n步驟 2：agent 不在這台電腦時設定 tunnel（Quick Tunnel 預設，Named Tunnel 穩定）。`n步驟 3：agent 連入時鎖定；你批准名稱＋目的和時長。`n`n語言跟隨 Windows，之後可在設定更改。"
  $label.Size=New-Object System.Drawing.Size 520,220; $label.Location=New-Object System.Drawing.Point 20,20
  $label.Font=New-Object System.Drawing.Font 'Segoe UI',11; $label.ForeColor=C (Pal).text; $label.BackColor=C (Pal).bg
  $f.Controls.Add($label)
  $b1=New-Object System.Windows.Forms.Button; $b1.Text=L '1. Add agent (pairing code)' '1. 新增 agent（配對碼）'
  $b1.Size=New-Object System.Drawing.Size 250,46; $b1.Location=New-Object System.Drawing.Point 20,262; Style-Button $b1 $true
  $b1.Add_Click({ Show-Pairing }); $f.Controls.Add($b1)
  $b2=New-Object System.Windows.Forms.Button; $b2.Text=L '2. Tunnel setup + tutorial' '2. Tunnel 設定＋教學'
  $b2.Size=New-Object System.Drawing.Size 250,46; $b2.Location=New-Object System.Drawing.Point 290,262; Style-Button $b2 $false
  $b2.Add_Click({ Show-TunnelWizard }); $f.Controls.Add($b2)
  $b3=New-Object System.Windows.Forms.Button; $b3.Text=L 'Done - open status' '完成 - 開啟狀態'
  $b3.Size=New-Object System.Drawing.Size 250,46; $b3.Location=New-Object System.Drawing.Point 155,328; Style-Button $b3 $false
  $b3.DialogResult=[System.Windows.Forms.DialogResult]::OK; $f.Controls.Add($b3)
  [void]$f.ShowDialog()
  if (-not (Test-Path $settingsFile)) { Write-Json $settingsFile @{ clipboardMode='controller'; auditDays=30 } }
}

# ---------- main status window ----------
$form = New-Object System.Windows.Forms.Form
Set-FormIcon $form
$form.Text = 'standby-cua'
$form.ClientSize = New-Object System.Drawing.Size 400, 560
$form.FormBorderStyle='FixedSingle'; $form.MaximizeBox=$false; $form.StartPosition='CenterScreen'
$form.Font = New-Object System.Drawing.Font 'Segoe UI', 10
$title = New-Object System.Windows.Forms.Label
$title.Text='standby-cua'; $title.Font=New-Object System.Drawing.Font 'Segoe UI Semibold',14
$title.Location=New-Object System.Drawing.Point 24,18; $title.AutoSize=$true
$form.Controls.Add($title)
$themeBtn = New-Object System.Windows.Forms.Button
$themeBtn.Size=New-Object System.Drawing.Size 70,30; $themeBtn.Location=New-Object System.Drawing.Point 306,16
$form.Controls.Add($themeBtn)
$script:dotColor = [System.Drawing.Color]::Gray
$dot = New-Object System.Windows.Forms.Panel
$dot.Size=New-Object System.Drawing.Size 110,110; $dot.Location=New-Object System.Drawing.Point 145,58
$dot.Add_Paint({ param($s,$e)
  $e.Graphics.SmoothingMode='AntiAlias'
  $ring=New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(36,$script:dotColor))
  $e.Graphics.FillEllipse($ring,0,0,109,109)
  $core=New-Object System.Drawing.SolidBrush $script:dotColor
  $e.Graphics.FillEllipse($core,20,20,70,70); $ring.Dispose(); $core.Dispose() })
$form.Controls.Add($dot)
$status = New-Object System.Windows.Forms.Label
$status.Font=New-Object System.Drawing.Font 'Segoe UI Semibold',20; $status.TextAlign='MiddleCenter'
$status.Size=New-Object System.Drawing.Size 400,38; $status.Location=New-Object System.Drawing.Point 0,178
$form.Controls.Add($status)
$subtitle = New-Object System.Windows.Forms.Label
$subtitle.TextAlign='MiddleCenter'; $subtitle.Size=New-Object System.Drawing.Size 360,44
$subtitle.Location=New-Object System.Drawing.Point 20,220
$form.Controls.Add($subtitle)
$detail = New-Object System.Windows.Forms.Label
$detail.TextAlign='MiddleCenter'; $detail.Size=New-Object System.Drawing.Size 360,44
$detail.Location=New-Object System.Drawing.Point 20,268
$form.Controls.Add($detail)
function New-Btn($text,$x,$y,$w,$primary,$action) {
  $b=New-Object System.Windows.Forms.Button; $b.Text=$text
  $b.Size=New-Object System.Drawing.Size $w,42; $b.Location=New-Object System.Drawing.Point $x,$y
  $b.Tag=$primary; $b.Add_Click($action); $form.Controls.Add($b); return $b
}
$addBtn = New-Btn (L 'Add agent' '新增 agent') 24 312 168 $true { Show-Pairing }
$wizBtn = New-Btn (L 'Setup wizard' '設定精靈') 208 312 168 $false { Show-Wizard }
$tunBtn = New-Btn (L 'Tunnel setup' 'Tunnel 設定') 24 366 168 $false { Show-TunnelWizard }
$setBtn = New-Btn (L 'Settings / queue' '設定／排隊') 208 366 168 $false { Show-Settings }
$logBtn = New-Btn (L 'Audit log' '審計記錄') 24 420 168 $false {
  if (Test-Path $logFile) { Start-Process notepad $logFile }
  else { [void][System.Windows.Forms.MessageBox]::Show((L 'No audit log yet.' '未有審計記錄。'),'standby-cua') } }
$revokeBtn = New-Btn (L 'Revoke all' '撤銷全部') 208 420 168 $false {
  $agents=@(Read-Json $agentsFile @())
  foreach ($ag in $agents) { $ag.approvalMode='none'; $ag.approvedUntil=$null }
  Write-Json $agentsFile $agents; Write-Json $queueFile @(); Update-Status }
$allBtns=@($addBtn,$wizBtn,$tunBtn,$setBtn,$logBtn,$revokeBtn,$themeBtn)
function Apply-Theme {
  $pal=Pal; $form.BackColor=C $pal.bg
  foreach ($lbl in @($title,$status,$detail)) { $lbl.ForeColor=C $pal.text; $lbl.BackColor=C $pal.bg }
  $subtitle.ForeColor=C $pal.sub; $subtitle.BackColor=C $pal.bg
  $dot.BackColor=C $pal.bg
  foreach ($b in $allBtns) { Style-Button $b ([bool]$b.Tag) }
  $themeBtn.Text = if ($script:dark) { 'Light' } else { 'Dark' }
  $dot.Invalidate()
}
$themeBtn.Add_Click({ $script:dark = -not $script:dark; Apply-Theme })
function Update-Status {
  try {
    $h = Invoke-RestMethod "http://127.0.0.1:$Port/health" -TimeoutSec 2
    $agents=@(Read-Json $agentsFile @())
    if ($h.approved) {
      $script:dotColor=[System.Drawing.ColorTranslator]::FromHtml('#22C55E')
      $status.Text=L 'Approved' '已批准'
      $subtitle.Text=L 'An agent can see and control this PC.' 'Agent 可以查看並控制這台電腦。'
    } else {
      $script:dotColor=[System.Drawing.ColorTranslator]::FromHtml('#EF4444')
      $status.Text=L 'Locked standby' '鎖定待命'
      $subtitle.Text=L 'Agents may connect, but see/control nothing until you approve.' 'Agent 可連入，但批准前看不到也控制不了。'
    }
    $tun=Read-Json $tunnelFile $null
    $tunTxt = if ($tun -and $tun.url) { "$($tun.mode): $($tun.url)" } else { L 'no tunnel recorded' '未記錄 tunnel' }
    $detail.Text = "v$($h.version)  agents=$($agents.Count)`n$tunTxt" 
  } catch {
    $script:dotColor=[System.Drawing.Color]::Gray
    $status.Text=L 'Offline' '離線'
    $subtitle.Text=L 'Standby server not reachable. It starts at logon (locked).' '待命伺服器未回應，登入時會自動啟動（鎖定）。'
    $detail.Text="127.0.0.1:$Port"
  }
  $dot.Invalidate()
}
Apply-Theme
$tun0=Read-Json $tunnelFile $null
if (-not $tun0 -or $tun0.mode -ne 'named') {
  $subtitle.Text = L 'Tip: set up a long-term Named Tunnel for a stable URL (Quick Tunnel URL changes on restart).' '建議：設定長期 Named Tunnel 取得穩定 URL（Quick Tunnel URL 重啟會變）。'
}
if ($Wizard -or -not (Test-Path $settingsFile)) { Show-Wizard }
Update-Status
$timer=New-Object System.Windows.Forms.Timer; $timer.Interval=3000
$timer.Add_Tick({ Update-Status }); $timer.Start()
$form.Add_FormClosed({ $timer.Stop() })
[void]$form.ShowDialog()
