#!/bin/bash
# ==============================================================================
# WireGuard VPN-Server Setup fuer Oracle Cloud Free Tier (Ubuntu ARM64)
# ==============================================================================
# Dieses Skript installiert und konfiguriert WireGuard auf einem frischen
# Ubuntu 22.04/24.04 ARM64 VPS (Oracle Cloud Always Free Tier).
#
# Verwendung: sudo bash setup-server.sh
#
# Was passiert:
#   1. WireGuard wird installiert
#   2. Server- und Client-Schluessel werden generiert
#   3. WireGuard-Interface (wg0) wird konfiguriert
#   4. IP-Forwarding wird aktiviert
#   5. NAT/Masquerade wird eingerichtet
#   6. WireGuard startet als systemd-Service
#   7. Client-Konfiguration wird erstellt und angezeigt
# ==============================================================================

set -euo pipefail

# --- Farben fuer Ausgaben ---
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
NC='\033[0m' # Keine Farbe

# --- Konfiguration ---
WG_INTERFACE="wg0"
WG_PORT=51820
WG_DIR="/etc/wireguard"
SERVER_IP="10.66.66.1"
CLIENT_IP="10.66.66.2"
SUBNET="10.66.66.0/24"
SUBNET_MASK="24"
DNS_PRIMARY="1.1.1.1"
DNS_SECONDARY="9.9.9.9"
CLIENT_CONF_PATH="${WG_DIR}/client.conf"

# ==============================================================================
# Hilfsfunktionen
# ==============================================================================

log_info() {
    echo -e "${BLUE}[INFO]${NC} $1"
}

log_success() {
    echo -e "${GREEN}[OK]${NC} $1"
}

log_warn() {
    echo -e "${YELLOW}[WARNUNG]${NC} $1"
}

log_error() {
    echo -e "${RED}[FEHLER]${NC} $1"
}

separator() {
    echo -e "${CYAN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
}

# ==============================================================================
# Voraussetzungen pruefen
# ==============================================================================

# Root-Rechte pruefen
if [[ $EUID -ne 0 ]]; then
    log_error "Dieses Skript muss als root ausgefuehrt werden!"
    log_info "Verwendung: sudo bash $0"
    exit 1
fi

separator
echo -e "${GREEN}"
echo "  WireGuard VPN-Server Setup"
echo "  Oracle Cloud Free Tier (Ubuntu ARM64)"
echo -e "${NC}"
separator
echo ""

# Betriebssystem pruefen
if [[ -f /etc/os-release ]]; then
    source /etc/os-release
    log_info "Erkanntes OS: ${PRETTY_NAME}"
    if [[ "$ID" != "ubuntu" ]]; then
        log_warn "Dieses Skript ist fuer Ubuntu optimiert. Andere Distributionen koennen Probleme verursachen."
        read -p "Trotzdem fortfahren? (j/n): " -n 1 -r
        echo
        if [[ ! $REPLY =~ ^[Jj]$ ]]; then
            exit 1
        fi
    fi
else
    log_warn "Konnte Betriebssystem nicht erkennen. Fahre trotzdem fort..."
fi

# Architektur anzeigen
ARCH=$(uname -m)
log_info "Architektur: ${ARCH}"

# Pruefen ob WireGuard bereits installiert ist
if command -v wg &> /dev/null; then
    log_warn "WireGuard ist bereits installiert!"
    if [[ -f "${WG_DIR}/${WG_INTERFACE}.conf" ]]; then
        log_warn "Eine bestehende Konfiguration wurde gefunden: ${WG_DIR}/${WG_INTERFACE}.conf"
        read -p "Bestehende Konfiguration ueberschreiben? (j/n): " -n 1 -r
        echo
        if [[ ! $REPLY =~ ^[Jj]$ ]]; then
            log_info "Abgebrochen. Bestehende Konfiguration bleibt erhalten."
            exit 0
        fi
        # Bestehenden Tunnel stoppen
        log_info "Stoppe bestehenden WireGuard-Tunnel..."
        systemctl stop wg-quick@${WG_INTERFACE} 2>/dev/null || true
        systemctl disable wg-quick@${WG_INTERFACE} 2>/dev/null || true
    fi
fi

# ==============================================================================
# Netzwerk-Interface automatisch erkennen
# ==============================================================================

log_info "Erkenne Netzwerk-Interface..."

# Das Interface mit der Default-Route finden (bei Oracle Cloud meist ens3)
NET_INTERFACE=$(ip -4 route show default | awk '{print $5}' | head -n1)

