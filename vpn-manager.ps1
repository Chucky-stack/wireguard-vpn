# ==============================================================================
# WireGuard VPN-Manager fuer Windows
# ==============================================================================
# Verwaltet die WireGuard VPN-Verbindung auf dem Windows-Client.
#
# Verwendung:
#   .\vpn-manager.ps1 status      - Zeigt VPN-Status
#   .\vpn-manager.ps1 connect     - VPN verbinden
#   .\vpn-manager.ps1 disconnect  - VPN trennen
#   .\vpn-manager.ps1 install     - WireGuard herunterladen und installieren
#   .\vpn-manager.ps1 import      - .conf Datei importieren
#   .\vpn-manager.ps1 ip          - Aktuelle oeffentliche IP anzeigen
#   .\vpn-manager.ps1 test        - VPN-Funktionstest (IP vorher/nachher)
#
# Muss als Administrator ausgefuehrt werden fuer connect/disconnect/install.
# ==============================================================================

param(
    [Parameter(Position = 0)]
    [ValidateSet("status", "connect", "disconnect", "install", "import", "ip", "test", "help")]
    [string]$Action = "help"
)

# --- Konfiguration ---
$WG_INSTALL_DIR = "C:\Program Files\WireGuard"
$WG_EXE = Join-Path $WG_INSTALL_DIR "wireguard.exe"
$WG_CLI = Join-Path $WG_INSTALL_DIR "wg.exe"
$WG_DATA_DIR = "C:\Program Files\WireGuard\Data"
$WG_TUNNEL_NAME = "client"  # Name des Tunnels (aus client.conf)
$WG_DOWNLOAD_URL = "https://download.wireguard.com/windows-client/wireguard-installer.exe"
$TEMP_INSTALLER = Join-Path $env:TEMP "wireguard-installer.exe"

# ==============================================================================
# Hilfsfunktionen
# ==============================================================================

function Write-Info {
    param([string]$Message)
    Write-Host "[INFO] " -ForegroundColor Blue -NoNewline
    Write-Host $Message
}

function Write-Success {
    param([string]$Message)
    Write-Host "[OK] " -ForegroundColor Green -NoNewline
    Write-Host $Message
}

function Write-Warn {
    param([string]$Message)
    Write-Host "[WARNUNG] " -ForegroundColor Yellow -NoNewline
    Write-Host $Message
}

function Write-Error2 {
    param([string]$Message)
    Write-Host "[FEHLER] " -ForegroundColor Red -NoNewline
    Write-Host $Message
}

function Write-Separator {
    Write-Host ("=" * 62) -ForegroundColor Cyan
}

