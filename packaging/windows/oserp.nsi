; =============================================================================
;  OpensourceERP — Windows-Installer (NSIS 3)
; =============================================================================
;  Gebaut von packaging/build-exe.sh:
;    makensis -INPUTCHARSET UTF8 -DVERSION=... -DSTAGE=... -DOUTFILE=... oserp.nsi
;
;  Der Installer kopiert DEB-Paket und Skripte nach
;  %LOCALAPPDATA%\OpensourceERP und ruft oserp-wsl.ps1 -Action install auf.
;  Die eigentliche Arbeit (WSL einschalten, Ubuntu importieren, DEB
;  installieren) steht dort — hier nur Dateien, Verknüpfungen, Deinstallation.
;
;  Installiert wird pro Benutzer (WSL-Umgebungen gehören dem Benutzer).
;  Administratorrechte fragt nur das Einschalten von WSL ab.
; =============================================================================
Unicode true
SetCompressor /SOLID lzma

!ifndef VERSION
  !define VERSION "0"
!endif
!ifndef STAGE
  !error "STAGE fehlt (Ordner mit opensource-erp.deb, Skripten, LICENSE.txt)"
!endif
!ifndef OUTFILE
  !define OUTFILE "OpensourceERP-Setup.exe"
!endif

!define APP      "OpensourceERP"
!define REGKEY   "Software\Microsoft\Windows\CurrentVersion\Uninstall\OpensourceERP"
; Der Installer ist ein 32-Bit-Programm: System32 würde auf SysWOW64 umgeleitet,
; dort gibt es kein wsl.exe. "Sysnative" führt zur 64-Bit-PowerShell.
!define PS_INST  "$WINDIR\Sysnative\WindowsPowerShell\v1.0\powershell.exe"
; In Verknüpfungen löst der (64-Bit-)Explorer den Pfad auf — dort System32.
!define PS_LNK   "$WINDIR\System32\WindowsPowerShell\v1.0\powershell.exe"
!define PS_ARGS  '-NoProfile -ExecutionPolicy Bypass -File "$INSTDIR\oserp-wsl.ps1"'
!define PS_HIDE  '-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File "$INSTDIR\oserp-wsl.ps1"'

Name "${APP} ${VERSION}"
OutFile "${OUTFILE}"
InstallDir "$LOCALAPPDATA\${APP}"
RequestExecutionLevel user
ShowInstDetails show
BrandingText "${APP} ${VERSION}"

VIProductVersion "0.0.0.0"
VIAddVersionKey "ProductName" "${APP}"
VIAddVersionKey "FileDescription" "${APP} Installer"
VIAddVersionKey "FileVersion" "${VERSION}"
VIAddVersionKey "ProductVersion" "${VERSION}"
VIAddVersionKey "LegalCopyright" "Inter-Data (Ciatronical), AGPL-3.0-or-later"

!include "MUI2.nsh"
!include "LogicLib.nsh"
!include "WinVer.nsh"
!include "Sections.nsh"

!define MUI_ICON   "${STAGE}/oserp.ico"
!define MUI_UNICON "${STAGE}/oserp.ico"
!define MUI_ABORTWARNING

!define MUI_WELCOMEPAGE_TITLE "OpensourceERP installieren"
!define MUI_WELCOMEPAGE_TEXT "OpensourceERP läuft unter Windows in einer eigenen Linux-Umgebung (WSL 2). Der Installer richtet sie vollständig ein.$\r$\n$\r$\nVoraussetzungen:$\r$\n  •  Windows 10 (ab Version 2004) oder Windows 11, 64 Bit$\r$\n  •  Internetverbindung (es werden 1 bis 2,5 GB geladen)$\r$\n  •  etwa 6 GB freier Speicherplatz$\r$\n  •  Virtualisierung im BIOS/UEFI eingeschaltet$\r$\n$\r$\nIst WSL noch nicht eingeschaltet, fragt Windows einmal nach Administratorrechten und muss neu gestartet werden. Danach geht die Einrichtung von selbst weiter.$\r$\n$\r$\nDie Einrichtung dauert 10 bis 30 Minuten."
!insertmacro MUI_PAGE_WELCOME
!insertmacro MUI_PAGE_LICENSE "${STAGE}/LICENSE.txt"
!insertmacro MUI_PAGE_COMPONENTS
!insertmacro MUI_PAGE_INSTFILES

!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES

!insertmacro MUI_LANGUAGE "German"

