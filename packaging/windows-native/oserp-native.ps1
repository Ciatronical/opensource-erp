# =============================================================================
#  OpensourceERP nativ unter Windows — Einrichtung und Steuerung
# =============================================================================
#  Richtet OpensourceERP ohne WSL ein: PostgreSQL, Apache mit PHP, Node (SSE),
#  Poppler und TeX laufen als Windows-Programme. Der Installer
#  (OpensourceERP-Setup-nativ.exe) legt das fertig gebaute Programm nach
#  <Wurzel>\app-neu und ruft dieses Skript mit Administratorrechten auf.
#
#  Aufbau unter <Wurzel> (Vorgabe C:\OpensourceERP, bewusst ohne Leerzeichen):
#    app\         Programm (dist, backend, tools) samt settings.ini und Daten
#    runtime\     php, apache, pgsql, node, poppler, tex, bin
#    data\pgsql   Datenbank-Cluster
#    downloads\   geladene Archive (können nach der Einrichtung gelöscht werden)
#    logs\, tmp\
#
#  Aktionen:
#    install     alles einrichten bzw. das Programm aktualisieren
#    open        Browser öffnen
#    start/stop  Dienste starten/anhalten
#    status      Zustand anzeigen
#    backup      alle Datenbanken und Dokumente nach "Dokumente" sichern
#    uninstall   Dienste und Aufgaben entfernen (Daten nur mit -RemoveData)
#
#  Fremde Software wird zur Installationszeit von den Herstellerseiten geladen
#  (Versionen werden dort abgefragt, nichts ist fest eingetragen):
#    PHP 8.3 (windows.php.net) · PostgreSQL 16 (EnterpriseDB) · Apache
#    (Apache Lounge) · Node LTS (nodejs.org) · Poppler (GitHub) · TinyTeX
#    (GitHub) · Visual-C++-Laufzeit (Microsoft)
#  Liegt ein passendes Archiv schon in <Wurzel>\downloads, wird es genommen —
#  so lässt sich auch ohne Internet oder mit einer bestimmten Version installieren.
#
#  Windows PowerShell 5.1 genügt.
# =============================================================================
param(
    [ValidateSet('install', 'open', 'start', 'stop', 'status', 'backup', 'uninstall')]
    [string]$Action = 'status',
    [int]$Port = 0,
    [switch]$NoLatex,
    [switch]$Lan,
    [switch]$RemoveData,
    [switch]$Quiet
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
# Welche Schalter ausdrücklich angegeben wurden (in Funktionen nicht mehr sichtbar)
$GivenNoLatex = $PSBoundParameters.ContainsKey('NoLatex')
$GivenLan     = $PSBoundParameters.ContainsKey('Lan')
try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch { }
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$Root      = $PSScriptRoot
$App       = Join-Path $Root 'app'
$AppNew    = Join-Path $Root 'app-neu'
$Runtime   = Join-Path $Root 'runtime'
$Downloads = Join-Path $Root 'downloads'
$PgData    = Join-Path $Root 'data\pgsql'
$Logs      = Join-Path $Root 'logs'
$Tmp       = Join-Path $Root 'tmp'
$StateFile = Join-Path $Root 'oserp-state.json'

$PhpDir     = Join-Path $Runtime 'php'
$ApacheDir  = Join-Path $Runtime 'apache'
$PgDir      = Join-Path $Runtime 'pgsql'
$NodeDir    = Join-Path $Runtime 'node'
$PopplerDir = Join-Path $Runtime 'poppler'
$TexDir     = Join-Path $Runtime 'tex'
$BinDir     = Join-Path $Runtime 'bin'

$SvcApache = 'OSERP-Apache'
$SvcPg     = 'OSERP-PostgreSQL'
$TaskDir   = 'OpensourceERP'
$PhpLine   = '8.3'      # dieselbe Linie wie auf den Linux-Servern
$PgMajor   = '16'
$DbRole    = 'oserp'
$UserAgent = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) OpensourceERP-Setup'

function Say($Text)  { if (-not $Quiet) { Write-Host $Text } }
function Step($Text) { if (-not $Quiet) { Write-Host ''; Write-Host "=== $Text ===" -ForegroundColor Cyan } }
function Fail($Text) { throw $Text }
function Fwd($Path)  { return ($Path -replace '\\', '/') }

# --------------------------------------------------------------------------
#  Zustand
# --------------------------------------------------------------------------
function Read-State {
    $s = @{ Port = 8080; PgPort = 5433; NoLatex = $false; Lan = $false }
    if (Test-Path $StateFile) {
        try {
            $j = Get-Content $StateFile -Raw | ConvertFrom-Json
            foreach ($k in @('Port', 'PgPort')) { if ($j.$k) { $s[$k] = [int]$j.$k } }
            foreach ($k in @('NoLatex', 'Lan')) { if ($j.$k) { $s[$k] = [bool]$j.$k } }
        } catch { }
    }
    return $s
}
function Write-State($State) { $State | ConvertTo-Json | Set-Content -Path $StateFile -Encoding UTF8 }

function Test-Admin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    return (New-Object Security.Principal.WindowsPrincipal($id)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

# Datei ohne BOM schreiben: Apache, PHP und PostgreSQL lesen ein BOM als Inhalt
function Write-Plain($Path, $Text) {
    [System.IO.File]::WriteAllText($Path, $Text, (New-Object System.Text.UTF8Encoding($false)))
}

# Programm starten, Ausgabe ins Fenster, Rückgabewert zurück.
# Kein 2>&1: PowerShell 5.1 macht aus Fehlerausgaben Fehlerobjekte.
function Invoke-Tool {
    param([string]$File, [string[]]$Arguments, [string]$WorkDir)
    $old = Get-Location
    if ($WorkDir) { Set-Location $WorkDir }
    try {
        & $File @Arguments | Out-Host
        return $LASTEXITCODE
    } finally {
        Set-Location $old
    }
}

# Zugriff auf Administratoren (S-1-5-32-544) und SYSTEM (S-1-5-18) beschränken.
# Der Installationsordner erbt sonst die Rechte von C:\ — dort dürfen alle
# angemeldeten Benutzer lesen.
function Protect-Path($Path) {
    $flags = ''
    if (Test-Path $Path -PathType Container) { $flags = '(OI)(CI)' }
    & icacls.exe $Path /inheritance:r /grant:r "*S-1-5-32-544:${flags}F" "*S-1-5-18:${flags}F" /Q | Out-Null
}

function Test-PortFree($PortNumber) {
    try {
        $l = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Loopback, $PortNumber)
        $l.Start(); $l.Stop()
        return $true
    } catch {
        return $false
    }
}
function Find-FreePort($Start) {
    for ($p = $Start; $p -lt $Start + 50; $p++) { if (Test-PortFree $p) { return $p } }
    Fail "Kein freier Port ab $Start gefunden."
}