function Test-Admin {
    # Prueft ob das Skript als Administrator laeuft
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Require-Admin {
    # Bricht ab wenn keine Admin-Rechte vorhanden sind
    if (-not (Test-Admin)) {
        Write-Error2 "Diese Aktion erfordert Administrator-Rechte!"
        Write-Info "Starte PowerShell als Administrator und versuche es erneut."
        exit 1
    }
}

function Test-WireGuardInstalled {
    # Prueft ob WireGuard installiert ist
    return (Test-Path $WG_EXE)
}

function Require-WireGuard {
    # Bricht ab wenn WireGuard nicht installiert ist
    if (-not (Test-WireGuardInstalled)) {
        Write-Error2 "WireGuard ist nicht installiert!"
        Write-Info "Installiere mit: .\vpn-manager.ps1 install"
        exit 1
    }
}

function Get-PublicIP {
    # Ermittelt die aktuelle oeffentliche IP-Adresse
    $services = @(
        "https://ifconfig.me/ip",
        "https://api.ipify.org",
        "https://icanhazip.com",
        "https://ipinfo.io/ip"
    )

    foreach ($service in $services) {
        try {
            $ip = (Invoke-WebRequest -Uri $service -TimeoutSec 10 -UseBasicParsing).Content.Trim()
            if ($ip -match '^\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3}$') {
                return $ip
            }
        }
        catch {
            continue
        }
    }

    return $null
}

function Get-TunnelService {
    # Prueft ob der WireGuard-Tunnel-Dienst laeuft
    $serviceName = "WireGuardTunnel`$$WG_TUNNEL_NAME"
    try {
        $service = Get-Service -Name $serviceName -ErrorAction SilentlyContinue
        return $service
    }
    catch {
        return $null
    }
}

function Get-TunnelConfPath {
    # Sucht nach der Tunnel-Konfigurationsdatei
    $possiblePaths = @(
        (Join-Path $WG_DATA_DIR "Configurations\$WG_TUNNEL_NAME.conf.dpapi"),
        (Join-Path $WG_DATA_DIR "Configurations\$WG_TUNNEL_NAME.conf")
    )

    foreach ($path in $possiblePaths) {
        if (Test-Path $path) {
            return $path
        }
    }

    return $null
}

# ==============================================================================
# Aktionen
# ==============================================================================

function Show-Status {
    # Zeigt den aktuellen VPN-Status an
    Write-Separator
    Write-Host "  WireGuard VPN-Status" -ForegroundColor Green
    Write-Separator
    Write-Host ""

    # WireGuard-Installation pruefen
    if (Test-WireGuardInstalled) {
        Write-Success "WireGuard ist installiert"
    }
    else {
        Write-Error2 "WireGuard ist NICHT installiert"
        Write-Info "Installiere mit: .\vpn-manager.ps1 install"
        return
    }

    # Tunnel-Status pruefen
    $service = Get-TunnelService
    if ($null -ne $service -and $service.Status -eq 'Running') {
        Write-Success "VPN-Tunnel '$WG_TUNNEL_NAME' ist VERBUNDEN"
    }
    else {
        Write-Warn "VPN-Tunnel '$WG_TUNNEL_NAME' ist GETRENNT"
    }

    # WireGuard-Dienst pruefen
    $wgService = Get-Service -Name "WireGuardManager" -ErrorAction SilentlyContinue
    if ($null -ne $wgService) {
        Write-Info "WireGuard Manager-Dienst: $($wgService.Status)"
    }

    # Oeffentliche IP anzeigen
    Write-Host ""
    Write-Info "Ermittle oeffentliche IP..."
    $ip = Get-PublicIP
    if ($null -ne $ip) {
        Write-Success "Oeffentliche IP: $ip"
    }
    else {
        Write-Error2 "Konnte oeffentliche IP nicht ermitteln (keine Internetverbindung?)"
    }

    # WireGuard-Interface-Details anzeigen (wenn verbunden und wg.exe vorhanden)
    if ($null -ne $service -and $service.Status -eq 'Running' -and (Test-Path $WG_CLI)) {
        Write-Host ""
        Write-Info "Tunnel-Details:"
        try {
            $wgOutput = & $WG_CLI show $WG_TUNNEL_NAME 2>&1
            if ($LASTEXITCODE -eq 0) {
                Write-Host $wgOutput
            }
        }
        catch {
            Write-Warn "Konnte Tunnel-Details nicht abrufen"
        }
    }

    Write-Host ""
    Write-Separator
}

function Start-VPN {
    # Verbindet den VPN-Tunnel
    Require-Admin
    Require-WireGuard

    Write-Separator
    Write-Info "Verbinde VPN-Tunnel '$WG_TUNNEL_NAME'..."

    # Pruefen ob bereits verbunden
    $service = Get-TunnelService
    if ($null -ne $service -and $service.Status -eq 'Running') {
        Write-Warn "VPN ist bereits verbunden!"
        return
    }

    # Pruefen ob Konfiguration existiert
    $confPath = Get-TunnelConfPath
    if ($null -eq $confPath) {
        Write-Error2 "Keine Tunnel-Konfiguration gefunden!"
        Write-Info "Importiere zuerst eine .conf Datei: .\vpn-manager.ps1 import"
        return
    }

    # Tunnel starten ueber wireguard.exe /installtunnelservice
    try {
        & $WG_EXE /installtunnelservice "$confPath" 2>&1 | Out-Null

        # Kurz warten und pruefen
        Start-Sleep -Seconds 3

        $service = Get-TunnelService
        if ($null -ne $service -and $service.Status -eq 'Running') {
            Write-Success "VPN erfolgreich verbunden!"

            # Neue IP anzeigen
            Start-Sleep -Seconds 2
            $ip = Get-PublicIP
            if ($null -ne $ip) {
                Write-Success "Oeffentliche IP: $ip"
            }
        }
        else {
            # Alternativer Versuch: Dienst direkt starten
            $serviceName = "WireGuardTunnel`$$WG_TUNNEL_NAME"
            Start-Service -Name $serviceName -ErrorAction SilentlyContinue

            Start-Sleep -Seconds 3
            $service = Get-TunnelService
            if ($null -ne $service -and $service.Status -eq 'Running') {
                Write-Success "VPN erfolgreich verbunden!"
            }
            else {
                Write-Error2 "VPN konnte nicht verbunden werden."
                Write-Info "Versuche es ueber die WireGuard-GUI: $WG_EXE"
            }
        }
    }
    catch {
        Write-Error2 "Fehler beim Verbinden: $_"
    }

    Write-Separator
}

function Stop-VPN {
    # Trennt den VPN-Tunnel
    Require-Admin
    Require-WireGuard

    Write-Separator
    Write-Info "Trenne VPN-Tunnel '$WG_TUNNEL_NAME'..."

    $service = Get-TunnelService
    if ($null -eq $service -or $service.Status -ne 'Running') {
        Write-Warn "VPN ist nicht verbunden."
        return
    }

    try {
        & $WG_EXE /uninstalltunnelservice $WG_TUNNEL_NAME 2>&1 | Out-Null

        Start-Sleep -Seconds 3

        $service = Get-TunnelService
        if ($null -eq $service -or $service.Status -ne 'Running') {
            Write-Success "VPN erfolgreich getrennt."

            # Alte IP anzeigen
            Start-Sleep -Seconds 2
            $ip = Get-PublicIP
            if ($null -ne $ip) {
                Write-Success "Oeffentliche IP: $ip"
            }
        }
        else {
            Write-Warn "Tunnel-Dienst laeuft noch. Versuche Dienst zu stoppen..."
            $serviceName = "WireGuardTunnel`$$WG_TUNNEL_NAME"
            Stop-Service -Name $serviceName -Force -ErrorAction SilentlyContinue
            Write-Success "VPN getrennt."
        }
    }
    catch {
        Write-Error2 "Fehler beim Trennen: $_"
    }

    Write-Separator
}

function Install-WireGuard {
    # Laedt WireGuard herunter und installiert es
    Require-Admin

    Write-Separator
    Write-Host "  WireGuard Installation" -ForegroundColor Green
    Write-Separator
    Write-Host ""

    if (Test-WireGuardInstalled) {
        Write-Warn "WireGuard ist bereits installiert."
        $answer = Read-Host "Trotzdem neu installieren? (j/n)"
        if ($answer -ne "j") {
            Write-Info "Installation abgebrochen."
            return
        }
    }

    # Herunterladen
    Write-Info "Lade WireGuard-Installer herunter..."
    Write-Info "URL: $WG_DOWNLOAD_URL"

    try {
        # TLS 1.2 erzwingen
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

        $ProgressPreference = 'SilentlyContinue'  # Download beschleunigen
        Invoke-WebRequest -Uri $WG_DOWNLOAD_URL -OutFile $TEMP_INSTALLER -UseBasicParsing

        if (-not (Test-Path $TEMP_INSTALLER)) {
            Write-Error2 "Download fehlgeschlagen!"
            return
        }

        $fileSize = (Get-Item $TEMP_INSTALLER).Length / 1MB
        Write-Success "Download abgeschlossen ($([math]::Round($fileSize, 1)) MB)"
    }
    catch {
        Write-Error2 "Download fehlgeschlagen: $_"
        Write-Info "Lade manuell herunter: https://www.wireguard.com/install/"
        return
    }

    # Installieren
    Write-Info "Installiere WireGuard..."
    try {
        Start-Process -FilePath $TEMP_INSTALLER -ArgumentList "/S" -Wait -NoNewWindow
        Start-Sleep -Seconds 3

        if (Test-WireGuardInstalled) {
            Write-Success "WireGuard erfolgreich installiert!"
            Write-Info "Installationsverzeichnis: $WG_INSTALL_DIR"
        }
        else {
            Write-Warn "Installation laeuft moeglicherweise noch..."
            Write-Info "Pruefe nach Abschluss mit: .\vpn-manager.ps1 status"
        }
    }
    catch {
        Write-Error2 "Installation fehlgeschlagen: $_"
    }
    finally {
        # Installer aufraeumen
        if (Test-Path $TEMP_INSTALLER) {
            Remove-Item $TEMP_INSTALLER -Force -ErrorAction SilentlyContinue
        }
    }

    Write-Host ""
    Write-Separator
}

function Import-Config {
    # Importiert eine .conf Datei in WireGuard
    Require-Admin
    Require-WireGuard

    Write-Separator
    Write-Host "  WireGuard Konfiguration importieren" -ForegroundColor Green
    Write-Separator
    Write-Host ""

    # Konfigurationsdatei suchen
    # Zuerst im aktuellen Verzeichnis nach .conf Dateien suchen
    $confFiles = Get-ChildItem -Path "." -Filter "*.conf" -ErrorAction SilentlyContinue

    if ($confFiles.Count -eq 0) {
        # Im Skript-Verzeichnis suchen
        $scriptDir = Split-Path -Parent $MyInvocation.ScriptName
        $confFiles = Get-ChildItem -Path $scriptDir -Filter "*.conf" -ErrorAction SilentlyContinue
    }

    if ($confFiles.Count -eq 0) {
        # Im Downloads-Ordner suchen
        $downloadsDir = [Environment]::GetFolderPath("UserProfile") + "\Downloads"
        $confFiles = Get-ChildItem -Path $downloadsDir -Filter "*.conf" -ErrorAction SilentlyContinue
    }

    $selectedFile = $null

    if ($confFiles.Count -eq 1) {
        $selectedFile = $confFiles[0].FullName
        Write-Info "Gefundene Konfiguration: $selectedFile"
        $answer = Read-Host "Diese Datei importieren? (j/n)"
        if ($answer -ne "j") {
            $selectedFile = $null
        }
    }
    elseif ($confFiles.Count -gt 1) {
        Write-Info "Mehrere .conf Dateien gefunden:"
        for ($i = 0; $i -lt $confFiles.Count; $i++) {
            Write-Host "  [$($i + 1)] $($confFiles[$i].FullName)"
        }
        $choice = Read-Host "Welche Datei importieren? (Nummer eingeben)"
        $index = [int]$choice - 1
        if ($index -ge 0 -and $index -lt $confFiles.Count) {
            $selectedFile = $confFiles[$index].FullName
        }
    }

    # Falls keine Datei gefunden oder ausgewaehlt: manuell eingeben
    if ($null -eq $selectedFile) {
        $selectedFile = Read-Host "Pfad zur .conf Datei eingeben"
    }

    # Validierung
    if (-not (Test-Path $selectedFile)) {
        Write-Error2 "Datei nicht gefunden: $selectedFile"
        return
    }

    if (-not $selectedFile.EndsWith(".conf")) {
        Write-Error2 "Datei muss auf .conf enden!"
        return
    }

    # Inhalt pruefen
    $content = Get-Content $selectedFile -Raw
    if ($content -notmatch '\[Interface\]' -or $content -notmatch '\[Peer\]') {
        Write-Error2 "Ungueltige WireGuard-Konfiguration (fehlende [Interface] oder [Peer] Sektion)"
        return
    }

    # In WireGuard-Konfigurationsverzeichnis kopieren
    $configDir = Join-Path $WG_DATA_DIR "Configurations"
    if (-not (Test-Path $configDir)) {
        New-Item -ItemType Directory -Path $configDir -Force | Out-Null
    }

    $tunnelName = [System.IO.Path]::GetFileNameWithoutExtension($selectedFile)
    $destPath = Join-Path $configDir "$tunnelName.conf"

    try {
        Copy-Item -Path $selectedFile -Destination $destPath -Force
        Write-Success "Konfiguration importiert: $tunnelName"
        Write-Info "Ziel: $destPath"

        # Tunnel-Name aktualisieren
        $script:WG_TUNNEL_NAME = $tunnelName
        Write-Info "Tunnel-Name: $tunnelName"
        Write-Host ""
        Write-Info "Verbinde mit: .\vpn-manager.ps1 connect"

        # Alternativ: WireGuard GUI oeffnen um dort zu importieren
        Write-Host ""
        Write-Info "Alternativ: WireGuard GUI oeffnen und dort importieren:"
        Write-Info "  1. WireGuard GUI starten"
        Write-Info "  2. 'Tunnel aus Datei importieren' klicken"
        Write-Info "  3. Datei auswaehlen: $selectedFile"
    }
    catch {
        Write-Error2 "Import fehlgeschlagen: $_"
        Write-Host ""
        Write-Info "Versuche den manuellen Import ueber die WireGuard GUI:"
        Write-Info "  1. WireGuard GUI oeffnen: $WG_EXE"
        Write-Info "  2. 'Tunnel aus Datei importieren'"
        Write-Info "  3. Datei: $selectedFile"
    }

    Write-Separator
}

function Show-IP {
    # Zeigt die aktuelle oeffentliche IP-Adresse
    Write-Separator
    Write-Info "Ermittle oeffentliche IP-Adresse..."

    $ip = Get-PublicIP
    if ($null -ne $ip) {
        Write-Success "Oeffentliche IP: $ip"

        # Zusaetzliche IP-Informationen abrufen
        try {
            $ipInfo = Invoke-RestMethod -Uri "https://ipinfo.io/$ip/json" -TimeoutSec 10 -ErrorAction SilentlyContinue
            if ($null -ne $ipInfo) {
                Write-Host ""
                Write-Info "Standort:    $($ipInfo.city), $($ipInfo.region), $($ipInfo.country)"
                Write-Info "Provider:    $($ipInfo.org)"
                if ($null -ne $ipInfo.timezone) {
                    Write-Info "Zeitzone:    $($ipInfo.timezone)"
                }
            }
        }
        catch {
            # Zusatzinfos sind optional, Fehler ignorieren
        }
    }
    else {
        Write-Error2 "Konnte oeffentliche IP nicht ermitteln."
        Write-Info "Pruefe deine Internetverbindung."
    }

    Write-Separator
}

function Test-VPN {
    # Testet ob das VPN funktioniert durch IP-Vergleich
    Require-Admin
    Require-WireGuard

    Write-Separator
    Write-Host "  VPN-Funktionstest" -ForegroundColor Green
    Write-Separator
    Write-Host ""

    # Schritt 1: Aktuelle IP ermitteln (VPN-Status pruefen)
    $service = Get-TunnelService
    $vpnWasConnected = ($null -ne $service -and $service.Status -eq 'Running')

    # Falls VPN verbunden ist, zuerst trennen um die echte IP zu sehen
    if ($vpnWasConnected) {
        Write-Info "VPN ist verbunden. Trenne kurz fuer den Test..."
        & $WG_EXE /uninstalltunnelservice $WG_TUNNEL_NAME 2>&1 | Out-Null
        Start-Sleep -Seconds 4
    }

    # Echte IP ermitteln
    Write-Info "Ermittle IP OHNE VPN..."
    $ipWithout = Get-PublicIP
    if ($null -eq $ipWithout) {
        Write-Error2 "Konnte IP ohne VPN nicht ermitteln!"
        return
    }
    Write-Success "IP ohne VPN: $ipWithout"

    # VPN verbinden
    Write-Info "Verbinde VPN..."
    $confPath = Get-TunnelConfPath
    if ($null -eq $confPath) {
        Write-Error2 "Keine Tunnel-Konfiguration gefunden!"
        return
    }

    & $WG_EXE /installtunnelservice "$confPath" 2>&1 | Out-Null
    Start-Sleep -Seconds 5

    # IP mit VPN ermitteln
    Write-Info "Ermittle IP MIT VPN..."
    $ipWith = Get-PublicIP
    if ($null -eq $ipWith) {
        Write-Error2 "Konnte IP mit VPN nicht ermitteln (kein Internet durch VPN?)"
        Write-Warn "Moegliche Ursachen:"
        Write-Host "  - Oracle Cloud Security List: UDP Port 51820 nicht freigeschaltet"
        Write-Host "  - Server-Firewall blockiert Traffic"
        Write-Host "  - DNS-Problem"

        # VPN wieder in Ausgangszustand bringen
        if (-not $vpnWasConnected) {
            Write-Info "Trenne VPN wieder..."
            & $WG_EXE /uninstalltunnelservice $WG_TUNNEL_NAME 2>&1 | Out-Null
        }
        return
    }
    Write-Success "IP mit VPN: $ipWith"

    # Ergebnis
    Write-Host ""
    Write-Separator

    if ($ipWithout -ne $ipWith) {
        Write-Host ""
        Write-Success "VPN FUNKTIONIERT!"
        Write-Host ""
        Write-Host "  IP ohne VPN:  $ipWithout" -ForegroundColor Red
        Write-Host "  IP mit VPN:   $ipWith" -ForegroundColor Green
        Write-Host ""
        Write-Info "Dein Traffic laeuft jetzt ueber den VPN-Server."
    }
    else {
        Write-Host ""
        Write-Error2 "VPN FUNKTIONIERT NICHT!"
        Write-Host ""
        Write-Host "  IP ohne VPN:  $ipWithout"
        Write-Host "  IP mit VPN:   $ipWith (GLEICH!)"
        Write-Host ""
        Write-Warn "Der Traffic laeuft nicht ueber den VPN-Tunnel."
        Write-Info "Pruefe die Server-Konfiguration und Oracle Cloud Security List."
    }

    # Falls VPN vorher nicht verbunden war, wieder trennen
    if (-not $vpnWasConnected) {
        Write-Host ""
        Write-Info "Trenne VPN wieder (war vorher nicht verbunden)..."
        & $WG_EXE /uninstalltunnelservice $WG_TUNNEL_NAME 2>&1 | Out-Null
        Start-Sleep -Seconds 2
        Write-Success "VPN getrennt."
    }

    Write-Separator
}

function Show-Help {
    # Zeigt die Hilfe an
    Write-Separator
    Write-Host "  WireGuard VPN-Manager" -ForegroundColor Green
    Write-Separator
    Write-Host ""
    Write-Host "Verwendung: .\vpn-manager.ps1 <aktion>" -ForegroundColor Cyan
    Write-Host ""
    Write-Host "Aktionen:" -ForegroundColor Yellow
    Write-Host "  status      Zeigt den aktuellen VPN-Status"
    Write-Host "  connect     VPN verbinden"
    Write-Host "  disconnect  VPN trennen"
    Write-Host "  install     WireGuard herunterladen und installieren"
    Write-Host "  import      .conf Konfigurationsdatei importieren"
    Write-Host "  ip          Aktuelle oeffentliche IP anzeigen"
    Write-Host "  test        VPN-Funktionstest (IP vorher/nachher)"
    Write-Host "  help        Diese Hilfe anzeigen"
    Write-Host ""
    Write-Host "Beispiel-Workflow:" -ForegroundColor Yellow
    Write-Host "  1. .\vpn-manager.ps1 install       # WireGuard installieren"
    Write-Host "  2. .\vpn-manager.ps1 import         # client.conf importieren"
    Write-Host "  3. .\vpn-manager.ps1 connect        # VPN verbinden"
    Write-Host "  4. .\vpn-manager.ps1 test           # Pruefen ob es funktioniert"
    Write-Host "  5. .\vpn-manager.ps1 disconnect     # VPN trennen"
    Write-Host ""
    Write-Host "Hinweis: " -ForegroundColor Yellow -NoNewline
    Write-Host "connect, disconnect, install und test erfordern Administrator-Rechte."
    Write-Host ""
    Write-Separator
}

# ==============================================================================
# Hauptprogramm
# ==============================================================================

switch ($Action) {
    "status"     { Show-Status }
    "connect"    { Start-VPN }
    "disconnect" { Stop-VPN }
    "install"    { Install-WireGuard }
    "import"     { Import-Config }
    "ip"         { Show-IP }
    "test"       { Test-VPN }
    "help"       { Show-Help }
    default      { Show-Help }
}
