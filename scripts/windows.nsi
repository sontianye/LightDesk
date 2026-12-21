; Install for the current user only. No service, elevation or autostart.
Unicode true
!include "MUI2.nsh"
!include "x64.nsh"
!define REGKEY "Software\Microsoft\Windows\CurrentVersion\Uninstall\LightDesk"
Name "LightDesk ${VERSION}"
OutFile "LightDesk-Setup.exe"
InstallDir "$LOCALAPPDATA\Programs\LightDesk"
RequestExecutionLevel user
SetCompressor /SOLID lzma
!ifdef SIGN_THUMBPRINT
  !define SIGN_UNINSTALLER 'signtool.exe sign /fd SHA256 /sha1 ${SIGN_THUMBPRINT} ${SIGN_TIMESTAMP} "%1"'
  !ifdef SIGN_TEST
    !uninstfinalize '${SIGN_UNINSTALLER}' = 0
  !else
    !uninstfinalize '${SIGN_UNINSTALLER} && signtool.exe verify /pa /tw "%1"' = 0
  !endif
!endif
VIProductVersion "${VERSION}.0"
VIAddVersionKey "ProductName" "LightDesk"
VIAddVersionKey "FileDescription" "LightDesk x64 Setup"
VIAddVersionKey "FileVersion" "${VERSION}"
VIAddVersionKey "LegalCopyright" "Copyright 2026 Tianye Song"
!insertmacro MUI_PAGE_WELCOME
!insertmacro MUI_PAGE_INSTFILES
!insertmacro MUI_PAGE_FINISH
!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES
!insertmacro MUI_LANGUAGE "English"
!insertmacro MUI_LANGUAGE "SimpChinese"

Function .onInit
  ${IfNot} ${RunningX64}
    MessageBox MB_ICONSTOP "LightDesk requires 64-bit Windows."
    Abort
  ${EndIf}
FunctionEnd

Section
  SetOutPath "$INSTDIR"
  File /oname=LightDesk.exe LightDesk-Windows.exe
  File LICENSE
  File NOTICE
  File mingw-w64.txt
  File dependencies.txt
  WriteUninstaller "$INSTDIR\Uninstall.exe"
  CreateShortcut "$SMPROGRAMS\LightDesk.lnk" "$INSTDIR\LightDesk.exe"
  WriteRegStr HKCU "${REGKEY}" "DisplayName" "LightDesk"
  WriteRegStr HKCU "${REGKEY}" "DisplayVersion" "${VERSION}"
  WriteRegStr HKCU "${REGKEY}" "UninstallString" '"$INSTDIR\Uninstall.exe"'
  WriteRegDWORD HKCU "${REGKEY}" "NoModify" 1
  WriteRegDWORD HKCU "${REGKEY}" "NoRepair" 1
SectionEnd

Section "Uninstall"
  Delete "$SMPROGRAMS\LightDesk.lnk"
  Delete "$INSTDIR\LightDesk.exe"
  Delete "$INSTDIR\LICENSE"
  Delete "$INSTDIR\NOTICE"
  Delete "$INSTDIR\mingw-w64.txt"
  Delete "$INSTDIR\dependencies.txt"
  Delete "$INSTDIR\Uninstall.exe"
  RMDir "$INSTDIR"
  DeleteRegKey HKCU "${REGKEY}"
SectionEnd
