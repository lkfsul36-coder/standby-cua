# standby-cua GUI: status card + first-run wizard + pairing + settings.
# No tokens at install: wizard here sets up pairing code + tunnel (Q42/Q43).
# Language follows Windows UI culture EN/ZH (Q41). Modern card UI,
# follows Windows light/dark with toggle. Token contents never displayed.
param([int]$Port = 18766, [switch]$Wizard)
# Single instance: installer + finish page + shortcut may all launch us.
$script:guiMutex = New-Object System.Threading.Mutex($false, 'Local\standby-cua-gui')
if (-not $script:guiMutex.WaitOne(0)) { exit 0 }
trap {
  try { "$(Get-Date -Format o) GUI ERROR: $($_.Exception.Message)`n$($_.ScriptStackTrace)" | Add-Content (Join-Path $PSScriptRoot 'gui-error.log') } catch {}
  # launcher (launch-hidden.vbs) shows the error message box
  exit 1
}
# Own taskbar identity (not PowerShell): explicit AppUserModelID so Windows
# groups this window under standby-cua with the app logo, like WARP.
try {
  Add-Type -Namespace StandbyCua -Name Shell -MemberDefinition '[System.Runtime.InteropServices.DllImport("shell32.dll")] public static extern int SetCurrentProcessExplicitAppUserModelID([System.Runtime.InteropServices.MarshalAs(System.Runtime.InteropServices.UnmanagedType.LPWStr)] string appID);'
  [void][StandbyCua.Shell]::SetCurrentProcessExplicitAppUserModelID('Ethanforyou.standby-cua')
} catch {}
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()
[System.Windows.Forms.Application]::SetCompatibleTextRenderingDefault($false)
$script:AppIcon = $null
try { $icoPath = Join-Path $PSScriptRoot 'assets\logo.ico'; if (Test-Path $icoPath) { $script:AppIcon = New-Object System.Drawing.Icon($icoPath) } } catch {}
$script:LogoImg = $null
try { $pngPath = Join-Path $PSScriptRoot 'assets\logo.png'; if (Test-Path $pngPath) { $script:LogoImg = [System.Drawing.Image]::FromFile($pngPath) } } catch {}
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
# Soft modern palette: never pure black/white surfaces, cards visibly
# raised from the background with a 1px border in both themes.
$palettes = @{
  light = @{ bg='#F4F5F7'; card='#FFFFFF'; cardHover='#FBFCFD'; text='#17181C'; sub='#646B78'
             line='#E2E5EA'; btn='#ECEEF2'; btnHover='#E0E4EA'; btnText='#17181C'
             primary='#F97316'; primaryHi='#FB923C'; primaryText='#FFFFFF'; danger='#DC2626' }
  dark  = @{ bg='#17181D'; card='#22242C'; cardHover='#272A34'; text='#F4F5F7'; sub='#A6ABB8'
             line='#343845'; btn='#2B2E39'; btnHover='#343845'; btnText='#F4F5F7'
             primary='#F97316'; primaryHi='#FB923C'; primaryText='#FFFFFF'; danger='#F87171' }
}
function C($hex) { return [System.Drawing.ColorTranslator]::FromHtml($hex) }
function Pal { if ($script:dark) { return $palettes.dark } else { return $palettes.light } }
function Fnt([float]$size,[bool]$bold) {
  if ($bold) { return New-Object System.Drawing.Font 'Segoe UI Semibold', $size }
  return New-Object System.Drawing.Font 'Segoe UI', $size
}
$script:themeLabels = @()
$script:themeInputs = @()

