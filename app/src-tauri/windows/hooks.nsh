; standby-cua Tauri NSIS hooks: legacy cleanup (Ethan 2026-12-29: old
; PowerShell watchdog kept popping up after uninstall because processes,
; scheduled tasks and script files were left behind).
; PREINSTALL: native installer removes legacy PowerShell install.
; PREUNINSTALL: kill everything, remove tasks/shortcuts/legacy files,
; ask keep/delete settings (Q44; silent uninstall keeps them).

Var StandbyDeleteSettings

!macro STANDBY_KILL_AND_TASKS
  ; Stop + delete scheduled tasks first so watchdogs cannot respawn.
  nsExec::ExecToLog 'schtasks /End /TN "standby-cua"'
  nsExec::ExecToLog 'schtasks /End /TN "standby-cua-tunnel"'
  nsExec::ExecToLog 'schtasks /Delete /F /TN "standby-cua"'
  nsExec::ExecToLog 'schtasks /Delete /F /TN "standby-cua-tunnel"'
  DeleteRegValue HKCU "Software\Microsoft\Windows\CurrentVersion\Run" "standby-cua"
  DeleteRegValue HKCU "Software\Microsoft\Windows\CurrentVersion\Run" "standby-cua-tunnel"
  ; Kill native sidecar + any legacy script/watchdog/tunnel process whose
  ; command line or exe path is inside the standby-cua folder.
  ; Excludes this PowerShell, its whole ancestor chain (installer and
  ; the cmd that launched a silent in-app update), the update installer
  ; itself and the detached relaunch helper (scu-relaunch): the old
  ; version of this macro matched ANY command line containing
  ; "standby-cua", so it killed the update launcher/helper too and the
  ; app never reopened after a silent update (Ethan 2026-12-31).
  ; Run twice: watchdogs respawn children while dying.
  nsExec::ExecToLog 'powershell -NoProfile -ExecutionPolicy RemoteSigned -Command "$$me=$$PID; $$all=Get-CimInstance Win32_Process; $$keep=@($$me); $$cur=$$me; 1..8 | ForEach-Object { $$p=($$all | Where-Object { $$_.ProcessId -eq $$cur } | Select-Object -First 1).ParentProcessId; if ($$p) { $$keep+=$$p; $$cur=$$p } }; 1..2 | ForEach-Object { Get-CimInstance Win32_Process | Where-Object { $$keep -notcontains $$_.ProcessId -and $$_.CommandLine -notmatch ''-setup\.exe|scu-relaunch|standby-cua-update'' -and ($$_.CommandLine -match ''standby-cua|cua-server|gui-cua|tray-cua|overlay-cua|launch-hidden|approve-.*-popup'' -or $$_.ExecutablePath -like ''*standby-cua*'') } | ForEach-Object { Stop-Process -Id $$_.ProcessId -Force -ErrorAction SilentlyContinue }; Start-Sleep -Milliseconds 700 }"'
  nsExec::ExecToLog 'taskkill /F /IM standby-cua-server.exe'
  Sleep 500
!macroend

!macro STANDBY_REMOVE_LEGACY_FILES DIR
  Delete "${DIR}\cua-server.ps1"
  Delete "${DIR}\gui-cua.ps1"
  Delete "${DIR}\tray-cua.ps1"
  Delete "${DIR}\overlay-cua.ps1"
  Delete "${DIR}\native-win.ps1"
  Delete "${DIR}\approve-popup-cua.ps1"
  Delete "${DIR}\approve-admin-popup.ps1"
  Delete "${DIR}\approve-dangerous-popup.ps1"
  Delete "${DIR}\setup-tunnel.ps1"
  Delete "${DIR}\dangerous-patterns.json"
  Delete "${DIR}\launch-hidden.vbs"
  Delete "${DIR}\run-cua.bat"
  Delete "${DIR}\stop-cua.bat"
  Delete "${DIR}\open-gui.bat"
  Delete "${DIR}\open-log.bat"
  Delete "${DIR}\install-autostart.bat"
  Delete "${DIR}\setup-tunnel.bat"
  Delete "${DIR}\start-tunnel.bat"
  Delete "${DIR}\cloudflared.exe"
  Delete "${DIR}\server.log"
  Delete "${DIR}\gui-error.log"
  Delete "${DIR}\tray-error.log"
  Delete "${DIR}\tunnel.log"
  RMDir /r "$SMPROGRAMS\standby-cua"
  Delete "$DESKTOP\standby-cua.lnk"
  Delete "$SMSTARTUP\standby-cua.lnk"
