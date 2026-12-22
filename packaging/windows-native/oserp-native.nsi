; =============================================================================
;  OpensourceERP — nativer Windows-Installer (NSIS 3)
; =============================================================================
;  Gebaut von packaging/build-win.sh:
;    makensis -INPUTCHARSET UTF8 -DVERSION=... -DSTAGE=... -DOUTFILE=... oserp-native.nsi
;
;  Der Installer legt das fertig gebaute Programm nach <Ordner>\app-neu und
;  ruft oserp-native.ps1 -Action install auf. Dort steht die eigentliche
;  Arbeit: Laufzeit laden (PHP, PostgreSQL, Apache, Node, Poppler, TeX),
;  Dienste und geplante Aufgaben einrichten.
; =============================================================================
Unicode true
SetCompressor /SOLID lzma

!ifndef VERSION
  !define VERSION "0"
!endif
!ifndef STAGE
  !error "STAGE fehlt (Ordner mit app-neu, Skript, Symbol, LICENSE.txt, LIESMICH.txt)"
!endif
!ifndef OUTFILE
  !define OUTFILE "OpensourceERP-Setup.exe"
!endif

!define APP      "OpensourceERP"
!define REGKEY   "Software\Microsoft\Windows\CurrentVersion\Uninstall\OpensourceERP"
; Der Installer ist ein 32-Bit-Programm: "Sysnative" führt zur 64-Bit-PowerShell.
!define PS_INST  "$WINDIR\Sysnative\WindowsPowerShell\v1.0\powershell.exe"
; In Verknüpfungen löst der (64-Bit-)Explorer den Pfad auf — dort System32.
!define PS_LNK   "$WINDIR\System32\WindowsPowerShell\v1.0\powershell.exe"
!define PS_ARGS  '-NoProfile -ExecutionPolicy Bypass -File "$INSTDIR\oserp-native.ps1"'
!define PS_HIDE  '-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File "$INSTDIR\oserp-native.ps1"'

Name "${APP}"
OutFile "${OUTFILE}"
RequestExecutionLevel admin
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
!include "x64.nsh"

!define MUI_ICON   "${STAGE}/oserp.ico"
!define MUI_UNICON "${STAGE}/oserp.ico"
!define MUI_ABORTWARNING

!define MUI_WELCOMEPAGE_TITLE "OpensourceERP installieren"
!define MUI_WELCOMEPAGE_TEXT "Der Installer richtet OpensourceERP mit Datenbank und Webserver auf diesem Rechner ein.$\r$\n$\r$\nVoraussetzungen:$\r$\n  •  Windows 10 oder Windows 11, 64 Bit$\r$\n  •  Internetverbindung: Datenbank, Webserver, PHP und LaTeX werden von den Herstellerseiten geladen (0,5 bis 2,5 GB)$\r$\n  •  etwa 5 GB freier Speicherplatz$\r$\n$\r$\nDie Einrichtung dauert 10 bis 40 Minuten."
!insertmacro MUI_PAGE_WELCOME
!insertmacro MUI_PAGE_LICENSE "${STAGE}/LICENSE.txt"
!insertmacro MUI_PAGE_COMPONENTS
!define MUI_DIRECTORYPAGE_TEXT_TOP "Der Ordner darf keine Leerzeichen enthalten (LaTeX kommt damit nicht zurecht)."
!insertmacro MUI_PAGE_DIRECTORY
!insertmacro MUI_PAGE_INSTFILES

!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES

!insertmacro MUI_LANGUAGE "German"

Var KeepData

; -----------------------------------------------------------------------------
;  Prüfungen
; -----------------------------------------------------------------------------
Function .onInit
  ${IfNot} ${AtLeastWin10}
    MessageBox MB_OK|MB_ICONSTOP "OpensourceERP braucht Windows 10 oder Windows 11."
    Abort
  ${EndIf}
  ${IfNot} ${RunningX64}
    MessageBox MB_OK|MB_ICONSTOP "OpensourceERP braucht ein 64-Bit-Windows."
    Abort
  ${EndIf}
  ; Vorgabe: <Systemlaufwerk>\OpensourceERP — bewusst nicht unter "Program Files"
  StrCpy $0 "$WINDIR" 2
  StrCpy $INSTDIR "$0\${APP}"
  ; Vorhandene Installation: denselben Ordner nehmen
  SetRegView 64
  ReadRegStr $1 HKLM "${REGKEY}" "InstallLocation"
  ${If} $1 != ""
    StrCpy $INSTDIR "$1"
  ${EndIf}
FunctionEnd