function Get-RoundedPath([int]$w,[int]$h,[int]$r) {
  $path = New-Object System.Drawing.Drawing2D.GraphicsPath
  $d = [Math]::Min($r * 2, [Math]::Min($w, $h))
  $path.AddArc(0,0,$d,$d,180,90)
  $path.AddArc($w-$d,0,$d,$d,270,90)
  $path.AddArc($w-$d,$h-$d,$d,$d,0,90)
  $path.AddArc(0,$h-$d,$d,$d,90,90)
  $path.CloseFigure()
  return $path
}
function Enable-DoubleBuffer($ctrl) {
  try {
    $prop = $ctrl.GetType().GetProperty('DoubleBuffered',
      [System.Reflection.BindingFlags]'Instance,NonPublic')
    if ($prop) { $prop.SetValue($ctrl, $true, $null) }
  } catch {}
}
function Init-Form($f,[int]$w,[int]$h,[string]$title) {
  Set-FormIcon $f
  $f.Text = $title
  $f.ClientSize = New-Object System.Drawing.Size $w,$h
  $f.FormBorderStyle=[System.Windows.Forms.FormBorderStyle]::FixedSingle; $f.MaximizeBox=$false; $f.MinimizeBox=$true; $f.ShowInTaskbar=$true; $f.WindowState=[System.Windows.Forms.FormWindowState]::Normal
  $f.StartPosition=[System.Windows.Forms.FormStartPosition]::CenterScreen; $f.AutoScaleMode=[System.Windows.Forms.AutoScaleMode]::Dpi
  $f.Font = Fnt 10 $false
  $f.BackColor = C (Pal).bg
  Enable-DoubleBuffer $f
}
function New-Lbl($parent,[string]$text,[int]$x,[int]$y,[int]$w,[int]$h,
                 [float]$size,[bool]$bold,[string]$colorKey,[string]$align,[string]$surface) {
  $lbl = New-Object System.Windows.Forms.Label
  $lbl.Text=$text; $lbl.Location=New-Object System.Drawing.Point $x,$y
  $lbl.Size=New-Object System.Drawing.Size $w,$h
  $lbl.Font=Fnt $size $bold; $lbl.UseCompatibleTextRendering=$false
  $lbl.TextAlign = switch ($align) { 'center' {'MiddleCenter'} 'right' {'MiddleRight'} default {'TopLeft'} }
  $pal=Pal; $lbl.ForeColor=C $pal[$colorKey]; $lbl.BackColor=C $pal[$surface]
  $parent.Controls.Add($lbl)
  $script:themeLabels += @{ ctrl=$lbl; key=$colorKey; surface=$surface }
  return $lbl
}
# Rounded card panel, custom painted: soft shadow, raised fill, 1px border.
function New-Card($parent,[int]$x,[int]$y,[int]$w,[int]$h) {
  $card = New-Object System.Windows.Forms.Panel
  $card.Location=New-Object System.Drawing.Point $x,$y
  $card.Size=New-Object System.Drawing.Size $w,$h
  $card.BackColor=C (Pal).bg
  $card.Tag=@{ hover=$false; clickable=$false }
  Enable-DoubleBuffer $card
  $card.Add_Paint({ param($s,$e)
    $pal=Pal; $g=$e.Graphics
    $g.SmoothingMode=[System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $shadow=Get-RoundedPath ($s.Width-2) ($s.Height-2) 16
    $g.TranslateTransform(1,2)
    $sb=New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(28,0,0,0))
    $g.FillPath($sb,$shadow); $sb.Dispose(); $g.ResetTransform(); $shadow.Dispose()
    $path=Get-RoundedPath ($s.Width-2) ($s.Height-2) 16
    $fillHex = if ($s.Tag.hover -and $s.Tag.clickable) { $pal.cardHover } else { $pal.card }
    $fb=New-Object System.Drawing.SolidBrush (C $fillHex)
    $g.TranslateTransform(1,0); $g.FillPath($fb,$path); $fb.Dispose()
    $borderHex = if ($s.Tag.hover -and $s.Tag.clickable) { $pal.primary } else { $pal.line }
    $pen=New-Object System.Drawing.Pen (C $borderHex),1
    $g.DrawPath($pen,$path); $pen.Dispose(); $path.Dispose(); $g.ResetTransform()
  })
  $parent.Controls.Add($card)
  return $card
}
function Add-Logo($parent,[int]$x,[int]$y,[int]$size,[string]$surface) {
  if ($script:LogoImg) {
    $pic = New-Object System.Windows.Forms.PictureBox
    $pic.Image=$script:LogoImg; $pic.SizeMode='Zoom'
    $pic.Location=New-Object System.Drawing.Point $x,$y
    $pic.Size=New-Object System.Drawing.Size $size,$size
    $pic.BackColor=C (Pal)[$surface]
    $parent.Controls.Add($pic)
    $script:themeLabels += @{ ctrl=$pic; key='text'; surface=$surface }
    return $pic
  }
  $dot = New-Object System.Windows.Forms.Panel
  $dot.Location=New-Object System.Drawing.Point $x,$y
  $dot.Size=New-Object System.Drawing.Size $size,$size
  $dot.BackColor=C (Pal)[$surface]
  $dot.Add_Paint({ param($s,$e)
    $g=$e.Graphics; $g.SmoothingMode=[System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $b=New-Object System.Drawing.SolidBrush (C (Pal).primary)
    $g.FillEllipse($b,2,2,($s.Width-4),($s.Height-4)); $b.Dispose()
    $pen=New-Object System.Drawing.Pen ([System.Drawing.Color]::White),3
    $g.DrawArc($pen,9,10,($s.Width-18),($s.Height-18),-60,300)
    $g.DrawLine($pen,[int]($s.Width/2),7,[int]($s.Width/2),[int]($s.Height/2))
    $pen.Dispose()
  })
  $parent.Controls.Add($dot)
  return $dot
}
# Status pill: tinted rounded chip with dot + text, painted in one pass.
function New-Pill($parent,[int]$x,[int]$y,[string]$text,[string]$colorHex) {
  $pill = New-Object System.Windows.Forms.Panel
  $pill.Location=New-Object System.Drawing.Point $x,$y
  $pill.Height=28; $pill.BackColor=C (Pal).bg
  $pill.Tag=@{ text=$text; color=$colorHex }
  Enable-DoubleBuffer $pill
  $pill.Add_Paint({ param($s,$e)
    $g=$e.Graphics; $g.SmoothingMode=[System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $g.TextRenderingHint=[System.Drawing.Text.TextRenderingHint]::ClearTypeGridFit
    $accent=C $s.Tag.color
    $path=Get-RoundedPath ($s.Width-1) ($s.Height-1) 14
    $fb=New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(34,$accent))
    $g.FillPath($fb,$path); $fb.Dispose()
    $pen=New-Object System.Drawing.Pen ([System.Drawing.Color]::FromArgb(110,$accent)),1
    $g.DrawPath($pen,$path); $pen.Dispose(); $path.Dispose()
    $db=New-Object System.Drawing.SolidBrush $accent
    $g.FillEllipse($db,11,10,8,8); $db.Dispose()
    $font=Fnt 9 $true
    $tb=New-Object System.Drawing.SolidBrush (C (Pal).text)
    $g.DrawString($s.Tag.text,$font,$tb,25,6)
    $tb.Dispose(); $font.Dispose()
  })
  $parent.Controls.Add($pill)
  Set-Pill $pill $text $colorHex
  return $pill
}
function Set-Pill($pill,[string]$text,[string]$colorHex) {
  $pill.Tag.text=$text; $pill.Tag.color=$colorHex
  $font=Fnt 9 $true
  $tw=[System.Windows.Forms.TextRenderer]::MeasureText($text,$font).Width
  $font.Dispose()
  $pill.Width=$tw+42
  $pill.Invalidate()
}
# Header: logo + big title + subtitle, optional status pill top-right.
function Add-Header($f,[string]$title,[string]$sub,[string]$pillText,[string]$pillColor) {
  [void](Add-Logo $f 28 24 48 'bg')
  [void](New-Lbl $f $title 90 22 ($f.ClientSize.Width-118) 34 19 $true 'text' 'left' 'bg')
  [void](New-Lbl $f $sub 90 56 ($f.ClientSize.Width-118) 22 10 $false 'sub' 'left' 'bg')
  if ($pillText) {
    $pill=New-Pill $f 0 28 $pillText $pillColor
    $pill.Left=$f.ClientSize.Width-28-$pill.Width
    return $pill
  }
  return $null
}
# Buttons are custom painted (rounded fill + border + centred text) so the
# rounding is visible immediately, not only after a resize event.
function Style-Button($b,[bool]$primary) {
  if ($b.Tag -is [hashtable] -and $b.Tag.styled) {
    $b.Tag.primary=$primary; $b.Invalidate(); return
  }
  $surface = if ($b.Tag -is [string] -and $b.Tag) { $b.Tag } else { 'bg' }
  $b.Tag=@{ styled=$true; primary=$primary; hover=$false; down=$false; surface=$surface }
  $b.FlatStyle='Flat'; $b.FlatAppearance.BorderSize=0
  $b.Cursor='Hand'; $b.Font=Fnt 10.5 $true
  $b.UseCompatibleTextRendering=$false
  $b.BackColor=C (Pal)[$surface]
  Enable-DoubleBuffer $b
  $b.Add_MouseEnter({ $b.Tag.hover=$true; $b.Invalidate() }.GetNewClosure())
  $b.Add_MouseLeave({ $b.Tag.hover=$false; $b.Tag.down=$false; $b.Invalidate() }.GetNewClosure())
  $b.Add_MouseDown({ $b.Tag.down=$true; $b.Invalidate() }.GetNewClosure())
  $b.Add_MouseUp({ $b.Tag.down=$false; $b.Invalidate() }.GetNewClosure())
  $b.Add_Paint({ param($s,$e)
    $pal=Pal; $g=$e.Graphics
    $g.SmoothingMode=[System.Drawing.Drawing2D.SmoothingMode]::AntiAlias; $g.TextRenderingHint=[System.Drawing.Text.TextRenderingHint]::ClearTypeGridFit
    $sb=New-Object System.Drawing.SolidBrush (C $pal[$s.Tag.surface])
    $g.FillRectangle($sb,0,0,$s.Width,$s.Height); $sb.Dispose()
    $inset = if ($s.Tag.down) { 2 } else { 1 }
    $w=$s.Width-($inset*2); $h=$s.Height-($inset*2)
    $path=Get-RoundedPath $w $h 12
    $g.TranslateTransform($inset,$inset)
    if ($s.Tag.primary) {
      $top = if ($s.Tag.hover) { $pal.primaryHi } else { $pal.primary }
      $rect=New-Object System.Drawing.Rectangle 0,0,$w,$h
      $brush=[System.Drawing.Drawing2D.LinearGradientBrush]::new([System.Drawing.Point]::new(0,0),[System.Drawing.Point]::new(0,[Math]::Max(1,$h)),(C $top),(C $pal.primary))
      $g.FillPath($brush,$path); $brush.Dispose()
      $pen=New-Object System.Drawing.Pen (C '#EA580C'),1
      $g.DrawPath($pen,$path); $pen.Dispose()
      $fg=C $pal.primaryText
    } else {
      $fillHex = if ($s.Tag.hover) { $pal.btnHover } else { $pal.btn }
      $fb=New-Object System.Drawing.SolidBrush (C $fillHex)
      $g.FillPath($fb,$path); $fb.Dispose()
      $pen=New-Object System.Drawing.Pen (C $pal.line),1
      $g.DrawPath($pen,$path); $pen.Dispose()
      $fg=C $pal.btnText
    }
    if (-not $s.Enabled) { $fg=[System.Drawing.Color]::FromArgb(120,$fg) }
    $path.Dispose(); $g.ResetTransform()
    $fmt=New-Object System.Drawing.StringFormat
    $fmt.Alignment='Center'; $fmt.LineAlignment='Center'
    $tb=New-Object System.Drawing.SolidBrush $fg
    $rectF=New-Object System.Drawing.RectangleF 4,0,($s.Width-8),$s.Height
    $g.DrawString($s.Text,$s.Font,$tb,$rectF,$fmt)
    $tb.Dispose(); $fmt.Dispose()
  }.GetNewClosure())
  $b.Invalidate()
}
function New-Btn($parent,[string]$text,[int]$x,[int]$y,[int]$w,[int]$h,
                 [bool]$primary,$action,[string]$surface) {
  if (-not $surface) { $surface='bg' }
  $b=New-Object System.Windows.Forms.Button
  $b.Text=$text; $b.Location=New-Object System.Drawing.Point $x,$y
  $b.Size=New-Object System.Drawing.Size $w,$h; $b.Tag=$surface
  if ($action) { $b.Add_Click($action) }
  $parent.Controls.Add($b)
  Style-Button $b $primary
  return $b
}
function Style-Input($ctrl) {
  $pal=Pal
  $ctrl.BackColor=C $pal.card; $ctrl.ForeColor=C $pal.text
  $ctrl.Font=Fnt 10 $false
  if ($ctrl -is [System.Windows.Forms.TextBox] -or $ctrl -is [System.Windows.Forms.ListBox]) {
    $ctrl.BorderStyle='FixedSingle'
  }
  $script:themeInputs += $ctrl
}
function Refresh-Theme($root) {
  $pal=Pal
  foreach ($entry in $script:themeLabels) {
    try {
      $entry.ctrl.ForeColor=C $pal[$entry.key]
      $entry.ctrl.BackColor=C $pal[$entry.surface]
    } catch {}
  }
  foreach ($inp in $script:themeInputs) {
    try { $inp.BackColor=C $pal.card; $inp.ForeColor=C $pal.text } catch {}
  }
  if ($root) { $root.BackColor=C $pal.bg; $root.Invalidate($true) }
}


# ---------- tunnel choice (marked down on first start) ----------
function Get-TunnelUrl {
  try { $tj=Get-Content $tunnelFile -Raw | ConvertFrom-Json; if ($tj.url) { return $tj.url } } catch {}
  return $null
}
function Set-TunnelChoice($choice) {
  $configFile = Join-Path $PSScriptRoot 'config.json'
  $cfg = Read-Json $configFile ([pscustomobject]@{}); if (-not $cfg) { $cfg=[pscustomobject]@{} }
  $cfg | Add-Member -NotePropertyName tunnelChoice -NotePropertyValue $choice -Force
  $cfg | Add-Member -NotePropertyName firstRunDone -NotePropertyValue $true -Force
  Write-Json $configFile $cfg
}
function Get-TunnelChoice {
  $cfg = Read-Json (Join-Path $PSScriptRoot 'config.json') $null
  if ($cfg -and $cfg.tunnelChoice) { return $cfg.tunnelChoice }
  return $null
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
  Init-Form $f 520 496 (L 'Add agent - pairing code' '新增 agent - 配對碼')
  $f.TopMost=$true
  [void](Add-Header $f (L 'Add your agent' '新增你的 agent') `
    (L 'Copy the prompt and paste it to your agent within 10 minutes.' '10 分鐘內複製提示並貼給你的 agent。') `
    (L 'Locked' '已鎖定') '#EF4444')
  $card=New-Card $f 28 100 464 128
  $spaced = ($code.ToCharArray() -join ' ')
  [void](New-Lbl $card $spaced 16 18 432 64 40 $true 'text' 'center' 'card')
  [void](New-Lbl $card (L 'One-time use - invalid after 5 wrong attempts' '一次性 - 錯 5 次失效') `
    16 88 432 24 10 $false 'sub' 'center' 'card')
  [void](New-Lbl $f (L "Your agent sends POST /pair with this code and its name to this PC's standby-cua URL, stores the returned token, and sends it as X-CUA-Token. It stays locked until you approve on this PC." "Agent 把配對碼和名稱以 POST /pair 送到這台電腦的 standby-cua URL，保存回傳的 token，之後以 X-CUA-Token 發送。在你於這台電腦批准前，它一直保持鎖定。") `
    28 248 464 84 10.5 $false 'sub' 'left' 'bg')
  $script:pairCode=$code
  $copy=New-Btn $f (L 'Copy code' '複製配對碼') 268 342 224 50 $false {
    [System.Windows.Forms.Clipboard]::SetText($script:pairCode)
    $this.Text = L 'Copied!' '已複製!'
    $tm=New-Object System.Windows.Forms.Timer; $tm.Interval=1800
    $btn=$this
    $tm.Add_Tick({ $btn.Text = L 'Copy code' '複製配對碼'; $tm.Stop(); $tm.Dispose() }.GetNewClosure())
    $tm.Start()
  } 'bg'
  $promptBtn=New-Btn $f (L 'Copy prompt' '複製提示') 28 342 224 50 $true {
    $url=Get-TunnelUrl
    if (-not $url) {
      $choice=Get-TunnelChoice
      if ($choice -eq 'quick') {
        $this.Text = L 'Starting tunnel...' '啟動 tunnel 中...'
        Start-Process wscript.exe -ArgumentList ('"'+(Join-Path $PSScriptRoot 'launch-hidden.vbs')+'"'),'tunnel-quick' -WindowStyle Hidden
        for ($i=0; $i -lt 40 -and -not $url; $i++) { Start-Sleep -Milliseconds 500; [System.Windows.Forms.Application]::DoEvents(); $url=Get-TunnelUrl }
      }
      if (-not $url) {
        $this.Text = L 'Copy prompt' '複製提示'
        [void][System.Windows.Forms.MessageBox]::Show((L 'No tunnel URL yet - prompt NOT copied (it would contain a placeholder). Choose Try (Quick Tunnel) or Long-term (Named Tunnel) and start it first.' '未有 tunnel URL - 提示未複製（否則會有 placeholder）。請先選擇試用（Quick Tunnel）或長期（Named Tunnel）並啟動。'),'standby-cua')
        Show-TunnelWizard
        return
      }
    }
    $prompt = "Connect to my standby-cua computer-use MCP server.`n1. Pair (10 min, one-time): POST $url/pair with JSON {`"code`":`"$($script:pairCode)`",`"agent_name`":`"<your name>`"} - save the returned token, never share it.`n2. Add MCP server (Streamable HTTP): URL $url/mcp with header X-CUA-Token: <token from step 1>.`n3. Call session_status, then session_request with your purpose. I must approve on my PC (Guide = you point, I click; Control = you operate). You start locked.`n`nHow to control (read this) — work like a browser agent, not blind coordinates:`n- Observe first: call session_status, then session_request (owner approves Guide = you point, they click; Control = you operate). You start locked. Then screenshot BEFORE any action and screen_info/window_list to know the layout. Never click from memory of a previous screen.`n- Target elements, not pixels: prefer uia_tree to read the foreground window's element tree (name/type/bounds, like a DOM/accessibility tree) and uia_invoke by element name; use window_list/window_focus by title; wait_for_window/wait_for_text instead of fixed sleeps. Fall back to click coordinates only when no element matches, using the centre of the element bounds from uia_tree or the latest screenshot.`n- Act one step at a time: click/type_text/key_press/hotkey/scroll/drag, then VERIFY with a fresh screenshot (or return_screenshot=true) after every action before the next step. If the screen did not change as expected, re-observe (screenshot + uia_tree) and re-target; do not repeat the same blind click.`n- Typing: click/focus the field first, screenshot to confirm focus, type_text, then verify the text landed before pressing Enter.`n- Tools (40): session_status/session_request/session_revoke, screenshot/window_screenshot/screen_info/cursor_pos, mouse_move/click/drag/scroll/type_text/key_press/hotkey/wait, window_list/window_focus, uia_tree/uia_invoke, guide_show/guide_next/guide_close/guide_status, clipboard_get/clipboard_set, batch_actions, wait_for_text/wait_for_window, open_app, shell_run, file_list/file_read/file_write/file_delete, process_list/process_kill, admin_request/admin_approve_chat/admin_run. Call tools/list for exact schemas.`n- Guide vs Control: Guide = guide_show highlights the target with an orange box + step card, the owner clicks, you advance with guide_next and poll guide_status. Control = you operate directly. Ask for the mode you need; the owner can switch/lock any time.`n- Approval: nothing runs until the owner approves on the PC (your name + purpose shown, default No; default 2h). Admin actions need separate one-time approval per exact target; dangerous shell commands need extra approval. Orange frame/cursor shows where you act and disappears when locked.`n- Audit/revoke: every action is logged (text only, 30 days) under your agent name. Owner can lock/revoke instantly; call session_revoke when finished. If a call returns LOCKED, stop and ask the owner to approve again."
    [System.Windows.Forms.Clipboard]::SetText($prompt)
    $this.Text = L 'Copied!' '已複製!'
    $tm=New-Object System.Windows.Forms.Timer; $tm.Interval=1800
    $btn=$this
    $tm.Add_Tick({ $btn.Text = L 'Copy prompt' '複製提示'; $tm.Stop(); $tm.Dispose() }.GetNewClosure())
    $tm.Start()
  } 'bg'
  $close=New-Btn $f (L 'Close' '關閉') 28 402 464 44 $false $null 'bg'
  $close.DialogResult=[System.Windows.Forms.DialogResult]::OK
  $f.AcceptButton=$promptBtn; $f.CancelButton=$close
  [void]$f.ShowDialog()
}

# ---------- tunnel tutorial / setup ----------
function Show-TunnelWizard {
  $f = New-Object System.Windows.Forms.Form
  Init-Form $f 680 720 (L 'Tunnel setup' 'Tunnel 設定')
  [void](Add-Header $f (L 'Tunnel setup' 'Tunnel 設定') `
    (L 'Let an agent on another network reach this PC - no public IP needed.' '讓其他網絡的 agent 連到這台電腦，不用公網 IP。') $null $null)
  $card=New-Card $f 28 96 624 330
  $box = New-Object System.Windows.Forms.TextBox
  $box.Multiline=$true; $box.ReadOnly=$true; $box.ScrollBars=[System.Windows.Forms.ScrollBars]::Vertical; $box.WordWrap=$true
  $box.Location=New-Object System.Drawing.Point 16,14
  $box.Size=New-Object System.Drawing.Size 592,302
  $box.BorderStyle='None'; $box.BackColor=C (Pal).card; $box.ForeColor=C (Pal).text
  $box.Font=Fnt 10 $false
  $script:themeInputs += $box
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
  $card.Controls.Add($box)
  [void](New-Lbl $f (L 'Named tunnel token (stored only on this PC):' 'Named Tunnel token（只存在這台電腦）：') `
    28 444 624 24 10.5 $true 'text' 'left' 'bg')
  $tok = New-Object System.Windows.Forms.TextBox
  $tok.UseSystemPasswordChar=$true
  $tok.Size=New-Object System.Drawing.Size 624,34
  $tok.Location=New-Object System.Drawing.Point 28,472
  Style-Input $tok
  $f.Controls.Add($tok)
  [void](New-Btn $f (L 'Start Quick Tunnel' '啟動 Quick Tunnel') 28 524 200 50 $true {
    Set-TunnelChoice 'quick'
    Start-Process wscript.exe -ArgumentList ('"'+(Join-Path $PSScriptRoot 'launch-hidden.vbs')+'"'),'tunnel-quick' -WindowStyle Hidden
  } 'bg')
  [void](New-Btn $f (L 'Save + start named tunnel' '保存並啟動 Named Tunnel') 240 524 224 50 $false {
    if (-not $tok.Text.Trim()) { [void][System.Windows.Forms.MessageBox]::Show((L 'Paste the tunnel token first (step 3).' '請先貼上 tunnel token（步驟 3）。'),'standby-cua'); return }
    Set-TunnelChoice 'named'
    Set-Content $tokenFile $tok.Text.Trim() -Encoding ascii
    Start-Process wscript.exe -ArgumentList ('"'+(Join-Path $PSScriptRoot 'launch-hidden.vbs')+'"'),'tunnel-install' -WindowStyle Hidden
  } 'bg')
  [void](New-Btn $f (L 'Cloudflare dashboard' 'Cloudflare 控制台') 476 524 176 50 $false {
    Start-Process 'https://dash.cloudflare.com/'
  } 'bg')
  # General: Reduce animations (default off = animations on)
  $reduce = New-Object System.Windows.Forms.CheckBox
  $reduce.Text=L 'Reduce animations' '減少動畫'; $reduce.AutoSize=$true
  $reduce.Location=New-Object System.Drawing.Point 28,596
  $reduce.Font=Fnt 10 $false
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
  $script:themeLabels += @{ ctrl=$reduce; key='text'; surface='bg' }
  $close=New-Btn $f (L 'Close' '關閉') 512 640 140 48 $false $null 'bg'
  $close.DialogResult=[System.Windows.Forms.DialogResult]::OK
  $f.CancelButton=$close
  [void]$f.ShowDialog()
}

# ---------- settings / agents / queue ----------
function Show-Settings {
  $f = New-Object System.Windows.Forms.Form
  Init-Form $f 680 780 (L 'Settings - agents, queue, clipboard' '設定 - agents、排隊、剪貼簿')
  [void](Add-Header $f (L 'Settings' '設定') `
    (L 'Agents, control queue and clipboard permissions.' 'Agents、控制隊列和剪貼簿權限。') $null $null)
  $card=New-Card $f 28 96 624 216
  $list = New-Object System.Windows.Forms.ListBox
  $list.Location=New-Object System.Drawing.Point 14,12
  $list.Size=New-Object System.Drawing.Size 596,192
  $list.BorderStyle='None'; $list.BackColor=C (Pal).card; $list.ForeColor=C (Pal).text
  $list.Font=Fnt 10 $false; $list.ItemHeight=24
  $script:themeInputs += $list
  $card.Controls.Add($list)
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
    @{ t=(L 'Revoke approval' '撤銷批准'); x=28; y=332; a={ Update-Agent { param($ag) $ag.approvalMode='none'; $ag.approvedUntil=$null } } },
    @{ t=(L 'Approve forever' '永遠批准'); x=240; y=332; a={ Update-Agent { param($ag) $ag.approvalMode='forever'; $ag.approvedUntil=$null } } },
    @{ t=(L 'Approve 2 hours' '批准 2 小時'); x=452; y=332; a={ Update-Agent { param($ag) $ag.approvalMode='duration'; $ag.approvedUntil=(Get-Date).AddHours(2).ToUniversalTime().ToString('o') } } },
    @{ t=(L 'Toggle admin-always' '切換管理員永遠允許'); x=28; y=394; a={ Update-Agent { param($ag) $ag.adminAlways = -not [bool]$ag.adminAlways } } },
    @{ t=(L 'Toggle dangerous dont-ask' '切換危險指令不要再問'); x=240; y=394; a={ Update-Agent { param($ag) $ag.dangerousDontAsk = -not [bool]$ag.dangerousDontAsk } } },
    @{ t=(L 'Edit agent name' '編輯 agent 名稱'); x=452; y=394; a={
        $sel=Selected-Agent; if ($sel) {
          Add-Type -AssemblyName Microsoft.VisualBasic
          $new=[Microsoft.VisualBasic.Interaction]::InputBox((L 'Agent name (duplicates auto-numbered):' 'Agent 名稱（重名自動編號）：'),'standby-cua',$sel.name)
          if ($new -and $new.Trim()) {
            $agents=@(Read-Json $agentsFile @()); $base=$new.Trim()
            $taken=@($agents | Where-Object { $_.id -ne $sel.id } | ForEach-Object { [string]$_.name })
            $final=$base; $n=2; while ($final -in $taken) { $final="$base $n"; $n++ }
            foreach ($ag in $agents) { if ($ag.id -eq $sel.id) { $ag.name=$final } }
            Write-Json $agentsFile $agents; Refresh-List } } } },
    @{ t=(L 'Toggle Guide/Control' '切換 Guide/Control'); x=28; y=518; a={ Update-Agent { param($ag) $m = if ($ag.mode -eq 'guide') { 'control' } else { 'guide' }; $ag | Add-Member -NotePropertyName mode -NotePropertyValue $m -Force } } },
    @{ t=(L 'Revoke agent (remove)' '撤銷 agent（移除）'); x=452; y=456; a={
        $sel=Selected-Agent; if ($sel) {
          $r=[System.Windows.Forms.MessageBox]::Show((L "Revoke agent '$($sel.name)'? Its token stops working and it must pair again." "撤銷 agent「$($sel.name)」？其 token 即失效，須重新配對。"),'standby-cua','YesNo','Warning','Button2')
          if ($r -ne 'Yes') { return }
          Write-Json $agentsFile @(@(Read-Json $agentsFile @()) | Where-Object { $_.id -ne $sel.id })
          Write-Json $queueFile @(@(Read-Json $queueFile @()) | Where-Object { $_.agentId -ne $sel.id })
          Refresh-List } } }
  )
  foreach ($bd in $btns) {
    [void](New-Btn $f $bd.t $bd.x $bd.y 200 50 $false $bd.a 'bg')
  }
  # Queue-jump with 5-second cooldown confirm (Q30)
  $jump = New-Btn $f (L 'Queue-jump to front (5s cooldown)' '插隊到最前（5 秒冷卻）') 28 456 412 50 $true $null 'bg'
  $jump.Add_Click({
    $sel=Selected-Agent; if (-not $sel) { return }
    $jump.Enabled=$false; $script:cd=5; $base=$jump.Text
    $jump.Text = $base + " ($script:cd)"; $jump.Invalidate()
    $t=New-Object System.Windows.Forms.Timer; $t.Interval=1000
    $t.Add_Tick({
      $script:cd--
      if ($script:cd -gt 0) { $jump.Text = $base + " ($script:cd)"; $jump.Invalidate(); return }
      $t.Stop()
      $r=[System.Windows.Forms.MessageBox]::Show((L "Move $($sel.name) to front of control queue?" "把 $($sel.name) 移到控制隊列最前？"),'standby-cua','YesNo','Warning','Button2')
      if ($r -eq 'Yes') {
        $q=@(@(Read-Json $queueFile @()) | Where-Object { $_.agentId -ne $sel.id })
        $newQ=@([pscustomobject]@{agentId=$sel.id;since=(Get-Date).ToUniversalTime().ToString('o')}) + $q
        Write-Json $queueFile $newQ; Refresh-List
      }
      $jump.Text=$base; $jump.Enabled=$true; $jump.Invalidate()
    })
    $t.Start()
  })
  [void](New-Lbl $f (L 'Clipboard:' '剪貼簿：') 240 530 90 28 10.5 $true 'text' 'left' 'bg')
  $clip = New-Object System.Windows.Forms.ComboBox
  $clip.DropDownStyle='DropDownList'; $clip.FlatStyle='Flat'
  $clip.Size=New-Object System.Drawing.Size 322,32
  $clip.Location=New-Object System.Drawing.Point 330,526
  Style-Input $clip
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
  $reduce = New-Object System.Windows.Forms.CheckBox
  $reduce.Text=L 'Reduce animations' '減少動畫'; $reduce.AutoSize=$true
  $reduce.Location=New-Object System.Drawing.Point 28,596
  $reduce.Font=Fnt 10 $false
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
  $script:themeLabels += @{ ctrl=$reduce; key='text'; surface='bg' }
  $close=New-Btn $f (L 'Close' '關閉') 512 700 140 48 $false $null 'bg'
  $close.DialogResult=[System.Windows.Forms.DialogResult]::OK
  $f.CancelButton=$close
  [void]$f.ShowDialog()
}