if [[ -z "$NET_INTERFACE" ]]; then
    log_error "Konnte kein Netzwerk-Interface finden!"
    log_info "Verfuegbare Interfaces:"
    ip -4 addr show | grep -E "^[0-9]+" | awk '{print $2}'
    read -p "Bitte Interface-Name eingeben (z.B. ens3): " NET_INTERFACE
fi

log_success "Netzwerk-Interface: ${NET_INTERFACE}"

# Oeffentliche IP des Servers ermitteln
log_info "Ermittle oeffentliche IP-Adresse..."
SERVER_PUBLIC_IP=""

# Mehrere Dienste versuchen (Fallback)
for ip_service in "ifconfig.me" "api.ipify.org" "icanhazip.com" "ipinfo.io/ip"; do
    SERVER_PUBLIC_IP=$(curl -4 -s --max-time 10 "https://${ip_service}" 2>/dev/null || true)
    if [[ -n "$SERVER_PUBLIC_IP" && "$SERVER_PUBLIC_IP" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
        break
    fi
    SERVER_PUBLIC_IP=""
done

if [[ -z "$SERVER_PUBLIC_IP" ]]; then
    log_warn "Konnte oeffentliche IP nicht automatisch ermitteln."
    read -p "Bitte oeffentliche IP-Adresse des Servers eingeben: " SERVER_PUBLIC_IP
fi

log_success "Oeffentliche Server-IP: ${SERVER_PUBLIC_IP}"

# ==============================================================================
# WireGuard installieren
# ==============================================================================

separator
log_info "Aktualisiere Paketlisten..."
apt-get update -qq

log_info "Installiere WireGuard und Hilfsprogramme..."
apt-get install -y -qq wireguard wireguard-tools iptables qrencode > /dev/null 2>&1

if ! command -v wg &> /dev/null; then
    log_error "WireGuard-Installation fehlgeschlagen!"
    exit 1
fi

log_success "WireGuard erfolgreich installiert (Version: $(wg --version))"

# ==============================================================================
# Schluessel generieren
# ==============================================================================

separator
log_info "Generiere Schluesselpaare..."

# Sicherstellen, dass das Verzeichnis existiert und korrekte Rechte hat
mkdir -p "${WG_DIR}"
chmod 700 "${WG_DIR}"

# Server-Schluessel
SERVER_PRIVATE_KEY=$(wg genkey)
SERVER_PUBLIC_KEY=$(echo "${SERVER_PRIVATE_KEY}" | wg pubkey)

# Client-Schluessel
CLIENT_PRIVATE_KEY=$(wg genkey)
CLIENT_PUBLIC_KEY=$(echo "${CLIENT_PRIVATE_KEY}" | wg pubkey)

# Pre-Shared Key (zusaetzliche Sicherheitsebene)
PRESHARED_KEY=$(wg genpsk)

log_success "Server-Schluessel generiert"
log_success "Client-Schluessel generiert"
log_success "Pre-Shared Key generiert (zusaetzliche Sicherheit)"

# ==============================================================================
# IP-Forwarding aktivieren
# ==============================================================================

separator
log_info "Aktiviere IP-Forwarding..."

# Sofort aktivieren
sysctl -w net.ipv4.ip_forward=1 > /dev/null
sysctl -w net.ipv6.conf.all.forwarding=1 > /dev/null 2>&1 || true

# Persistent machen (ueberleben Neustart)
SYSCTL_CONF="/etc/sysctl.d/99-wireguard.conf"
cat > "${SYSCTL_CONF}" << 'SYSCTL'
# WireGuard VPN - IP-Forwarding aktivieren
net.ipv4.ip_forward = 1
net.ipv6.conf.all.forwarding = 1
SYSCTL

sysctl --system > /dev/null 2>&1

log_success "IP-Forwarding aktiviert und persistent gespeichert"

# ==============================================================================
# WireGuard Server-Konfiguration erstellen
# ==============================================================================

separator
log_info "Erstelle Server-Konfiguration..."

cat > "${WG_DIR}/${WG_INTERFACE}.conf" << EOF
# ==============================================================================
# WireGuard Server-Konfiguration
# Erstellt am: $(date '+%Y-%m-%d %H:%M:%S')
# Server: ${SERVER_PUBLIC_IP}
# Netz: ${SUBNET}
# ==============================================================================

[Interface]
# Private IP-Adresse des Servers im VPN-Netz
Address = ${SERVER_IP}/${SUBNET_MASK}

# Port auf dem WireGuard lauscht (UDP)
ListenPort = ${WG_PORT}

# Privater Schluessel des Servers
PrivateKey = ${SERVER_PRIVATE_KEY}

# NAT/Masquerade Regeln - werden beim Start/Stop automatisch gesetzt
# Leitet den VPN-Traffic ins Internet weiter
PostUp = iptables -t nat -A POSTROUTING -o ${NET_INTERFACE} -j MASQUERADE
PostUp = iptables -A FORWARD -i %i -j ACCEPT
PostUp = iptables -A FORWARD -o %i -j ACCEPT

PostDown = iptables -t nat -D POSTROUTING -o ${NET_INTERFACE} -j MASQUERADE
PostDown = iptables -D FORWARD -i %i -j ACCEPT
PostDown = iptables -D FORWARD -o %i -j ACCEPT

# --- Client: Windows-PC ---
[Peer]
# Oeffentlicher Schluessel des Clients
PublicKey = ${CLIENT_PUBLIC_KEY}

# Pre-Shared Key (zusaetzliche Verschluesselungsebene)
PresharedKey = ${PRESHARED_KEY}

# Erlaubte IP-Adresse des Clients im VPN-Netz
AllowedIPs = ${CLIENT_IP}/32
EOF

# Berechtigungen setzen (nur root darf lesen)
chmod 600 "${WG_DIR}/${WG_INTERFACE}.conf"

log_success "Server-Konfiguration erstellt: ${WG_DIR}/${WG_INTERFACE}.conf"

# ==============================================================================
# Client-Konfiguration erstellen
# ==============================================================================

log_info "Erstelle Client-Konfiguration..."

cat > "${CLIENT_CONF_PATH}" << EOF
# ==============================================================================
# WireGuard Client-Konfiguration
# Erstellt am: $(date '+%Y-%m-%d %H:%M:%S')
# Server: ${SERVER_PUBLIC_IP}:${WG_PORT}
# ==============================================================================

[Interface]
# Private IP-Adresse des Clients im VPN-Netz
Address = ${CLIENT_IP}/${SUBNET_MASK}

# DNS-Server (Cloudflare + Quad9)
DNS = ${DNS_PRIMARY}, ${DNS_SECONDARY}

# Privater Schluessel des Clients
PrivateKey = ${CLIENT_PRIVATE_KEY}

[Peer]
# Oeffentlicher Schluessel des Servers
PublicKey = ${SERVER_PUBLIC_KEY}

# Pre-Shared Key (muss mit Server uebereinstimmen)
PresharedKey = ${PRESHARED_KEY}

# Gesamter Traffic wird durch den VPN-Tunnel geleitet
AllowedIPs = 0.0.0.0/0

# Server-Adresse und Port
Endpoint = ${SERVER_PUBLIC_IP}:${WG_PORT}

# Keepalive alle 25 Sekunden (wichtig fuer NAT-Traversal)
PersistentKeepalive = 25
EOF

chmod 600 "${CLIENT_CONF_PATH}"

log_success "Client-Konfiguration erstellt: ${CLIENT_CONF_PATH}"

# ==============================================================================
# Oracle Cloud iptables-Regeln (zusaetzlich zu WireGuard)
# ==============================================================================

separator
log_info "Konfiguriere Oracle Cloud Firewall-Regeln..."

# Oracle Cloud hat oft iptables-Regeln die Traffic blockieren
# Wir muessen sicherstellen dass UDP 51820 erlaubt ist
# und dass Forward-Traffic nicht blockiert wird

# Eingehenden WireGuard-Traffic erlauben
iptables -I INPUT -p udp --dport ${WG_PORT} -j ACCEPT 2>/dev/null || true

# Forward-Traffic fuer das VPN erlauben
iptables -I FORWARD -i ${WG_INTERFACE} -j ACCEPT 2>/dev/null || true
iptables -I FORWARD -o ${WG_INTERFACE} -j ACCEPT 2>/dev/null || true

# Regeln persistent machen (falls iptables-persistent installiert ist)
if command -v netfilter-persistent &> /dev/null; then
    netfilter-persistent save > /dev/null 2>&1 || true
    log_success "iptables-Regeln persistent gespeichert"
else
    # iptables-persistent installieren fuer Persistenz
    log_info "Installiere iptables-persistent fuer dauerhafte Regeln..."
    echo iptables-persistent iptables-persistent/autosave_v4 boolean true | debconf-set-selections 2>/dev/null || true
    echo iptables-persistent iptables-persistent/autosave_v6 boolean true | debconf-set-selections 2>/dev/null || true
    apt-get install -y -qq iptables-persistent > /dev/null 2>&1 || true
    netfilter-persistent save > /dev/null 2>&1 || true
    log_success "iptables-persistent installiert und Regeln gespeichert"
fi

log_success "Firewall-Regeln konfiguriert"

# ==============================================================================
# WireGuard starten und als Dienst aktivieren
# ==============================================================================

separator
log_info "Starte WireGuard..."

# Dienst aktivieren (startet automatisch beim Booten)
systemctl enable wg-quick@${WG_INTERFACE} > /dev/null 2>&1

# Dienst starten
systemctl start wg-quick@${WG_INTERFACE}

# Pruefen ob erfolgreich gestartet
if systemctl is-active --quiet wg-quick@${WG_INTERFACE}; then
    log_success "WireGuard laeuft und ist als Boot-Dienst aktiviert"
else
    log_error "WireGuard konnte nicht gestartet werden!"
    log_info "Pruefe Logs mit: journalctl -xeu wg-quick@${WG_INTERFACE}"
    exit 1
fi

# Status anzeigen
echo ""
log_info "WireGuard Interface-Status:"
wg show ${WG_INTERFACE}

# ==============================================================================
# Zusammenfassung und Client-Konfiguration ausgeben
# ==============================================================================

separator
echo ""
echo -e "${GREEN}  SETUP ERFOLGREICH ABGESCHLOSSEN${NC}"
echo ""
separator
echo ""
echo -e "${CYAN}Server-Informationen:${NC}"
echo "  Oeffentliche IP:    ${SERVER_PUBLIC_IP}"
echo "  WireGuard Port:     ${WG_PORT}/UDP"
echo "  VPN-Netz:           ${SUBNET}"
echo "  Server VPN-IP:      ${SERVER_IP}"
echo "  Client VPN-IP:      ${CLIENT_IP}"
echo "  Netzwerk-Interface: ${NET_INTERFACE}"
echo ""
separator
echo ""
echo -e "${CYAN}WICHTIG - Oracle Cloud Security List:${NC}"
echo -e "${YELLOW}  Stelle sicher, dass in der Oracle Cloud Console eine"
echo -e "  Ingress-Rule fuer UDP Port ${WG_PORT} existiert!${NC}"
echo ""
echo "  Networking > Virtual Cloud Networks > Dein VCN > Security Lists"
echo "  > Default Security List > Add Ingress Rules:"
echo "    Source CIDR:    0.0.0.0/0"
echo "    IP Protocol:   UDP"
echo "    Destination Port Range: ${WG_PORT}"
echo ""
separator
echo ""
echo -e "${CYAN}Client-Konfiguration (${CLIENT_CONF_PATH}):${NC}"
echo ""
cat "${CLIENT_CONF_PATH}"
echo ""
separator

# QR-Code ausgeben falls qrencode verfuegbar ist
if command -v qrencode &> /dev/null; then
    echo ""
    echo -e "${CYAN}QR-Code fuer Mobile-Clients (WireGuard App scannen):${NC}"
    echo ""
    qrencode -t ansiutf8 < "${CLIENT_CONF_PATH}"
    echo ""
    separator
else
    log_info "qrencode nicht verfuegbar - kein QR-Code generiert."
    log_info "Installieren mit: apt install qrencode"
fi

echo ""
echo -e "${GREEN}Naechste Schritte:${NC}"
echo "  1. Client-Konfiguration auf den Windows-PC kopieren"
echo "     (Datei: ${CLIENT_CONF_PATH})"
echo "  2. WireGuard Windows-Client installieren"
echo "  3. Konfiguration importieren und verbinden"
echo "  4. Testen: curl ifconfig.me (sollte ${SERVER_PUBLIC_IP} zeigen)"
echo ""
echo -e "${YELLOW}Sicherheitshinweis:${NC}"
echo "  Die Schluessel wurden nur auf diesem Server gespeichert."
echo "  Uebertrage die Client-Config sicher (z.B. per SCP, nicht per E-Mail)."
echo "  Befehl: scp ubuntu@${SERVER_PUBLIC_IP}:${CLIENT_CONF_PATH} ."
echo ""
separator