!macroend

!macro NSIS_HOOK_PREINSTALL
  !insertmacro STANDBY_KILL_AND_TASKS
  !insertmacro STANDBY_REMOVE_LEGACY_FILES "$LOCALAPPDATA\standby-cua"
  DeleteRegKey HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\standby-cua"
!macroend

!macro NSIS_HOOK_POSTINSTALL
  ; In-app one-click update installs silently (/S) after the app exits:
  ; relaunch the new version automatically. Interactive installs keep
  ; the normal finish-page launch choice.
  ;
  ; Root cause of "update can't reopen itself" (Ethan 2026-12-31): this
  ; hook used to Exec "$INSTDIR\standby-cua.exe", but the installed GUI
  ; binary is NOT standby-cua.exe. tauri.conf.json sets no
  ; mainBinaryName, so Tauri installs the Cargo binary name
  ; (standby-cua-app.exe); standby-cua.exe is the Rust server sidecar's
  ; build name and never exists in $INSTDIR, so Exec failed silently.
  ; Always use ${MAINBINARYNAME} (defined by the Tauri NSIS template,
  ; expanded here at the insertmacro site) and RunAsUser like the
  ; template's own finish-page//R relaunch, so the app restarts as the
  ; logged-in user even if the installer was elevated.
  ;
  ; Newer app versions pass "/S /R": Tauri's template then relaunches
  ; in .onInstSuccess itself, so skip here to avoid two GUI copies
  ; (there is no single-instance guard). Older versions pass only /S,
  ; and this hook is what reopens them on the new version.
  ${If} ${Silent}
    ${GetOptions} $CMDLINE "/R" $R9
    ${If} ${Errors}
      ClearErrors
      ${If} ${FileExists} "$INSTDIR\${MAINBINARYNAME}.exe"
        nsis_tauri_utils::RunAsUser "$INSTDIR\${MAINBINARYNAME}.exe" ""
      ${EndIf}
    ${EndIf}
  ${EndIf}
!macroend

!macro NSIS_HOOK_PREUNINSTALL
  StrCpy $StandbyDeleteSettings "0"
  ${IfNot} ${Silent}
    MessageBox MB_YESNO "Keep your standby-cua settings and audit log?$\r$\n$\r$\nYes = keep them for a future reinstall.$\r$\nNo = delete settings, pairing and audit log too." IDYES standbyKeepSettings
    StrCpy $StandbyDeleteSettings "1"
    standbyKeepSettings:
  ${EndIf}
  !insertmacro STANDBY_KILL_AND_TASKS
  !insertmacro STANDBY_REMOVE_LEGACY_FILES "$LOCALAPPDATA\standby-cua"
!macroend

!macro NSIS_HOOK_POSTUNINSTALL
  ${If} $StandbyDeleteSettings == "1"
    Delete "$LOCALAPPDATA\standby-cua\agents.json"
    Delete "$LOCALAPPDATA\standby-cua\config.json"
    Delete "$LOCALAPPDATA\standby-cua\settings.json"
    Delete "$LOCALAPPDATA\standby-cua\pairing.json"
    Delete "$LOCALAPPDATA\standby-cua\queue.json"
    Delete "$LOCALAPPDATA\standby-cua\tunnel.json"
    Delete "$LOCALAPPDATA\standby-cua\token.txt"
    Delete "$LOCALAPPDATA\standby-cua\cua-audit.log"
    Delete "$LOCALAPPDATA\standby-cua\audit.log*"
    Delete "$LOCALAPPDATA\standby-cua\approval-*.json"
    Delete "$LOCALAPPDATA\standby-cua\admin-*.json"
    Delete "$LOCALAPPDATA\standby-cua\approved-until-cua.txt"
    RMDir "$LOCALAPPDATA\standby-cua"
  ${EndIf}
  DeleteRegKey HKCU "Software\standby-cua"
!macroend
