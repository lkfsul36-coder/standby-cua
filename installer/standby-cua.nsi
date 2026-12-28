; standby-cua NSIS installer - per-user, no admin, autostart standby (locked).
; Silent: standby-cua-setup.exe /S /CUATOKEN=<token> /TUNNELTOKEN=<token> /AUTOSTART=1
; Tokens are written only on the target PC (env var / token.txt), never embedded.
Unicode True
RequestExecutionLevel user
!include "MUI2.nsh"
!include "LogicLib.nsh"
!include "FileFunc.nsh"
!include "nsDialogs.nsh"

!define APPNAME "standby-cua"
!define VERSION "1.1.0"
!define PUBLISHER "Ethanforyou"

Name "${APPNAME}"
OutFile "standby-cua-setup.exe"
InstallDir "$LOCALAPPDATA\standby-cua"
InstallDirRegKey HKCU "Software\${APPNAME}" "InstallDir"
VIProductVersion "1.1.0.0"
VIAddVersionKey "ProductName" "${APPNAME}"
VIAddVersionKey "FileVersion" "${VERSION}"
VIAddVersionKey "CompanyName" "${PUBLISHER}"
VIAddVersionKey "FileDescription" "standby-cua installer"
VIAddVersionKey "LegalCopyright" "MIT"

Var CuaToken
Var TunnelToken
Var AutoStart
Var TokenPageDialog
Var CuaTokenBox
Var TunnelTokenBox
Var AutoStartBox

!insertmacro MUI_PAGE_WELCOME
!insertmacro MUI_PAGE_DIRECTORY
Page custom TokenPageCreate TokenPageLeave
!insertmacro MUI_PAGE_INSTFILES
!insertmacro MUI_PAGE_FINISH
!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES
!insertmacro MUI_LANGUAGE "English"

Function .onInit
  StrCpy $AutoStart "1"
  ${GetParameters} $R0
  ${GetOptions} $R0 "/CUATOKEN=" $CuaToken
  ${GetOptions} $R0 "/TUNNELTOKEN=" $TunnelToken
  ${GetOptions} $R0 "/AUTOSTART=" $R1
  ${If} $R1 != ""
    StrCpy $AutoStart $R1
  ${EndIf}
FunctionEnd

Function TokenPageCreate
  ${If} ${Silent}
    Abort
  ${EndIf}
  nsDialogs::Create 1018
  Pop $TokenPageDialog
  ${NSD_CreateLabel} 0 0 100% 24u "CUA token (required): long random secret your agent also has. Stored only on this PC."
  ${NSD_CreatePassword} 0 26u 100% 14u "$CuaToken"
  Pop $CuaTokenBox
  ${NSD_CreateLabel} 0 48u 100% 24u "Cloudflare Tunnel token (optional): leave empty to skip tunnel. Stored in token.txt here only."
  ${NSD_CreatePassword} 0 74u 100% 14u "$TunnelToken"
  Pop $TunnelTokenBox
  ${NSD_CreateCheckbox} 0 100u 100% 14u "Start standby automatically at logon (locked until you approve)"
  Pop $AutoStartBox
  ${NSD_Check} $AutoStartBox
  nsDialogs::Show
FunctionEnd

Function TokenPageLeave
  ${NSD_GetText} $CuaTokenBox $CuaToken
  ${NSD_GetText} $TunnelTokenBox $TunnelToken
  ${NSD_GetState} $AutoStartBox $AutoStart
  ${If} $CuaToken == ""
    MessageBox MB_OK|MB_ICONEXCLAMATION "CUA token is required. Pick a long random secret and give it to your agent via a secret store."
    Abort
  ${EndIf}
FunctionEnd

