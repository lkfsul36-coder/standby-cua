; standby-cua NSIS installer - per-user, no admin, autostart standby (locked).
; No tokens are asked for at install time and install succeeds with none.
; Setup happens after install in the GUI first-run wizard (pairing code + tunnel).
; Silent: standby-cua-setup.exe /S /AUTOSTART=1   (or /AUTOSTART=0)
Unicode True
RequestExecutionLevel user
!include "MUI2.nsh"
!include "LogicLib.nsh"
!include "FileFunc.nsh"
!include "nsDialogs.nsh"

!define APPNAME "standby-cua"
!define VERSION "0.3.6"
!define PUBLISHER "Ethanforyou"

Name "${APPNAME}"
OutFile "standby-cua-setup.exe"
InstallDir "$LOCALAPPDATA\standby-cua"
InstallDirRegKey HKCU "Software\${APPNAME}" "InstallDir"
VIProductVersion "0.3.6.0"
VIAddVersionKey "ProductName" "${APPNAME}"
VIAddVersionKey "FileVersion" "${VERSION}"
VIAddVersionKey "CompanyName" "${PUBLISHER}"
VIAddVersionKey "FileDescription" "standby-cua installer"
VIAddVersionKey "LegalCopyright" "MIT"

Var AutoStart
Var OptionsPageDialog
Var AutoStartBox

!system 'powershell -NoProfile -ExecutionPolicy RemoteSigned -File "..\assets\make-logo.ps1"'
!system 'powershell -NoProfile -ExecutionPolicy RemoteSigned -File "..\launcher\build-launcher.ps1"'
!define MUI_ICON "..\assets\logo.ico"
!define MUI_UNICON "..\assets\logo.ico"
!define MUI_FINISHPAGE_TEXT "standby-cua is installed. Setup continues in the GUI first-run wizard (pairing code + tunnel) - no tokens were needed for this install."
!define MUI_FINISHPAGE_RUN
!define MUI_FINISHPAGE_RUN_TEXT "Open standby-cua GUI to finish setup (pairing + tunnel)"
!define MUI_FINISHPAGE_RUN_FUNCTION "LaunchGui"

!insertmacro MUI_PAGE_WELCOME
!insertmacro MUI_PAGE_DIRECTORY
Page custom OptionsPageCreate OptionsPageLeave
!insertmacro MUI_PAGE_INSTFILES
!insertmacro MUI_PAGE_FINISH
!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES
!insertmacro MUI_LANGUAGE "English"

Function LaunchGui
  Exec '"$INSTDIR\standby-cua.exe" gui'
FunctionEnd

Function .onInit
  StrCpy $AutoStart "1"
  ${GetParameters} $R0
  ${GetOptions} $R0 "/AUTOSTART=" $R1
  ${If} $R1 != ""
    StrCpy $AutoStart $R1
  ${EndIf}
FunctionEnd

Function OptionsPageCreate
  ${If} ${Silent}
    Abort
  ${EndIf}
  nsDialogs::Create 1018
  Pop $OptionsPageDialog
  ${NSD_CreateLabel} 0 0 100% 36u "No tokens are needed to install. After install, setup continues in the GUI first-run wizard, where you pair your agent (pairing code) and optionally set up the Cloudflare tunnel."
  ${NSD_CreateCheckbox} 0 44u 100% 14u "Start standby automatically at logon (locked until you approve)"
  Pop $AutoStartBox
  ${If} $AutoStart == "1"
    ${NSD_Check} $AutoStartBox
  ${EndIf}
  nsDialogs::Show
FunctionEnd

Function OptionsPageLeave
  ${NSD_GetState} $AutoStartBox $AutoStart
FunctionEnd