# --------------------------------------------------------------------------
#  Herunterladen und Entpacken
# --------------------------------------------------------------------------
function Get-Text($Url) {
    $r = Invoke-WebRequest -Uri $Url -UseBasicParsing -UserAgent $UserAgent
    if ($r.Content -is [byte[]]) { return [System.Text.Encoding]::UTF8.GetString($r.Content) }
    return [string]$r.Content
}

# Lädt $Url nach downloads\$Name, außer die Datei liegt schon dort.
# $Pattern: liegt eine Datei mit diesem Muster in downloads, wird sie genommen
# (eigene Version oder Installation ohne Internet).
function Get-Download {
    param([string]$Name, [string]$Url, [string]$Sha256, [string]$Pattern)
    New-Item -ItemType Directory -Path $Downloads -Force | Out-Null
    if ($Pattern) {
        $own = Get-ChildItem -Path $Downloads -Filter $Pattern -File -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($own) { Say "  nehme vorhandene Datei $($own.Name)"; return $own.FullName }
    }
    $file = Join-Path $Downloads $Name
    if (-not (Test-Path $file)) {
        Say "  lade $Name ..."
        $part = "$file.teil"
        & curl.exe --location --fail --retry 3 --silent --show-error --user-agent $UserAgent --output $part $Url | Out-Host
        if ($LASTEXITCODE -ne 0) {
            Remove-Item $part -Force -ErrorAction SilentlyContinue
            Fail "Download fehlgeschlagen: $Url"
        }
        Move-Item $part $file -Force
    }
    if ($Sha256) {
        $hash = (Get-FileHash -Path $file -Algorithm SHA256).Hash.ToLower()
        if ($hash -ne $Sha256.ToLower()) {
            Remove-Item $file -Force
            Fail "Prüfsumme von $Name stimmt nicht — die Datei wurde gelöscht, bitte noch einmal versuchen."
        }
    }
    return $file
}

# Entpackt ein ZIP. tar.exe (in Windows 10 ab 1803) ist bei großen Archiven
# um ein Vielfaches schneller als Expand-Archive.
function Expand-Zip($Zip, $Target) {
    New-Item -ItemType Directory -Path $Target -Force | Out-Null
    & tar.exe -xf $Zip -C $Target | Out-Host
    if ($LASTEXITCODE -ne 0) { Fail "Entpacken fehlgeschlagen: $Zip" }
}

# Viele Archive enthalten genau einen Oberordner: dessen Inhalt eine Ebene hochziehen
function Move-SingleFolderUp($Dir) {
    $items = @(Get-ChildItem -Path $Dir -Force)
    if ($items.Count -eq 1 -and $items[0].PSIsContainer) {
        $inner = $items[0].FullName
        Get-ChildItem -Path $inner -Force | Move-Item -Destination $Dir -Force
        Remove-Item $inner -Force
    }
}

# --------------------------------------------------------------------------
#  Bausteine
# --------------------------------------------------------------------------
function Install-VcRedist {
    # Immer die neueste Laufzeit einspielen: Apache und PHP stammen aus
    # verschiedenen Compiler-Jahrgängen, die neueste Laufzeit bedient alle.
    # Der Installer tut nichts, wenn schon dieselbe oder eine neuere da ist.
    $file = Get-Download -Name 'vc_redist.x64.exe' -Url 'https://aka.ms/vc14/vc_redist.x64.exe'
    $p = Start-Process -FilePath $file -ArgumentList '/install', '/quiet', '/norestart' -Wait -PassThru
    # 3010 = installiert, Neustart empfohlen; 1638 = neuere Version ist schon da
    if (@(0, 3010, 1638) -notcontains $p.ExitCode) { Say "  Hinweis: vc_redist meldete den Code $($p.ExitCode)" }
}

function Install-Php {
    if (Test-Path (Join-Path $PhpDir 'php.exe')) { Say '  PHP ist vorhanden'; return }
    $base = 'https://downloads.php.net/~windows/releases'
    $rel = (Get-Text "$base/releases.json") | ConvertFrom-Json
    $line = $rel.$PhpLine
    if (-not $line) { Fail "PHP $PhpLine steht nicht mehr in $base/releases.json — bitte ein Archiv php-$PhpLine.*-Win32-*-x64.zip (Thread Safe) nach $Downloads legen." }
    # Thread-Safe-Bau für x64 (für mod_php in Apache); der Compiler steht im Schlüssel
    $build = $line.PSObject.Properties | Where-Object { $_.Name -match '^ts-.*-x64$' } | Select-Object -First 1
    if (-not $build) { Fail "Kein Thread-Safe-Bau von PHP $PhpLine für x64 gefunden." }
    $zip = Get-Download -Name $build.Value.zip.path -Url "$base/$($build.Value.zip.path)" -Sha256 $build.Value.zip.sha256 `
        -Pattern "php-$PhpLine.*-Win32-*-x64.zip"
    Expand-Zip $zip $PhpDir
}

function Install-Postgres {
    if (Test-Path (Join-Path $PgDir 'bin\postgres.exe')) { Say '  PostgreSQL ist vorhanden'; return }
    $versions = (Get-Text 'https://www.postgresql.org/versions.json') | ConvertFrom-Json
    $minor = ($versions | Where-Object { $_.major -eq $PgMajor }).latestMinor
    if ($null -eq $minor) { Fail "PostgreSQL $PgMajor steht nicht in versions.json." }
    $zip = $null
    $own = Get-ChildItem -Path $Downloads -Filter "postgresql-$PgMajor.*-windows-x64-binaries.zip" -File -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($own) {
        $zip = $own.FullName
    } else {
        # EnterpriseDB hängt eine Baunummer an (-1, selten -2 oder -3)
        foreach ($b in 1..3) {
            $name = "postgresql-$PgMajor.$minor-$b-windows-x64-binaries.zip"
            try { $zip = Get-Download -Name $name -Url "https://get.enterprisedb.com/postgresql/$name"; break } catch { $zip = $null }
        }
    }
    if (-not $zip) { Fail "PostgreSQL $PgMajor.$minor ließ sich nicht laden." }
    Expand-Zip $zip $PgDir
    Move-SingleFolderUp $PgDir      # Archiv enthält den Ordner "pgsql"
    # Nicht gebraucht und groß: pgAdmin, StackBuilder, Symbole
    foreach ($d in @('pgAdmin 4', 'StackBuilder', 'symbols', 'doc')) {
        $p = Join-Path $PgDir $d
        if (Test-Path $p) { Remove-Item $p -Recurse -Force -ErrorAction SilentlyContinue }
    }
}

function Install-Apache {
    if (Test-Path (Join-Path $ApacheDir 'bin\httpd.exe')) { Say '  Apache ist vorhanden'; return }
    $zip = $null
    $own = Get-ChildItem -Path $Downloads -Filter 'httpd-*-win64-*.zip' -File -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($own) {
        $zip = $own.FullName
    } else {
        $page = Get-Text 'https://www.apachelounge.com/download/'
        if ($page -notmatch 'href="(/download/[^"]*/binaries/(httpd-[^"/]*-[Ww]in64-[^"/]*\.zip))"') {
            Fail "Auf apachelounge.com wurde kein Apache für Win64 gefunden. Bitte von Hand laden und als httpd-…-win64-….zip nach $Downloads legen."
        }
        $zip = Get-Download -Name $Matches[2] -Url ("https://www.apachelounge.com" + $Matches[1])
    }
    $work = Join-Path $Runtime 'apache-entpackt'
    Expand-Zip $zip $work
    # Das Archiv enthält Apache24\ und Liesmich-Dateien
    $inner = Join-Path $work 'Apache24'
    if (-not (Test-Path $inner)) { Fail 'Unerwarteter Aufbau des Apache-Archivs (Ordner Apache24 fehlt).' }
    Move-Item $inner $ApacheDir
    Remove-Item $work -Recurse -Force
}

function Install-Node {
    if (Test-Path (Join-Path $NodeDir 'node.exe')) { Say '  Node ist vorhanden'; return }
    $index = (Get-Text 'https://nodejs.org/dist/index.json') | ConvertFrom-Json
    $lts = $index | Where-Object { $_.lts -and ($_.files -contains 'win-x64-zip') } | Select-Object -First 1
    $name = "node-$($lts.version)-win-x64.zip"
    $sums = Get-Text "https://nodejs.org/dist/$($lts.version)/SHASUMS256.txt"
    $sha = $null
    foreach ($line in ($sums -split "`n")) { if ($line -match '^([0-9a-f]{64})\s+(.+)$' -and $Matches[2].Trim() -eq $name) { $sha = $Matches[1] } }
    $zip = Get-Download -Name $name -Url "https://nodejs.org/dist/$($lts.version)/$name" -Sha256 $sha -Pattern 'node-v*-win-x64.zip'
    Expand-Zip $zip $NodeDir
    Move-SingleFolderUp $NodeDir
}