Section "Install"
  SetOutPath "$INSTDIR"
  File "..\cua-server.ps1"
  File "..\approve-popup-cua.ps1"
  File "..\approve-admin-popup.ps1"
  File "..\run-cua.bat"
  File "..\stop-cua.bat"
  File "..\open-log.bat"
  File "..\install-autostart.bat"
  File /oname=start-tunnel.bat "..\start-tunnel.example.bat"
  File "..\setup-tunnel.ps1"
  File "..\setup-tunnel.bat"
  File "..\tray-cua.ps1"
  File "..\gui-cua.ps1"
  File "..\open-gui.bat"
  File "..\README.md"
  File "..\LICENSE"
  File "..\SECURITY.md"
  WriteUninstaller "$INSTDIR\Uninstall.exe"

  ; Token: user env var on this PC only
  ${If} $CuaToken != ""
    nsExec::ExecToLog 'setx CUA_TOKEN "$CuaToken"'
  ${EndIf}
  ; Tunnel token: token.txt on this PC only
  ${If} $TunnelToken != ""
    FileOpen $0 "$INSTDIR\token.txt" w
    FileWrite $0 "$TunnelToken$\r$\n"
    FileClose $0
  ${EndIf}

  ; Autostart standby at logon (server watchdog + tunnel if token given)
  ${If} $AutoStart == "1"
    nsExec::ExecToLog 'schtasks /Create /F /TN "standby-cua" /SC ONLOGON /TR "cmd.exe /c start /min \"\" \"$INSTDIR\run-cua.bat\""'
    ${If} $TunnelToken != ""
      nsExec::ExecToLog 'schtasks /Create /F /TN "standby-cua-tunnel" /SC ONLOGON /TR "\"$INSTDIR\start-tunnel.bat\""'
    ${EndIf}
    ; Start now too
    Exec 'cmd.exe /c start /min "" "$INSTDIR\run-cua.bat"'
    ${If} $TunnelToken != ""
      Exec 'cmd.exe /c start /min "" "$INSTDIR\start-tunnel.bat"'
    ${EndIf}
  ${EndIf}

  CreateDirectory "$SMPROGRAMS\standby-cua"
  CreateShortcut "$SMPROGRAMS\standby-cua\Start standby-cua.lnk" "$INSTDIR\run-cua.bat"
  CreateShortcut "$SMPROGRAMS\standby-cua\standby-cua status.lnk" "$INSTDIR\open-gui.bat"
  CreateShortcut "$SMPROGRAMS\standby-cua\Stop standby-cua.lnk" "$INSTDIR\stop-cua.bat"
  CreateShortcut "$SMPROGRAMS\standby-cua\Open audit log.lnk" "$INSTDIR\open-log.bat"
  CreateShortcut "$SMPROGRAMS\standby-cua\Uninstall.lnk" "$INSTDIR\Uninstall.exe"

  WriteRegStr HKCU "Software\${APPNAME}" "InstallDir" "$INSTDIR"
  WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\${APPNAME}" "DisplayName" "${APPNAME}"
  WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\${APPNAME}" "DisplayVersion" "${VERSION}"
  WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\${APPNAME}" "Publisher" "${PUBLISHER}"
  WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\${APPNAME}" "UninstallString" '"$INSTDIR\Uninstall.exe"'
  WriteRegDWORD HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\${APPNAME}" "NoModify" 1
  WriteRegDWORD HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\${APPNAME}" "NoRepair" 1
SectionEnd

Section "Uninstall"
  nsExec::ExecToLog 'schtasks /Delete /F /TN "standby-cua"'
  nsExec::ExecToLog 'schtasks /Delete /F /TN "standby-cua-tunnel"'
  nsExec::ExecToLog 'powershell -NoProfile -Command "Get-CimInstance Win32_Process | Where-Object { $$_.CommandLine -match ''cua-server|run-cua|cloudflared'' } | ForEach-Object { Stop-Process -Id $$_.ProcessId -Force -ErrorAction SilentlyContinue }"'
  RMDir /r "$SMPROGRAMS\standby-cua"
  Delete "$INSTDIR\cua-server.ps1"
  Delete "$INSTDIR\approve-popup-cua.ps1"
  Delete "$INSTDIR\approve-admin-popup.ps1"
  Delete "$INSTDIR\run-cua.bat"
  Delete "$INSTDIR\stop-cua.bat"
  Delete "$INSTDIR\open-log.bat"
  Delete "$INSTDIR\install-autostart.bat"
  Delete "$INSTDIR\start-tunnel.bat"
  Delete "$INSTDIR\setup-tunnel.ps1"
  Delete "$INSTDIR\setup-tunnel.bat"
  Delete "$INSTDIR\tray-cua.ps1"
  Delete "$INSTDIR\gui-cua.ps1"
  Delete "$INSTDIR\open-gui.bat"
  Delete "$INSTDIR\README.md"
  Delete "$INSTDIR\LICENSE"
  Delete "$INSTDIR\SECURITY.md"
  Delete "$INSTDIR\token.txt"
  Delete "$INSTDIR\cloudflared.exe"
  Delete "$INSTDIR\approved-until-cua.txt"
  Delete "$INSTDIR\Uninstall.exe"
  ; Keep audit logs unless user says no (silent uninstall keeps them)
  ${IfNot} ${Silent}
    MessageBox MB_YESNO "Keep audit logs in $INSTDIR?" IDYES keepLogs
    Delete "$INSTDIR\audit.log"
    Delete "$INSTDIR\audit.log.1"
    keepLogs:
  ${EndIf}
  RMDir "$INSTDIR"
  DeleteRegKey HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\${APPNAME}"
  DeleteRegKey HKCU "Software\${APPNAME}"
SectionEnd