Section "Install"
  SetOutPath "$INSTDIR"
  File "..\cua-server.ps1"
  File "..\dangerous-patterns.json"
  File "..\native-win.ps1"
  File "..\approve-popup-cua.ps1"
  File "..\approve-admin-popup.ps1"
  File "..\approve-dangerous-popup.ps1"
  File "..\run-cua.bat"
  File "..\stop-cua.bat"
  File "..\open-log.bat"
  File "..\install-autostart.bat"
  File /oname=start-tunnel.bat "..\start-tunnel.example.bat"
  File "..\setup-tunnel.ps1"
  File "..\setup-tunnel.bat"
  File "..\tray-cua.ps1"
  File "..\gui-cua.ps1"
  File "..\overlay-cua.ps1"
  File "..\open-gui.bat"
  File "..\launch-hidden.vbs"
  File "..\standby-cua.exe"
  File "..\README.md"
  File "..\LICENSE"
  File "..\SECURITY.md"
  File "..\VERSION"
  SetOutPath "$INSTDIR\assets"
  File "..\assets\logo.ico"
  File "..\assets\logo.png"
  SetOutPath "$INSTDIR\docs"
  File "..\docs\TUNNEL-TUTORIAL.md"
  SetOutPath "$INSTDIR"
  WriteUninstaller "$INSTDIR\Uninstall.exe"

  ; Autostart standby at logon (server watchdog only; the tunnel task is
  ; created later by the GUI first-run wizard / setup-tunnel, if wanted).
  ${If} $AutoStart == "1"
    nsExec::ExecToLog 'schtasks /Create /F /TN "standby-cua" /SC ONLOGON /TR "wscript.exe \"$INSTDIR\launch-hidden.vbs\" server"'
    ; Start now too, hidden (pairing mode until the GUI wizard pairs an agent)
    Exec 'wscript.exe "$INSTDIR\launch-hidden.vbs" server'
  ${EndIf}

  CreateDirectory "$SMPROGRAMS\standby-cua"
  CreateShortcut "$SMPROGRAMS\standby-cua\Start standby-cua.lnk" "$INSTDIR\standby-cua.exe" "server" "$INSTDIR\standby-cua.exe"
  CreateShortcut "$SMPROGRAMS\standby-cua\standby-cua.lnk" "$INSTDIR\standby-cua.exe" "gui" "$INSTDIR\standby-cua.exe"
  CreateShortcut "$SMPROGRAMS\standby-cua\Stop standby-cua.lnk" "$INSTDIR\standby-cua.exe" "stop" "$INSTDIR\standby-cua.exe"
  CreateShortcut "$SMPROGRAMS\standby-cua\Open audit log.lnk" "$INSTDIR\standby-cua.exe" "open-log" "$INSTDIR\standby-cua.exe"
  CreateShortcut "$SMPROGRAMS\standby-cua\Uninstall.lnk" "$INSTDIR\Uninstall.exe"

  WriteRegStr HKCU "Software\${APPNAME}" "InstallDir" "$INSTDIR"
  WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\${APPNAME}" "DisplayName" "${APPNAME}"
  WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\${APPNAME}" "DisplayVersion" "${VERSION}"
  WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\${APPNAME}" "Publisher" "${PUBLISHER}"
  WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\${APPNAME}" "DisplayIcon" "$INSTDIR\assets\logo.ico"
  WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\${APPNAME}" "UninstallString" '"$INSTDIR\Uninstall.exe"'
  WriteRegDWORD HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\${APPNAME}" "NoModify" 1
  WriteRegDWORD HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\${APPNAME}" "NoRepair" 1
  ; Open the GUI wizard now (single-instance mutex makes the finish-page
  ; checkbox launch a no-op duplicate). Silent installs stay silent.
  ${IfNot} ${Silent}
    Exec '"$INSTDIR\standby-cua.exe" gui'
  ${EndIf}
SectionEnd