; -----------------------------------------------------------------------------
;  Prüfungen vor dem Start
; -----------------------------------------------------------------------------
Function .onInit
  ${IfNot} ${AtLeastWin10}
    MessageBox MB_OK|MB_ICONSTOP "OpensourceERP braucht Windows 10 (ab Version 2004) oder Windows 11."
    Abort
  ${EndIf}
  ${IfNot} ${AtLeastBuild} 19041
    MessageBox MB_OK|MB_ICONSTOP "Dieses Windows 10 ist zu alt für WSL 2. Bitte Windows aktualisieren (mindestens Version 2004)."
    Abort
  ${EndIf}
  ${IfNot} ${FileExists} "$WINDIR\Sysnative\wsl.exe"
    MessageBox MB_OK|MB_ICONSTOP "OpensourceERP braucht ein 64-Bit-Windows mit WSL (wsl.exe wurde nicht gefunden)."
    Abort
  ${EndIf}
FunctionEnd

; -----------------------------------------------------------------------------
;  Abschnitte
; -----------------------------------------------------------------------------
Section "OpensourceERP" SecMain
  SectionIn RO
  SetOutPath "$INSTDIR"
  File "${STAGE}/opensource-erp.deb"
  File "${STAGE}/oserp-wsl.ps1"
  File "${STAGE}/oserp-wsl-setup.sh"
  File "${STAGE}/oserp.ico"
  File "${STAGE}/LICENSE.txt"
  File "${STAGE}/LIESMICH.txt"
  WriteUninstaller "$INSTDIR\Deinstallieren.exe"

  WriteRegStr   HKCU "${REGKEY}" "DisplayName"     "${APP}"
  WriteRegStr   HKCU "${REGKEY}" "DisplayVersion"  "${VERSION}"
  WriteRegStr   HKCU "${REGKEY}" "Publisher"       "Inter-Data (Ciatronical)"
  WriteRegStr   HKCU "${REGKEY}" "DisplayIcon"     "$INSTDIR\oserp.ico"
  WriteRegStr   HKCU "${REGKEY}" "InstallLocation" "$INSTDIR"
  WriteRegStr   HKCU "${REGKEY}" "UninstallString" '"$INSTDIR\Deinstallieren.exe"'
  WriteRegDWORD HKCU "${REGKEY}" "NoModify" 1
  WriteRegDWORD HKCU "${REGKEY}" "NoRepair" 1

  ; Verknüpfungen. SW_SHOWMINIMIZED bei den unsichtbaren Aufrufen: so blitzt
  ; kein Konsolenfenster auf, bis PowerShell sein Fenster versteckt hat.
  CreateDirectory "$SMPROGRAMS\${APP}"
  CreateShortcut "$DESKTOP\${APP}.lnk"                      "${PS_LNK}" '${PS_HIDE} -Action open'  "$INSTDIR\oserp.ico" 0 SW_SHOWMINIMIZED "" "OpensourceERP im Browser öffnen"
  CreateShortcut "$SMPROGRAMS\${APP}\${APP}.lnk"            "${PS_LNK}" '${PS_HIDE} -Action open'  "$INSTDIR\oserp.ico" 0 SW_SHOWMINIMIZED "" "OpensourceERP im Browser öffnen"
  CreateShortcut "$SMPROGRAMS\${APP}\${APP} anhalten.lnk"   "${PS_LNK}" '${PS_ARGS} -Action stop'   "$INSTDIR\oserp.ico" 0 SW_SHOWNORMAL "" "OpensourceERP anhalten"
  CreateShortcut "$SMPROGRAMS\${APP}\Datensicherung.lnk"    "${PS_LNK}" '${PS_ARGS} -Action backup' "$INSTDIR\oserp.ico" 0 SW_SHOWNORMAL "" "Komplette Sicherung nach Dokumente"
  CreateShortcut "$SMPROGRAMS\${APP}\${APP} einrichten.lnk" "${PS_LNK}" '${PS_ARGS} -Action install -Resume' "$INSTDIR\oserp.ico" 0 SW_SHOWNORMAL "" "Einrichtung fortsetzen oder wiederholen"
  CreateShortcut "$SMPROGRAMS\${APP}\Status.lnk"            "${PS_LNK}" '${PS_ARGS} -Action status' "$INSTDIR\oserp.ico" 0 SW_SHOWNORMAL "" "Zustand anzeigen"
  CreateShortcut "$SMPROGRAMS\${APP}\Liesmich.lnk"          "$INSTDIR\LIESMICH.txt"
  CreateShortcut "$SMPROGRAMS\${APP}\Deinstallieren.lnk"    "$INSTDIR\Deinstallieren.exe"
  ; Autostart: Umgebung nach der Anmeldung im Hintergrund starten
  CreateShortcut "$SMSTARTUP\${APP}.lnk"                    "${PS_LNK}" '${PS_HIDE} -Action start' "$INSTDIR\oserp.ico" 0 SW_SHOWMINIMIZED "" "OpensourceERP im Hintergrund starten"
SectionEnd

Section "PDF-Druck (LaTeX)" SecLatex
  ; Nur eine Auswahl — ausgewertet im Abschnitt "Einrichten"
