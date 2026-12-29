' standby-cua hidden launcher: no cmd/console window ever pops up.
' Usage: wscript.exe launch-hidden.vbs <mode>
'   server          server + watchdog (restarts up to 5 failures)
'   gui             status GUI / first-run wizard
'   tray            tray icon
'   tunnel-quick    Cloudflare Quick Tunnel
'   tunnel-install  save named tunnel + autostart task, start it
'   tunnel-run      named tunnel (autostart task target)
'   tunnel [args]   setup-tunnel.ps1 with extra args
'   install-autostart / stop / open-log / portable
' Output goes to log files beside this script (server.log,
' gui-error.log, tray-error.log, tunnel.log). The only visible
' surface on failure is a message box; success is silent.
Option Explicit
Dim shell, fso, base, mode, rc
Set shell = CreateObject("WScript.Shell")
Set fso = CreateObject("Scripting.FileSystemObject")
base = fso.GetParentFolderName(WScript.ScriptFullName)
shell.CurrentDirectory = base
mode = "gui"
If WScript.Arguments.Count > 0 Then mode = LCase(WScript.Arguments(0))

Function Q(s)
  Q = Chr(34) & s & Chr(34)
End Function

Sub LogLine(fileName, msg)
  On Error Resume Next
  Dim f
  Set f = fso.OpenTextFile(base & "\" & fileName, 8, True)
  f.WriteLine Now & " " & msg
  f.Close
  On Error Goto 0
End Sub

' Run a command with window style 0 (hidden), wait for it, append
' stdout+stderr to a log file. Returns the exit code.
Function RunHidden(command, logName)
  Dim full
  full = "cmd.exe /d /s /c " & Q(command & " >> " & Q(base & "\" & logName) & " 2>&1")
  RunHidden = shell.Run(full, 0, True)
End Function

Sub StartMode(m)
  shell.Run "wscript.exe " & Q(base & "\launch-hidden.vbs") & " " & m, 0, False
End Sub

Function PsCmd(scriptName, extra)
  PsCmd = "powershell.exe -NoProfile -NonInteractive -WindowStyle Hidden " & _
          "-ExecutionPolicy RemoteSigned -File " & Q(base & "\" & scriptName) & extra
End Function

Sub FailBox(what, logName)
  MsgBox "standby-cua " & what & " failed to start." & vbCrLf & _
         "See " & logName & " in:" & vbCrLf & base, _
         vbExclamation, "standby-cua"
End Sub

Select Case mode
  Case "server"
    Dim fails
    fails = 0
    Do
      LogLine "server.log", "watchdog: starting cua-server.ps1"
      rc = RunHidden(PsCmd("cua-server.ps1", ""), "server.log")
      If rc = 0 Then
        LogLine "server.log", "watchdog: server exited cleanly (already running or stopped); not a failure"
        WScript.Quit 0
      End If
      fails = fails + 1
      LogLine "server.log", "watchdog: server exited rc=" & rc & _
              " failure " & fails & "/5"
      If fails >= 5 Then
        FailBox "server (keeps failing - antivirus may be blocking a script)", _
                "server.log"
        WScript.Quit 1
      End If
      WScript.Sleep 5000
    Loop

  Case "gui"
    rc = RunHidden("powershell.exe -STA -NoProfile -WindowStyle Hidden " & _
           "-ExecutionPolicy RemoteSigned -File " & Q(base & "\gui-cua.ps1"), _
           "gui-error.log")
    If rc <> 0 Then FailBox "GUI", "gui-error.log"

  Case "tray"
    rc = RunHidden("powershell.exe -STA -NoProfile -WindowStyle Hidden " & _
           "-ExecutionPolicy RemoteSigned -File " & Q(base & "\tray-cua.ps1"), _
           "tray-error.log")
    If rc <> 0 Then FailBox "tray", "tray-error.log"

  Case "tunnel-quick"
    rc = RunHidden(PsCmd("setup-tunnel.ps1", " -Mode Quick"), "tunnel.log")
    If rc <> 0 Then FailBox "Quick Tunnel", "tunnel.log"

  Case "tunnel-install"
    rc = RunHidden(PsCmd("setup-tunnel.ps1", " -Mode InstallAutostart"), _
                   "tunnel.log")
    If rc <> 0 Then FailBox "named tunnel setup", "tunnel.log"

  Case "tunnel"
    Dim extra, i
    extra = ""
    For i = 1 To WScript.Arguments.Count - 1
      extra = extra & " " & Q(WScript.Arguments(i))
    Next
    rc = RunHidden(PsCmd("setup-tunnel.ps1", extra), "tunnel.log")
    If rc <> 0 Then FailBox "tunnel setup", "tunnel.log"

  Case "tunnel-run"
    Dim tokenFile, cf, token, tf
    tokenFile = base & "\token.txt"
    If Not fso.FileExists(tokenFile) Then
      MsgBox "standby-cua tunnel: token.txt is missing in:" & vbCrLf & base & _
             vbCrLf & "Set up the tunnel in the GUI first.", _
             vbExclamation, "standby-cua"
      WScript.Quit 1
    End If
    Set tf = fso.OpenTextFile(tokenFile, 1)
    token = Trim(tf.ReadAll)
    tf.Close
    If Len(token) = 0 Then
      MsgBox "standby-cua tunnel: token.txt is empty.", _
             vbExclamation, "standby-cua"
      WScript.Quit 1
    End If
    cf = base & "\cloudflared.exe"
    If Not fso.FileExists(cf) Then cf = "cloudflared.exe"
    LogLine "tunnel.log", "starting named tunnel"
    rc = RunHidden(Q(cf) & " tunnel run --token " & token, "tunnel.log")
    LogLine "tunnel.log", "named tunnel exited rc=" & rc
    If rc <> 0 Then FailBox "named tunnel", "tunnel.log"

  Case "install-autostart"
    rc = RunHidden("schtasks.exe /Create /F /TN " & Q("standby-cua") & _
           " /SC ONLOGON /TR " & _
           Q("wscript.exe " & Chr(34) & base & "\launch-hidden.vbs" & _
             Chr(34) & " server"), "server.log")
    If rc <> 0 Then
      FailBox "autostart setup", "server.log"
    Else
      LogLine "server.log", "autostart task created; starting server hidden"
      StartMode "server"
    End If

  Case "stop"
    Dim killCmd
    killCmd = "powershell.exe -NoProfile -NonInteractive -WindowStyle Hidden " & _
      "-Command " & Q("Get-CimInstance Win32_Process | Where-Object { " & _
      "$_.ProcessId -ne $PID -and $_.CommandLine -match " & _
      "'cua-server\.ps1|launch-hidden\.vbs.*(server|tunnel)|" & _
      "cloudflared.*tunnel run|run-cua\.bat|run-tunnel\.bat' } | " & _
      "ForEach-Object { Stop-Process -Id $_.ProcessId -Force " & _
      "-ErrorAction SilentlyContinue }")
    rc = RunHidden("schtasks.exe /End /TN " & Q("standby-cua"), "server.log")
    rc = RunHidden("schtasks.exe /End /TN " & Q("standby-cua-tunnel"), _
                   "tunnel.log")
    rc = RunHidden(killCmd, "server.log")
    LogLine "server.log", "stopped by owner (starts again at next logon)"

  Case "open-log"
    If fso.FileExists(base & "\cua-audit.log") Then
      shell.Run "notepad.exe " & Q(base & "\cua-audit.log"), 1, False
    Else
      MsgBox "No cua-audit.log yet.", vbInformation, "standby-cua"
    End If

  Case "portable"
    StartMode "server"
    StartMode "gui"

  Case Else
    MsgBox "standby-cua: unknown launch mode '" & mode & "'.", _
           vbExclamation, "standby-cua"
    WScript.Quit 1
End Select