; Ordner mit Leerzeichen ablehnen (der Weiter-Knopf bleibt grau)
Function .onVerifyInstDir
  Push $0
  Push $1
  StrCpy $0 0
  ${Do}
    StrCpy $1 "$INSTDIR" 1 $0
    ${If} $1 == ""
      ${ExitDo}
    ${EndIf}
    ${If} $1 == " "
      Pop $1
      Pop $0
      Abort
    ${EndIf}
    IntOp $0 $0 + 1
  ${Loop}
  Pop $1
  Pop $0
FunctionEnd

; -----------------------------------------------------------------------------
;  Abschnitte
; -----------------------------------------------------------------------------
Section "OpensourceERP" SecMain
  SectionIn RO
  SetRegView 64
  SetOutPath "$INSTDIR"
  ; Das Programm kommt nach app-neu; das Skript hält die Dienste an und
  ; übernimmt es nach app (Daten und Einstellungen bleiben dabei erhalten).
  RMDir /r "$INSTDIR\app-neu"
  File /r "${STAGE}/app-neu"
  File "${STAGE}/oserp-native.ps1"
  File "${STAGE}/oserp.ico"
  File "${STAGE}/LICENSE.txt"
  File "${STAGE}/LIESMICH.txt"
  WriteUninstaller "$INSTDIR\Deinstallieren.exe"

  WriteRegStr   HKLM "${REGKEY}" "DisplayName"     "${APP}"
  WriteRegStr   HKLM "${REGKEY}" "DisplayVersion"  "${VERSION}"
  WriteRegStr   HKLM "${REGKEY}" "Publisher"       "Inter-Data (Ciatronical)"
  WriteRegStr   HKLM "${REGKEY}" "DisplayIcon"     "$INSTDIR\oserp.ico"
  WriteRegStr   HKLM "${REGKEY}" "InstallLocation" "$INSTDIR"
  WriteRegStr   HKLM "${REGKEY}" "UninstallString" '"$INSTDIR\Deinstallieren.exe"'
  WriteRegDWORD HKLM "${REGKEY}" "NoModify" 1
  WriteRegDWORD HKLM "${REGKEY}" "NoRepair" 1

  SetShellVarContext all
  CreateDirectory "$SMPROGRAMS\${APP}"
  CreateShortcut "$DESKTOP\${APP}.lnk"                      "${PS_LNK}" '${PS_HIDE} -Action open'    "$INSTDIR\oserp.ico" 0 SW_SHOWMINIMIZED "" "OpensourceERP im Browser öffnen"
  CreateShortcut "$SMPROGRAMS\${APP}\${APP}.lnk"            "${PS_LNK}" '${PS_HIDE} -Action open'    "$INSTDIR\oserp.ico" 0 SW_SHOWMINIMIZED "" "OpensourceERP im Browser öffnen"
  CreateShortcut "$SMPROGRAMS\${APP}\Status.lnk"            "${PS_LNK}" '${PS_ARGS} -Action status'  "$INSTDIR\oserp.ico" 0 SW_SHOWNORMAL "" "Zustand der Dienste anzeigen"
  CreateShortcut "$SMPROGRAMS\${APP}\Datensicherung.lnk"    "${PS_LNK}" '${PS_ARGS} -Action backup'  "$INSTDIR\oserp.ico" 0 SW_SHOWNORMAL "" "Datenbanken und Dokumente nach Dokumente sichern"
  CreateShortcut "$SMPROGRAMS\${APP}\Dienste starten.lnk"   "${PS_LNK}" '${PS_ARGS} -Action start'   "$INSTDIR\oserp.ico" 0 SW_SHOWNORMAL "" "Datenbank, Webserver und Echtzeit-Dienst starten"
  CreateShortcut "$SMPROGRAMS\${APP}\Dienste anhalten.lnk"  "${PS_LNK}" '${PS_ARGS} -Action stop'    "$INSTDIR\oserp.ico" 0 SW_SHOWNORMAL "" "Datenbank, Webserver und Echtzeit-Dienst anhalten"
  CreateShortcut "$SMPROGRAMS\${APP}\${APP} einrichten.lnk" "${PS_LNK}" '${PS_ARGS} -Action install' "$INSTDIR\oserp.ico" 0 SW_SHOWNORMAL "" "Einrichtung wiederholen oder fortsetzen"
  CreateShortcut "$SMPROGRAMS\${APP}\Liesmich.lnk"          "$INSTDIR\LIESMICH.txt"
  CreateShortcut "$SMPROGRAMS\${APP}\Deinstallieren.lnk"    "$INSTDIR\Deinstallieren.exe"
SectionEnd

