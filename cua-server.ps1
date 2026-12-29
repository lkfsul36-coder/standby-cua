# standby-cua MCP server - Windows PowerShell 5.1 native, no Node/Python.
# MCP streamable-HTTP style JSON-RPC: POST /mcp  (initialize, ping, tools/list, tools/call)
# Bound 127.0.0.1:18766 only; tunnel cua.example.com behind Cloudflare Access.
# DEFAULT LOCKED: all tools need the owner approval (PC popup Yes or chat approve), 2h.
# FULL access except administrator rights. Non-admin shell/file/process included.
# Admin app/shell: separate per-target request (popup exact target+reason, default No, or chat
# approve for that exact target) -> one-time 10-min grant bound to target hash -> admin_run
# consumes it and Start-Process -Verb RunAs (UAC still the owner). No standing admin.
# Passwords: the owner types themselves. No Esc kill; chat stop -> session_revoke.
$ErrorActionPreference = 'Stop'
$Version = '0.2.6'
# Generic config 
# Pairing mode (default): no token at install. GUI 'Add agent' shows a 6-digit
# one-time code (10 min, 5 wrong attempts); agent POSTs /pair and receives its
# own permanent per-agent token (only its SHA256 hash is stored in agents.json).
# Legacy CUA_TOKEN env is still accepted as agent 'legacy' for back-compat.
$legacyToken = $env:CUA_TOKEN
$Port = if ($env:CUA_PORT) { [int]$env:CUA_PORT } else { 18766 }
$Bind = if ($env:CUA_BIND) { $env:CUA_BIND } else { '127.0.0.1' }
$ApprovalMinutes = if ($env:CUA_APPROVAL_MINUTES) { [int]$env:CUA_APPROVAL_MINUTES } else { 120 }
# Single instance: second copy exits instead of fighting for the port.
$mutex = New-Object System.Threading.Mutex($false, 'Global\StandbyCuaMcp')
if (-not $mutex.WaitOne(0)) { Write-Host 'Already running (single-instance mutex). Exit.'; exit 0 }
$approveFile = Join-Path $PSScriptRoot 'approved-until-cua.txt'
$auditFile = Join-Path $PSScriptRoot 'cua-audit.log'
$adminPendingFile = Join-Path $PSScriptRoot 'admin-pending.json'
$adminGrantFile = Join-Path $PSScriptRoot 'admin-grant.json'