function Install-Poppler {
    if (Get-ChildItem -Path $PopplerDir -Filter 'pdftoppm.exe' -Recurse -ErrorAction SilentlyContinue) { Say '  Poppler ist vorhanden'; return }
    $rel = (Get-Text 'https://api.github.com/repos/oschwartz10612/poppler-windows/releases/latest') | ConvertFrom-Json
    $asset = $rel.assets | Where-Object { $_.name -match '^Release-.*\.zip$' } | Select-Object -First 1
    if (-not $asset) { Fail 'Kein Poppler-Archiv in der neuesten Veröffentlichung gefunden.' }
    $zip = Get-Download -Name "poppler-$($asset.name)" -Url $asset.browser_download_url -Pattern 'poppler-Release-*.zip'
    Expand-Zip $zip $PopplerDir
}

function Get-TexBin {
    $exe = Get-ChildItem -Path $TexDir -Filter 'pdflatex.exe' -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($exe) { return $exe.DirectoryName }
    return $null
}

function Install-Tex {
    if (-not (Get-TexBin)) {
        $rel = (Get-Text 'https://api.github.com/repos/rstudio/tinytex-releases/releases/latest') | ConvertFrom-Json
        $asset = $rel.assets | Where-Object { $_.name -match '^TinyTeX-v.*\.zip$' } | Select-Object -First 1
        if (-not $asset) { Fail 'Kein TinyTeX-Archiv für Windows in der neuesten Veröffentlichung gefunden.' }
        $zip = Get-Download -Name $asset.name -Url $asset.browser_download_url -Pattern 'TinyTeX-v*.zip'
        Expand-Zip $zip $TexDir
    }
    $bin = Get-TexBin
    if (-not $bin) { Fail 'TinyTeX wurde entpackt, pdflatex.exe ist aber nicht zu finden.' }

    # Dieselben Sammlungen wie die Debian-Pakete in install/install.sh
    # (texlive-latex-base/-recommended/-extra, -fonts-recommended, -pictures,
    # -lang-german, -plain-generic, latexmk, lmodern, cm-super).
    Say '  lade LaTeX-Pakete (das dauert, etwa 1,5 GB) ...'
    $tlmgr = Join-Path $bin 'tlmgr.bat'
    $env:PATH = "$bin;$env:PATH"
    $pakete = @('collection-latex', 'collection-latexrecommended', 'collection-latexextra', 'collection-fontsrecommended',
                'collection-pictures', 'collection-langgerman', 'collection-plaingeneric', 'latexmk', 'lm', 'cm-super')
    # Das TinyTeX-Archiv ist meist älter als das Paketverzeichnis: tlmgr verweigert dann
    # jede Installation, bis es sich selbst aktualisiert hat.
    Invoke-Tool -File 'cmd.exe' -Arguments @('/c', $tlmgr, 'update', '--self') | Out-Null
    $code = Invoke-Tool -File 'cmd.exe' -Arguments (@('/c', $tlmgr, 'install') + $pakete)
    # Am Ergebnis messen, nicht am Rückgabewert: ohne diese beiden Dateien druckt keine Vorlage
    $fehlt = @('german.sty', 'scrlttr2.cls') | Where-Object { -not (& (Join-Path $bin 'kpsewhich.exe') $_ 2>$null) }
    if ($code -ne 0 -or $fehlt) {
        $script:TexWarnung = "Die LaTeX-Pakete sind nicht vollständig geladen — der PDF-Druck geht so nicht.`r`nWiederholen: Startmenü > OpensourceERP > OpensourceERP einrichten, oder von Hand:`r`n  `"$tlmgr`" update --self`r`n  `"$tlmgr`" install $($pakete -join ' ')"
        Write-Host "  WARNUNG: $script:TexWarnung" -ForegroundColor Yellow
    }
}