Section "Uninstall"
  ; Stop tasks first so watchdogs cannot respawn, then kill every
  ; standby-cua process (native sidecar + legacy scripts), twice.
  nsExec::ExecToLog 'schtasks /End /TN "standby-cua"'
  nsExec::ExecToLog 'schtasks /End /TN "standby-cua-tunnel"'
  nsExec::ExecToLog 'schtasks /Delete /F /TN "standby-cua"'
  nsExec::ExecToLog 'schtasks /Delete /F /TN "standby-cua-tunnel"'
  DeleteRegValue HKCU "Software\Microsoft\Windows\CurrentVersion\Run" "standby-cua"
  DeleteRegValue HKCU "Software\Microsoft\Windows\CurrentVersion\Run" "standby-cua-tunnel"
  nsExec::ExecToLog 'powershell -NoProfile -ExecutionPolicy RemoteSigned -Command "$$me=$$PID; $$parent=(Get-CimInstance Win32_Process -Filter \"ProcessId=$$me\").ParentProcessId; 1..2 | ForEach-Object { Get-CimInstance Win32_Process | Where-Object { $$_.ProcessId -ne $$me -and $$_.ProcessId -ne $$parent -and ($$_.CommandLine -match ''standby-cua|cua-server|gui-cua|tray-cua|overlay-cua|launch-hidden|approve-.*-popup'' -or $$_.ExecutablePath -like ''*standby-cua*'') } | ForEach-Object { Stop-Process -Id $$_.ProcessId -Force -ErrorAction SilentlyContinue }; Start-Sleep -Milliseconds 700 }"'
  nsExec::ExecToLog 'taskkill /F /IM standby-cua-server.exe'
  Sleep 500
  Delete "$DESKTOP\standby-cua.lnk"
  Delete "$SMSTARTUP\standby-cua.lnk"
  RMDir /r "$SMPROGRAMS\standby-cua"
  ; Program files (always removed)
  Delete "$INSTDIR\cua-server.ps1"
  Delete "$INSTDIR\dangerous-patterns.json"
  Delete "$INSTDIR\native-win.ps1"
  Delete "$INSTDIR\approve-popup-cua.ps1"
  Delete "$INSTDIR\approve-admin-popup.ps1"
  Delete "$INSTDIR\approve-dangerous-popup.ps1"
  Delete "$INSTDIR\run-cua.bat"
  Delete "$INSTDIR\stop-cua.bat"
  Delete "$INSTDIR\open-log.bat"
  Delete "$INSTDIR\install-autostart.bat"
  Delete "$INSTDIR\start-tunnel.bat"
  Delete "$INSTDIR\setup-tunnel.ps1"
  Delete "$INSTDIR\setup-tunnel.bat"
  Delete "$INSTDIR\tray-cua.ps1"
  Delete "$INSTDIR\gui-cua.ps1"
  Delete "$INSTDIR\overlay-cua.ps1"
  Delete "$INSTDIR\open-gui.bat"
  Delete "$INSTDIR\launch-hidden.vbs"
  Delete "$INSTDIR\README.md"
  Delete "$INSTDIR\LICENSE"
  Delete "$INSTDIR\SECURITY.md"
  Delete "$INSTDIR\VERSION"
  Delete "$INSTDIR\standby-cua.exe"
  Delete "$INSTDIR\assets\logo.ico"
  Delete "$INSTDIR\assets\logo.png"
  RMDir "$INSTDIR\assets"
  Delete "$INSTDIR\docs\TUNNEL-TUTORIAL.md"
  RMDir "$INSTDIR\docs"
  Delete "$INSTDIR\cloudflared.exe"
  Delete "$INSTDIR\server.log"
  Delete "$INSTDIR\gui-error.log"
  Delete "$INSTDIR\tray-error.log"
  Delete "$INSTDIR\tunnel.log"
  Delete "$INSTDIR\Uninstall.exe"
  ; Settings + audit log: ask (silent uninstall keeps them).
  ${IfNot} ${Silent}
    MessageBox MB_YESNO "Keep your standby-cua settings and audit log in $INSTDIR?$\r$\n$\r$\nYes = keep them (pairing, settings and audit log stay for a future reinstall).$\r$\nNo = delete them too." IDYES keepSettings
    Delete "$INSTDIR\agents.json"
    Delete "$INSTDIR\settings.json"
    Delete "$INSTDIR\config.json"
    Delete "$INSTDIR\tunnel.json"
    Delete "$INSTDIR\pairing.json"
    Delete "$INSTDIR\queue.json"
    Delete "$INSTDIR\token.txt"
    Delete "$INSTDIR\cua-audit.log"
    Delete "$INSTDIR\audit.log"
    Delete "$INSTDIR\audit.log.1"
    Delete "$INSTDIR\approved-until-cua.txt"
    Delete "$INSTDIR\admin-*.json"
    Delete "$INSTDIR\approval-*.json"
    keepSettings:
  ${EndIf}
  RMDir "$INSTDIR"
  DeleteRegKey HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\${APPNAME}"
  DeleteRegKey HKCU "Software\${APPNAME}"
SectionEnd