$agentsFile = Join-Path $PSScriptRoot 'agents.json'
$settingsFile = Join-Path $PSScriptRoot 'settings.json'
$pairingFile = Join-Path $PSScriptRoot 'pairing.json'
$queueFile = Join-Path $PSScriptRoot 'queue.json'
$tunnelFile = Join-Path $PSScriptRoot 'tunnel.json'
function Get-Sha256Hex([string]$text) {
  $sha=[System.Security.Cryptography.SHA256]::Create()
  return ([BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($text)))).Replace('-','').ToLower()
}
function Read-JsonFile($path,$default) {
  if (-not (Test-Path $path)) { return $default }
  try { return (Get-Content $path -Raw | ConvertFrom-Json) } catch { return $default }
}
function Write-JsonFile($path,$obj) { (ConvertTo-Json -InputObject $obj -Depth 8) | Set-Content $path -Encoding utf8 }
function Get-Agents { $a=Read-JsonFile $agentsFile @(); if ($null -eq $a) { return @() }; return @($a) }
function Save-Agents($agents) { Write-JsonFile $agentsFile @($agents) }
function Get-Settings {
  $d=@{ clipboardMode='controller'; auditDays=30;
    dangerousPatterns=@('Remove-Item[^\r\n]*-Recurse','\brd\s+/s','\brmdir\s+/s','\bdel\s+/[sq]','Format-Volume','Clear-Disk','Initialize-Disk','diskpart','reg\s+(add|delete)','Set-ItemProperty[^\r\n]*HKLM','Stop-Computer','Restart-Computer','shutdown\s','Disable-WindowsOptionalFeature','bcdedit','net\s+user\s+\S+\s+/add','net\s+localgroup\s+administrators\s+\S+\s+/add') }
  $s=Read-JsonFile $settingsFile $null
  if ($s) { foreach($k in @($d.Keys)) { if ($null -ne $s.$k) { $d[$k]=$s.$k } } }
  return $d
}
function Test-AgentApproved($agent) {
  if (-not $agent) { return $false }
  if ($agent.approvalMode -eq 'forever') { return $true }
  if ($agent.approvedUntil) { try { return ([datetime]::Parse([string]$agent.approvedUntil).ToUniversalTime() -gt (Get-Date).ToUniversalTime()) } catch { return $false } }
  return $false
}
function Test-AnyApproved { foreach($a in (Get-Agents)) { if (Test-AgentApproved $a) { return $true } }; return (Test-Approved) }
function Resolve-Agent($headerToken) {
  if (-not $headerToken) { return $null }
  if ($legacyToken -and $headerToken -eq $legacyToken) {
    return [pscustomobject]@{ id='legacy'; name='legacy'; approvalMode='duration'; approvedUntil=$(if(Test-Path $approveFile){(Get-Content $approveFile -Raw).Trim()}else{$null}); adminAlways=$false; dangerousDontAsk=$false }
  }
  $hash=Get-Sha256Hex $headerToken
  foreach($a in (Get-Agents)) { if ($a.tokenHash -eq $hash) { return $a } }
  return $null
}
function Get-TunnelInfo {
  # Written by setup-tunnel.ps1 when a tunnel starts. Quick Tunnel URLs
  # change on every restart; tell agents in advance (Q53).
  $t=Read-JsonFile $tunnelFile $null
  if (-not $t) { return @{ mode='none'; url=$null; stable=$false;
    note='No tunnel recorded. If you connected via a Quick Tunnel (*.trycloudflare.com), its URL may change on restart; ask the owner for the new URL or use a Named Tunnel for a stable URL.' } }
  $stable = ($t.mode -eq 'named')
  return @{ mode=[string]$t.mode; url=$t.url; stable=$stable;
    note=$(if($stable){'Named Tunnel: stable URL.'}else{'Quick Tunnel URL may change on restart; do not hard-code it. Ask the owner for the new URL, or use a Named Tunnel for a stable URL.'}) }
}
function Get-UniqueAgentName($requested,$agents) {
  # Q48 agent reports its own name; Q49 duplicates auto-numbered.
  $base=([string]$requested).Trim(); if (-not $base) { $base='agent' }
  $taken=@($agents | ForEach-Object { [string]$_.name })
  if ($base -notin $taken) { return $base }
  $n=2; while (("$base $n") -in $taken) { $n++ }; return "$base $n"
}
function Get-Queue { $q=Read-JsonFile $queueFile @(); if ($null -eq $q) { return @() }; return @($q) }
function Save-Queue($q) { Write-JsonFile $queueFile @($q) }
function Join-Queue($agentId) {
  $q=@(Get-Queue | Where-Object { $_.agentId -ne $agentId })
  $q += [pscustomobject]@{ agentId=$agentId; since=(Get-Date).ToUniversalTime().ToString('o') }
  Save-Queue $q; return $q
}
function Get-ControllerId {
  # FIFO head among currently-approved agents; expired approvals drop out.
  $agents=Get-Agents; $q=Get-Queue; $kept=@()
  foreach($e in $q) {
    $a=$agents | Where-Object { $_.id -eq $e.agentId } | Select-Object -First 1
    if ($e.agentId -eq 'legacy') { if (Test-Approved) { $kept += $e } }
    elseif ($a -and (Test-AgentApproved $a)) { $kept += $e }
  }
  if ($kept.Count -ne $q.Count) { Save-Queue $kept }
  if ($kept.Count -gt 0) { return [string]$kept[0].agentId }
  return $null
}
function Test-Dangerous($cmd) {
  foreach($pat in @((Get-Settings).dangerousPatterns)) { if ($cmd -match $pat) { return $pat } }
  return $null
}
function Test-Approved {
  if (-not (Test-Path $approveFile)) { return $false }
  try { return ([datetime]::Parse((Get-Content $approveFile -Raw).Trim()).ToUniversalTime() -gt (Get-Date).ToUniversalTime()) } catch { return $false }
}
function Audit($tool, $note) {
  if ($script:currentAgent) { $note = "agent=$($script:currentAgent.name) $note" }
  try {
    if ((Test-Path $auditFile) -and (Get-Item $auditFile).Length -gt 5MB) {
      Move-Item $auditFile ($auditFile + '.1') -Force -ErrorAction SilentlyContinue }
    Add-Content $auditFile ("{0} {1} {2}" -f (Get-Date).ToUniversalTime().ToString('o'), $tool, $note)
  } catch {}
}
function Get-TargetHash($kind,$target) {
  $sha=[System.Security.Cryptography.SHA256]::Create()
  $bytes=[Text.Encoding]::UTF8.GetBytes("$kind`n$target")
  return ([BitConverter]::ToString($sha.ComputeHash($bytes))).Replace('-','').ToLower()
}
function Assert-AdminTarget($kind,$target) {
  if ($kind -notin @('app','shell')) { throw 'kind app|shell' }
  if (-not $target -or $target.Length -gt 2000) { throw 'target required, cap 2000' }
  if ($kind -eq 'app' -and $target -notmatch '^[A-Za-z]:\\') { throw 'app target must be absolute path' }
}
function Write-AdminGrant($kind,$target,$reason) {
  $grant=@{ hash=(Get-TargetHash $kind $target); kind=$kind; target=$target; reason=$reason;
    expires=(Get-Date).AddMinutes(10).ToUniversalTime().ToString('o') }
  ($grant | ConvertTo-Json -Compress) | Set-Content $adminGrantFile -Encoding utf8
  return $grant
}
function Test-SystemPath($path) {
  try { $full=[IO.Path]::GetFullPath($path) } catch { return $true }
  foreach($root in @($env:SystemRoot,$env:ProgramFiles,${env:ProgramFiles(x86)})) {
    if ($root -and $full.StartsWith([IO.Path]::GetFullPath($root).TrimEnd('\')+'\',[StringComparison]::OrdinalIgnoreCase)) { return $true }
    if ($root -and $full -eq [IO.Path]::GetFullPath($root).TrimEnd('\')) { return $true }
  }
  return $false
}
function Assert-NotSystemPath($path) {
  if (Test-SystemPath $path) { throw 'system path (Windows/Program Files): needs admin_request + admin_run for that exact target' }
}
Add-Type -AssemblyName System.Windows.Forms, System.Drawing, UIAutomationClient, UIAutomationTypes
Add-Type @'
using System; using System.Runtime.InteropServices; using System.Text; using System.Collections.Generic;
public class PfWin {
  [DllImport("user32.dll")] public static extern bool SetCursorPos(int x,int y);
  [DllImport("user32.dll")] public static extern bool GetCursorPos(out POINT p);
  [DllImport("user32.dll")] public static extern void mouse_event(uint f,uint dx,uint dy,uint d,IntPtr e);
  [DllImport("user32.dll")] public static extern uint SendInput(uint n, INPUT[] i, int sz);
  [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc cb, IntPtr l);
  [DllImport("user32.dll",CharSet=CharSet.Unicode)] public static extern int GetWindowText(IntPtr h,StringBuilder s,int n);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h,out RECT r);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h,out uint pid);
  [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
  public delegate bool EnumProc(IntPtr h,IntPtr l);
  [StructLayout(LayoutKind.Sequential)] public struct POINT{public int X,Y;}
  [StructLayout(LayoutKind.Sequential)] public struct RECT{public int L,T,R,B;}
  [StructLayout(LayoutKind.Sequential)] public struct INPUT{public uint type;public KEYBDINPUT ki;}
  [StructLayout(LayoutKind.Sequential)] public struct KEYBDINPUT{public ushort wVk,wScan;public uint dwFlags,time;public IntPtr dwExtraInfo;}
  public static void TypeText(string s){
    foreach(char c in s){
      var inp=new INPUT[2];
      inp[0].type=1; inp[0].ki.wScan=(ushort)c; inp[0].ki.dwFlags=0x0004;
      inp[1].type=1; inp[1].ki.wScan=(ushort)c; inp[1].ki.dwFlags=0x0004|0x0002;
      SendInput(2,inp,Marshal.SizeOf(typeof(INPUT)));
    }
  }
  public static void Key(ushort vk,bool up){
    var inp=new INPUT[1]; inp[0].type=1; inp[0].ki.wVk=vk; inp[0].ki.dwFlags=up?2u:0u;
    SendInput(1,inp,Marshal.SizeOf(typeof(INPUT)));
  }
}
'@
$VK = @{ enter=0x0D; esc=0x1B; escape=0x1B; tab=0x09; space=0x20; backspace=0x08; delete=0x2E; home=0x24; end=0x23;
  pageup=0x21; pagedown=0x22; up=0x26; down=0x28; left=0x25; right=0x27; ctrl=0x11; control=0x11; alt=0x12; shift=0x10;
  win=0x5B; f1=0x70;f2=0x71;f3=0x72;f4=0x73;f5=0x74;f6=0x75;f7=0x76;f8=0x77;f9=0x78;f10=0x79;f11=0x7A;f12=0x7B }
function Get-Vk($k) {
  $k = ([string]$k).ToLower()
  if ($VK.ContainsKey($k)) { return [uint16]$VK[$k] }
  if ($k.Length -eq 1) { return [uint16][char]($k.ToUpper()) }
  throw "unknown key: $k"
}
function Get-Screen { [System.Windows.Forms.SystemInformation]::VirtualScreen }
function Assert-XY($x,$y) {
  $s = Get-Screen
  if ($x -lt $s.X -or $y -lt $s.Y -or $x -ge ($s.X+$s.Width) -or $y -ge ($s.Y+$s.Height)) { throw "coordinates out of screen: $x,$y" }
}
function Get-Shot($x,$y,$w,$h,$scale,$quality=70,$maxWidth=1280) {
  $s = Get-Screen
  if ($null -eq $x) { $x=$s.X; $y=$s.Y; $w=$s.Width; $h=$s.Height }
  if ($w -le 0 -or $h -le 0 -or $w -gt $s.Width -or $h -gt $s.Height) { throw 'bad region' }
  $bmp = New-Object System.Drawing.Bitmap($w,$h)
  $g = [System.Drawing.Graphics]::FromImage($bmp)
  $g.CopyFromScreen($x,$y,0,0,(New-Object System.Drawing.Size($w,$h)))
  $g.Dispose()
  if (-not $scale -and $maxWidth -and $w -gt $maxWidth) { $scale = $maxWidth / $w }
  if ($scale -and $scale -ne 1) {
    if ($scale -lt 0.1 -or $scale -gt 2) { throw 'scale 0.1-2' }
    $nw=[int]($w*$scale); $nh=[int]($h*$scale)
    $bmp2 = New-Object System.Drawing.Bitmap($bmp,$nw,$nh); $bmp.Dispose(); $bmp=$bmp2
  }
  $ms = New-Object System.IO.MemoryStream
  $enc = [System.Drawing.Imaging.ImageCodecInfo]::GetImageEncoders() | Where-Object { $_.MimeType -eq 'image/jpeg' }
  $ep = New-Object System.Drawing.Imaging.EncoderParameters(1)
  $ep.Param[0] = New-Object System.Drawing.Imaging.EncoderParameter([System.Drawing.Imaging.Encoder]::Quality,[long]$quality)
  $bmp.Save($ms,$enc,$ep); $bmp.Dispose()
  return [Convert]::ToBase64String($ms.ToArray())
}
function Get-Windows {
  $list = New-Object System.Collections.ArrayList
  $cb = [PfWin+EnumProc]{ param($h,$l)
    if ([PfWin]::IsWindowVisible($h)) {
      $sb = New-Object System.Text.StringBuilder 512
      [void][PfWin]::GetWindowText($h,$sb,512)
      $t = $sb.ToString()
      if ($t) {
        $r = New-Object PfWin+RECT; [void][PfWin]::GetWindowRect($h,[ref]$r)
        $pid2 = 0; [void][PfWin]::GetWindowThreadProcessId($h,[ref]$pid2)
        $proc = ''; try { $proc = (Get-Process -Id $pid2 -ErrorAction Stop).ProcessName } catch {}
        [void]$list.Add(@{ hwnd=[int64]$h; title=$t; process=$proc; pid=$pid2; x=$r.L; y=$r.T; w=($r.R-$r.L); h=($r.B-$r.T) })
      }
    }
    return $true }
  [void][PfWin]::EnumWindows($cb,[IntPtr]::Zero)
  return $list
}

# Guide mode + orange AI-control indicator (overlay-cua.ps1).
$guideFile = Join-Path $PSScriptRoot 'guide.json'
$guideProgressFile = Join-Path $PSScriptRoot 'guide-progress.json'
$guideCommandFile = Join-Path $PSScriptRoot 'guide-command.json'
$controlFile = Join-Path $PSScriptRoot 'control.json'
$controlPidFile = Join-Path $PSScriptRoot 'control-overlay.pid'
function Start-Overlay([string]$mode) {
  $proc = Start-Process powershell -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-File',(Join-Path $PSScriptRoot 'overlay-cua.ps1'),'-Mode',$mode -PassThru -WindowStyle Hidden
  return $proc
}
function Ensure-ControlOverlay($agent) {
  # Orange frame + orange AI cursor while approved/controlling.
  $until = $null; $forever = $false
  if ($agent) { $until = $agent.approvedUntil; $forever = ($agent.approvalMode -eq 'forever') }
  Write-JsonFile $controlFile @{ agentName=$(if($agent){$agent.name}else{'agent'}); approvedUntil=$until; forever=$forever }
  if (Test-Path $controlPidFile) {
    $oldPid = 0
    if ([int]::TryParse((Get-Content $controlPidFile -Raw).Trim(), [ref]$oldPid)) {
      if (Get-Process -Id $oldPid -ErrorAction SilentlyContinue) { return }
    }
  }
  $proc = Start-Overlay 'control'
  Set-Content $controlPidFile $proc.Id -Encoding ascii
}
function Stop-ControlOverlay {
  Remove-Item $controlFile -Force -ErrorAction SilentlyContinue
}
function Invoke-GuideShow($a,$agent) {
  $steps = @($a.steps)
  if ($steps.Count -lt 1 -or $steps.Count -gt 50) { throw 'steps must be 1-50' }
  $clean = @()
  foreach ($st in $steps) {
    if ($null -eq $st.x -or $null -eq $st.y -or $null -eq $st.w -or $null -eq $st.h) { throw 'each step needs x,y,w,h' }
    if ([int]$st.w -le 0 -or [int]$st.h -le 0) { throw 'step w/h must be positive' }
    $action = if ($st.action) { ([string]$st.action).ToLower() } else { 'click' }
    if ($action -notin @('click','copy','paste','drag','type','look')) { throw 'action must be click|copy|paste|drag|type|look' }
    $label = if ($st.label) { [string]$st.label } elseif ($st.title) { [string]$st.title } else { $action }
    if ($label.Length -gt 120) { $label = $label.Substring(0,120) }
    $clean += @{ x=[int]$st.x; y=[int]$st.y; w=[int]$st.w; h=[int]$st.h; label=$label;
      action=$action; why=$(if($st.why){[string]$st.why}else{''});
      dangerous=[bool]$st.dangerous; until_key=$(if($st.until_key){[string]$st.until_key}else{''}) }
  }
  $gid = [guid]::NewGuid().ToString('N').Substring(0,12)
  $title = if ($a.title) { [string]$a.title } else { 'Guide' }
  Write-JsonFile $guideFile @{ id=$gid; agentId=$agent.id; agentName=$agent.name; title=$title; steps=$clean; created=(Get-Date).ToUniversalTime().ToString('o') }
  Write-JsonFile $guideCommandFile @{ id=$gid; seq=0; action='show' }
  Remove-Item $guideProgressFile -Force -ErrorAction SilentlyContinue
  [void](Start-Overlay 'guide')
  Audit 'guide_show' ("$($clean.Count) steps")
  return @{ ok=$true; guide_id=$gid; index=0; total=$clean.Count;
    note='orange frame+AI cursor; guide only shows, owner clicks (box click, Next, Ctrl+Shift+Space) or presses Do this step; poll guide_status (Help shows as help_requested)' }
}
function Invoke-GuideCommand([string]$action,$agent) {
  $guide = Read-JsonFile $guideFile $null
  if (-not $guide) { throw 'no active guide' }
  $prog = Read-JsonFile $guideProgressFile $null
  if ($prog -and $prog.id -eq $guide.id -and $prog.status -in @('done','closed')) {
    return @{ ok=$true; status=$prog.status; index=$prog.index; total=@($guide.steps).Count }
  }
  $cmd = Read-JsonFile $guideCommandFile $null
  $seq = 1
  if ($cmd -and $cmd.id -eq $guide.id) { $seq = [int]$cmd.seq + 1 }
  Write-JsonFile $guideCommandFile @{ id=$guide.id; seq=$seq; action=$action }
  Audit "guide_$action" ''
  return @{ ok=$true; sent=$action; note='overlay applies it; poll guide_status' }
}
function Invoke-Tool($name,$a,$agent) {
  if (-not $agent) { $agent=$script:currentAgent }
  $free = @('session_status','session_request','session_approve_chat','session_revoke')
  $approved = Test-AgentApproved $agent
  $agentMode = if ($agent.mode -eq 'guide') { 'guide' } else { 'control' }
  $guideAllowed = $free + @('guide_show','guide_next','guide_close','guide_status','screenshot','window_screenshot','screen_info','cursor_pos','window_list','wait')
  if ($agentMode -eq 'guide' -and $name -notin $guideAllowed) { throw "GUIDE MODE: this agent is Guide only (AI points, owner clicks); $name is blocked. Owner can switch it to Control mode in GUI settings." }
  if ($name -notin $free -and -not $approved) { throw 'LOCKED: owner approval required for this agent (session_request popup showing agent name+purpose, default No)' }
  if ($name -notin $free) { Ensure-ControlOverlay $agent }
  # One agent controls the desktop (FIFO queue, user may queue-jump in GUI).
  # Waiting approved agents: read-only screenshot/window/file/process + shell.
  $inputTools = @('mouse_move','click','drag','scroll','type_text','key_press','hotkey','window_focus','uia_invoke','open_app','clipboard_set')
  if ($name -in $inputTools) {
    $controller = Get-ControllerId
    if (-not $controller) { [void](Join-Queue $agent.id); $controller = Get-ControllerId }
    if ($controller -ne $agent.id) { throw "QUEUED: another agent controls the desktop; you may use read-only/screenshot/shell while waiting (controller=$controller)" }
  }
  if ($name -in @('clipboard_get','clipboard_set')) {
    $mode=[string](Get-Settings).clipboardMode
    if ($mode -eq 'controller' -and (Get-ControllerId) -ne $agent.id) { throw 'CLIPBOARD: only the controlling agent may use the clipboard (owner can change in settings)' }
    if ($mode -eq 'ask' -and $name -eq 'clipboard_get') { throw 'CLIPBOARD: owner setting requires per-read approval; ask owner to switch clipboard mode or approve in chat' }
  }
  if ($a -and $a.coord_space -eq 'norm1000') {
    $vs=Get-Screen
    foreach($k in @('x','x1','x2')){ if($null -ne $a.$k){ $a.$k=[int]($vs.X + $a.$k/1000*$vs.Width) } }
    foreach($k in @('y','y1','y2')){ if($null -ne $a.$k){ $a.$k=[int]($vs.Y + $a.$k/1000*$vs.Height) } }
  }
  switch ($name) {
    'session_status' { return @{ approved=(Test-AgentApproved $agent); agent=$agent.name; mode=$(if($agent.mode -eq 'guide'){'guide'}else{'control'}); controller=(Get-ControllerId); queue=@(Get-Queue | ForEach-Object { $_.agentId }); tunnel=(Get-TunnelInfo) } }
    'session_request' {
      $purpose=[string]$a.purpose; if (-not $purpose) { $purpose='see and control this PC' }
      if ($purpose.Length -gt 300) { throw 'purpose cap 300' }
      $reqFile=Join-Path $PSScriptRoot 'approval-request.json'
      Write-JsonFile $reqFile @{ agentId=$agent.id; agentName=$agent.name; purpose=$purpose; requested=(Get-Date).ToUniversalTime().ToString('o') }
      Start-Process powershell -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-File',(Join-Path $PSScriptRoot 'approve-popup-cua.ps1')
      return @{ pending=$true; approved=(Test-AgentApproved $agent); note='popup on owner PC: choose Guide only or Control + duration (30m/2h/8h/forever), default No' } }
    'session_approve_chat' {
      # Owner approved in chat. duration_minutes: 30/120/480, or forever=true.
      $agents=@(Get-Agents); $found=$false
      $reqMode = if ($a.mode -in @('guide','control')) { [string]$a.mode } elseif ($agent.mode -eq 'guide') { 'guide' } else { 'control' }
      foreach($ag in $agents) { if ($ag.id -eq $agent.id) {
        $ag | Add-Member -NotePropertyName mode -NotePropertyValue $reqMode -Force
        if ($a.forever) { $ag | Add-Member -NotePropertyName approvalMode -NotePropertyValue 'forever' -Force; $ag | Add-Member -NotePropertyName approvedUntil -NotePropertyValue $null -Force }
        else { $mins=if($a.duration_minutes){[int]$a.duration_minutes}else{$ApprovalMinutes}
          if ($mins -notin @(30,120,480)) { throw 'duration_minutes must be 30, 120 or 480 (or forever=true)' }
          $ag | Add-Member -NotePropertyName approvalMode -NotePropertyValue 'duration' -Force
          $ag | Add-Member -NotePropertyName approvedUntil -NotePropertyValue (Get-Date).AddMinutes($mins).ToUniversalTime().ToString('o') -Force }
        $found=$true } }
      if ($found) { Save-Agents $agents } else {
        $until=(Get-Date).AddMinutes($ApprovalMinutes).ToUniversalTime().ToString('o'); Set-Content $approveFile $until -Encoding ascii }
      if ($reqMode -eq 'control') { [void](Join-Queue $agent.id) }; Audit $name "chat-approved mode=$reqMode"
      return @{ approved=$true; forever=[bool]$a.forever; mode=$reqMode } }
    'session_revoke' {
      $agents=@(Get-Agents)
      foreach($ag in $agents) { if ($ag.id -eq $agent.id) { $ag | Add-Member -NotePropertyName approvalMode -NotePropertyValue 'none' -Force; $ag | Add-Member -NotePropertyName approvedUntil -NotePropertyValue $null -Force } }
      Save-Agents $agents
      Stop-ControlOverlay
      Save-Queue @(Get-Queue | Where-Object { $_.agentId -ne $agent.id })
      if ($agent.id -eq 'legacy') { Remove-Item $approveFile -Force -ErrorAction SilentlyContinue }
      Audit $name ''; return @{ approved=$false } }
    'guide_show' { return Invoke-GuideShow $a $agent }
    'guide_next' { return Invoke-GuideCommand 'next' $agent }
    'guide_close' { return Invoke-GuideCommand 'close' $agent }
    'guide_status' {
      $guide = Read-JsonFile $guideFile $null
      if (-not $guide) { return @{ active=$false } }
      $prog = Read-JsonFile $guideProgressFile $null
      return @{ active=($prog -and $prog.status -eq 'showing'); guide_id=$guide.id;
        agent=$guide.agentName; index=$(if($prog){$prog.index}else{0});
        total=@($guide.steps).Count; status=$(if($prog){$prog.status}else{'unknown'}) } }
    'screen_info' { $s=Get-Screen; return @{ x=$s.X;y=$s.Y;width=$s.Width;height=$s.Height;
      monitors=@([System.Windows.Forms.Screen]::AllScreens | ForEach-Object { @{x=$_.Bounds.X;y=$_.Bounds.Y;width=$_.Bounds.Width;height=$_.Bounds.Height;primary=$_.Primary} }) } }
    'cursor_pos' { $p=New-Object PfWin+POINT; [void][PfWin]::GetCursorPos([ref]$p); return @{x=$p.X;y=$p.Y} }
    'screenshot' { return @{ image=(Get-Shot $a.x $a.y $a.w $a.h $a.scale $(if($a.quality){$a.quality}else{70}) $(if($a.max_width){$a.max_width}else{1280})); mime='image/jpeg' } }
    'window_screenshot' {
      $w = Get-Windows | Where-Object { $_.hwnd -eq [int64]$a.hwnd } | Select-Object -First 1
      if (-not $w) { throw 'window not found' }
      return @{ image=(Get-Shot $w.x $w.y $w.w $w.h $a.scale $(if($a.quality){$a.quality}else{70}) $(if($a.max_width){$a.max_width}else{1280})); mime='image/jpeg'; window=$w } }
    'mouse_move' { Assert-XY $a.x $a.y; [void][PfWin]::SetCursorPos([int]$a.x,[int]$a.y); return @{ok=$true} }
    'click' {
      if ($null -ne $a.x) { Assert-XY $a.x $a.y; [void][PfWin]::SetCursorPos([int]$a.x,[int]$a.y); Start-Sleep -Milliseconds 60 }
      $btn = if ($a.button) { [string]$a.button } else { 'left' }
      $down,$up = switch($btn){ 'left'{0x0002,0x0004} 'right'{0x0008,0x0010} 'middle'{0x0020,0x0040} default{throw 'button left/right/middle'} }
      $n = if ($a.double) {2} else {1}
      for($i=0;$i -lt $n;$i++){ [PfWin]::mouse_event($down,0,0,0,[IntPtr]::Zero); Start-Sleep -Milliseconds 40; [PfWin]::mouse_event($up,0,0,0,[IntPtr]::Zero); Start-Sleep -Milliseconds 80 }
      return @{ok=$true;button=$btn;double=[bool]$a.double} }
    'drag' { Assert-XY $a.x1 $a.y1; Assert-XY $a.x2 $a.y2
      [void][PfWin]::SetCursorPos([int]$a.x1,[int]$a.y1); Start-Sleep -Milliseconds 60
      [PfWin]::mouse_event(0x0002,0,0,0,[IntPtr]::Zero)
      $steps=20; for($i=1;$i -le $steps;$i++){ [void][PfWin]::SetCursorPos([int]($a.x1+($a.x2-$a.x1)*$i/$steps),[int]($a.y1+($a.y2-$a.y1)*$i/$steps)); Start-Sleep -Milliseconds 15 }
      [PfWin]::mouse_event(0x0004,0,0,0,[IntPtr]::Zero); return @{ok=$true} }
    'scroll' { if ($null -ne $a.x) { Assert-XY $a.x $a.y; [void][PfWin]::SetCursorPos([int]$a.x,[int]$a.y) }
      $amt=[int]$a.amount; if ([Math]::Abs($amt) -gt 50) { throw 'amount -50..50' }
      [PfWin]::mouse_event(0x0800,0,0,[uint32]($amt*120),[IntPtr]::Zero); return @{ok=$true} }
    'type_text' { $t=[string]$a.text; if ($t.Length -gt 2000) { throw 'text cap 2000' }
      Audit $name ("len="+$t.Length); [PfWin]::TypeText($t); return @{ok=$true;length=$t.Length} }
    'key_press' { $vk=Get-Vk $a.key; [PfWin]::Key($vk,$false); Start-Sleep -Milliseconds 40; [PfWin]::Key($vk,$true); return @{ok=$true} }
    'hotkey' { $keys=@($a.keys); if ($keys.Count -lt 1 -or $keys.Count -gt 5) { throw 'keys 1-5' }
      $vks=@($keys | ForEach-Object { Get-Vk $_ })
      foreach($v in $vks){ [PfWin]::Key($v,$false); Start-Sleep -Milliseconds 30 }
      [array]::Reverse($vks); foreach($v in $vks){ [PfWin]::Key($v,$true) }
      return @{ok=$true} }
    'wait' { $ms=[int]$a.ms; if ($ms -lt 0 -or $ms -gt 30000) { throw 'ms 0-30000' }; Start-Sleep -Milliseconds $ms; return @{ok=$true} }
    'window_list' { return @{ windows=@(Get-Windows) } }
    'window_focus' { $h=[IntPtr][int64]$a.hwnd; if (-not [PfWin]::SetForegroundWindow($h)) { throw 'focus failed' }; return @{ok=$true} }
    'uia_tree' {
      $depth = if ($a.depth) {[int]$a.depth} else {3}; if ($depth -lt 1 -or $depth -gt 6) { throw 'depth 1-6' }
      $root = [System.Windows.Automation.AutomationElement]::FromHandle([PfWin]::GetForegroundWindow())
      $out = New-Object System.Collections.ArrayList
      function Walk($el,$d) {
        if ($d -gt $depth -or $out.Count -ge 300) { return }
        try { $c=$el.Current; $r=$c.BoundingRectangle
          [void]$out.Add(@{depth=$d;name=$c.Name;type=$c.ControlType.ProgrammaticName;x=[int]$r.X;y=[int]$r.Y;w=[int]$r.Width;h=[int]$r.Height}) } catch {}
        try { $kids=$el.FindAll([System.Windows.Automation.TreeScope]::Children,[System.Windows.Automation.Condition]::TrueCondition)
          foreach($k in $kids){ Walk $k ($d+1) } } catch {}
      }
      Walk $root 0; return @{ elements=@($out) } }
    'uia_invoke' {
      $root = [System.Windows.Automation.AutomationElement]::FromHandle([PfWin]::GetForegroundWindow())
      $cond = New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::NameProperty,[string]$a.name)
      $el = $root.FindFirst([System.Windows.Automation.TreeScope]::Descendants,$cond)
      if (-not $el) { throw 'element not found by name' }
      $pat=$null
      if ($el.TryGetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern,[ref]$pat)) { $pat.Invoke(); return @{ok=$true;via='invoke'} }
      $r=$el.Current.BoundingRectangle; $cx=[int]($r.X+$r.Width/2); $cy=[int]($r.Y+$r.Height/2)
      Assert-XY $cx $cy; [void][PfWin]::SetCursorPos($cx,$cy)
      [PfWin]::mouse_event(0x0002,0,0,0,[IntPtr]::Zero); [PfWin]::mouse_event(0x0004,0,0,0,[IntPtr]::Zero)
      return @{ok=$true;via='click';x=$cx;y=$cy} }
    'clipboard_get' { return @{ text=[System.Windows.Forms.Clipboard]::GetText() } }
    'clipboard_set' { $t=[string]$a.text; if ($t.Length -gt 10000) { throw 'cap 10000' }
      Audit $name ("len="+$t.Length); [System.Windows.Forms.Clipboard]::SetText($t); return @{ok=$true} }
    'open_app' { $p=[string]$a.path
      if ($p -notmatch '^[A-Za-z]:\\' -or $p -match '[;&|`$]') { throw 'absolute exe/path only, no shell chars' }
      Audit $name $p; Start-Process $p; return @{ok=$true} }
    'batch_actions' { $acts=@($a.actions); if ($acts.Count -lt 1 -or $acts.Count -gt 50) { throw 'actions 1-50' }
      $results=@(); foreach($act in $acts){
        if ([string]$act.tool -in @('batch_actions','session_approve_chat','session_request','guide_show','admin_request','admin_approve_chat','admin_run')) { throw 'nested/session/admin tool not allowed in batch' }
        $results += @{ tool=[string]$act.tool; result=(Invoke-Tool ([string]$act.tool) $act.arguments $agent) } }
      return @{ results=$results } }
    'wait_for_text' { $timeout=if($a.timeout_ms){[int]$a.timeout_ms}else{10000}
      if ($timeout -lt 0 -or $timeout -gt 60000) { throw 'timeout_ms 0-60000' }
      $deadline=(Get-Date).AddMilliseconds($timeout)
      while((Get-Date) -lt $deadline){
        try { $root=[System.Windows.Automation.AutomationElement]::FromHandle([PfWin]::GetForegroundWindow())
          $cond=New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::NameProperty,[string]$a.text)
          if ($root.FindFirst([System.Windows.Automation.TreeScope]::Descendants,$cond)) { return @{found=$true} } } catch {}
        Start-Sleep -Milliseconds 300 }
      return @{found=$false} }
    'wait_for_window' { $timeout=if($a.timeout_ms){[int]$a.timeout_ms}else{10000}
      if ($timeout -lt 0 -or $timeout -gt 60000) { throw 'timeout_ms 0-60000' }
      $deadline=(Get-Date).AddMilliseconds($timeout)
      while((Get-Date) -lt $deadline){
        $w=Get-Windows | Where-Object { $_.title -like ('*'+[string]$a.title+'*') } | Select-Object -First 1
        if ($w) { return @{found=$true;window=$w} }
        Start-Sleep -Milliseconds 300 }
      return @{found=$false} }
    'shell_run' { $cmd=[string]$a.command
      if (-not $cmd -or $cmd.Length -gt 8000) { throw 'command required, cap 8000' }
      if ($cmd -match '(?i)-verb\s+runas|\brunas\b|\bsudo\b|start-process[^\r\n]*runas') { throw 'elevation blocked in shell_run: use admin_request + admin_run' }
      $dangerPat = Test-Dangerous $cmd
      if ($dangerPat -and -not $agent.dangerousDontAsk) {
        # Extra approval: popup lists ALL command lines in a scrollable box,
        # Approve-all / No / per-agent don't-ask-again (permanent, settings-revocable).
        $pendFile=Join-Path $PSScriptRoot 'dangerous-pending.json'
        $grantFile=Join-Path $PSScriptRoot 'dangerous-grant.json'
        Remove-Item $grantFile -Force -ErrorAction SilentlyContinue
        $cmdHash=Get-Sha256Hex $cmd
        Write-JsonFile $pendFile @{ agentId=$agent.id; agentName=$agent.name; command=$cmd; pattern=$dangerPat; hash=$cmdHash; requested=(Get-Date).ToUniversalTime().ToString('o') }
        Audit $name "DANGEROUS pending pattern=$dangerPat"
        Start-Process powershell -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-File',(Join-Path $PSScriptRoot 'approve-dangerous-popup.ps1')
        $deadline=(Get-Date).AddSeconds(90); $granted=$false
        while ((Get-Date) -lt $deadline) {
          Start-Sleep -Milliseconds 500
          if (Test-Path $grantFile) { $g=Read-JsonFile $grantFile $null
            if ($g -and $g.hash -eq $cmdHash) { $granted=[bool]$g.approved; break } }
        }
        Remove-Item $pendFile,$grantFile -Force -ErrorAction SilentlyContinue
        if (-not $granted) { throw 'DANGEROUS command not approved by owner (popup No/timeout)' }
        Audit $name 'DANGEROUS approved by owner'
      }
      $timeout=if($a.timeout_ms){[int]$a.timeout_ms}else{30000}
      if ($timeout -lt 1000 -or $timeout -gt 120000) { throw 'timeout_ms 1000-120000' }
      Audit $name $cmd
      $psi=New-Object System.Diagnostics.ProcessStartInfo
      $psi.FileName='powershell.exe'
      $psi.Arguments='-NoProfile -NonInteractive -ExecutionPolicy Bypass -EncodedCommand ' + [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($cmd))
      $psi.UseShellExecute=$false; $psi.RedirectStandardOutput=$true; $psi.RedirectStandardError=$true; $psi.CreateNoWindow=$true
      if ($a.cwd) { $psi.WorkingDirectory=[string]$a.cwd }
      $proc=[System.Diagnostics.Process]::Start($psi)
      $outTask=$proc.StandardOutput.ReadToEndAsync(); $errTask=$proc.StandardError.ReadToEndAsync()
      if (-not $proc.WaitForExit($timeout)) { try{$proc.Kill()}catch{}; throw "shell timeout ${timeout}ms (killed)" }
      $out=$outTask.Result; $err=$errTask.Result
      $cap=20000; $trunc=$false
      if ($out.Length -gt $cap) { $out=$out.Substring(0,$cap); $trunc=$true }
      if ($err.Length -gt $cap) { $err=$err.Substring(0,$cap); $trunc=$true }
      return @{ exit_code=$proc.ExitCode; stdout=$out; stderr=$err; truncated=$trunc; admin=$false } }
    'file_list' { $p=[string]$a.path; if (-not (Test-Path $p)) { throw 'path not found' }
      $items=@(Get-ChildItem -LiteralPath $p -Force -ErrorAction Stop | Select-Object -First 500 | ForEach-Object {
        @{ name=$_.Name; path=$_.FullName; type=$(if($_.PSIsContainer){'dir'}else{'file'});
           size=$(if($_.PSIsContainer){$null}else{$_.Length}); modified=$_.LastWriteTimeUtc.ToString('o') } })
      return @{ path=$p; entries=$items; count=$items.Count } }
    'file_read' { $p=[string]$a.path; if (-not (Test-Path $p -PathType Leaf)) { throw 'file not found' }
      $max=if($a.max_bytes){[int]$a.max_bytes}else{200000}
      if ($max -lt 1 -or $max -gt 1000000) { throw 'max_bytes 1-1000000' }
      $bytes=[IO.File]::ReadAllBytes($p); $trunc=$bytes.Length -gt $max
      if ($trunc) { $bytes=$bytes[0..($max-1)] }
      if ($bytes -contains 0) { throw 'binary file refused (text only)' }
      Audit $name $p
      return @{ path=$p; text=[Text.Encoding]::UTF8.GetString($bytes); truncated=$trunc; size=(Get-Item $p).Length } }
    'file_write' { $p=[string]$a.path; $content=[string]$a.content
      if ($p -notmatch '^[A-Za-z]:\\') { throw 'absolute path only' }
      Assert-NotSystemPath $p
      if ($content.Length -gt 1000000) { throw 'content cap 1000000' }
      $dir=[IO.Path]::GetDirectoryName($p)
      if (-not (Test-Path $dir)) { if ($a.create_parent) { New-Item -ItemType Directory -Force $dir | Out-Null } else { throw 'parent dir not found (create_parent=true to create)' } }
      Audit $name ("$p len="+$content.Length)
      if ($a.append) { Add-Content -LiteralPath $p -Value $content -Encoding utf8 -NoNewline }
      else { Set-Content -LiteralPath $p -Value $content -Encoding utf8 -NoNewline }
      return @{ ok=$true; path=$p; size=(Get-Item $p).Length } }
    'file_delete' { $p=[string]$a.path
      if ($p -notmatch '^[A-Za-z]:\\.+') { throw 'absolute path only, no drive root' }
      Assert-NotSystemPath $p
      if (-not (Test-Path $p)) { throw 'path not found' }
      Audit $name ("$p permanent="+[bool]$a.permanent)
      if ($a.permanent) { Remove-Item -LiteralPath $p -Recurse -Force }
      else {
        Add-Type -AssemblyName Microsoft.VisualBasic
        if (Test-Path $p -PathType Container) {
          [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteDirectory($p,'OnlyErrorDialogs','SendToRecycleBin') }
        else { [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile($p,'OnlyErrorDialogs','SendToRecycleBin') } }
      return @{ ok=$true; path=$p; recycle=(-not [bool]$a.permanent) } }
    'process_list' { $procs=@(Get-Process | Sort-Object WorkingSet64 -Descending | Select-Object -First 500 | ForEach-Object {
        @{ name=$_.ProcessName; pid=$_.Id; memory_mb=[Math]::Round($_.WorkingSet64/1MB,1) } })
      return @{ processes=$procs; count=$procs.Count } }
    'process_kill' { $pidToKill=[int]$a.pid
      if (-not $pidToKill) { throw 'pid required' }
      if ($pidToKill -eq $PID) { throw 'cannot kill cua server itself' }
      $proc=Get-Process -Id $pidToKill -ErrorAction Stop
      if ($proc.ProcessName -in @('System','Registry','smss','csrss','wininit','winlogon','services','lsass','svchost','dwm','explorer')) { throw 'critical system process refused' }
      Audit $name ("pid=$pidToKill name="+$proc.ProcessName)
      Stop-Process -Id $pidToKill -Force -ErrorAction Stop
      return @{ ok=$true; pid=$pidToKill; name=$proc.ProcessName } }
    'admin_request' { $kind=[string]$a.kind; $target=[string]$a.target; $reason=[string]$a.reason
      Assert-AdminTarget $kind $target
      if (-not $reason -or $reason.Length -gt 500) { throw 'reason required, cap 500' }
      $pending=@{ hash=(Get-TargetHash $kind $target); kind=$kind; target=$target; reason=$reason;
        agentId=$agent.id; agentName=$agent.name;
        requested=(Get-Date).ToUniversalTime().ToString('o') }
      if ($agent.adminAlways) {
        $grant=Write-AdminGrant $kind $target $reason
        Audit $name "adminAlways setting: granted $kind $target"
        return @{ pending=$false; granted=$true; hash=$grant.hash; expires=$grant.expires; note='owner setting: this agent admin always allowed (revocable in settings); UAC still owner' } }
      ($pending | ConvertTo-Json -Compress) | Set-Content $adminPendingFile -Encoding utf8
      Audit $name ("$kind $target reason=$reason")
      Start-Process powershell -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-File',(Join-Path $PSScriptRoot 'approve-admin-popup.ps1')
      return @{ pending=$true; hash=$pending.hash; note='popup on the owner PC showing exact target+reason, default No; Yes = one-time 10min grant' } }
    'admin_approve_chat' { $kind=[string]$a.kind; $target=[string]$a.target; $reason=[string]$a.reason
      Assert-AdminTarget $kind $target
      if ((Get-TargetHash $kind $target) -ne ([string]$a.hash).ToLower()) { throw 'hash mismatch: chat approval must bind exact kind+target' }
      $grant=Write-AdminGrant $kind $target $reason
      Audit $name ("chat-approved $kind $target")
      return @{ granted=$true; hash=$grant.hash; expires=$grant.expires; single_use=$true } }
    'admin_run' { $kind=[string]$a.kind; $target=[string]$a.target
      Assert-AdminTarget $kind $target
      if (-not (Test-Path $adminGrantFile)) { throw 'no admin grant: admin_request popup Yes or chat approve first' }
      $grant=Get-Content $adminGrantFile -Raw | ConvertFrom-Json
      $hash=Get-TargetHash $kind $target
      if ($grant.hash -ne $hash -or $grant.kind -ne $kind -or $grant.target -ne $target) { throw 'grant does not match this exact target' }
      if ([datetime]::Parse($grant.expires).ToUniversalTime() -le (Get-Date).ToUniversalTime()) {
        Remove-Item $adminGrantFile -Force -ErrorAction SilentlyContinue; throw 'admin grant expired (10min), request again' }
      Remove-Item $adminGrantFile -Force -ErrorAction SilentlyContinue
      Audit $name ("CONSUMED grant $kind $target reason="+$grant.reason)
      if ($kind -eq 'app') { Start-Process -FilePath $target -Verb RunAs }
      else { $enc=[Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($target))
        Start-Process -FilePath 'powershell.exe' -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-EncodedCommand',$enc -Verb RunAs }
      return @{ ok=$true; kind=$kind; target=$target; note='UAC prompt still the owner; grant consumed (single use)' } }
    default { throw "unknown tool: $name" }
  }
}
# Tool definitions: identical JSON to cua-server.py tool_defs() (shared with
# bridge.py/Glama). Rich descriptions/schemas/annotations/outputSchema for
# agent tool selection; regenerate from tool_defs() when editing.
$ToolsRaw = @'
[
 {
  "name": "session_status",
  "title": "Check approval status",
  "description": "Report whether this agent is currently approved, its mode (guide = AI points and owner clicks, control = full input/shell/files), platform, desktop-controller queue and tunnel state. Use first in every session and whenever a call returns LOCKED, to decide between session_request and proceeding. Read-only, no approval needed, never changes state; do not use it to request approval (that is session_request). Returns {approved, agent, mode, platform, controller, queue, tunnel}. Example: {} -> {\"approved\": false, \"mode\": \"control\", ...}.",
  "inputSchema": {
   "type": "object",
   "properties": {},
   "additionalProperties": false
  },
  "annotations": {
   "title": "Check approval status",
   "readOnlyHint": true,
   "destructiveHint": false,
   "idempotentHint": true,
   "openWorldHint": false
  },
  "outputSchema": {
   "type": "object",
   "properties": {
    "approved": {
     "type": "boolean",
     "description": "Whether the owner has approved this agent and approval has not expired."
    },
    "agent": {
     "type": "string",
     "description": "This agent's paired name."
    },
    "mode": {
     "type": "string",
     "description": "Approval mode: guide or control.",
     "enum": [
      "guide",
      "control"
     ]
    },
    "controller": {
     "type": "string",
     "description": "Id of the agent currently allowed desktop input, or null."
    },
    "queue": {
     "type": "array",
     "description": "Agent ids waiting for desktop control, first-come first-served.",
     "items": {
      "type": "string"
     }
    },
    "tunnel": {
     "type": "object",
     "description": "Tunnel mode/url info; the Quick Tunnel URL may change on restart."
    }
   },
   "required": [
    "approved",
    "agent",
    "mode"
   ]
  }
 },
 {
  "name": "session_request",
  "title": "Request owner approval",
  "description": "Ask the owner to approve this agent: shows an on-screen popup with the agent name and purpose, where the owner picks Guide-only or Control plus a duration (30m/2h/8h/forever); default is No and timeout means No. Use when session_status shows approved=false and the owner is at the machine; do not call repeatedly or to extend a live approval. Side effect: interrupts the owner with a popup and audit-logs the decision; grants nothing until the owner clicks Yes. Returns {pending, approved, note} or {pending:false, approved:true, duration, mode}. Example: {\"purpose\": \"organise Downloads folder\"}.",
  "inputSchema": {
   "type": "object",
   "properties": {
    "purpose": {
     "type": "string",
     "description": "Short plain-language reason shown to the owner in the popup, e.g. 'fix the printer settings'. Max 300 characters; be specific, the owner decides from this text.",
     "maxLength": 300,
     "examples": [
      "organise the Downloads folder"
     ]
    }
   },
   "additionalProperties": false
  },
  "annotations": {
   "title": "Request owner approval",
   "readOnlyHint": false,
   "destructiveHint": false,
   "idempotentHint": false,
   "openWorldHint": false
  },
  "outputSchema": {
   "type": "object",
   "properties": {
    "pending": {
     "type": "boolean",
     "description": "True if the popup is shown / no dialog was available and approval is still outstanding."
    },
    "approved": {
     "type": "boolean",
     "description": "Whether this agent is approved after the request."
    },
    "note": {
     "type": "string",
     "description": "Human-readable next step, e.g. owner said No or approve in chat."
    },
    "mode": {
     "type": "string",
     "description": "Granted mode when approved: guide or control.",
     "enum": [
      "guide",
      "control"
     ]
    }
   }
  }
 },
 {
  "name": "session_approve_chat",
  "title": "Record chat approval",
  "description": "Record an approval the owner already gave in chat (outside this server), granting this agent guide or control mode for 30/120/480 minutes or forever. Use only after the owner explicitly approved in the conversation, quoting their chosen duration/mode; never call it to approve yourself or as a substitute for session_request when the owner is present. Side effect: unlocks tools for this agent and audit-logs a chat approval; revocable any time via session_revoke or the GUI. Returns {approved:true, forever, mode}. Example: {\"duration_minutes\": 120, \"mode\": \"guide\"}.",
  "inputSchema": {
   "type": "object",
   "properties": {
    "duration_minutes": {
     "type": "integer",
     "description": "Approval length in minutes; only 30, 120 or 480 are accepted (default 120). Ignored when forever=true.",
     "enum": [
      30,
      120,
      480
     ],
     "default": 120
    },
    "forever": {
     "type": "boolean",
     "description": "True for a permanent trusted approval until the owner revokes it in settings (default false). Only use if the owner explicitly chose forever.",
     "default": false
    },
    "mode": {
     "type": "string",
     "description": "guide = AI points, owner clicks, input/shell/file-write blocked; control = full access. Defaults to the agent's current mode.",
     "enum": [
      "guide",
      "control"
     ]
    }
   },
   "additionalProperties": false
  },
  "annotations": {
   "title": "Record chat approval",
   "readOnlyHint": false,
   "destructiveHint": false,
   "idempotentHint": false,
   "openWorldHint": false
  },
  "outputSchema": {
   "type": "object",
   "properties": {
    "approved": {
     "type": "boolean",
     "description": "Always true on success."
    },
    "forever": {
     "type": "boolean",
     "description": "Whether the approval is permanent."
    },
    "mode": {
     "type": "string",
     "description": "Granted mode: guide or control.",
     "enum": [
      "guide",
      "control"
     ]
    }
   },
   "required": [
    "approved",
    "mode"
   ]
  }
 },
 {
  "name": "session_revoke",
  "title": "Revoke approval and lock",
  "description": "Immediately revoke this agent's approval and lock the desktop (orange frame/cursor disappear, queued control is released). Use when the task is finished, the owner says stop, or anything looks wrong; it is the safe exit and needs no approval itself. Side effect: all non-session tools return LOCKED until a new approval; does not unpair the agent or delete its token. Idempotent: revoking twice is harmless. Returns {approved:false}. Example: {}.",
  "inputSchema": {
   "type": "object",
   "properties": {},
   "additionalProperties": false
  },
  "annotations": {
   "title": "Revoke approval and lock",
   "readOnlyHint": false,
   "destructiveHint": false,
   "idempotentHint": true,
   "openWorldHint": false
  },
  "outputSchema": {
   "type": "object",
   "properties": {
    "approved": {
     "type": "boolean",
     "description": "Always false after revoking."
    }
   },
   "required": [
    "approved"
   ]
  }
 },
 {
  "name": "screen_info",
  "title": "Get screen size and monitors",
  "description": "Return the virtual-screen bounds and each monitor's rectangle so coordinates for screenshot/click/guide_show are correct, including negative origins on multi-monitor Windows. Use once before the first coordinate-based action and after display changes; not a substitute for screenshot (it shows no pixels). Read-only; requires approval (allowed in guide mode). Returns {x, y, width, height, monitors:[{x,y,width,height,primary}]}. Example: {} -> {\"width\": 1920, \"height\": 1080, ...}.",
  "inputSchema": {
   "type": "object",
   "properties": {},
   "additionalProperties": false
  },
  "annotations": {
   "title": "Get screen size and monitors",
   "readOnlyHint": true,
   "destructiveHint": false,
   "idempotentHint": true,
   "openWorldHint": false
  },
  "outputSchema": {
   "type": "object",
   "properties": {
    "x": {
     "type": "integer",
     "description": "Virtual-screen left edge in pixels."
    },
    "y": {
     "type": "integer",
     "description": "Virtual-screen top edge in pixels."
    },
    "width": {
     "type": "integer",
     "description": "Virtual-screen width in pixels."
    },
    "height": {
     "type": "integer",
     "description": "Virtual-screen height in pixels."
    },
    "monitors": {
     "type": "array",
     "description": "Per-monitor rectangles with primary flag.",
     "items": {
      "type": "object"
     }
    }
   },
   "required": [
    "width",
    "height"
   ]
  }
 },
 {
  "name": "guide_show",
  "title": "Show on-screen guide steps",
  "description": "Show a step-by-step on-screen guide: the AI points with a coloured box, label, orange AI cursor and step card, and the owner clicks themselves (click = blue, copy = green, paste = yellow, drag = orange, type = purple, look = grey). Use in guide mode, or in control mode when the owner should perform sensitive steps personally; do not use for actions you are approved to do directly (click/type_text are faster). Safety: requires approval like screenshot, never clicks by itself except a single owner-pressed 'Do this step', and steps marked dangerous can never be auto-clicked. Poll guide_status for progress/help requests. Returns {ok, guide_id, total, index, status}. Example: {\"title\":\"Save the file\",\"steps\":[{\"x\":100,\"y\":50,\"w\":80,\"h\":30,\"label\":\"Click Save\",\"action\":\"click\",\"why\":\"writes the document\"}]}.",
  "inputSchema": {
   "type": "object",
   "properties": {
    "title": {
     "type": "string",
     "description": "Short guide title shown on the step card, e.g. 'Connect the printer'."
    },
    "steps": {
     "type": "array",
     "description": "Ordered steps shown one at a time. Coordinates are pixels from screenshot/screen_info; keep boxes tight around the target control.",
     "minItems": 1,
     "items": {
      "type": "object",
      "additionalProperties": false,
      "properties": {
       "x": {
        "type": "integer",
        "description": "Left edge of the highlight box in pixels."
       },
       "y": {
        "type": "integer",
        "description": "Top edge of the highlight box in pixels."
       },
       "w": {
        "type": "integer",
        "description": "Highlight box width in pixels; must be > 0.",
        "minimum": 1
       },
       "h": {
        "type": "integer",
        "description": "Highlight box height in pixels; must be > 0.",
        "minimum": 1
       },
       "label": {
        "type": "string",
        "description": "Instruction shown to the owner, e.g. 'Click Save'."
       },
       "action": {
        "type": "string",
        "description": "What the owner does: click, copy, paste, drag, type or look (sets the box colour).",
        "enum": [
         "click",
         "copy",
         "paste",
         "drag",
         "type",
         "look"
        ],
        "default": "click"
       },
       "why": {
        "type": "string",
        "description": "Optional one-line reason shown under the label, e.g. 'so the file is not lost'."
       },
       "dangerous": {
        "type": "boolean",
        "description": "True for destructive/irreversible steps: 'Do this step' is disabled and only the owner can click (default false).",
        "default": false
       },
       "until_key": {
        "type": "string",
        "description": "Optional key name (e.g. 'enter') that also completes this step when the owner presses it."
       }
      },
      "required": [
       "x",
       "y",
       "w",
       "h"
      ]
     }
    }
   },
   "additionalProperties": false,
   "required": [
    "steps"
   ]
  },
  "annotations": {
   "title": "Show on-screen guide steps",
   "readOnlyHint": false,
   "destructiveHint": false,
   "idempotentHint": false,
   "openWorldHint": false
  },
  "outputSchema": {
   "type": "object",
   "properties": {
    "ok": {
     "type": "boolean",
     "description": "True when the guide overlay is showing."
    },
    "guide_id": {
     "type": "string",
     "description": "Id of this guide instance."
    },
    "total": {
     "type": "integer",
     "description": "Number of steps."
    },
    "index": {
     "type": "integer",
     "description": "Current step index, 0-based."
    },
    "status": {
     "type": "string",
     "description": "showing, done, closed or help_requested."
    }
   }
  }
 },
 {
  "name": "guide_next",
  "title": "Advance guide to next step",
  "description": "Advance the active guide to the next step, or finish it after the last step. Use when the owner says they did the step but auto-detection missed it, or to skip a step; do not use to rush the owner past a dangerous step they have not confirmed. Side effect: changes only the overlay, never clicks anything. Requires approval. Returns {ok, index, total, status} where status becomes done at the end. Example: {}.",
  "inputSchema": {
   "type": "object",
   "properties": {},
   "additionalProperties": false
  },
  "annotations": {
   "title": "Advance guide to next step",
   "readOnlyHint": false,
   "destructiveHint": false,
   "idempotentHint": false,
   "openWorldHint": false
  },
  "outputSchema": {
   "type": "object",
   "properties": {
    "ok": {
     "type": "boolean",
     "description": "True when advanced."
    },
    "index": {
     "type": "integer",
     "description": "New current step index, 0-based."
    },
    "total": {
     "type": "integer",
     "description": "Number of steps."
    },
    "status": {
     "type": "string",
     "description": "showing or done."
    }
   }
  }
 },
 {
  "name": "guide_close",
  "title": "Close the guide overlay",
  "description": "Close the active guide overlay and remove its box, cursor and step card. Use when the owner asks to stop, the task changed, or before showing a replacement guide. Side effect: overlay only, no desktop input; safe and idempotent (closing with no guide active is fine). Requires approval. Returns {ok, status}. Example: {}.",
  "inputSchema": {
   "type": "object",
   "properties": {},
   "additionalProperties": false
  },
  "annotations": {
   "title": "Close the guide overlay",
   "readOnlyHint": false,
   "destructiveHint": false,
   "idempotentHint": true,
   "openWorldHint": false
  },
  "outputSchema": {
   "type": "object",
   "properties": {
    "ok": {
     "type": "boolean",
     "description": "True when closed."
    },
    "status": {
     "type": "string",
     "description": "closed or unknown."
    }
   }
  }
 },
 {
  "name": "guide_status",
  "title": "Check guide progress",
  "description": "Report guide progress: whether a guide is active, current step index/total, and status (showing, done, closed, or help_requested when the owner pressed Help on a step). Use to poll after guide_show instead of guessing, and react to help_requested by explaining or re-guiding that step. Read-only; requires approval (allowed in guide mode). Returns {active, index, total, status, guide_id}. Example: {} -> {\"active\": true, \"index\": 1, \"total\": 3, \"status\": \"showing\"}.",
  "inputSchema": {
   "type": "object",
   "properties": {},
   "additionalProperties": false
  },
  "annotations": {
   "title": "Check guide progress",
   "readOnlyHint": true,
   "destructiveHint": false,
   "idempotentHint": true,
   "openWorldHint": false
  },
  "outputSchema": {
   "type": "object",
   "properties": {
    "active": {
     "type": "boolean",
     "description": "Whether a guide is currently showing."
    },
    "index": {
     "type": "integer",
     "description": "Current step index, 0-based."
    },
    "total": {
     "type": "integer",
     "description": "Number of steps."
    },
    "status": {
     "type": "string",
     "description": "showing, done, closed, help_requested or unknown."
    }
   }
  }
 },
 {
  "name": "screenshot",
  "title": "Take a screenshot",
  "description": "Capture a JPEG screenshot of the full virtual screen or one rectangular region, returned as base64 image content. Use to see the desktop before acting and to verify results; prefer a tight region (x/y/w/h) or window_screenshot to save tokens, and uia_tree on Windows when you need exact control names instead of pixels. Privacy: requires approval (allowed in guide mode) and shows whatever is on screen, so do not capture more than the task needs. Returns image/jpeg content plus {mime}. Example: {\"x\":0,\"y\":0,\"w\":1280,\"h\":720} for the top-left region; {} for full screen.",
  "inputSchema": {
   "type": "object",
   "properties": {
    "x": {
     "type": "integer",
     "description": "Region left edge in pixels; omit x/y/w/h for the full screen."
    },
    "y": {
     "type": "integer",
     "description": "Region top edge in pixels."
    },
    "w": {
     "type": "integer",
     "description": "Region width in pixels; must be > 0 when given.",
     "minimum": 1
    },
    "h": {
     "type": "integer",
     "description": "Region height in pixels; must be > 0 when given.",
     "minimum": 1
    },
    "scale": {
     "type": "number",
     "description": "Windows only: resize factor 0.1-2.0 applied to the capture (default: fit max_width). Ignored on Linux/macOS.",
     "minimum": 0.1,
     "maximum": 2
    },
    "quality": {
     "type": "integer",
     "description": "Windows only: JPEG quality 1-100 (default 70). Ignored on Linux/macOS.",
     "minimum": 1,
     "maximum": 100,
     "default": 70
    },
    "max_width": {
     "type": "integer",
     "description": "Windows only: downscale so width is at most this many pixels (default 1280). Ignored on Linux/macOS.",
     "minimum": 1,
     "default": 1280
    }
   },
   "additionalProperties": false
  },
  "annotations": {
   "title": "Take a screenshot",
   "readOnlyHint": true,
   "destructiveHint": false,
   "idempotentHint": false,
   "openWorldHint": false
  },
  "outputSchema": {
   "type": "object",
   "properties": {
    "mime": {
     "type": "string",
     "description": "Image MIME type, image/jpeg."
    },
    "image": {
     "type": "string",
     "description": "Base64 JPEG data (also delivered as image content)."
    }
   }
  }
 },
 {
  "name": "window_screenshot",
  "title": "Screenshot one window",
  "description": "Capture a JPEG screenshot of a single window identified by its hwnd from window_list. Use when one app matters and a full screenshot would waste tokens or expose unrelated windows; use screenshot for regions/menus/popups outside that window. Not available on macOS (use screenshot region there). Privacy: requires approval (allowed in guide mode). Returns image/jpeg content plus {mime, window}. Example: {\"hwnd\": 123456}.",
  "inputSchema": {
   "type": "object",
   "properties": {
    "hwnd": {
     "type": "integer",
     "description": "Window handle id from window_list (hwnd field). Handles are only valid for the current desktop session; re-list windows if this fails."
    },
    "scale": {
     "type": "number",
     "description": "Windows only: resize factor 0.1-2.0 (default: fit max_width).",
     "minimum": 0.1,
     "maximum": 2
    },
    "quality": {
     "type": "integer",
     "description": "Windows only: JPEG quality 1-100 (default 70).",
     "minimum": 1,
     "maximum": 100,
     "default": 70
    },
    "max_width": {
     "type": "integer",
     "description": "Windows only: downscale to at most this width in pixels (default 1280).",
     "minimum": 1,
     "default": 1280
    }
   },
   "additionalProperties": false,
   "required": [
    "hwnd"
   ]
  },
  "annotations": {
   "title": "Screenshot one window",
   "readOnlyHint": true,
   "destructiveHint": false,
   "idempotentHint": false,
   "openWorldHint": false
  },
  "outputSchema": {
   "type": "object",
   "properties": {
    "mime": {
     "type": "string",
     "description": "Image MIME type, image/jpeg."
    },
    "window": {
     "type": "object",
     "description": "The captured window's title/process/bounds."
    }
   }
  }
 },
 {
  "name": "cursor_pos",
  "title": "Get cursor position",
  "description": "Return the current mouse cursor position in pixels. Use to confirm where the pointer ended up after mouse_move/drag, or to avoid fighting the owner for the mouse; screenshot is better when you need visual context. Read-only; requires approval (allowed in guide mode). Not available on macOS. Returns {x, y}. Example: {} -> {\"x\": 640, \"y\": 360}.",
  "inputSchema": {
   "type": "object",
   "properties": {},
   "additionalProperties": false
  },
  "annotations": {
   "title": "Get cursor position",
   "readOnlyHint": true,
   "destructiveHint": false,
   "idempotentHint": false,
   "openWorldHint": false
  },
  "outputSchema": {
   "type": "object",
   "properties": {
    "x": {
     "type": "integer",
     "description": "Cursor x in pixels."
    },
    "y": {
     "type": "integer",
     "description": "Cursor y in pixels."
    }
   },
   "required": [
    "x",
    "y"
   ]
  }
 },
 {
  "name": "mouse_move",
  "title": "Move the mouse cursor",
  "description": "Move the mouse cursor to pixel coordinates without clicking, e.g. to hover a menu or position before scroll. Use click with x/y instead when the goal is a click. Control mode only, requires approval and desktop-controller turn (another agent controlling returns QUEUED); the orange AI cursor/frame shows while controlling. Returns {ok:true}. Example: {\"x\": 640, \"y\": 360}.",
  "inputSchema": {
   "type": "object",
   "properties": {
    "x": {
     "type": "integer",
     "description": "Horizontal pixel coordinate in the virtual screen (origin top-left; may be negative on multi-monitor Windows). Get bounds from screen_info first."
    },
    "y": {
     "type": "integer",
     "description": "Vertical pixel coordinate in the virtual screen (origin top-left; may be negative on multi-monitor Windows). Get bounds from screen_info first."
    },
    "coord_space": {
     "type": "string",
     "description": "Coordinate space for x/y fields on Windows: 'pixel' (default) or 'norm1000' (0-1000 scaled to the virtual screen). Ignored on Linux/macOS, which always use pixels.",
     "enum": [
      "pixel",
      "norm1000"
     ],
     "default": "pixel"
    },
    "return_screenshot": {
     "type": "boolean",
     "description": "Windows only: append a JPEG screenshot after the action so you can verify the result (default true). Set false to save tokens when chaining actions; ignored on Linux/macOS.",
     "default": true
    }
   },
   "additionalProperties": false,
   "required": [
    "x",
    "y"
   ]
  },
  "annotations": {
   "title": "Move the mouse cursor",
   "readOnlyHint": false,
   "destructiveHint": false,
   "idempotentHint": false,
   "openWorldHint": false
  },
  "outputSchema": {
   "type": "object",
   "properties": {
    "ok": {
     "type": "boolean",
     "description": "True when the action completed."
    }
   },
   "required": [
    "ok"
   ]
  }
 },
 {
  "name": "click",
  "title": "Click the mouse",
  "description": "Click left/right/middle mouse button, optionally moving to x/y first and optionally double-clicking. Use for buttons, links and selecting items after locating them with screenshot or uia_tree; use uia_invoke on Windows for named controls when coordinates are unreliable, and guide_show when the owner should click. Control mode only, requires approval and controller turn; a click can trigger destructive actions in the target app, so verify the target first. Returns {ok, button, double}. Example: {\"x\": 640, \"y\": 360, \"button\": \"left\"} or {\"x\": 200, \"y\": 100, \"double\": true} to open a file.",
  "inputSchema": {
   "type": "object",
   "properties": {
    "x": {
     "type": "integer",
     "description": "Click x in pixels; omit both x and y to click at the current cursor position."
    },
    "y": {
     "type": "integer",
     "description": "Click y in pixels; omit both x and y to click at the current cursor position."
    },
    "button": {
     "type": "string",
     "description": "Mouse button to click (default left). Middle click is unavailable on macOS.",
     "enum": [
      "left",
      "right",
      "middle"
     ],
     "default": "left"
    },
    "double": {
     "type": "boolean",
     "description": "True for a double-click, e.g. opening files/icons (default false).",
     "default": false
    },
    "coord_space": {
     "type": "string",
     "description": "Coordinate space for x/y fields on Windows: 'pixel' (default) or 'norm1000' (0-1000 scaled to the virtual screen). Ignored on Linux/macOS, which always use pixels.",
     "enum": [
      "pixel",
      "norm1000"
     ],
     "default": "pixel"
    },
    "return_screenshot": {
     "type": "boolean",
     "description": "Windows only: append a JPEG screenshot after the action so you can verify the result (default true). Set false to save tokens when chaining actions; ignored on Linux/macOS.",
     "default": true
    }
   },
   "additionalProperties": false
  },
  "annotations": {
   "title": "Click the mouse",
   "readOnlyHint": false,
   "destructiveHint": false,
   "idempotentHint": false,
   "openWorldHint": false
  },
  "outputSchema": {
   "type": "object",
   "properties": {
    "ok": {
     "type": "boolean",
     "description": "True when the click was sent."
    },
    "button": {
     "type": "string",
     "description": "Button clicked.",
     "enum": [
      "left",
      "right",
      "middle"
     ]
    },
    "double": {
     "type": "boolean",
     "description": "Whether it was a double-click."
    }
   },
   "required": [
    "ok"
   ]
  }
 },
 {
  "name": "drag",
  "title": "Drag with the mouse",
  "description": "Press the left mouse button at (x1,y1), move to (x2,y2) and release: drag files, sliders, selections and window edges. Use click for simple activation and scroll for page scrolling. Control mode only, requires approval and controller turn; dropping can move/delete items in the target app, so screenshot before and after. Returns {ok:true}. Example: {\"x1\": 100, \"y1\": 200, \"x2\": 400, \"y2\": 200}.",
  "inputSchema": {
   "type": "object",
   "properties": {
    "x1": {
     "type": "integer",
     "description": "Drag start x in pixels."
    },
    "y1": {
     "type": "integer",
     "description": "Drag start y in pixels."
    },
    "x2": {
     "type": "integer",
     "description": "Drag end x in pixels."
    },
    "y2": {
     "type": "integer",
     "description": "Drag end y in pixels."
    },
    "coord_space": {
     "type": "string",
     "description": "Coordinate space for x/y fields on Windows: 'pixel' (default) or 'norm1000' (0-1000 scaled to the virtual screen). Ignored on Linux/macOS, which always use pixels.",
     "enum": [
      "pixel",
      "norm1000"
     ],
     "default": "pixel"
    },
    "return_screenshot": {
     "type": "boolean",
     "description": "Windows only: append a JPEG screenshot after the action so you can verify the result (default true). Set false to save tokens when chaining actions; ignored on Linux/macOS.",
     "default": true
    }
   },
   "additionalProperties": false,
   "required": [
    "x1",
    "y1",
    "x2",
    "y2"
   ]
  },
  "annotations": {
   "title": "Drag with the mouse",
   "readOnlyHint": false,
   "destructiveHint": false,
   "idempotentHint": false,
   "openWorldHint": false
  },
  "outputSchema": {
   "type": "object",
   "properties": {
    "ok": {
     "type": "boolean",
     "description": "True when the action completed."
    }
   },
   "required": [
    "ok"
   ]
  }
 },
 {
  "name": "scroll",
  "title": "Scroll the mouse wheel",
  "description": "Scroll the mouse wheel by a number of notches at the cursor or at x/y: positive scrolls up, negative down. Use to reveal off-screen content before screenshot; use key_press pageup/pagedown where wheel scrolling does not work (and on macOS, where scroll is unsupported). Control mode only, requires approval and controller turn. Returns {ok:true}. Example: {\"amount\": -5, \"x\": 640, \"y\": 400} scrolls down 5 notches over that point.",
  "inputSchema": {
   "type": "object",
   "properties": {
    "amount": {
     "type": "integer",
     "description": "Wheel notches: positive = up, negative = down, e.g. -5. Must be non-zero."
    },
    "x": {
     "type": "integer",
     "description": "Optional x to hover before scrolling; omit to scroll at the current cursor."
    },
    "y": {
     "type": "integer",
     "description": "Optional y to hover before scrolling."
    },
    "coord_space": {
     "type": "string",
     "description": "Coordinate space for x/y fields on Windows: 'pixel' (default) or 'norm1000' (0-1000 scaled to the virtual screen). Ignored on Linux/macOS, which always use pixels.",
     "enum": [
      "pixel",
      "norm1000"
     ],
     "default": "pixel"
    },
    "return_screenshot": {
     "type": "boolean",
     "description": "Windows only: append a JPEG screenshot after the action so you can verify the result (default true). Set false to save tokens when chaining actions; ignored on Linux/macOS.",
     "default": true
    }
   },
   "additionalProperties": false,
   "required": [
    "amount"
   ]
  },
  "annotations": {
   "title": "Scroll the mouse wheel",
   "readOnlyHint": false,
   "destructiveHint": false,
   "idempotentHint": false,
   "openWorldHint": false
  },
  "outputSchema": {
   "type": "object",
   "properties": {
    "ok": {
     "type": "boolean",
     "description": "True when the action completed."
    }
   },
   "required": [
    "ok"
   ]
  }
 },
 {
  "name": "type_text",
  "title": "Type text",
  "description": "Type Unicode text into the focused control as keystrokes (max 2000 characters per call). Use for form fields, documents and search boxes after click/window_focus puts focus in the right place; use clipboard_set + hotkey ctrl+v for long text, and shell_run/file_write for file contents instead of typing them. Control mode only, requires approval and controller turn; text goes to whatever has focus, so verify focus first and never type passwords the owner has not provided for this task. Audit-logged by length only. Returns {ok:true}. Example: {\"text\": \"hello world\"}.",
  "inputSchema": {
   "type": "object",
   "properties": {
    "text": {
     "type": "string",
     "description": "Exact text to type, including punctuation and newlines. Max 2000 characters.",
     "maxLength": 2000,
     "examples": [
      "hello world"
     ]
    },
    "return_screenshot": {
     "type": "boolean",
     "description": "Windows only: append a JPEG screenshot after the action so you can verify the result (default true). Set false to save tokens when chaining actions; ignored on Linux/macOS.",
     "default": true
    }
   },
   "additionalProperties": false,
   "required": [
    "text"
   ]
  },
  "annotations": {
   "title": "Type text",
   "readOnlyHint": false,
   "destructiveHint": false,
   "idempotentHint": false,
   "openWorldHint": false
  },
  "outputSchema": {
   "type": "object",
   "properties": {
    "ok": {
     "type": "boolean",
     "description": "True when the action completed."
    }
   },
   "required": [
    "ok"
   ]
  }
 },
 {
  "name": "key_press",
  "title": "Press one key",
  "description": "Press and release a single key such as enter, esc, tab, space, arrows, f5 or a single character. Use for confirming dialogs, navigation and shortcuts that are one key; use hotkey for modifier combinations and type_text for strings. Control mode only, requires approval and controller turn; enter/esc can confirm or cancel dialogs, so screenshot first when unsure. Returns {ok:true}. Example: {\"key\": \"enter\"}.",
  "inputSchema": {
   "type": "object",
   "properties": {
    "key": {
     "type": "string",
     "description": "Key name, case-insensitive: enter, esc, tab, space, backspace, delete, up/down/left/right, home, end, pageup, pagedown, f1-f12, or one character like 'a'.",
     "examples": [
      "enter",
      "esc",
      "f5"
     ]
    },
    "return_screenshot": {
     "type": "boolean",
     "description": "Windows only: append a JPEG screenshot after the action so you can verify the result (default true). Set false to save tokens when chaining actions; ignored on Linux/macOS.",
     "default": true
    }
   },
   "additionalProperties": false,
   "required": [
    "key"
   ]
  },
  "annotations": {
   "title": "Press one key",
   "readOnlyHint": false,
   "destructiveHint": false,
   "idempotentHint": false,
   "openWorldHint": false
  },
  "outputSchema": {
   "type": "object",
   "properties": {
    "ok": {
     "type": "boolean",
     "description": "True when the action completed."
    }
   },
   "required": [
    "ok"
   ]
  }
 },
 {
  "name": "hotkey",
  "title": "Press a key combination",
  "description": "Press a modifier key combination such as Ctrl+C, Ctrl+V, Alt+Tab or Cmd+S (win maps to Super/Command). Use for app shortcuts; use key_press for a single key and type_text for literal text. Control mode only, requires approval and controller turn; combinations like Ctrl+W/Alt+F4 close things, so check focus first. Returns {ok:true}. Example: {\"keys\": [\"ctrl\", \"c\"]} copies the selection.",
  "inputSchema": {
   "type": "object",
   "properties": {
    "keys": {
     "type": "array",
     "description": "Keys pressed together: modifiers (ctrl, alt, shift, cmd/win) plus exactly one main key, 1-5 items total.",
     "minItems": 1,
     "maxItems": 5,
     "items": {
      "type": "string"
     },
     "examples": [
      [
       "ctrl",
       "c"
      ]
     ]
    },
    "return_screenshot": {
     "type": "boolean",
     "description": "Windows only: append a JPEG screenshot after the action so you can verify the result (default true). Set false to save tokens when chaining actions; ignored on Linux/macOS.",
     "default": true
    }
   },
   "additionalProperties": false,
   "required": [
    "keys"
   ]
  },
  "annotations": {
   "title": "Press a key combination",
   "readOnlyHint": false,
   "destructiveHint": false,
   "idempotentHint": false,
   "openWorldHint": false
  },
  "outputSchema": {
   "type": "object",
   "properties": {
    "ok": {
     "type": "boolean",
     "description": "True when the action completed."
    }
   },
   "required": [
    "ok"
   ]
  }
 },
 {
  "name": "wait",
  "title": "Wait",
  "description": "Pause for a number of milliseconds (max 30000) to let an app load, an animation finish or a dialog appear. Prefer wait_for_window/wait_for_text when waiting for a specific thing, since they return as soon as it appears; use wait only for fixed short delays. No desktop side effect; requires approval (allowed in guide mode). Returns {ok:true} after the delay. Example: {\"ms\": 1500}.",
  "inputSchema": {
   "type": "object",
   "properties": {
    "ms": {
     "type": "integer",
     "description": "Delay in milliseconds, 0-30000.",
     "minimum": 0,
     "maximum": 30000,
     "examples": [
      1500
     ]
    }
   },
   "additionalProperties": false,
   "required": [
    "ms"
   ]
  },
  "annotations": {
   "title": "Wait",
   "readOnlyHint": false,
   "destructiveHint": false,
   "idempotentHint": true,
   "openWorldHint": false
  },
  "outputSchema": {
   "type": "object",
   "properties": {
    "ok": {
     "type": "boolean",
     "description": "True when the action completed."
    }
   },
   "required": [
    "ok"
   ]
  }
 },
 {
  "name": "window_list",
  "title": "List open windows",
  "description": "List visible windows (Windows/Linux) or running apps (macOS) with title, process, hwnd and bounds. Use to find the hwnd for window_focus/window_screenshot and to check whether an app is already open before open_app. Read-only; requires approval (allowed in guide mode). Returns {windows:[{hwnd,title,process,x,y,w,h}]}. Example: {} -> {\"windows\": [{\"hwnd\": 123456, \"title\": \"Notepad\", ...}]}.",
  "inputSchema": {
   "type": "object",
   "properties": {},
   "additionalProperties": false
  },
  "annotations": {
   "title": "List open windows",
   "readOnlyHint": true,
   "destructiveHint": false,
   "idempotentHint": false,
   "openWorldHint": false
  },
  "outputSchema": {
   "type": "object",
   "properties": {
    "windows": {
     "type": "array",
     "description": "Visible windows/apps with hwnd, title, process and bounds.",
     "items": {
      "type": "object"
     }
    }
   },
   "required": [
    "windows"
   ]
  }
 },
 {
  "name": "window_focus",
  "title": "Focus a window",
  "description": "Bring the window with the given hwnd (from window_list) to the foreground and give it keyboard focus. Use before type_text/key_press/hotkey so input lands in the right app; on macOS this is unsupported, use open_app with the app path instead. Control mode only, requires approval and controller turn. Returns {ok:true}, or an error if the window no longer exists (re-list windows). Example: {\"hwnd\": 123456}.",
  "inputSchema": {
   "type": "object",
   "properties": {
    "hwnd": {
     "type": "integer",
     "description": "Window handle id from window_list (hwnd field). Handles are only valid for the current desktop session; re-list windows if this fails."
    },
    "return_screenshot": {
     "type": "boolean",
     "description": "Windows only: append a JPEG screenshot after the action so you can verify the result (default true). Set false to save tokens when chaining actions; ignored on Linux/macOS.",
     "default": true
    }
   },
   "additionalProperties": false,
   "required": [
    "hwnd"
   ]
  },
  "annotations": {
   "title": "Focus a window",
   "readOnlyHint": false,
   "destructiveHint": false,
   "idempotentHint": false,
   "openWorldHint": false
  },
  "outputSchema": {
   "type": "object",
   "properties": {
    "ok": {
     "type": "boolean",
     "description": "True when the action completed."
    }
   },
   "required": [
    "ok"
   ]
  }
 },
 {
  "name": "uia_tree",
  "title": "Inspect UI Automation tree (Windows)",
  "description": "Windows only: return the UI Automation element tree of the foreground window (names, control types, bounds) up to a depth. Use to find exact control names for uia_invoke/wait_for_text when screenshot coordinates are ambiguous; on Linux/macOS it returns an unsupported error, use screenshot + coordinates there. Read-only; requires approval. Returns a nested {name, type, bounds, children} tree. Example: {\"depth\": 4}.",
  "inputSchema": {
   "type": "object",
   "properties": {
    "depth": {
     "type": "integer",
     "description": "Maximum tree depth, 1-6 (default 4). Deeper is slower and noisier.",
     "minimum": 1,
     "maximum": 6,
     "default": 4
    }
   },
   "additionalProperties": false
  },
  "annotations": {
   "title": "Inspect UI Automation tree (Windows)",
   "readOnlyHint": true,
   "destructiveHint": false,
   "idempotentHint": false,
   "openWorldHint": false
  },
  "outputSchema": {
   "type": "object",
   "properties": {
    "name": {
     "type": "string",
     "description": "Foreground window / root element name."
    },
    "children": {
     "type": "array",
     "description": "Child UI elements, nested.",
     "items": {
      "type": "object"
     }
    }
   }
  }
 },
 {
  "name": "uia_invoke",
  "title": "Invoke a UI element by name (Windows)",
  "description": "Windows only: invoke (activate) the UI Automation element with the exact name in the foreground window, falling back to clicking its centre. Use for named buttons/menu items from uia_tree when pixel coordinates may shift; use click for unnamed/canvas UI. Control mode only, requires approval and controller turn; invoking can trigger destructive actions, so confirm the element name first. On Linux/macOS returns unsupported. Returns {ok, via: invoke|click}. Example: {\"name\": \"Save\"}.",
  "inputSchema": {
   "type": "object",
   "properties": {
    "name": {
     "type": "string",
     "description": "Exact accessible name of the element, as shown by uia_tree, e.g. 'Save'. Case-sensitive.",
     "examples": [
      "Save"
     ]
    },
    "return_screenshot": {
     "type": "boolean",
     "description": "Windows only: append a JPEG screenshot after the action so you can verify the result (default true). Set false to save tokens when chaining actions; ignored on Linux/macOS.",
     "default": true
    }
   },
   "additionalProperties": false,
   "required": [
    "name"
   ]
  },
  "annotations": {
   "title": "Invoke a UI element by name (Windows)",
   "readOnlyHint": false,
   "destructiveHint": false,
   "idempotentHint": false,
   "openWorldHint": false
  },
  "outputSchema": {
   "type": "object",
   "properties": {
    "ok": {
     "type": "boolean",
     "description": "True when invoked."
    },
    "via": {
     "type": "string",
     "description": "invoke (UIA pattern) or click (centre-click fallback).",
     "enum": [
      "invoke",
      "click"
     ]
    }
   },
   "required": [
    "ok"
   ]
  }
 },
 {
  "name": "clipboard_get",
  "title": "Read clipboard text",
  "description": "Return the current clipboard text. Use after hotkey ctrl+c to read a selection, or to check what the owner copied for you; do not use it to snoop unrelated clipboard contents. Privacy: requires approval, control mode, and by owner setting usually only the controlling agent may read it; contents may be sensitive and are not audit-logged. Returns {text}. Example: {} -> {\"text\": \"copied text\"}.",
  "inputSchema": {
   "type": "object",
   "properties": {},
   "additionalProperties": false
  },
  "annotations": {
   "title": "Read clipboard text",
   "readOnlyHint": true,
   "destructiveHint": false,
   "idempotentHint": false,
   "openWorldHint": false
  },
  "outputSchema": {
   "type": "object",
   "properties": {
    "text": {
     "type": "string",
     "description": "Clipboard text, empty string if none/non-text."
    }
   },
   "required": [
    "text"
   ]
  }
 },
 {
  "name": "clipboard_set",
  "title": "Set clipboard text",
  "description": "Replace the clipboard contents with text (max 10000 characters), typically followed by hotkey ctrl+v to paste. Use for long or exact text that type_text would mangle; remember it overwrites whatever the owner had copied. Control mode only, requires approval and controller turn, subject to the owner's clipboard setting. Returns {ok:true}. Example: {\"text\": \"https://example.com\"}.",
  "inputSchema": {
   "type": "object",
   "properties": {
    "text": {
     "type": "string",
     "description": "Text to place on the clipboard. Max 10000 characters.",
     "maxLength": 10000
    }
   },
   "additionalProperties": false,
   "required": [
    "text"
   ]
  },
  "annotations": {
   "title": "Set clipboard text",
   "readOnlyHint": false,
   "destructiveHint": false,
   "idempotentHint": false,
   "openWorldHint": false
  },
  "outputSchema": {
   "type": "object",
   "properties": {
    "ok": {
     "type": "boolean",
     "description": "True when the action completed."
    }
   },
   "required": [
    "ok"
   ]
  }
 },
 {
  "name": "batch_actions",
  "title": "Run a sequence of actions",
  "description": "Run 1-50 tool calls in order in one request (e.g. click, type_text, key_press) and return all results, with a final screenshot on Windows. Use for predictable multi-step input to save round-trips; use single calls when each step depends on seeing the previous result. Safety: every action is checked as if called directly (approval, guide mode, controller turn); session, guide_show, admin and nested batch_actions are refused inside a batch, and a failure stops the sequence. Returns {results:[...]} in action order. Example: {\"actions\":[{\"tool\":\"click\",\"arguments\":{\"x\":100,\"y\":50}},{\"tool\":\"type_text\",\"arguments\":{\"text\":\"hi\"}}]}.",
  "inputSchema": {
   "type": "object",
   "properties": {
    "actions": {
     "type": "array",
     "description": "Ordered actions, each {tool, arguments} using this server's tool names. 1-50 items.",
     "minItems": 1,
     "maxItems": 50,
     "items": {
      "type": "object",
      "additionalProperties": false,
      "properties": {
       "tool": {
        "type": "string",
        "description": "Tool name to call, e.g. click. Session/admin/guide_show/batch_actions are not allowed."
       },
       "arguments": {
        "type": "object",
        "description": "Arguments object for that tool, same schema as a direct call."
       }
      },
      "required": [
       "tool"
      ]
     }
    },
    "return_screenshot": {
     "type": "boolean",
     "description": "Windows only: append a screenshot after the last action (default true).",
     "default": true
    }
   },
   "additionalProperties": false,
   "required": [
    "actions"
   ]
  },
  "annotations": {
   "title": "Run a sequence of actions",
   "readOnlyHint": false,
   "destructiveHint": false,
   "idempotentHint": false,
   "openWorldHint": false
  },
  "outputSchema": {
   "type": "object",
   "properties": {
    "results": {
     "type": "array",
     "description": "Per-action results in order.",
     "items": {
      "type": "object"
     }
    }
   },
   "required": [
    "results"
   ]
  }
 },
 {
  "name": "wait_for_text",
  "title": "Wait for UI text (Windows)",
  "description": "Windows only: poll the foreground window's UI Automation tree until an element with the exact name appears or the timeout expires. Use after opening a dialog/menu instead of a fixed wait; use wait_for_window for new windows and screenshot polling on Linux/macOS (unsupported there). Read-only; requires approval. Returns {found, name} or {found:false} on timeout (not an error). Example: {\"text\": \"Save\", \"timeout_ms\": 5000}.",
  "inputSchema": {
   "type": "object",
   "properties": {
    "text": {
     "type": "string",
     "description": "Exact accessible element name to wait for, e.g. 'Save'.",
     "examples": [
      "Save"
     ]
    },
    "timeout_ms": {
     "type": "integer",
     "description": "Maximum time to wait in milliseconds before giving up (default 10000, capped at 60000).",
     "minimum": 0,
     "maximum": 60000,
     "default": 10000
    }
   },
   "additionalProperties": false,
   "required": [
    "text"
   ]
  },
  "annotations": {
   "title": "Wait for UI text (Windows)",
   "readOnlyHint": true,
   "destructiveHint": false,
   "idempotentHint": false,
   "openWorldHint": false
  },
  "outputSchema": {
   "type": "object",
   "properties": {
    "found": {
     "type": "boolean",
     "description": "Whether the element appeared before timeout."
    }
   },
   "required": [
    "found"
   ]
  }
 },
 {
  "name": "wait_for_window",
  "title": "Wait for a window title",
  "description": "Poll the window list until a window whose title contains the given text appears or the timeout expires. Use after open_app or an action that opens a dialog, instead of a fixed wait; use wait_for_text (Windows) for controls inside a window. Read-only; requires approval. Returns {found:true, window} or {found:false} on timeout (not an error). Example: {\"title\": \"Notepad\", \"timeout_ms\": 10000}.",
  "inputSchema": {
   "type": "object",
   "properties": {
    "title": {
     "type": "string",
     "description": "Case-insensitive substring of the window title, e.g. 'Notepad'.",
     "examples": [
      "Notepad"
     ]
    },
    "timeout_ms": {
     "type": "integer",
     "description": "Maximum time to wait in milliseconds before giving up (default 10000, capped at 60000).",
     "minimum": 0,
     "maximum": 60000,
     "default": 10000
    }
   },
   "additionalProperties": false,
   "required": [
    "title"
   ]
  },
  "annotations": {
   "title": "Wait for a window title",
   "readOnlyHint": true,
   "destructiveHint": false,
   "idempotentHint": false,
   "openWorldHint": false
  },
  "outputSchema": {
   "type": "object",
   "properties": {
    "found": {
     "type": "boolean",
     "description": "Whether a matching window appeared before timeout."
    },
    "window": {
     "type": "object",
     "description": "The matched window (hwnd/title/process/bounds) when found."
    }
   },
   "required": [
    "found"
   ]
  }
 },
 {
  "name": "open_app",
  "title": "Open an app or file",
  "description": "Open an application or file by absolute path with the OS default handler (no shell involved), e.g. launching Notepad or a document. Use window_list first to avoid duplicate instances, and shell_run when you need command-line arguments or output. Control mode only, requires approval and controller turn; audit-logged; opening executables runs code as the owner (non-admin), so only open paths the task calls for. Returns {ok:true} once launched (use wait_for_window to confirm). Example: {\"path\": \"C:\\\\Windows\\\\System32\\\\notepad.exe\"}.",
  "inputSchema": {
   "type": "object",
   "properties": {
    "path": {
     "type": "string",
     "description": "Absolute path on the owner's machine (e.g. C:\\Users\\owner\\notes.txt on Windows, /home/owner/notes.txt on Linux, /Users/owner/notes.txt on macOS). '~' is expanded on Linux/macOS."
    },
    "return_screenshot": {
     "type": "boolean",
     "description": "Windows only: append a JPEG screenshot after the action so you can verify the result (default true). Set false to save tokens when chaining actions; ignored on Linux/macOS.",
     "default": true
    }
   },
   "additionalProperties": false,
   "required": [
    "path"
   ]
  },
  "annotations": {
   "title": "Open an app or file",
   "readOnlyHint": false,
   "destructiveHint": false,
   "idempotentHint": false,
   "openWorldHint": false
  },
  "outputSchema": {
   "type": "object",
   "properties": {
    "ok": {
     "type": "boolean",
     "description": "True when the action completed."
    }
   },
   "required": [
    "ok"
   ]
  }
 },
 {
  "name": "shell_run",
  "title": "Run a shell command",
  "description": "Run a non-admin shell command (PowerShell on Windows, /bin/sh on Linux/macOS) and return exit code, stdout and stderr. Use for system info, file operations and CLI tools; prefer file_* tools for simple file access and open_app for GUI apps. Safety: control mode + approval required, audit-logged, elevation (sudo/RunAs) is blocked (use the admin_* flow on Windows), and commands matching the owner's dangerous-pattern list need extra on-screen approval unless the owner set don't-ask-again for this agent. Output is capped at 20000 characters per stream. Returns {exit, stdout, stderr} or {exit:null, timeout:true, stdout}. Example: {\"command\": \"Get-Date\"} on Windows, {\"command\": \"ls ~/Documents\"} on Linux/macOS.",
  "inputSchema": {
   "type": "object",
   "properties": {
    "command": {
     "type": "string",
     "description": "Complete command line for the platform shell. Quote paths with spaces. No sudo/elevation; dangerous patterns trigger an owner approval popup.",
     "examples": [
      "ls ~/Documents",
      "Get-ChildItem $HOME\\Documents"
     ]
    },
    "timeout_ms": {
     "type": "integer",
     "description": "Kill the command after this many milliseconds (default 60000, capped at 120000).",
     "minimum": 0,
     "maximum": 120000,
     "default": 60000
    },
    "cwd": {
     "type": "string",
     "description": "Working directory for the command; defaults to the server's directory. Use an absolute path."
    }
   },
   "additionalProperties": false,
   "required": [
    "command"
   ]
  },
  "annotations": {
   "title": "Run a shell command",
   "readOnlyHint": false,
   "destructiveHint": true,
   "idempotentHint": false,
   "openWorldHint": false
  },
  "outputSchema": {
   "type": "object",
   "properties": {
    "exit": {
     "type": "integer",
     "description": "Process exit code, null on timeout."
    },
    "stdout": {
     "type": "string",
     "description": "Standard output, capped at 20000 characters."
    },
    "stderr": {
     "type": "string",
     "description": "Standard error, capped at 20000 characters."
    },
    "timeout": {
     "type": "boolean",
     "description": "True if the command was killed for exceeding timeout_ms."
    }
   }
  }
 },
 {
  "name": "file_list",
  "title": "List a directory",
  "description": "List up to 500 entries of a directory with name, type, size and modified time. Use to explore before file_read/file_write and to confirm a file exists; use shell_run only for recursive search or filtering. Read-only; requires approval, control mode. Returns {path, entries:[{name, dir/type, size}]}. Example: {\"path\": \"/home/owner/Documents\"}.",
  "inputSchema": {
   "type": "object",
   "properties": {
    "path": {
     "type": "string",
     "description": "Absolute path on the owner's machine (e.g. C:\\Users\\owner\\notes.txt on Windows, /home/owner/notes.txt on Linux, /Users/owner/notes.txt on macOS). '~' is expanded on Linux/macOS."
    }
   },
   "additionalProperties": false,
   "required": [
    "path"
   ]
  },
  "annotations": {
   "title": "List a directory",
   "readOnlyHint": true,
   "destructiveHint": false,
   "idempotentHint": true,
   "openWorldHint": false
  },
  "outputSchema": {
   "type": "object",
   "properties": {
    "path": {
     "type": "string",
     "description": "Directory that was listed."
    },
    "entries": {
     "type": "array",
     "description": "Entries (max 500) with name, dir/type and size.",
     "items": {
      "type": "object"
     }
    }
   },
   "required": [
    "entries"
   ]
  }
 },
 {
  "name": "file_read",
  "title": "Read a text file",
  "description": "Read a text file (up to 1 MB) and return its content; binary files are refused. Use for configs, notes and logs; use file_list first if unsure of the name, and shell_run for searching inside many files. Read-only; requires approval, control mode; contents may be private, read only what the task needs. Returns {path, content}. Example: {\"path\": \"/home/owner/notes.txt\"}.",
  "inputSchema": {
   "type": "object",
   "properties": {
    "path": {
     "type": "string",
     "description": "Absolute path on the owner's machine (e.g. C:\\Users\\owner\\notes.txt on Windows, /home/owner/notes.txt on Linux, /Users/owner/notes.txt on macOS). '~' is expanded on Linux/macOS."
    },
    "max_bytes": {
     "type": "integer",
     "description": "Read at most this many bytes from the start (default and cap 1000000).",
     "minimum": 1,
     "maximum": 1000000,
     "default": 1000000
    }
   },
   "additionalProperties": false,
   "required": [
    "path"
   ]
  },
  "annotations": {
   "title": "Read a text file",
   "readOnlyHint": true,
   "destructiveHint": false,
   "idempotentHint": true,
   "openWorldHint": false
  },
  "outputSchema": {
   "type": "object",
   "properties": {
    "path": {
     "type": "string",
     "description": "File that was read."
    },
    "content": {
     "type": "string",
     "description": "File text (truncated at max_bytes)."
    }
   },
   "required": [
    "content"
   ]
  }
 },
 {
  "name": "file_write",
  "title": "Write a text file",
  "description": "Write or append text to a file (max 1 MB per call), creating parent folders only when create_parent=true. Use for notes, configs and generated documents; read the file first before overwriting, and prefer append for logs. Safety: control mode + approval, audit-logged, system directories (Windows/Program Files, /etc, /usr, ...) are blocked and need the admin flow; overwriting is destructive and not undoable. Returns {ok, path}. Example: {\"path\": \"/home/owner/notes.txt\", \"content\": \"hello\\n\", \"append\": true}.",
  "inputSchema": {
   "type": "object",
   "properties": {
    "path": {
     "type": "string",
     "description": "Absolute path on the owner's machine (e.g. C:\\Users\\owner\\notes.txt on Windows, /home/owner/notes.txt on Linux, /Users/owner/notes.txt on macOS). '~' is expanded on Linux/macOS."
    },
    "content": {
     "type": "string",
     "description": "Exact text to write. Max 1000000 characters; split larger content into appends.",
     "maxLength": 1000000
    },
    "append": {
     "type": "boolean",
     "description": "True to append to the existing file, false (default) to replace it entirely.",
     "default": false
    },
    "create_parent": {
     "type": "boolean",
     "description": "True to create missing parent directories (default false, missing parents error).",
     "default": false
    }
   },
   "additionalProperties": false,
   "required": [
    "path",
    "content"
   ]
  },
  "annotations": {
   "title": "Write a text file",
   "readOnlyHint": false,
   "destructiveHint": true,
   "idempotentHint": false,
   "openWorldHint": false
  },
  "outputSchema": {
   "type": "object",
   "properties": {
    "ok": {
     "type": "boolean",
     "description": "True when written."
    },
    "path": {
     "type": "string",
     "description": "File written."
    }
   },
   "required": [
    "ok"
   ]
  }
 },
 {
  "name": "file_delete",
  "title": "Delete a file or folder",
  "description": "Delete a file or folder to the Recycle Bin/Trash by default, or permanently when permanent=true. Use only for paths the owner asked to remove; verify with file_list first and prefer the trash (recoverable) over permanent. Safety: control mode + approval, audit-logged, system directories are blocked; permanent deletion is irreversible. Returns {ok:true}. Example: {\"path\": \"/home/owner/Downloads/old.zip\"}.",
  "inputSchema": {
   "type": "object",
   "properties": {
    "path": {
     "type": "string",
     "description": "Absolute path on the owner's machine (e.g. C:\\Users\\owner\\notes.txt on Windows, /home/owner/notes.txt on Linux, /Users/owner/notes.txt on macOS). '~' is expanded on Linux/macOS."
    },
    "permanent": {
     "type": "boolean",
     "description": "False (default) moves to Recycle Bin/Trash; true deletes permanently and cannot be undone.",
     "default": false
    }
   },
   "additionalProperties": false,
   "required": [
    "path"
   ]
  },
  "annotations": {
   "title": "Delete a file or folder",
   "readOnlyHint": false,
   "destructiveHint": true,
   "idempotentHint": false,
   "openWorldHint": false
  },
  "outputSchema": {
   "type": "object",
   "properties": {
    "ok": {
     "type": "boolean",
     "description": "True when the action completed."
    }
   },
   "required": [
    "ok"
   ]
  }
 },
 {
  "name": "process_list",
  "title": "List processes",
  "description": "List up to 500 running processes sorted by memory use, with pid, name and memory. Use to check whether an app is running or hung before process_kill/open_app; use window_list for visible windows. Read-only; requires approval, control mode. Returns {processes:[{pid, name, rss_kb/memory}]}. Example: {}.",
  "inputSchema": {
   "type": "object",
   "properties": {},
   "additionalProperties": false
  },
  "annotations": {
   "title": "List processes",
   "readOnlyHint": true,
   "destructiveHint": false,
   "idempotentHint": false,
   "openWorldHint": false
  },
  "outputSchema": {
   "type": "object",
   "properties": {
    "processes": {
     "type": "array",
     "description": "Processes (max 500) sorted by memory, with pid and name.",
     "items": {
      "type": "object"
     }
    }
   },
   "required": [
    "processes"
   ]
  }
 },
 {
  "name": "process_kill",
  "title": "Kill a process",
  "description": "Terminate a non-admin process by pid from process_list (SIGTERM on Linux/macOS). Use only for hung/unwanted apps the owner wants closed; prefer closing the window normally so the app can save. Safety: control mode + approval, audit-logged, critical system processes and the server itself are refused; unsaved work in the target may be lost. Returns {ok:true}. Example: {\"pid\": 4321}.",
  "inputSchema": {
   "type": "object",
   "properties": {
    "pid": {
     "type": "integer",
     "description": "Process id from process_list. Must be > 1 and not the standby-cua server itself.",
     "minimum": 2,
     "examples": [
      4321
     ]
    }
   },
   "additionalProperties": false,
   "required": [
    "pid"
   ]
  },
  "annotations": {
   "title": "Kill a process",
   "readOnlyHint": false,
   "destructiveHint": true,
   "idempotentHint": false,
   "openWorldHint": false
  },
  "outputSchema": {
   "type": "object",
   "properties": {
    "ok": {
     "type": "boolean",
     "description": "True when the action completed."
    }
   },
   "required": [
    "ok"
   ]
  }
 },
 {
  "name": "admin_request",
  "title": "Request one-time admin (Windows)",
  "description": "Windows only: request one-time administrator rights for one exact app path or one exact shell command. Shows the owner a popup with target + reason (default No, 5-second cooldown before Yes); a Yes creates a single-use grant bound to that exact target, valid 10 minutes, consumed by admin_run, and the owner still presses the UAC prompt. Use only when a task truly needs elevation and shell_run/open_app (non-admin) cannot do it; never request broad or vague targets. On Linux/macOS returns unsupported (owner runs sudo themselves). Returns {granted, hash, expires, single_use} or pending/denied note. Example: {\"kind\":\"app\",\"target\":\"C:\\\\Tools\\\\setup.exe\",\"reason\":\"install the printer driver\"}.",
  "inputSchema": {
   "type": "object",
   "properties": {
    "kind": {
     "type": "string",
     "description": "app = run one executable elevated; shell = run one PowerShell command elevated.",
     "enum": [
      "app",
      "shell"
     ]
    },
    "target": {
     "type": "string",
     "description": "Exact absolute app path (kind=app) or exact command line (kind=shell). The grant only works for this exact string."
    },
    "reason": {
     "type": "string",
     "description": "Plain-language reason shown to the owner in the popup, e.g. 'install the printer driver'."
    }
   },
   "additionalProperties": false,
   "required": [
    "kind",
    "target",
    "reason"
   ]
  },
  "annotations": {
   "title": "Request one-time admin (Windows)",
   "readOnlyHint": false,
   "destructiveHint": false,
   "idempotentHint": false,
   "openWorldHint": false
  },
  "outputSchema": {
   "type": "object",
   "properties": {
    "granted": {
     "type": "boolean",
     "description": "Whether a one-time grant was created."
    },
    "hash": {
     "type": "string",
     "description": "Grant hash binding kind+target, needed for admin_approve_chat."
    },
    "expires": {
     "type": "string",
     "description": "Grant expiry time (10 minutes)."
    },
    "pending": {
     "type": "boolean",
     "description": "True while waiting for the owner popup decision."
    }
   }
  }
 },
 {
  "name": "admin_approve_chat",
  "title": "Record chat admin approval (Windows)",
  "description": "Windows only: record that the owner approved this exact admin target in chat, creating the same single-use 10-minute grant as the admin_request popup. Use only after admin_request returned a hash and the owner explicitly approved that exact kind+target in conversation; never to approve yourself. The owner still presses UAC in admin_run. On Linux/macOS returns unsupported. Returns {granted:true, hash, expires, single_use:true}. Example: {\"kind\":\"app\",\"target\":\"C:\\\\Tools\\\\setup.exe\",\"hash\":\"<from admin_request>\"}.",
  "inputSchema": {
   "type": "object",
   "properties": {
    "kind": {
     "type": "string",
     "description": "Must match the admin_request kind.",
     "enum": [
      "app",
      "shell"
     ]
    },
    "target": {
     "type": "string",
     "description": "Must match the exact admin_request target string."
    },
    "hash": {
     "type": "string",
     "description": "Hash returned by admin_request for this kind+target."
    },
    "reason": {
     "type": "string",
     "description": "Optional reason recorded in the audit log."
    }
   },
   "additionalProperties": false,
   "required": [
    "kind",
    "target",
    "hash"
   ]
  },
  "annotations": {
   "title": "Record chat admin approval (Windows)",
   "readOnlyHint": false,
   "destructiveHint": false,
   "idempotentHint": false,
   "openWorldHint": false
  },
  "outputSchema": {
   "type": "object",
   "properties": {
    "granted": {
     "type": "boolean",
     "description": "True when the grant was created."
    },
    "hash": {
     "type": "string",
     "description": "Grant hash."
    },
    "expires": {
     "type": "string",
     "description": "Grant expiry time (10 minutes)."
    },
    "single_use": {
     "type": "boolean",
     "description": "Always true; grant is consumed by one admin_run."
    }
   }
  }
 },
 {
  "name": "admin_run",
  "title": "Run with one-time admin grant (Windows)",
  "description": "Windows only: consume a one-time admin grant (from admin_request popup Yes or admin_approve_chat) to run that exact app/command elevated via RunAs; the owner still sees and presses the Windows UAC prompt, and the grant is deleted whether or not UAC is accepted. Use immediately after a grant is created (10-minute expiry) with the identical kind+target; use open_app/shell_run for anything non-admin. On Linux/macOS returns unsupported. Returns {ok, kind, target, note}. Example: {\"kind\":\"app\",\"target\":\"C:\\\\Tools\\\\setup.exe\"}.",
  "inputSchema": {
   "type": "object",
   "properties": {
    "kind": {
     "type": "string",
     "description": "Must match the granted kind.",
     "enum": [
      "app",
      "shell"
     ]
    },
    "target": {
     "type": "string",
     "description": "Must match the granted exact app path or command line."
    }
   },
   "additionalProperties": false,
   "required": [
    "kind",
    "target"
   ]
  },
  "annotations": {
   "title": "Run with one-time admin grant (Windows)",
   "readOnlyHint": false,
   "destructiveHint": true,
   "idempotentHint": false,
   "openWorldHint": false
  },
  "outputSchema": {
   "type": "object",
   "properties": {
    "ok": {
     "type": "boolean",
     "description": "True when the elevated launch was started (UAC still the owner's)."
    },
    "kind": {
     "type": "string",
     "description": "app or shell.",
     "enum": [
      "app",
      "shell"
     ]
    },
    "target": {
     "type": "string",
     "description": "Target that was launched."
    },
    "note": {
     "type": "string",
     "description": "Reminder that UAC is the owner's and the grant was consumed."
    }
   },
   "required": [
    "ok"
   ]
  }
 }
]
'@
# Audit retention: text-only, prune lines older than settings.auditDays (default 30).
try {
  if (Test-Path $auditFile) {
    $cutoff=(Get-Date).ToUniversalTime().AddDays(-[int](Get-Settings).auditDays)
    $kept=@(Get-Content $auditFile | Where-Object { try { [datetime]::Parse(($_ -split ' ')[0]).ToUniversalTime() -gt $cutoff } catch { $true } })
    Set-Content $auditFile $kept -Encoding utf8
  }
} catch {}
$listener = [System.Net.HttpListener]::new()
$listener.Prefixes.Add("http://${Bind}:${Port}/")
$listener.Start()
Write-Host "standby-cua MCP v$Version on http://${Bind}:${Port}/mcp (LOCKED until the owner approves)"
Audit 'server_start' "v$Version port=$Port"
while ($listener.IsListening) {
  try { $ctx=$listener.GetContext() } catch { Start-Sleep -Milliseconds 200; continue }
  $req=$ctx.Request; $res=$ctx.Response
  try {
    if ($req.Url.AbsolutePath -eq '/health') {
      $hb=[Text.Encoding]::UTF8.GetBytes((@{ok=$true;version=$Version;approved=(Test-AnyApproved);tunnel=(Get-TunnelInfo)} | ConvertTo-Json -Compress))
      $res.ContentType='application/json'; $res.OutputStream.Write($hb,0,$hb.Length); $res.Close(); continue }
    if ($req.Url.AbsolutePath -eq '/pair') {
      # Exchange 6-digit pairing code (GUI Add agent; 10-min, one-time,
      # invalid after 5 wrong attempts) for a permanent per-agent token.
      $pbody=[IO.StreamReader]::new($req.InputStream).ReadToEnd()
      $pin=$pbody | ConvertFrom-Json
      $code=[string]$pin.code; $agentName=[string]$pin.agent_name
      if ($code -notmatch '^\d{6}$') { $res.StatusCode=400; throw 'code must be 6 digits' }
      if (-not $agentName -or $agentName.Length -gt 60) { $res.StatusCode=400; throw 'agent_name required, cap 60' }
      $pair=Read-JsonFile $pairingFile $null
      if (-not $pair) { $res.StatusCode=401; throw 'no pairing code active: owner clicks Add agent in GUI' }
      if ([datetime]::Parse([string]$pair.expires).ToUniversalTime() -le (Get-Date).ToUniversalTime()) {
        Remove-Item $pairingFile -Force -ErrorAction SilentlyContinue; $res.StatusCode=401; throw 'pairing code expired (10 min)' }
      if ((Get-Sha256Hex ($pair.salt + ':' + $code)) -ne $pair.codeHash) {
        $pair.attempts=[int]$pair.attempts+1
        if ($pair.attempts -ge 5) { Remove-Item $pairingFile -Force -ErrorAction SilentlyContinue
          Audit 'pair' "code invalidated after 5 wrong attempts (name=$agentName)"
          $res.StatusCode=401; throw 'pairing code invalidated after 5 wrong attempts' }
        Write-JsonFile $pairingFile $pair
        $res.StatusCode=401; throw "wrong pairing code (attempt $($pair.attempts)/5)" }
      Remove-Item $pairingFile -Force -ErrorAction SilentlyContinue
      $rng=[System.Security.Cryptography.RandomNumberGenerator]::Create()
      $buf=New-Object byte[] 32; $rng.GetBytes($buf)
      $agentToken=([BitConverter]::ToString($buf)).Replace('-','').ToLower()
      $agentId=[guid]::NewGuid().ToString('N').Substring(0,12)
      $agents=@(Get-Agents)  # Q50: unlimited paired agents, no cap
      $agentName=Get-UniqueAgentName $agentName $agents
      $agents += [pscustomobject]@{ id=$agentId; name=$agentName; tokenHash=(Get-Sha256Hex $agentToken);
        created=(Get-Date).ToUniversalTime().ToString('o'); approvalMode='none'; approvedUntil=$null;
        adminAlways=$false; dangerousDontAsk=$false }
      Save-Agents $agents
      Audit 'pair' "agent paired name=$agentName id=$agentId"
      $pb=[Text.Encoding]::UTF8.GetBytes((@{ok=$true;agent_id=$agentId;agent_name=$agentName;token=$agentToken;
        note='store token in secret store; send as X-CUA-Token; still LOCKED until owner approves session_request'; tunnel=(Get-TunnelInfo)} | ConvertTo-Json -Compress))
      $res.ContentType='application/json'; $res.OutputStream.Write($pb,0,$pb.Length); $res.Close(); continue }
    if ($req.Url.AbsolutePath -ne '/mcp') { $res.StatusCode=404; throw 'POST /mcp or /pair only' }
    $script:currentAgent = Resolve-Agent $req.Headers['X-CUA-Token']
    if (-not $script:currentAgent) { $res.StatusCode=401; throw 'bad token: pair first (GUI Add agent -> 6-digit code -> POST /pair)' }
    $body=[IO.StreamReader]::new($req.InputStream).ReadToEnd()
    $rpc=$body | ConvertFrom-Json
    if ($rpc.method -like 'notifications/*') { $res.StatusCode=202; $res.Close(); continue }
    $result=$null; $err=$null; $script:rawToolsList=$false
    try {
      switch ($rpc.method) {
        'initialize' { $ti=Get-TunnelInfo; $result=@{protocolVersion='2025-03-26';capabilities=@{tools=@{}};serverInfo=@{name='standby-cua';version=$Version};instructions=('Locked until owner approves. Tunnel mode='+$ti.mode+' url='+$ti.url+'. '+$ti.note)} }
        'ping' { $result=@{} }
        'tools/list' { $script:rawToolsList=$true }
        'tools/call' {
          $tn=[string]$rpc.params.name; Audit $tn ''
          $r=Invoke-Tool $tn $rpc.params.arguments $script:currentAgent
          if ($r -is [hashtable] -and $r.ContainsKey('image')) {
            $result=@{content=@(@{type='image';data=$r.image;mimeType=$r.mime},@{type='text';text=($r | Select-Object -ExcludeProperty image | ConvertTo-Json -Compress -Depth 6)})}
          } else {
            $content=@(@{type='text';text=($r | ConvertTo-Json -Compress -Depth 8)})
            $wantShot = $true
            if ($rpc.params.arguments -and $null -ne $rpc.params.arguments.return_screenshot) { $wantShot=[bool]$rpc.params.arguments.return_screenshot }
            if ($wantShot -and $tn -notin @('session_status','session_request','session_approve_chat','session_revoke','screen_info','cursor_pos','window_list','clipboard_get','uia_tree','shell_run','file_list','file_read','file_write','file_delete','process_list','process_kill','admin_request','admin_approve_chat','admin_run') -and (Test-AgentApproved $script:currentAgent)) {
              Start-Sleep -Milliseconds 250
              $content += @{type='image';data=(Get-Shot $null $null $null $null $null 70 1280);mimeType='image/jpeg'}
            }
            $result=@{content=$content}
          }
        }
        default { throw "unknown method: $($rpc.method)" }
      }
    } catch { $err=@{code=-32000;message=$_.Exception.Message} }
    if ($script:rawToolsList -and -not $err) {
      # Splice the raw tool-definitions JSON: ConvertTo-Json -Depth truncates
      # the deeply nested schemas (CI protocol test failure on v0.2.4).
      $idJson = if ($null -eq $rpc.id) { 'null' } else { $rpc.id | ConvertTo-Json -Compress }
      $bytes=[Text.Encoding]::UTF8.GetBytes('{"jsonrpc":"2.0","id":'+$idJson+',"result":{"tools":'+$ToolsRaw+'}}')
    } else {
      $out=@{jsonrpc='2.0';id=$rpc.id}
      if ($err) { $out.error=$err } else { $out.result=$result }
      $bytes=[Text.Encoding]::UTF8.GetBytes(($out | ConvertTo-Json -Compress -Depth 32))
    }
    $res.ContentLength64=$bytes.Length
    $res.KeepAlive=$true; $res.Headers.Add('Connection','keep-alive'); $res.ContentType='application/json'; $res.OutputStream.Write($bytes,0,$bytes.Length)
  } catch {
    if ($res.StatusCode -eq 200) { $res.StatusCode=500 }
    try { $b=[Text.Encoding]::UTF8.GetBytes($_.Exception.Message); $res.OutputStream.Write($b,0,$b.Length) } catch {}
  } finally { try { $res.Close() } catch {} }
}