SectionEnd

Section "-Einrichten" SecRun
  StrCpy $1 ""
  ${IfNot} ${SectionIsSelected} ${SecLatex}
    StrCpy $1 " -NoLatex"
  ${EndIf}

  ; Schon eingerichtet (Installer einer neueren Version): nur das DEB neu einspielen
  nsExec::ExecToStack '"$WINDIR\Sysnative\cmd.exe" /c "set WSL_UTF8=1&& wsl.exe --list --quiet 2>nul | findstr /x /c:OSERP"'
  Pop $0
  Pop $2
  ${If} $0 == 0
    DetailPrint "OpensourceERP ist schon eingerichtet — wird aktualisiert ..."
    ExecWait '"${PS_INST}" ${PS_ARGS} -Action update' $0
    ${If} $0 != 0
      MessageBox MB_OK|MB_ICONEXCLAMATION "Die Aktualisierung ist fehlgeschlagen. Die Meldungen standen im Einrichtungsfenster."
    ${EndIf}
    Return
  ${EndIf}

  DetailPrint "Einrichtung läuft in einem eigenen Fenster — bitte warten ..."
  ExecWait '"${PS_INST}" ${PS_ARGS} -Action install$1' $0
  ${If} $0 == 3010
    MessageBox MB_YESNO|MB_ICONQUESTION "Windows muss einmal neu gestartet werden, damit WSL arbeitet.$\r$\nNach der nächsten Anmeldung geht die Einrichtung von selbst weiter.$\r$\n$\r$\nJetzt neu starten?" IDNO +2
    Reboot
    DetailPrint "Neustart steht aus — danach geht die Einrichtung weiter."
  ${ElseIf} $0 != 0
    MessageBox MB_OK|MB_ICONEXCLAMATION "Die Einrichtung ist nicht fertig geworden.$\r$\nDie Meldungen standen im Einrichtungsfenster. Wiederholen: Startmenü › OpensourceERP › OpensourceERP einrichten."
  ${Else}
    DetailPrint "OpensourceERP ist eingerichtet."
  ${EndIf}
SectionEnd

LangString DESC_SecMain  ${LANG_GERMAN} "OpensourceERP mit Datenbank und Webserver in einer eigenen WSL-Umgebung."
LangString DESC_SecLatex ${LANG_GERMAN} "Wird für Angebote, Rechnungen und Briefe als PDF gebraucht (etwa 1,5 GB). Lässt sich später nachinstallieren."
!insertmacro MUI_FUNCTION_DESCRIPTION_BEGIN
  !insertmacro MUI_DESCRIPTION_TEXT ${SecMain}  $(DESC_SecMain)
  !insertmacro MUI_DESCRIPTION_TEXT ${SecLatex} $(DESC_SecLatex)
!insertmacro MUI_FUNCTION_DESCRIPTION_END

; -----------------------------------------------------------------------------
;  Deinstallation
; -----------------------------------------------------------------------------
Function un.onInit
  MessageBox MB_YESNO|MB_ICONEXCLAMATION|MB_DEFBUTTON2 "OpensourceERP wird samt ALLEN Daten entfernt: Datenbanken, Dokumente und Druckvorlagen in der WSL-Umgebung $\"OSERP$\".$\r$\n$\r$\nVorher sichern: Startmenü › OpensourceERP › Datensicherung.$\r$\n$\r$\nWirklich alles löschen?" IDYES +2
  Abort
FunctionEnd

Section "Uninstall"
  DetailPrint "Entferne die WSL-Umgebung OSERP ..."
  ExecWait '"${PS_INST}" -NoProfile -ExecutionPolicy Bypass -File "$INSTDIR\oserp-wsl.ps1" -Action uninstall -Quiet' $0

  Delete "$DESKTOP\${APP}.lnk"
  Delete "$SMSTARTUP\${APP}.lnk"
  RMDir /r "$SMPROGRAMS\${APP}"
  DeleteRegKey HKCU "${REGKEY}"
  DeleteRegValue HKCU "Software\Microsoft\Windows\CurrentVersion\RunOnce" "OpensourceERPSetup"

  Delete "$INSTDIR\opensource-erp.deb"
  Delete "$INSTDIR\oserp-wsl.ps1"
  Delete "$INSTDIR\oserp-wsl-setup.sh"
  Delete "$INSTDIR\oserp.ico"
  Delete "$INSTDIR\LICENSE.txt"
  Delete "$INSTDIR\LIESMICH.txt"
  Delete "$INSTDIR\oserp-state.json"
  Delete "$INSTDIR\Deinstallieren.exe"
  RMDir /r "$INSTDIR\cache"
  RMDir /r "$INSTDIR\distro"
  RMDir "$INSTDIR"
SectionEnd
