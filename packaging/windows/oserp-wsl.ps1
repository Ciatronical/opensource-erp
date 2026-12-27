# =============================================================================
#  OpensourceERP unter Windows — Einrichtung und Steuerung (WSL2)
# =============================================================================
#  OpensourceERP läuft unter Windows in einer eigenen WSL2-Umgebung namens
#  "OSERP" (Ubuntu). Darin wird dasselbe DEB-Paket installiert wie auf einem
#  Linux-Rechner. Dieses Skript wird vom Installer (OpensourceERP-Setup.exe)
#  und von den Verknüpfungen aufgerufen.
#
#  Aktionen:
#    install     WSL einrichten, Ubuntu importieren, DEB installieren
#    start       Umgebung starten (hält sie im Hintergrund am Laufen)
#    open        wie start, öffnet danach den Browser
#    stop        Umgebung anhalten
#    backup      komplette Umgebung als .tar in "Dokumente" sichern
#    update      mitgeliefertes DEB einspielen (ruft der Installer einer neueren Version auf)
#    uninstall   Umgebung samt allen Daten entfernen
#    status      Zustand anzeigen
#
#  Windows PowerShell 5.1 (in Windows 10/11 enthalten) genügt.
# =============================================================================
param(
    [ValidateSet('install', 'start', 'open', 'stop', 'backup', 'update', 'uninstall', 'status')]
    [string]$Action = 'status',
    [int]$Port = 0,
    [switch]$NoLatex,
    [switch]$Resume,
    [switch]$Quiet
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$Distro      = 'OSERP'
$DefaultPort = 8080
$BaseDir     = $PSScriptRoot
$DistroDir   = Join-Path $BaseDir 'distro'
$CacheDir    = Join-Path $BaseDir 'cache'
$StateFile   = Join-Path $BaseDir 'oserp-state.json'
$RootfsBase  = 'https://cloud-images.ubuntu.com/wsl/releases/24.04/current'
$RunOnceKey  = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\RunOnce'
$ExitReboot  = 3010

# wsl.exe schreibt sonst UTF-16 — damit lässt sich die Ausgabe nicht auswerten
$env:WSL_UTF8 = '1'
try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch { }

function Say($Text)  { if (-not $Quiet) { Write-Host $Text } }
function Step($Text) { if (-not $Quiet) { Write-Host ''; Write-Host "=== $Text ===" -ForegroundColor Cyan } }
function Fail($Text) { throw $Text }

# --------------------------------------------------------------------------
#  Zustand (Port, LaTeX-Wahl) — überlebt den Neustart zwischen den Phasen
# --------------------------------------------------------------------------
function Read-State {
    $s = @{ Port = $DefaultPort; NoLatex = $false; WslEnableTried = $false }
    if (Test-Path $StateFile) {
        try {
            $j = Get-Content $StateFile -Raw | ConvertFrom-Json
            if ($j.Port) { $s.Port = [int]$j.Port }
            if ($j.NoLatex) { $s.NoLatex = [bool]$j.NoLatex }
            if ($j.WslEnableTried) { $s.WslEnableTried = [bool]$j.WslEnableTried }
        } catch { }
    }
    return $s
}
function Write-State($State) {
    $State | ConvertTo-Json | Set-Content -Path $StateFile -Encoding UTF8
}

# --------------------------------------------------------------------------
#  WSL-Hilfen
# --------------------------------------------------------------------------
#  Fehlerausgaben von wsl.exe nie mit 2>&1 in PowerShell einfangen: 5.1 macht
#  daraus Fehlerobjekte und bricht bei ErrorActionPreference=Stop ab. Stille
#  Abfragen laufen deshalb über cmd.
function Test-WslCommand($Arguments) {
    cmd.exe /c "wsl.exe $Arguments >nul 2>&1"
    return ($LASTEXITCODE -eq 0)
}
# "wsl --status" gelingt schon, sobald das WSL-Paket installiert ist. Starten lässt sich
# eine Umgebung aber erst, wenn auch die Windows-Komponente VirtualMachinePlatform aktiv
# ist — und die wird es erst nach einem Neustart. Erkennbar am Dienst vmcompute
# (ohne ihn scheitert der Import mit HCS_E_SERVICE_NOT_AVAILABLE).
function Test-WslReady {
    return ((Test-WslCommand '--status') -and [bool](Get-Service -Name 'vmcompute' -ErrorAction SilentlyContinue))
}

function Get-WslList($Arguments) {
    $out = cmd.exe /c "wsl.exe $Arguments 2>nul"
    if ($null -eq $out) { return @() }
    return @($out | ForEach-Object { ($_ -replace "`0", '').Trim() } | Where-Object { $_ -ne '' })
}
function Test-DistroExists  { return ((Get-WslList '--list --quiet') -contains $Distro) }
function Test-DistroRunning { return ((Get-WslList '--list --running --quiet') -contains $Distro) }

# Befehl als root in der Umgebung, Arbeitsverzeichnis = Installationsordner.
# --exec übergibt die Argumente unverändert (keine Shell, keine Probleme mit
# Leerzeichen im Benutzernamen).
function Invoke-InDistro {
    param([string[]]$Command)
    # Out-Host: die Ausgabe soll ins Fenster, nicht in den Rückgabewert
    & wsl.exe -d $Distro -u root --cd $BaseDir --exec @Command | Out-Host
    return $LASTEXITCODE
}

function Test-Http($Port) {
    try {
        $r = Invoke-WebRequest -Uri "http://localhost:$Port/" -UseBasicParsing -TimeoutSec 5
        return ($r.StatusCode -ge 200 -and $r.StatusCode -lt 500)
    } catch {
        return $false
    }
}
function Wait-Http($Port, $Seconds) {
    $end = (Get-Date).AddSeconds($Seconds)
    while ((Get-Date) -lt $end) {
        if (Test-Http $Port) { return $true }
        Start-Sleep -Seconds 2
    }
    return $false
}

# WSL beendet eine Umgebung, sobald kein Windows-Prozess mehr mit ihr verbunden
# ist — auch wenn darin Dienste laufen. Ein unsichtbarer wsl.exe mit "sleep
# infinity" hält sie am Leben.
function Start-KeepAlive {
    Start-Process -FilePath 'wsl.exe' -WindowStyle Hidden `
        -ArgumentList @('-d', $Distro, '-u', 'root', '--exec', '/bin/sleep', 'infinity') | Out-Null
}

# --------------------------------------------------------------------------
#  Aktion: install
# --------------------------------------------------------------------------
function Enable-Wsl {
    Step 'Windows-Subsystem für Linux (WSL) einschalten'
    Say 'Dafür fragt Windows gleich nach Administratorrechten.'
    # Neuere Windows-Stände: "wsl --install --no-distribution". Kennt das
    # eingebaute wsl.exe die Option noch nicht, die beiden Funktionen direkt
    # über DISM einschalten.
    $cmd = 'wsl.exe --install --no-distribution || ( ' +
           'dism.exe /online /enable-feature /featurename:Microsoft-Windows-Subsystem-Linux /all /norestart & ' +
           'dism.exe /online /enable-feature /featurename:VirtualMachinePlatform /all /norestart )'
    try {
        $p = Start-Process -FilePath 'cmd.exe' -ArgumentList @('/c', $cmd) -Verb RunAs -Wait -PassThru
    } catch {
        Fail 'Ohne Administratorrechte lässt sich WSL nicht einschalten.'
    }
    # 3010 = Erfolg, Neustart nötig
    if ($p.ExitCode -ne 0 -and $p.ExitCode -ne $ExitReboot) {
        Say "Hinweis: Die Einrichtung meldete den Code $($p.ExitCode)."
    }
}

function Request-Reboot {
    $resume = "powershell.exe -NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`" -Action install -Resume"
    New-Item -Path $RunOnceKey -Force | Out-Null
    Set-ItemProperty -Path $RunOnceKey -Name 'OpensourceERPSetup' -Value $resume
    Say ''
    Say 'Windows muss einmal neu gestartet werden.'
    Say 'Nach der nächsten Anmeldung geht die Einrichtung von selbst weiter.'
    # Vom Installer aufgerufen zeigt der die Rückfrage zum Neustart; sonst
    # bliebe hier keine Zeit zum Lesen.
    if ($Resume) { Read-Host 'Eingabetaste drücken, um das Fenster zu schließen' | Out-Null }
    exit $ExitReboot
}

function Get-Rootfs {
    $arch = 'amd64'
    if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64' -or $env:PROCESSOR_ARCHITEW6432 -eq 'ARM64') { $arch = 'arm64' }
    $name = "ubuntu-noble-wsl-$arch-wsl.rootfs.tar.gz"
    $file = Join-Path $CacheDir $name
    New-Item -ItemType Directory -Path $CacheDir -Force | Out-Null

    $sums = (Invoke-WebRequest -Uri "$RootfsBase/SHA256SUMS" -UseBasicParsing).Content
    if ($sums -is [byte[]]) { $sums = [System.Text.Encoding]::ASCII.GetString($sums) }
    $expected = $null
    foreach ($line in ($sums -split "`n")) {
        if ($line -match '^([0-9a-fA-F]{64})\s+\*?(.+)$' -and $Matches[2].Trim() -eq $name) { $expected = $Matches[1].ToLower() }
    }
    if (-not $expected) { Fail "Prüfsumme für $name nicht gefunden ($RootfsBase/SHA256SUMS)." }

    $ok = $false
    if (Test-Path $file) {
        $ok = ((Get-FileHash -Path $file -Algorithm SHA256).Hash.ToLower() -eq $expected)
    }
    if (-not $ok) {
        Say "Lade Ubuntu 24.04 für WSL (etwa 350 MB) ..."
        & curl.exe --location --fail --retry 3 --output $file "$RootfsBase/$name" | Out-Host
        if ($LASTEXITCODE -ne 0) { Fail 'Download von Ubuntu fehlgeschlagen. Besteht eine Internetverbindung?' }
        if ((Get-FileHash -Path $file -Algorithm SHA256).Hash.ToLower() -ne $expected) {
            Remove-Item $file -Force
            Fail 'Die heruntergeladene Datei ist beschädigt (Prüfsumme stimmt nicht). Bitte noch einmal versuchen.'
        }
    }
    return $file
}

function Invoke-Install {
    $state = Read-State
    if (-not $Resume) {
        if ($Port -gt 0) { $state.Port = $Port }
        $state.NoLatex = [bool]$NoLatex
        Write-State $state
    }
    $deb = Join-Path $BaseDir 'opensource-erp.deb'
    if (-not (Test-Path $deb)) { Fail "opensource-erp.deb fehlt in $BaseDir." }

    Say 'OpensourceERP wird eingerichtet. Das dauert je nach Internetverbindung'
    Say '10 bis 30 Minuten. Dieses Fenster bitte offen lassen.'

    if (-not (Test-WslReady)) {
        if ($state.WslEnableTried) {
            # Zweiter Anlauf (nach dem Neustart): bei älteren Windows-Ständen
            # fehlt jetzt nur noch der Kernel.
            Step 'WSL aktualisieren'
            & wsl.exe --update | Out-Host
            if (-not (Test-WslReady)) {
                # Beim nächsten Versuch wieder von vorn
                $state.WslEnableTried = $false
                Write-State $state
                Fail ('WSL lässt sich nicht starten. Häufigste Ursache: Die Virtualisierung ist im BIOS/UEFI ' +
                      'abgeschaltet (Intel VT-x bzw. AMD-V/SVM). Bitte dort einschalten und die Einrichtung ' +
                      'über "OpensourceERP einrichten" im Startmenü wiederholen.')
            }
        } else {
            Enable-Wsl
            $state.WslEnableTried = $true
            Write-State $state
            if (-not (Test-WslReady)) { Request-Reboot }
        }
    }

    Step 'WSL vorbereiten'
    cmd.exe /c 'wsl.exe --update >nul 2>&1'
    cmd.exe /c 'wsl.exe --set-default-version 2 >nul 2>&1'

    if (Test-DistroExists) {
        Say "Die Umgebung $Distro gibt es schon — sie wird weiterverwendet."
    } else {
        Step 'Ubuntu einrichten'
        $rootfs = Get-Rootfs
        New-Item -ItemType Directory -Path $DistroDir -Force | Out-Null
        & wsl.exe --import $Distro $DistroDir $rootfs --version 2 | Out-Host
        if ($LASTEXITCODE -ne 0) {
            Fail ('Ubuntu ließ sich nicht einrichten. Ist die Virtualisierung im BIOS/UEFI eingeschaltet ' +
                  '(Intel VT-x bzw. AMD-V/SVM)?')
        }
    }

    Step 'Umgebung vorbereiten'
    if ((Invoke-InDistro @('/bin/bash', './oserp-wsl-setup.sh', 'prepare')) -ne 0) { Fail 'Vorbereitung der Umgebung fehlgeschlagen.' }
    # systemd=true aus /etc/wsl.conf greift erst nach einem Neustart der Umgebung
    & wsl.exe --terminate $Distro | Out-Null
    Start-Sleep -Seconds 3

    Step 'OpensourceERP installieren'
    $mode = 'latex'
    if ($state.NoLatex) { $mode = 'nolatex' }
    if ((Invoke-InDistro @('/bin/bash', './oserp-wsl-setup.sh', 'install', "$($state.Port)", $mode)) -ne 0) {
        Fail 'Die Installation in der Umgebung ist fehlgeschlagen. Die Meldungen stehen oben.'
    }

    Step 'Starten'
    Start-KeepAlive
    if (Wait-Http $state.Port 120) {
        Say ''
        Write-Host "OpensourceERP läuft:  http://localhost:$($state.Port)/" -ForegroundColor Green
        Say 'Der Setup-Assistent im Browser legt Administrator und erste Firma an.'
        Say 'Ohne eigene Angabe gilt zunächst der Zugang admin / admin.'
        Start-Process "http://localhost:$($state.Port)/"
    } else {
        Say ''
        Say "OpensourceERP ist installiert, antwortet aber noch nicht auf http://localhost:$($state.Port)/."
        Say 'Bitte in einer Minute die Verknüpfung "OpensourceERP" auf dem Desktop öffnen.'
    }
}

# --------------------------------------------------------------------------
#  Aktionen: start / open / stop / backup / update / uninstall / status
# --------------------------------------------------------------------------
function Invoke-Start([bool]$OpenBrowser) {
    $state = Read-State
    if (-not (Test-DistroExists)) {
        if ($OpenBrowser) {
            Add-Type -AssemblyName System.Windows.Forms
            [System.Windows.Forms.MessageBox]::Show(
                'OpensourceERP ist noch nicht fertig eingerichtet. Bitte "OpensourceERP einrichten" im Startmenü ausführen.',
                'OpensourceERP') | Out-Null
        }
        exit 1
    }
    if (-not (Test-DistroRunning)) { Start-KeepAlive }
    if ($OpenBrowser) {
        Wait-Http $state.Port 90 | Out-Null
        Start-Process "http://localhost:$($state.Port)/"
    }
}

function Invoke-Stop {
    if (Test-DistroExists) { & wsl.exe --terminate $Distro }
    Say 'OpensourceERP ist angehalten.'
}

function Invoke-Backup {
    if (-not (Test-DistroExists)) { Fail 'OpensourceERP ist nicht eingerichtet.' }
    $target = Join-Path ([Environment]::GetFolderPath('MyDocuments')) ("OpensourceERP-Sicherung-{0}.tar" -f (Get-Date -Format 'yyyy-MM-dd_HHmm'))
    Say 'Für die Sicherung wird OpensourceERP kurz angehalten.'
    & wsl.exe --terminate $Distro | Out-Null
    Say "Sichere nach $target ..."
    & wsl.exe --export $Distro $target
    $code = $LASTEXITCODE
    Start-KeepAlive
    if ($code -ne 0) { Fail 'Die Sicherung ist fehlgeschlagen.' }
    Say ''
    Say "Fertig: $target"
    Say 'Die Datei enthält die komplette Umgebung mit Datenbanken und Dokumenten.'
    Say "Zurückspielen:  wsl --unregister $Distro  und dann  wsl --import $Distro `"$DistroDir`" `"$target`""
}

function Invoke-Update {
    if (-not (Test-DistroExists)) { Fail 'OpensourceERP ist nicht eingerichtet.' }
    $state = Read-State
    Step 'OpensourceERP aktualisieren'
    $mode = 'latex'
    if ($state.NoLatex) { $mode = 'nolatex' }
    if ((Invoke-InDistro @('/bin/bash', './oserp-wsl-setup.sh', 'install', "$($state.Port)", $mode)) -ne 0) { Fail 'Die Aktualisierung ist fehlgeschlagen.' }
    if (-not (Test-DistroRunning)) { Start-KeepAlive }
    Say "Fertig. http://localhost:$($state.Port)/"
}

function Invoke-Uninstall {
    if (Test-DistroExists) {
        & wsl.exe --terminate $Distro | Out-Null
        & wsl.exe --unregister $Distro
    }
    Remove-ItemProperty -Path $RunOnceKey -Name 'OpensourceERPSetup' -ErrorAction SilentlyContinue
    foreach ($p in @($DistroDir, $CacheDir, $StateFile)) {
        if (Test-Path $p) { Remove-Item $p -Recurse -Force -ErrorAction SilentlyContinue }
    }
}

function Invoke-Status {
    $state = Read-State
    Say "WSL bereit:          $(Test-WslReady)"
    Say "Umgebung $($Distro):      $(Test-DistroExists)"
    Say "läuft:               $(Test-DistroRunning)"
    Say "http://localhost:$($state.Port)/  antwortet: $(Test-Http $state.Port)"
}

# --------------------------------------------------------------------------
#  Ablauf
# --------------------------------------------------------------------------
$interactive = @('install', 'backup', 'update', 'status', 'stop') -contains $Action
$code = 0
try {
    switch ($Action) {
        'install'   { Invoke-Install }
        'start'     { Invoke-Start $false }
        'open'      { Invoke-Start $true }
        'stop'      { Invoke-Stop }
        'backup'    { Invoke-Backup }
        'update'    { Invoke-Update }
        'uninstall' { Invoke-Uninstall }
        'status'    { Invoke-Status }
    }
} catch {
    $code = 1
    if ($interactive) {
        Write-Host ''
        Write-Host "FEHLER: $($_.Exception.Message)" -ForegroundColor Red
    }
}
if ($interactive -and -not $Quiet) {
    Write-Host ''
    Read-Host 'Eingabetaste drücken, um das Fenster zu schließen' | Out-Null
}
exit $code