# ---------- first-run wizard ----------
function New-StepCard($parent,[int]$y,[int]$num,[string]$title,[string]$desc,$action) {
  $card=New-Card $parent 28 $y 544 92
  $card.Tag.clickable=$true
  $card.Cursor='Hand'
  $badge = New-Object System.Windows.Forms.Panel
  $badge.Location=New-Object System.Drawing.Point 20,22
  $badge.Size=New-Object System.Drawing.Size 48,48
  $badge.BackColor=C (Pal).card
  $badge.Tag=$num
  $badge.Add_Paint({ param($s,$e)
    $g=$e.Graphics; $g.SmoothingMode=[System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $g.TextRenderingHint=[System.Drawing.Text.TextRenderingHint]::ClearTypeGridFit
    $rect=New-Object System.Drawing.Rectangle 1,1,($s.Width-2),($s.Height-2)
    $brush=[System.Drawing.Drawing2D.LinearGradientBrush]::new([System.Drawing.Point]::new($rect.X,$rect.Y),[System.Drawing.Point]::new($rect.X,$rect.Y+[Math]::Max(1,$rect.Height)),(C (Pal).primaryHi),(C (Pal).primary))
    $g.FillEllipse($brush,$rect); $brush.Dispose()
    $font=Fnt 17 $true
    $tb=New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::White)
    $fmt=New-Object System.Drawing.StringFormat
    $fmt.Alignment='Center'; $fmt.LineAlignment='Center'
    $g.DrawString([string]$s.Tag,$font,$tb,(New-Object System.Drawing.RectangleF 0,0,$s.Width,$s.Height),$fmt)
    $tb.Dispose(); $font.Dispose(); $fmt.Dispose()
  })
  $card.Controls.Add($badge)
  $script:themeLabels += @{ ctrl=$badge; key='text'; surface='card' }
  $t=New-Lbl $card $title 88 18 400 28 13 $true 'text' 'left' 'card'
  $d=New-Lbl $card $desc 88 48 400 36 10 $false 'sub' 'left' 'card'
  $chev=New-Lbl $card ([char]0x203A) 496 24 32 44 22 $false 'sub' 'center' 'card'
  foreach ($ctrl in @($card,$badge,$t,$d,$chev)) {
    $ctrl.Cursor='Hand'
    $ctrl.Add_MouseEnter({ $card.Tag.hover=$true; $card.Invalidate() }.GetNewClosure())
    $ctrl.Add_MouseLeave({ $card.Tag.hover=$false; $card.Invalidate() }.GetNewClosure())
    if ($action) { $ctrl.Add_Click($action) }
  }
  return $card
}
function Show-Wizard {
  $f = New-Object System.Windows.Forms.Form
  Init-Form $f 600 572 (L 'standby-cua setup' 'standby-cua 設定')
  [void](Add-Header $f (L 'Welcome' '歡迎使用') `
    (L 'standby-cua setup - no tokens needed. Three quick steps:' 'standby-cua 設定 - 安裝不用 token。只需三步：') `
    (L 'Locked by default' '預設鎖定') '#EF4444')
  [void](New-StepCard $f 104 1 (L 'Choose: Try or Long-term tunnel' '選擇：試用或長期 tunnel') `
    (L 'Try = Quick Tunnel, no account, temporary URL. Long-term = Named Tunnel, stable URL on your domain. We mark it down.' '試用 = Quick Tunnel，免帳號，臨時 URL。長期 = Named Tunnel，你域名上的穩定 URL。我們會記錄選擇。') `
    { Show-TunnelWizard })
  [void](New-StepCard $f 212 2 (L 'Add your agent' '新增你的 agent') `
    (L 'Copy prompt auto-starts your chosen tunnel, then paste it to your agent.' 'Copy prompt 會自動啟動你選的 tunnel，再貼給 agent。') `
    { Show-Pairing })
  [void](New-StepCard $f 320 3 (L 'Approve when it connects' '連入時批准') `
    (L 'The agent connects locked. You approve its name, purpose and duration on this PC.' 'Agent 連入時保持鎖定，你在這台電腦批准其名稱、目的和時長。') `
    { [void][System.Windows.Forms.MessageBox]::Show((L "Nothing runs until you press Accept in the approval popup. Guide mode lets the AI point while you click; Control mode lets it drive. You can lock again at any time." "在批准彈窗按 Accept 前，什麼都不會執行。Guide 模式由 AI 指引、你來點擊；Control 模式由它操作。你隨時可以重新鎖定。"),'standby-cua') })
  [void](New-Lbl $f (L 'Language follows Windows. Everything can be changed later in Settings.' '語言跟隨 Windows，之後可在設定更改一切。') `
    28 436 544 24 10 $false 'sub' 'center' 'bg')
  $done=New-Btn $f (L 'Done - open status' '完成 - 開啟狀態') 28 480 544 54 $true $null 'bg'
  $done.DialogResult=[System.Windows.Forms.DialogResult]::OK
  $f.AcceptButton=$done
  [void]$f.ShowDialog()
  if (-not (Test-Path $settingsFile)) { Write-Json $settingsFile @{ clipboardMode='controller'; auditDays=30 } }
}

# ---------- main status window ----------
$form = New-Object System.Windows.Forms.Form
Init-Form $form 460 668 'standby-cua'
$themeBtn = New-Btn $form '' 362 26 70 36 $false $null 'bg'
[void](Add-Logo $form 28 22 48 'bg')
[void](New-Lbl $form 'standby-cua' 90 20 260 34 19 $true 'text' 'left' 'bg')
[void](New-Lbl $form (L 'Approval-gated computer use' '需批准的電腦操作') 90 54 260 22 10 $false 'sub' 'left' 'bg')

$statusCard=New-Card $form 28 96 404 196
$script:dotColor = [System.Drawing.Color]::Gray
$dot = New-Object System.Windows.Forms.Panel
$dot.Size=New-Object System.Drawing.Size 84,84
$dot.Location=New-Object System.Drawing.Point 160,18
$dot.BackColor=C (Pal).card
Enable-DoubleBuffer $dot
$dot.Add_Paint({ param($s,$e)
  $g=$e.Graphics; $g.SmoothingMode=[System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
  $ring=New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(36,$script:dotColor))
  $g.FillEllipse($ring,0,0,83,83); $ring.Dispose()
  $core=New-Object System.Drawing.SolidBrush $script:dotColor
  $g.FillEllipse($core,17,17,50,50); $core.Dispose()
  # power glyph
  $pen=New-Object System.Drawing.Pen ([System.Drawing.Color]::White),4
  $pen.StartCap='Round'; $pen.EndCap='Round'
  $g.DrawArc($pen,29,31,26,26,-55,290)
  $g.DrawLine($pen,42,27,42,42)
  $pen.Dispose()
})
$statusCard.Controls.Add($dot)
$script:themeLabels += @{ ctrl=$dot; key='text'; surface='card' }
$status = New-Lbl $statusCard '' 16 106 372 36 20 $true 'text' 'center' 'card'
$subtitle = New-Lbl $statusCard '' 28 144 348 40 10 $false 'sub' 'center' 'card'
$statusPill = New-Pill $form 0 306 (L 'Locked' '已鎖定') '#EF4444'
$statusPill.Left = [int](($form.ClientSize.Width - $statusPill.Width) / 2)
$detail = New-Lbl $form '' 28 344 404 44 10 $false 'sub' 'center' 'bg'

$addBtn = New-Btn $form (L 'Add agent' '新增 agent') 28 404 194 52 $true { Show-Pairing } 'bg'
$wizBtn = New-Btn $form (L 'Setup wizard' '設定精靈') 238 404 194 52 $false { Show-Wizard } 'bg'
$tunBtn = New-Btn $form (L 'Tunnel setup' 'Tunnel 設定') 28 468 194 52 $false { Show-TunnelWizard } 'bg'
$setBtn = New-Btn $form (L 'Settings / queue' '設定／排隊') 238 468 194 52 $false { Show-Settings } 'bg'
$logBtn = New-Btn $form (L 'Audit log' '審計記錄') 28 532 194 52 $false {
  if (Test-Path $logFile) { Start-Process notepad $logFile }
  else { [void][System.Windows.Forms.MessageBox]::Show((L 'No audit log yet.' '未有審計記錄。'),'standby-cua') } } 'bg'
$revokeBtn = New-Btn $form (L 'Revoke all' '撤銷全部') 238 532 194 52 $false {
  $agents=@(Read-Json $agentsFile @())
  foreach ($ag in $agents) { $ag.approvalMode='none'; $ag.approvedUntil=$null }
  Write-Json $agentsFile $agents; Write-Json $queueFile @(); Update-Status } 'bg'
[void](New-Lbl $form (L 'Locked by default - nothing runs until you approve.' '預設鎖定 - 批准前什麼都不會執行。') `
  28 604 404 22 9.5 $false 'sub' 'center' 'bg')

function Apply-Theme {
  $themeBtn.Text = if ($script:dark) { 'Light' } else { 'Dark' }
  Refresh-Theme $form
  $dot.Invalidate(); $statusPill.Invalidate(); $themeBtn.Invalidate()
}
$themeBtn.Add_Click({ $script:dark = -not $script:dark; Apply-Theme })
function Update-Status {
  try {
    $h = Invoke-RestMethod "http://127.0.0.1:$Port/health" -TimeoutSec 2
    $agents=@(Read-Json $agentsFile @())
    if ($h.approved) {
      $script:dotColor=C '#22C55E'
      $status.Text=L 'Approved' '已批准'
      $subtitle.Text=L 'An agent can see and control this PC.' 'Agent 可以查看並控制這台電腦。'
      Set-Pill $statusPill (L 'Approved' '已批准') '#22C55E'
    } else {
      $script:dotColor=C '#EF4444'
      $status.Text=L 'Locked standby' '鎖定待命'
      $subtitle.Text=L 'Agents may connect, but see/control nothing until you approve.' 'Agent 可連入，但批准前看不到也控制不了。'
      Set-Pill $statusPill (L 'Locked' '已鎖定') '#EF4444'
    }
    $tun=Read-Json $tunnelFile $null
    $tunTxt = if ($tun -and $tun.url) { "$($tun.mode): $($tun.url)" } else { L 'no tunnel recorded' '未記錄 tunnel' }
    $detail.Text = "v$($h.version)  -  agents: $($agents.Count)`n$tunTxt"
  } catch {
    $script:dotColor=[System.Drawing.Color]::Gray
    $status.Text=L 'Offline' '離線'
    $subtitle.Text=L 'Standby server not reachable. It starts at logon (locked).' '待命伺服器未回應，登入時會自動啟動（鎖定）。'
    Set-Pill $statusPill (L 'Offline' '離線') '#9CA3AF'
    $detail.Text="127.0.0.1:$Port"
  }
  $statusPill.Left = [int](($form.ClientSize.Width - $statusPill.Width) / 2)
  $dot.Invalidate()
}
Apply-Theme
$tun0=Read-Json $tunnelFile $null
if (-not $tun0 -or $tun0.mode -ne 'named') {
  $detail.Text = L 'Tip: set up a long-term Named Tunnel for a stable URL (Quick Tunnel URL changes on restart).' '建議：設定長期 Named Tunnel 取得穩定 URL（Quick Tunnel URL 重啟會變）。'
}
if ($Wizard -or -not (Test-Path $settingsFile)) { Show-Wizard }
Update-Status
$timer=New-Object System.Windows.Forms.Timer; $timer.Interval=3000
$timer.Add_Tick({ Update-Status }); $timer.Start()
$form.Add_FormClosed({ $timer.Stop() })
[void]$form.ShowDialog()
