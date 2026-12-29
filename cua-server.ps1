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
$Version = '0.2.3'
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
$Tools = @(
  @{name='session_status';description='Approval status (no control)';inputSchema=@{type='object';properties=@{}}}
  @{name='session_request';description='Popup on owner PC showing agent name+purpose, duration 30m/2h/8h/forever, default No';inputSchema=@{type='object';properties=@{purpose=@{type='string'}}}}
  @{name='session_approve_chat';description='Owner approved in chat; duration_minutes 30/120/480 or forever=true';inputSchema=@{type='object';properties=@{duration_minutes=@{type='integer'};forever=@{type='boolean'};mode=@{type='string'}}}}
  @{name='session_revoke';description='Lock immediately';inputSchema=@{type='object';properties=@{}}}
  @{name='guide_show';description='On-screen guide (remote, approval-gated): AI points, owner clicks. title + steps=[{x,y,w,h,label,action click|copy|paste|drag|type|look,why,dangerous,until_key}]; orange frame+orange AI cursor, ring/box+label, step card with Help/Do this step/Next/Close; step auto-completes on owner click in box; dangerous steps locked. Requires approval like screenshot';inputSchema=@{type='object';properties=@{title=@{type='string'};steps=@{type='array';items=@{type='object';properties=@{x=@{type='integer'};y=@{type='integer'};w=@{type='integer'};h=@{type='integer'};label=@{type='string'};action=@{type='string'};why=@{type='string'};dangerous=@{type='boolean'};until_key=@{type='string'}};required=@('x','y','w','h')}}};required=@('steps')}}
  @{name='guide_next';description='Advance guide to next step';inputSchema=@{type='object';properties=@{}}}
  @{name='guide_close';description='Close guide overlay';inputSchema=@{type='object';properties=@{}}}
  @{name='guide_status';description='Guide progress index/total/status (help_requested when owner presses Help)';inputSchema=@{type='object';properties=@{}}}
  @{name='screen_info';description='Virtual screen + monitors';inputSchema=@{type='object';properties=@{}}}
  @{name='screenshot';description='JPEG screenshot full/region; scale, quality(default70), max_width(default1280); action tools accept return_screenshot(default true) and coord_space norm1000|pixel';inputSchema=@{type='object';properties=@{x=@{type='integer'};y=@{type='integer'};w=@{type='integer'};h=@{type='integer'};scale=@{type='number'}}}}
  @{name='window_screenshot';description='Screenshot one window by hwnd';inputSchema=@{type='object';properties=@{hwnd=@{type='integer'};scale=@{type='number'}};required=@('hwnd')}}
  @{name='cursor_pos';description='Cursor position';inputSchema=@{type='object';properties=@{}}}
  @{name='mouse_move';description='Move mouse';inputSchema=@{type='object';properties=@{x=@{type='integer'};y=@{type='integer'}};required=@('x','y')}}
  @{name='click';description='Click left/right/middle, optional double, optional x/y';inputSchema=@{type='object';properties=@{x=@{type='integer'};y=@{type='integer'};button=@{type='string'};double=@{type='boolean'}}}}
  @{name='drag';description='Drag x1y1 to x2y2';inputSchema=@{type='object';properties=@{x1=@{type='integer'};y1=@{type='integer'};x2=@{type='integer'};y2=@{type='integer'}};required=@('x1','y1','x2','y2')}}
  @{name='scroll';description='Scroll amount notches (+up/-down)';inputSchema=@{type='object';properties=@{amount=@{type='integer'};x=@{type='integer'};y=@{type='integer'}};required=@('amount')}}
  @{name='type_text';description='Type unicode text (cap 2000)';inputSchema=@{type='object';properties=@{text=@{type='string'}};required=@('text')}}
  @{name='key_press';description='Press one key e.g. enter/esc/a/f5';inputSchema=@{type='object';properties=@{key=@{type='string'}};required=@('key')}}
  @{name='hotkey';description='Hotkey e.g. [ctrl,c]';inputSchema=@{type='object';properties=@{keys=@{type='array';items=@{type='string'}}};required=@('keys')}}
  @{name='wait';description='Wait ms (max 30000)';inputSchema=@{type='object';properties=@{ms=@{type='integer'}};required=@('ms')}}
  @{name='window_list';description='Visible windows title/process/hwnd/bounds';inputSchema=@{type='object';properties=@{}}}
  @{name='window_focus';description='Focus window by hwnd';inputSchema=@{type='object';properties=@{hwnd=@{type='integer'}};required=@('hwnd')}}
  @{name='uia_tree';description='UI Automation tree of foreground window (depth<=6)';inputSchema=@{type='object';properties=@{depth=@{type='integer'}}}}
  @{name='uia_invoke';description='Invoke/click UIA element by exact name in foreground window';inputSchema=@{type='object';properties=@{name=@{type='string'}};required=@('name')}}
  @{name='clipboard_get';description='Get clipboard text';inputSchema=@{type='object';properties=@{}}}
  @{name='clipboard_set';description='Set clipboard text (cap 10000)';inputSchema=@{type='object';properties=@{text=@{type='string'}};required=@('text')}}
  @{name='batch_actions';description='Sequence of tools in ONE call, screenshot at end (return_screenshot default true)';inputSchema=@{type='object';properties=@{actions=@{type='array'};return_screenshot=@{type='boolean'}};required=@('actions')}}
  @{name='wait_for_text';description='Poll UIA for exact name in foreground window, server-side';inputSchema=@{type='object';properties=@{text=@{type='string'};timeout_ms=@{type='integer'}};required=@('text')}}
  @{name='wait_for_window';description='Poll for window title containing text, server-side';inputSchema=@{type='object';properties=@{title=@{type='string'};timeout_ms=@{type='integer'}};required=@('title')}}
  @{name='open_app';description='Open absolute path app (approval-gated, audited, no shell)';inputSchema=@{type='object';properties=@{path=@{type='string'}};required=@('path')}}
  @{name='shell_run';description='NON-ADMIN PowerShell command; dangerous patterns need extra owner approval (scrollable approve-all popup) unless per-agent dont-ask-again; timeout_ms cap 120000, output cap 20000, audited; elevation (RunAs/sudo) blocked - use admin flow';inputSchema=@{type='object';properties=@{command=@{type='string'};timeout_ms=@{type='integer'};cwd=@{type='string'}};required=@('command')}}
  @{name='file_list';description='List directory (max 500)';inputSchema=@{type='object';properties=@{path=@{type='string'}};required=@('path')}}
  @{name='file_read';description='Read text file (max_bytes cap 1000000, binary refused)';inputSchema=@{type='object';properties=@{path=@{type='string'};max_bytes=@{type='integer'}};required=@('path')}}
  @{name='file_write';description='Write/append text file (cap 1000000); Windows/Program Files blocked - admin flow';inputSchema=@{type='object';properties=@{path=@{type='string'};content=@{type='string'};append=@{type='boolean'};create_parent=@{type='boolean'}};required=@('path','content')}}
  @{name='file_delete';description='Delete to Recycle Bin (permanent=true for permanent, audited); system dirs blocked';inputSchema=@{type='object';properties=@{path=@{type='string'};permanent=@{type='boolean'}};required=@('path')}}
  @{name='process_list';description='Processes by memory (max 500)';inputSchema=@{type='object';properties=@{}}}
  @{name='process_kill';description='Kill non-admin process by pid; critical system processes refused';inputSchema=@{type='object';properties=@{pid=@{type='integer'}};required=@('pid')}}
  @{name='admin_request';description='Request ONE-TIME admin for exact app path or shell command: popup shows target+reason, default No; Yes=10min single-use grant bound to hash';inputSchema=@{type='object';properties=@{kind=@{type='string';enum=@('app','shell')};target=@{type='string'};reason=@{type='string'}};required=@('kind','target','reason')}}
  @{name='admin_approve_chat';description='the owner approved THIS exact admin target in chat; call with kind+target+hash from admin_request';inputSchema=@{type='object';properties=@{kind=@{type='string'};target=@{type='string'};hash=@{type='string'};reason=@{type='string'}};required=@('kind','target','hash')}}
  @{name='admin_run';description='Consume one-time grant, Start-Process -Verb RunAs (UAC still the owner); no standing admin';inputSchema=@{type='object';properties=@{kind=@{type='string'};target=@{type='string'}};required=@('kind','target')}}
)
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
    $result=$null; $err=$null
    try {
      switch ($rpc.method) {
        'initialize' { $ti=Get-TunnelInfo; $result=@{protocolVersion='2025-03-26';capabilities=@{tools=@{}};serverInfo=@{name='standby-cua';version=$Version};instructions=('Locked until owner approves. Tunnel mode='+$ti.mode+' url='+$ti.url+'. '+$ti.note)} }
        'ping' { $result=@{} }
        'tools/list' { $result=@{tools=$Tools} }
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
    $out=@{jsonrpc='2.0';id=$rpc.id}
    if ($err) { $out.error=$err } else { $out.result=$result }
    $bytes=[Text.Encoding]::UTF8.GetBytes(($out | ConvertTo-Json -Compress -Depth 12))
    $res.KeepAlive=$true; $res.Headers.Add('Connection','keep-alive'); $res.ContentType='application/json'; $res.OutputStream.Write($bytes,0,$bytes.Length)
  } catch {
    if ($res.StatusCode -eq 200) { $res.StatusCode=500 }
    try { $b=[Text.Encoding]::UTF8.GetBytes($_.Exception.Message); $res.OutputStream.Write($b,0,$b.Length) } catch {}
  } finally { try { $res.Close() } catch {} }
}