# --------------------------------------------------------------------------
#  Programm übernehmen (Erstinstallation und Aktualisierung)
# --------------------------------------------------------------------------
function Update-App {
    if (-not (Test-Path $AppNew)) {
        if (Test-Path (Join-Path $App 'dist\index.html')) { Say '  kein neuer Programmstand — vorhandener bleibt'; return }
        Fail "Das Programm fehlt: weder $AppNew noch $App enthalten OpensourceERP."
    }
    New-Item -ItemType Directory -Path $App -Force | Out-Null
    # /MIR löscht auch, was es im neuen Stand nicht mehr gibt (alte Dateien von
    # dist\assets). Ausgenommen ist alles, was zur Laufzeit entsteht.
    $keep = @(
        (Join-Path $App 'backend\config'), (Join-Path $App 'backend\data'), (Join-Path $App 'backend\log'),
        (Join-Path $App 'backend\tmp'), (Join-Path $App 'backend\templates'), (Join-Path $App 'backups'), (Join-Path $App 'log')
    )
    & robocopy.exe $AppNew $App /MIR /NFL /NDL /NJH /NJS /NP /R:2 /W:2 /XD @keep | Out-Null
    # robocopy: 0 bis 7 sind Erfolg
    if ($LASTEXITCODE -ge 8) { Fail "Das Programm ließ sich nicht nach $App kopieren (robocopy $LASTEXITCODE)." }
    Remove-Item $AppNew -Recurse -Force -ErrorAction SilentlyContinue
    foreach ($d in $keep) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
}

# --------------------------------------------------------------------------
#  Konfiguration
# --------------------------------------------------------------------------
function Get-ToolPath {
    $dirs = @($PhpDir, (Join-Path $PgDir 'bin'), $NodeDir, $BinDir)
    $pop = Get-ChildItem -Path $PopplerDir -Filter 'pdftoppm.exe' -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($pop) { $dirs += $pop.DirectoryName }
    $tex = Get-TexBin
    if ($tex) { $dirs += $tex }
    return $dirs
}

function Write-PhpIni {
    $ini = Join-Path $PhpDir 'php.ini'
    $base = Get-Content (Join-Path $PhpDir 'php.ini-production') -Raw
    $own = @"

; ---------------------------------------------------------------------------
; OpensourceERP (geschrieben von oserp-native.ps1 — wird bei jeder
; Einrichtung neu erzeugt, eigene Änderungen gehören in php-eigene.ini)
; ---------------------------------------------------------------------------
extension_dir = "$(Fwd (Join-Path $PhpDir 'ext'))"
extension=curl
extension=fileinfo
extension=gd
extension=intl
extension=mbstring
extension=openssl
extension=pdo_pgsql
extension=pgsql
extension=sodium
extension=zip
zend_extension=opcache
opcache.enable=1

; Anhänge kommen als Base64 im JSON-Request
post_max_size = 128M
upload_max_filesize = 128M
memory_limit = 512M
max_execution_time = 300

date.timezone = "Europe/Berlin"
sys_temp_dir = "$(Fwd $Tmp)"
upload_tmp_dir = "$(Fwd $Tmp)"
session.save_path = "$(Fwd $Tmp)"
error_log = "$(Fwd (Join-Path $Logs 'php_error.log'))"
log_errors = On
display_errors = Off
"@
    $extra = Join-Path $PhpDir 'php-eigene.ini'
    if (Test-Path $extra) { $own += "`r`n; --- php-eigene.ini ---`r`n" + (Get-Content $extra -Raw) }
    Write-Plain $ini ($base + $own)
}