Section "PDF-Druck (LaTeX, etwa 1,5 GB)" SecLatex
  ; Nur eine Auswahl — ausgewertet im Abschnitt "Einrichten"
SectionEnd

Section /o "Zugriff aus dem Netzwerk erlauben" SecLan
  ; Nur eine Auswahl — ausgewertet im Abschnitt "Einrichten"
SectionEnd

Section "-Einrichten" SecRun
  StrCpy $1 ""
  ${IfNot} ${SectionIsSelected} ${SecLatex}
    StrCpy $1 "$1 -NoLatex"
  ${EndIf}
  ${If} ${SectionIsSelected} ${SecLan}
    StrCpy $1 "$1 -Lan"
  ${EndIf}

  DetailPrint "Einrichtung läuft in einem eigenen Fenster — bitte warten ..."
  ExecWait '"${PS_INST}" ${PS_ARGS} -Action install$1' $0
  ${If} $0 != 0
    MessageBox MB_OK|MB_ICONEXCLAMATION "Die Einrichtung ist nicht fertig geworden.$\r$\nDie Meldungen standen im Einrichtungsfenster. Wiederholen: Startmenü › OpensourceERP › OpensourceERP einrichten."
  ${Else}
    DetailPrint "OpensourceERP ist eingerichtet."
    ExecShell "" "${PS_LNK}" '${PS_HIDE} -Action open' SW_SHOWMINIMIZED
  ${EndIf}
SectionEnd

LangString DESC_SecMain  ${LANG_GERMAN} "OpensourceERP mit eigener PostgreSQL-Datenbank und Apache-Webserver."
LangString DESC_SecLatex ${LANG_GERMAN} "Wird für Angebote, Rechnungen und Briefe als PDF gebraucht. Lässt sich später über $\"OpensourceERP einrichten$\" nachholen."
LangString DESC_SecLan   ${LANG_GERMAN} "Andere Rechner im Netzwerk dürfen OpensourceERP im Browser öffnen (Firewall-Regel für private Netze und Domänen). Ohne Haken ist es nur an diesem Rechner erreichbar."
!insertmacro MUI_FUNCTION_DESCRIPTION_BEGIN
  !insertmacro MUI_DESCRIPTION_TEXT ${SecMain}  $(DESC_SecMain)
  !insertmacro MUI_DESCRIPTION_TEXT ${SecLatex} $(DESC_SecLatex)
  !insertmacro MUI_DESCRIPTION_TEXT ${SecLan}   $(DESC_SecLan)
!insertmacro MUI_FUNCTION_DESCRIPTION_END

; -----------------------------------------------------------------------------
;  Deinstallation
; -----------------------------------------------------------------------------
Function un.onInit
  StrCpy $KeepData "1"
  MessageBox MB_YESNOCANCEL|MB_ICONQUESTION "OpensourceERP wird entfernt.$\r$\n$\r$\nSollen die Daten erhalten bleiben (Datenbanken, Dokumente, Druckvorlagen, Einstellungen)?$\r$\n$\r$\nJa: Die Daten bleiben im Installationsordner.$\r$\nNein: ALLES wird gelöscht." IDYES behalten IDNO loeschen
  Abort
  loeschen:
    MessageBox MB_YESNO|MB_ICONEXCLAMATION|MB_DEFBUTTON2 "Wirklich alle Daten unwiderruflich löschen?" IDYES +2
    Abort
    StrCpy $KeepData "0"
  behalten:
FunctionEnd

Section "Uninstall"
  SetRegView 64
  SetShellVarContext all
  DetailPrint "Entferne Dienste und Aufgaben ..."
  ${If} $KeepData == "0"
    ExecWait '"${PS_INST}" -NoProfile -ExecutionPolicy Bypass -File "$INSTDIR\oserp-native.ps1" -Action uninstall -RemoveData -Quiet' $0
  ${Else}
    ExecWait '"${PS_INST}" -NoProfile -ExecutionPolicy Bypass -File "$INSTDIR\oserp-native.ps1" -Action uninstall -Quiet' $0
  ${EndIf}

  Delete "$DESKTOP\${APP}.lnk"
  RMDir /r "$SMPROGRAMS\${APP}"
  DeleteRegKey HKLM "${REGKEY}"

  Delete "$INSTDIR\oserp-native.ps1"
  Delete "$INSTDIR\oserp.ico"
  Delete "$INSTDIR\LICENSE.txt"
  Delete "$INSTDIR\LIESMICH.txt"
  Delete "$INSTDIR\Deinstallieren.exe"
  ${If} $KeepData == "0"
    RMDir /r "$INSTDIR"
  ${Else}
    RMDir "$INSTDIR"
  ${EndIf}
SectionEnd