function Write-PlatformIni {
    $bins = [ordered]@{}
    $bins['php'] = Join-Path $PhpDir 'php.exe'
    $bins['node'] = Join-Path $NodeDir 'node.exe'
    foreach ($n in @('pg_dump', 'psql')) { $bins[$n] = Join-Path $PgDir "bin\$n.exe" }
    foreach ($n in @('pdftoppm', 'pdfunite', 'pdfinfo', 'pdftotext')) {
        $f = Get-ChildItem -Path $PopplerDir -Filter "$n.exe" -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($f) { $bins[$n] = $f.FullName }
    }
    $tex = Get-TexBin
    if ($tex) {
        foreach ($n in @('latexmk', 'pdflatex', 'kpsewhich')) {
            $f = Join-Path $tex "$n.exe"
            if (Test-Path $f) { $bins[$n] = $f }
        }
        # Ghostscript von TeX Live, falls installiert (tlmgr install tlgs)
        $gs = Get-ChildItem -Path $TexDir -Filter 'gswin64c.exe' -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($gs) { $bins['gs'] = $gs.FullName }
    }
    # Eigene Programme: alles in runtime\bin (z. B. qrencode.exe, ffmpeg.exe, gswin64c.exe)
    New-Item -ItemType Directory -Path $BinDir -Force | Out-Null
    foreach ($f in (Get-ChildItem -Path $BinDir -Filter '*.exe' -File -ErrorAction SilentlyContinue)) {
        $name = $f.BaseName
        if ($name -eq 'gswin64c') { $name = 'gs' }
        $bins[$name] = $f.FullName
    }

    $text = "; backend/config/platform.ini`r`n; Pfade der externen Programme (gelesen von backend/api/lib/platform.php).`r`n" +
            "; Wird bei jeder Einrichtung neu geschrieben. Eigene Programme nach`r`n; $BinDir legen — sie werden hier automatisch eingetragen.`r`n`r`n[bin]`r`n"
    foreach ($k in $bins.Keys) { $text += "$k = `"$($bins[$k])`"`r`n" }
    Write-Plain (Join-Path $App 'backend\config\platform.ini') $text
}

# Gleiche Verschleierung wie setupEnc() in backend/api/setup/setup.php (XOR mit "k", Base64)
function Protect-DbPassword($Plain) {
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($Plain)
    for ($i = 0; $i -lt $bytes.Length; $i++) { $bytes[$i] = $bytes[$i] -bxor 0x6B }
    return [Convert]::ToBase64String($bytes)
}

function New-Password {
    $chars = 'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789'.ToCharArray()
    $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    $buf = New-Object byte[] 24
    $rng.GetBytes($buf)
    return -join ($buf | ForEach-Object { $chars[$_ % $chars.Length] })
}

function Initialize-Database($State) {
    $pgBin = Join-Path $PgDir 'bin'
    $pwFile = Join-Path $Root 'db-password.txt'
    $fresh = -not (Test-Path (Join-Path $PgData 'PG_VERSION'))

    if ($fresh) {
        if (-not (Test-PortFree $State.PgPort)) { $State.PgPort = Find-FreePort 5433; Write-State $State }
        New-Item -ItemType Directory -Path $PgData -Force | Out-Null
        $superPw = New-Password
        $superFile = Join-Path $Tmp 'pg-super.txt'
        Write-Plain $superFile $superPw
        # ICU statt Windows-Locale: deutsche Sortierung unabhängig vom Sprachpaket
        $code = Invoke-Tool -File (Join-Path $pgBin 'initdb.exe') -Arguments @(
            '-D', $PgData, '-U', 'postgres', '-E', 'UTF8', '--locale=C', '--locale-provider=icu', '--icu-locale=de-DE',
            '-A', 'scram-sha-256', "--pwfile=$superFile")
        if ($code -ne 0) { Remove-Item $superFile -Force; Fail 'initdb ist fehlgeschlagen.' }
        Add-Content -Path (Join-Path $PgData 'postgresql.conf') -Encoding ASCII -Value @(
            '', '# OpensourceERP', "port = $($State.PgPort)", "listen_addresses = 'localhost'", "timezone = 'Europe/Berlin'")
        # Der Dienst läuft als NetworkService und braucht den Cluster
        # Kontonamen sind übersetzt ("Netzwerkdienst") — deshalb die SID S-1-5-20
        & icacls.exe $PgData /grant '*S-1-5-20:(OI)(CI)F' /T /Q | Out-Null
        Write-Plain (Join-Path $Root 'db-superuser.txt') "Benutzer postgres, Port $($State.PgPort)`r`nPasswort: $superPw`r`n"
        Protect-Path (Join-Path $Root 'db-superuser.txt')
        Remove-Item $superFile -Force
    }

    if (-not (Get-Service -Name $SvcPg -ErrorAction SilentlyContinue)) {
        $code = Invoke-Tool -File (Join-Path $pgBin 'pg_ctl.exe') -Arguments @('register', '-N', $SvcPg, '-D', $PgData, '-S', 'auto', '-w')
        if ($code -ne 0) { Fail 'Der PostgreSQL-Dienst ließ sich nicht einrichten.' }
    }
    Start-Service -Name $SvcPg
    $ready = $false
    foreach ($i in 1..30) {
        & (Join-Path $pgBin 'pg_isready.exe') -h 127.0.0.1 -p $State.PgPort -q
        if ($LASTEXITCODE -eq 0) { $ready = $true; break }
        Start-Sleep -Seconds 1
    }
    if (-not $ready) { Fail "PostgreSQL antwortet nicht auf Port $($State.PgPort) (Protokoll: $PgData\log bzw. Ereignisanzeige)." }

    $settings = Join-Path $App 'backend\config\settings.ini'
    if (Test-Path $settings) { Say '  settings.ini ist vorhanden — bleibt unverändert'; return }

    # Rolle "oserp" mit eigenem Passwort; Zugang als postgres über das Passwort aus der Erstanlage
    if (-not (Test-Path $pwFile)) { Write-Plain $pwFile (New-Password); Protect-Path $pwFile }
    $pw = (Get-Content $pwFile -Raw).Trim()
    $superLine = (Get-Content (Join-Path $Root 'db-superuser.txt') | Where-Object { $_ -match '^Passwort: ' } | Select-Object -First 1)
    if (-not $superLine) { Fail "Das Passwort des Datenbank-Superusers fehlt ($Root\db-superuser.txt)." }
    $env:PGPASSWORD = $superLine -replace '^Passwort: ', ''
    # Passwort besteht nur aus Buchstaben und Ziffern, der Rollenname ist fest
    $sql = "DO `$`$ BEGIN IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = '$DbRole') THEN CREATE ROLE `"$DbRole`" LOGIN CREATEDB; END IF; END `$`$; " +
           "ALTER ROLE `"$DbRole`" WITH LOGIN CREATEDB PASSWORD '$pw';"
    $sqlFile = Join-Path $Tmp 'rolle.sql'
    Write-Plain $sqlFile $sql
    $code = Invoke-Tool -File (Join-Path $pgBin 'psql.exe') -Arguments @('-X', '-q', '-v', 'ON_ERROR_STOP=1', '-h', '127.0.0.1', '-p', "$($State.PgPort)", '-U', 'postgres', '-d', 'postgres', '-f', $sqlFile)
    Remove-Item $sqlFile -Force
    $env:PGPASSWORD = $null
    if ($code -ne 0) { Fail 'Die Datenbank-Rolle ließ sich nicht anlegen.' }

    $text = @"
; config/settings.ini
; OpensourceERP Konfigurationsdatei
;
; WICHTIG: Diese Datei enthält sensible Zugangsdaten!
;
; Erstellt durch den Windows-Installer: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')

[database]
host = "127.0.0.1"
port = "$($State.PgPort)"
auth_db = "oserp_auth"
auth_user = "$DbRole"
auth_pass = "$(Protect-DbPassword $pw)"

[session]
cookie_name = "opensource_erp"
cookie_same_site = "Strict"

[logging]
max_log_size = 10485760

[system]
timezone = "Europe/Berlin"
debug = false
templates_dir = "templates"

"@
    Write-Plain $settings $text
    # settings.ini enthält den Datenbankzugang: nur Administratoren und SYSTEM (Apache-Dienst)
    Protect-Path (Join-Path $App 'backend\config')
}

function Write-ApacheConf($State) {
    $phpDll = Get-ChildItem -Path $PhpDir -Filter 'php*apache2_4.dll' -File | Select-Object -First 1
    if (-not $phpDll) { Fail "Im PHP-Ordner fehlt php8apache2_4.dll — es wurde kein Thread-Safe-Bau geladen." }
    $listen = "127.0.0.1:$($State.Port)"
    if ($State.Lan) { $listen = "$($State.Port)" }
    $a = Fwd $ApacheDir; $app = Fwd $App; $logs = Fwd $Logs

    $conf = @"
# OpensourceERP — Apache-Konfiguration (geschrieben von oserp-native.ps1,
# wird bei jeder Einrichtung neu erzeugt). Inhaltlich wie
# install/apacheOpensourceErp-common.conf, nur mit mod_php statt PHP-FPM.
Define SRVROOT "$a"
ServerRoot "$a"
ServerName localhost
Listen $listen

LoadModule alias_module modules/mod_alias.so
LoadModule authz_core_module modules/mod_authz_core.so
LoadModule authz_host_module modules/mod_authz_host.so
LoadModule dir_module modules/mod_dir.so
LoadModule env_module modules/mod_env.so
LoadModule headers_module modules/mod_headers.so
LoadModule log_config_module modules/mod_log_config.so
LoadModule mime_module modules/mod_mime.so
LoadModule proxy_module modules/mod_proxy.so
LoadModule proxy_http_module modules/mod_proxy_http.so
LoadModule rewrite_module modules/mod_rewrite.so
LoadModule setenvif_module modules/mod_setenvif.so
LoadModule deflate_module modules/mod_deflate.so
LoadModule filter_module modules/mod_filter.so

LoadModule php_module "$(Fwd $phpDll.FullName)"
PHPIniDir "$(Fwd $PhpDir)"

TypesConfig conf/mime.types
ErrorLog "$logs/apache_error.log"
LogFormat "%h %l %u %t \"%r\" %>s %b" common
CustomLog "$logs/apache_access.log" common
PidFile "$logs/httpd.pid"

# Lange Anfragen (Druck, Import) nicht abschneiden
Timeout 300
KeepAlive On
# SSE hält Verbindungen offen: genug Threads vorhalten
<IfModule mpm_winnt_module>
    ThreadsPerChild 150
    MaxConnectionsPerChild 0
</IfModule>
AcceptFilter http none

<Directory />
    AllowOverride None
    Require all denied
</Directory>

AddOutputFilterByType DEFLATE text/html text/css application/javascript application/json image/svg+xml

# Vue.js-Oberfläche
DocumentRoot "$app/dist"
<Directory "$app/dist">
    Options -Indexes +FollowSymLinks
    AllowOverride All
    Require all granted
    DirectoryIndex index.html
    # Vue Router: alles Unbekannte geht an index.html
    FallbackResource /index.html
</Directory>

# SSE-Server (Echtzeit-Benachrichtigungen)
ProxyPass /sse/ http://127.0.0.1:3001/
ProxyPassReverse /sse/ http://127.0.0.1:3001/

# Webhooks (ohne Sitzungsprüfung)
Alias /webhook "$app/backend/webhook"
<Directory "$app/backend/webhook">
    Options -Indexes
    AllowOverride All
    Require all granted
    DirectoryIndex whatsapp.php
</Directory>

# PHP-Backend
Alias /api "$app/backend/api"
<Directory "$app/backend/api">
    Options -Indexes
    AllowOverride All
    Require all granted
    DirectoryIndex index.php
</Directory>

<FilesMatch "\.php$">
    SetHandler application/x-httpd-php
</FilesMatch>
"@
    Write-Plain (Join-Path $ApacheDir 'conf\oserp.conf') $conf
}

function Install-ApacheService($State) {
    $httpd = Join-Path $ApacheDir 'bin\httpd.exe'
    $conf = Join-Path $ApacheDir 'conf\oserp.conf'
    $code = Invoke-Tool -File $httpd -Arguments @('-t', '-f', $conf)
    if ($code -ne 0) { Fail 'Die Apache-Konfiguration ist fehlerhaft (Meldung oben).' }
    if (-not (Get-Service -Name $SvcApache -ErrorAction SilentlyContinue)) {
        $code = Invoke-Tool -File $httpd -Arguments @('-k', 'install', '-n', $SvcApache, '-f', $conf)
        if ($code -ne 0) { Fail 'Der Apache-Dienst ließ sich nicht einrichten.' }
    }
    # Eigener Suchpfad nur für diesen Dienst: PHP findet seine DLLs (libpq, ICU),
    # das Backend findet pg_dump, pdftoppm, latexmk, node. Ein geänderter
    # System-PATH käme bei Diensten erst nach einem Neustart an.
    $path = ((Get-ToolPath) + @("$env:SystemRoot\System32", $env:SystemRoot, "$env:SystemRoot\System32\WindowsPowerShell\v1.0")) -join ';'
    $key = "HKLM:\SYSTEM\CurrentControlSet\Services\$SvcApache"
    New-ItemProperty -Path $key -Name 'Environment' -PropertyType MultiString -Force `
        -Value @("PATH=$path", "TEMP=$Tmp", "TMP=$Tmp") | Out-Null
    & sc.exe config $SvcApache start= auto | Out-Null
    & sc.exe failure $SvcApache reset= 86400 actions= restart/5000/restart/5000/restart/60000 | Out-Null
    Restart-Service -Name $SvcApache -Force
}

# --------------------------------------------------------------------------
#  Geplante Aufgaben: SSE-Server und die Cronjobs aus install/install.sh
# --------------------------------------------------------------------------
function Write-Launchers {
    $path = ((Get-ToolPath) + @('%SystemRoot%\System32', '%SystemRoot%')) -join ';'
    $php = Join-Path $PhpDir 'php.exe'
    $node = Join-Path $NodeDir 'node.exe'

    # Cron: ein Aufruf je Lauf, Ausgabe ins Protokoll des Programms
    $cron = @"
@echo off
rem OpensourceERP — startet ein Skript aus backend\cli (Aufgabenplanung)
set "PATH=$path"
set "TEMP=$Tmp"
set "TMP=$Tmp"
if not exist "$App\backend\config\settings.ini" exit /b 0
cd /d "$App"
"$php" "backend\cli\%~1.php" >> "log\%~1.log" 2>&1
"@
    Write-Plain (Join-Path $Runtime 'oserp-cron.cmd') ($cron -replace "`r?`n", "`r`n")

    # SSE: läuft in einer Schleife, damit der Server nach einem Ende wieder startet
    # (entspricht Restart=always der systemd-Unit)
    $sse = @"
@echo off
rem OpensourceERP — SSE-Server (Aufgabenplanung, beim Systemstart)
set "PATH=$path"
set "SSE_PORT=3001"
cd /d "$App\backend\sse"
:schleife
"$node" sse-server.js >> "$Logs\sse.log" 2>&1
timeout /t 5 /nobreak >nul
goto schleife
"@
    Write-Plain (Join-Path $Runtime 'oserp-sse.cmd') ($sse -replace "`r?`n", "`r`n")
}

function Register-Tasks {
    $cron = Join-Path $Runtime 'oserp-cron.cmd'
    $sse = Join-Path $Runtime 'oserp-sse.cmd'
    # Name, Zeitplan (Argumente für schtasks), Skript in backend\cli
    $jobs = @(
        @('whatsapp-reminders',     @('/SC', 'MINUTE', '/MO', '15'),        'whatsapp-reminders'),
        @('ebay-orders',            @('/SC', 'HOURLY', '/MO', '1'),         'ebay-orders'),
        @('post-unbooked-invoices', @('/SC', 'DAILY', '/ST', '02:30'),      'post-unbooked-invoices'),
        @('recurring-invoices',     @('/SC', 'DAILY', '/ST', '05:30'),      'recurring-invoices'),
        @('belegsuche',             @('/SC', 'MINUTE', '/MO', '10'),        'belegsuche'),
        @('mailings',               @('/SC', 'MINUTE', '/MO', '5'),         'mailings'),
        @('scheduled-messages',     @('/SC', 'MINUTE', '/MO', '1'),         'scheduled-messages'),
        @('ebics-sync',             @('/SC', 'DAILY', '/ST', '06:30'),      'ebics-sync')
    )
    foreach ($j in $jobs) {
        # Der Pfad enthält keine Leerzeichen (wird bei der Einrichtung geprüft) — keine inneren Anführungszeichen nötig
        $taskArgs = @('/Create', '/F', '/RU', 'SYSTEM', '/TN', "$TaskDir\$($j[0])", '/TR', "$cron $($j[2])") + $j[1]
        & schtasks.exe @taskArgs | Out-Null
        if ($LASTEXITCODE -ne 0) { Say "  WARNUNG: Aufgabe $($j[0]) ließ sich nicht anlegen" }
    }
    & schtasks.exe /Create /F /RU SYSTEM /TN "$TaskDir\sse" /TR $sse /SC ONSTART | Out-Null
    if ($LASTEXITCODE -ne 0) { Say '  WARNUNG: Die Aufgabe für den SSE-Server ließ sich nicht anlegen' }
}

function Stop-Sse {
    cmd.exe /c "schtasks.exe /End /TN $TaskDir\sse >nul 2>&1"
    # Das Ende der Aufgabe beendet nur cmd.exe — node und die Schleife gezielt beenden
    Get-CimInstance Win32_Process -ErrorAction SilentlyContinue |
        Where-Object { $_.CommandLine -and ($_.CommandLine -like '*oserp-sse.cmd*' -or ($_.Name -eq 'node.exe' -and $_.CommandLine -like '*sse-server.js*')) } |
        ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
}
function Start-Sse {
    Stop-Sse
    cmd.exe /c "schtasks.exe /Run /TN $TaskDir\sse >nul 2>&1"
}

function Set-Firewall($State) {
    cmd.exe /c 'netsh advfirewall firewall delete rule name=OpensourceERP >nul 2>&1'
    if ($State.Lan) {
        cmd.exe /c "netsh advfirewall firewall add rule name=OpensourceERP dir=in action=allow protocol=TCP localport=$($State.Port) profile=private,domain >nul 2>&1"
    }
}

function Test-Http($PortNumber) {
    try {
        $r = Invoke-WebRequest -Uri "http://localhost:$PortNumber/" -UseBasicParsing -TimeoutSec 5
        return ($r.StatusCode -ge 200 -and $r.StatusCode -lt 500)
    } catch { return $false }
}

# --------------------------------------------------------------------------
#  Aktionen
# --------------------------------------------------------------------------
function Invoke-Install {
    if (-not (Test-Admin)) { Fail 'Die Einrichtung braucht Administratorrechte.' }
    if ($Root -match '\s') { Fail "Der Installationsordner darf keine Leerzeichen enthalten (LaTeX kommt damit nicht zurecht): $Root" }
    $state = Read-State
    $fresh = -not (Test-Path $StateFile)
    if ($Port -gt 0) { $state.Port = $Port }
    if ($GivenNoLatex -or $fresh) { $state.NoLatex = [bool]$NoLatex }
    if ($GivenLan -or $fresh) { $state.Lan = [bool]$Lan }
    foreach ($d in @($Runtime, $Downloads, $Logs, $Tmp, $BinDir)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }

    # Laufende Dienste anhalten, bevor Dateien ersetzt werden
    if (Get-Service -Name $SvcApache -ErrorAction SilentlyContinue) { Stop-Service -Name $SvcApache -Force -ErrorAction SilentlyContinue }
    Stop-Sse

    if ($fresh -and -not (Test-PortFree $state.Port)) {
        $free = Find-FreePort ($state.Port + 1)
        Say "Port $($state.Port) ist belegt — OpensourceERP nimmt $free."
        $state.Port = $free
    }
    Write-State $state

    Say 'OpensourceERP wird eingerichtet. Je nach Internetverbindung dauert das'
    Say '10 bis 40 Minuten. Dieses Fenster bitte offen lassen.'

    Step 'Programm'
    Update-App

    Step 'Laufzeit laden'
    Install-VcRedist
    Install-Php
    Install-Postgres
    Install-Apache
    Install-Node
    Install-Poppler
    if (-not $state.NoLatex) {
        Step 'LaTeX (PDF-Druck)'
        Install-Tex
    }

    Step 'PHP einrichten'
    Write-PhpIni

    Step 'Datenbank'
    Initialize-Database $state

    Step 'Programmpfade'
    Write-PlatformIni

    Step 'Webserver'
    Write-ApacheConf $state
    Install-ApacheService $state
    Set-Firewall $state

    Step 'Hintergrunddienste'
    Write-Launchers
    Register-Tasks
    Start-Sse

    Step 'Prüfen'
    $ok = $false
    foreach ($i in 1..30) { if (Test-Http $state.Port) { $ok = $true; break }; Start-Sleep -Seconds 2 }
    Say ''
    if ($ok) {
        Write-Host "OpensourceERP Version $(Get-AppVersion) läuft:  http://localhost:$($state.Port)/" -ForegroundColor Green
        Say 'Der Setup-Assistent im Browser legt Administrator und erste Firma an.'
        Say 'Ohne eigene Angabe gilt zunächst der Zugang admin / admin.'
        if ($state.Lan) { Say "Im Netzwerk erreichbar unter  http://$($env:COMPUTERNAME):$($state.Port)/" }
    } else {
        Say "OpensourceERP ist eingerichtet, antwortet aber nicht auf http://localhost:$($state.Port)/."
        Say "Protokolle: $Logs"
        throw 'Der Webserver antwortet nicht.'
    }
    if ($script:TexWarnung) {
        Say ''
        Write-Host "WARNUNG: $script:TexWarnung" -ForegroundColor Yellow
    }
    if (-not (Test-Path (Join-Path $BinDir 'qrencode.exe'))) {
        Say ''
        Say 'Hinweis: Für den GiroCode auf Rechnungen fehlt qrencode.exe. Wer ihn braucht,'
        Say "legt qrencode.exe nach $BinDir und führt die Einrichtung erneut aus."
    }
}

# Fortlaufende Versionsnummer des eingerichteten Programms (app\version.json), sonst leer
function Get-AppVersion {
    try { return [string](Get-Content -Raw -Path (Join-Path $App 'version.json') | ConvertFrom-Json).version } catch { return '' }
}

function Invoke-Start {
    Start-Service -Name $SvcPg
    Start-Service -Name $SvcApache
    Start-Sse
    Say 'OpensourceERP läuft.'
}

function Invoke-Stop {
    Stop-Sse
    Stop-Service -Name $SvcApache -Force -ErrorAction SilentlyContinue
    Stop-Service -Name $SvcPg -Force -ErrorAction SilentlyContinue
    Say 'OpensourceERP ist angehalten.'
}

function Invoke-Status {
    $state = Read-State
    Say ("{0,-20} {1}" -f 'Version', (Get-AppVersion))
    foreach ($s in @($SvcPg, $SvcApache)) {
        $svc = Get-Service -Name $s -ErrorAction SilentlyContinue
        $text = 'nicht eingerichtet'
        if ($svc) { $text = [string]$svc.Status }
        Say ("{0,-20} {1}" -f $s, $text)
    }
    $sse = @(Get-CimInstance Win32_Process -ErrorAction SilentlyContinue | Where-Object { $_.Name -eq 'node.exe' -and $_.CommandLine -like '*sse-server.js*' }).Count -gt 0
    Say ("{0,-20} {1}" -f 'SSE-Server', $sse)
    Say ("{0,-20} {1}" -f "http://localhost:$($state.Port)/", (Test-Http $state.Port))
}

function Invoke-Backup {
    $state = Read-State
    $target = Join-Path ([Environment]::GetFolderPath('MyDocuments')) ("OpensourceERP-Sicherung-{0}" -f (Get-Date -Format 'yyyy-MM-dd_HHmm'))
    New-Item -ItemType Directory -Path $target -Force | Out-Null
    $superLine = (Get-Content (Join-Path $Root 'db-superuser.txt') | Where-Object { $_ -match '^Passwort: ' } | Select-Object -First 1)
    $env:PGPASSWORD = $superLine -replace '^Passwort: ', ''
    Say 'Sichere die Datenbanken ...'
    $code = Invoke-Tool -File (Join-Path $PgDir 'bin\pg_dumpall.exe') -Arguments @('-h', '127.0.0.1', '-p', "$($state.PgPort)", '-U', 'postgres', '-f', (Join-Path $target 'datenbanken.sql'))
    $env:PGPASSWORD = $null
    if ($code -ne 0) { Fail 'Die Sicherung der Datenbanken ist fehlgeschlagen.' }
    Say 'Sichere Dokumente, Druckvorlagen und Einstellungen ...'
    foreach ($d in @('backend\data', 'backend\templates', 'backend\config')) {
        $src = Join-Path $App $d
        if (Test-Path $src) { & robocopy.exe $src (Join-Path $target $d) /E /NFL /NDL /NJH /NJS /NP /R:1 /W:1 | Out-Null }
    }
    Say ''
    Say "Fertig: $target"
    Say 'Die Sicherung bitte auf einen anderen Datenträger kopieren.'
}

function Invoke-Uninstall {
    if (-not (Test-Admin)) { Fail 'Die Deinstallation braucht Administratorrechte.' }
    Stop-Sse
    foreach ($t in @('whatsapp-reminders', 'ebay-orders', 'post-unbooked-invoices', 'recurring-invoices', 'belegsuche', 'mailings', 'scheduled-messages', 'ebics-sync', 'sse')) {
        cmd.exe /c "schtasks.exe /Delete /F /TN $TaskDir\$t >nul 2>&1"
    }
    cmd.exe /c 'netsh advfirewall firewall delete rule name=OpensourceERP >nul 2>&1'
    if (Get-Service -Name $SvcApache -ErrorAction SilentlyContinue) {
        Stop-Service -Name $SvcApache -Force -ErrorAction SilentlyContinue
        & sc.exe delete $SvcApache | Out-Null
    }
    if (Get-Service -Name $SvcPg -ErrorAction SilentlyContinue) {
        Stop-Service -Name $SvcPg -Force -ErrorAction SilentlyContinue
        & sc.exe delete $SvcPg | Out-Null
    }
    Start-Sleep -Seconds 2
    foreach ($d in @($Runtime, $Downloads, $Tmp, $Logs, $AppNew)) {
        if (Test-Path $d) { Remove-Item $d -Recurse -Force -ErrorAction SilentlyContinue }
    }
    if ($RemoveData) {
        foreach ($d in @($App, (Join-Path $Root 'data'), $StateFile, (Join-Path $Root 'db-password.txt'), (Join-Path $Root 'db-superuser.txt'))) {
            if (Test-Path $d) { Remove-Item $d -Recurse -Force -ErrorAction SilentlyContinue }
        }
    } else {
        # Programm entfernen, Daten behalten
        foreach ($d in @('dist', 'tools', 'backend\api', 'backend\lib', 'backend\vendor', 'backend\sse', 'backend\upstall', 'backend\cli')) {
            $p = Join-Path $App $d
            if (Test-Path $p) { Remove-Item $p -Recurse -Force -ErrorAction SilentlyContinue }
        }
    }
}

# --------------------------------------------------------------------------
#  Ablauf
# --------------------------------------------------------------------------
# Dienste, Aufgabenplanung und die geschützten Zugangsdaten brauchen
# Administratorrechte: aus einer Verknüpfung heraus einmal nachfragen.
if (-not (Test-Admin) -and (@('install', 'start', 'stop', 'backup', 'uninstall') -contains $Action)) {
    $again = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $PSCommandPath, '-Action', $Action)
    if ($Port -gt 0) { $again += @('-Port', "$Port") }
    foreach ($sw in @('NoLatex', 'Lan', 'RemoveData', 'Quiet')) { if ((Get-Variable $sw -ValueOnly)) { $again += "-$sw" } }
    try {
        $p = Start-Process -FilePath 'powershell.exe' -ArgumentList $again -Verb RunAs -Wait -PassThru
        exit $p.ExitCode
    } catch {
        Write-Host 'Ohne Administratorrechte geht das nicht.' -ForegroundColor Red
        exit 1
    }
}
$interactive = @('install', 'backup', 'status', 'start', 'stop') -contains $Action
$code = 0
try {
    switch ($Action) {
        'install'   { Invoke-Install }
        'open'      { Start-Process "http://localhost:$((Read-State).Port)/" }
        'start'     { Invoke-Start }
        'stop'      { Invoke-Stop }
        'status'    { Invoke-Status }
        'backup'    { Invoke-Backup }
        'uninstall' { Invoke-Uninstall }
    }
} catch {
    $code = 1
    Write-Host ''
    Write-Host "FEHLER: $($_.Exception.Message)" -ForegroundColor Red
}
if ($interactive -and -not $Quiet) {
    Write-Host ''
    Read-Host 'Eingabetaste drücken, um das Fenster zu schließen' | Out-Null
}
exit $code
