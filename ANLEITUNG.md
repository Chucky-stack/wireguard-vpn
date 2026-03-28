# WireGuard VPN mit Oracle Cloud Free Tier

Komplette Anleitung zum Einrichten eines eigenen VPN-Servers mit WireGuard auf Oracle Cloud (kostenlos) und Windows als Client.

**Was du bekommst:** Einen eigenen VPN-Server in Frankfurt, der deinen gesamten Internet-Traffic verschluesselt und ueber eine andere IP-Adresse leitet.

**Kosten:** 0 EUR (Oracle Cloud Always Free Tier)

**Zeitaufwand:** ca. 30-45 Minuten

---

## Voraussetzungen

- Windows 10/11 PC
- E-Mail-Adresse
- Kreditkarte (nur fuer Verifizierung, es wird NICHTS abgebucht)
- Grundlegende Kenntnisse der Kommandozeile

---

## Teil 1: Oracle Cloud Konto erstellen

### 1.1 Registrierung

1. Gehe zu **https://cloud.oracle.com**
2. Klicke auf **"Sign Up"** (oben rechts)
3. Fuege deine Daten ein:
   - E-Mail-Adresse
   - Land: Germany
   - Name
4. Bestaetige die E-Mail (Link in der Bestaetigungsmail klicken)

### 1.2 Konto-Details

1. **Cloud Account Name:** Waehle einen eindeutigen Namen (z.B. "meinvpn-2024")
2. **Home Region:** Waehle **"Germany Central (Frankfurt)"**
   - WICHTIG: Die Region kann spaeter NICHT geaendert werden!
   - Frankfurt bietet die beste Latenz fuer Deutschland
3. Setze ein sicheres Passwort

### 1.3 Verifizierung

1. Oracle verlangt eine **Kreditkarte zur Verifizierung**
2. Es wird eine temporaere Abbuchung von ca. 1 EUR gemacht und sofort zurueckerstattet
3. Dein Konto bleibt im **"Always Free" Tier** - es entstehen keine Kosten
4. Oracle bucht NIEMALS automatisch ab, solange du nicht manuell auf "Pay As You Go" umstellst

### 1.4 Warten

- Die Konto-Einrichtung kann **5-30 Minuten** dauern
- Du erhaeltst eine E-Mail wenn alles bereit ist

---

## Teil 2: VPS erstellen

### 2.1 SSH-Schluessel erstellen (auf deinem Windows-PC)

Bevor du den Server erstellst, brauchst du einen SSH-Schluessel fuer den Zugang.

**Option A: PowerShell (empfohlen)**

```powershell
# PowerShell oeffnen und ausfuehren:
ssh-keygen -t ed25519 -f "$env:USERPROFILE\.ssh\oracle-vpn" -C "vpn-server"
```

- Bei "passphrase" einfach Enter druecken (kein Passwort) oder ein Passwort setzen
- Es werden zwei Dateien erstellt:
  - `C:\Users\DEINNAME\.ssh\oracle-vpn` (Privater Schluessel - GEHEIM halten!)
  - `C:\Users\DEINNAME\.ssh\oracle-vpn.pub` (Oeffentlicher Schluessel - kommt zum Server)

**Option B: PuTTYgen**

1. PuTTYgen herunterladen und oeffnen
2. "Generate" klicken und Maus bewegen
3. "Save private key" als `.ppk` speichern
4. Text oben im Fenster kopieren (das ist der Public Key)

### 2.2 Public Key kopieren

```powershell
# Zeigt den oeffentlichen Schluessel an (diesen Text brauchst du gleich):
Get-Content "$env:USERPROFILE\.ssh\oracle-vpn.pub"
```

Den gesamten ausgegebenen Text kopieren (beginnt mit `ssh-ed25519 ...`).

### 2.3 Server-Instanz erstellen

1. Gehe zu **https://cloud.oracle.com** und melde dich an
2. Navigiere zu: **Compute** > **Instances** > **Create Instance**

3. **Name:** `vpn-server` (oder was du willst)

4. **Image and Shape:**
   - Klicke auf **"Edit"** bei Image and Shape
   - **Image:** Ubuntu 22.04 oder 24.04 (Canonical)
     - Klicke auf "Change Image"
     - Waehle "Canonical Ubuntu"
     - Version: 22.04 oder 24.04
   - **Shape:** Klicke auf "Change Shape"
     - Shape Series: **Ampere** (ARM-basiert)
     - Shape: **VM.Standard.A1.Flex**
     - OCPUs: **1** (reicht fuer VPN voellig aus)
     - Memory: **6 GB** (Free Tier erlaubt bis zu 24 GB verteilt auf max. 4 Instanzen)

   > **Hinweis:** Der A1.Flex Shape ist im Always Free Tier enthalten!
   > Du bekommst insgesamt 4 OCPUs und 24 GB RAM kostenlos.

5. **Networking:**
   - "Create new virtual cloud network" auswaehlen
   - "Create new public subnet" auswaehlen
   - **"Assign a public IPv4 address"** MUSS aktiviert sein!

6. **Add SSH keys:**
   - "Paste public keys" auswaehlen
   - Den kopierten Public Key einfuegen (aus Schritt 2.2)

7. **Boot volume:**
   - Standard belassen (46.6 GB, das ist im Free Tier inklusive)

8. Klicke auf **"Create"**

9. Warte bis der Status auf **"Running"** wechselt (kann 1-2 Minuten dauern)

10. **Notiere dir die "Public IP Address"** - die brauchst du gleich!

### 2.4 WICHTIG: Security List konfigurieren (Port 51820 oeffnen)

> **Das ist der haeufigste Fehler!** Ohne diesen Schritt funktioniert WireGuard NICHT,
> auch wenn alles andere korrekt eingerichtet ist.

1. Gehe zu: **Networking** > **Virtual Cloud Networks**
2. Klicke auf dein VCN (z.B. "vcn-20240101-1234")
3. Klicke auf dein **Public Subnet** (z.B. "subnet-20240101-1234")
4. Klicke auf die **Security List** (z.B. "Default Security List for ...")
5. Klicke auf **"Add Ingress Rules"**
6. Fuege folgende Regel hinzu:

| Feld | Wert |
|------|------|
| **Stateless** | Nein (Haekchen NICHT setzen) |
| **Source Type** | CIDR |
| **Source CIDR** | `0.0.0.0/0` |
| **IP Protocol** | UDP |
| **Source Port Range** | (leer lassen) |
| **Destination Port Range** | `51820` |
| **Description** | WireGuard VPN |

7. Klicke auf **"Add Ingress Rules"**

**Pruefe:** Es sollten jetzt mindestens 3 Regeln existieren:
- SSH (TCP Port 22) - war schon da
- ICMP - war schon da
- WireGuard (UDP Port 51820) - gerade hinzugefuegt

---

## Teil 3: Server einrichten

### 3.1 Per SSH verbinden

```powershell
# Verbindung zum Server herstellen:
ssh -i "$env:USERPROFILE\.ssh\oracle-vpn" ubuntu@DEINE-SERVER-IP
```

Ersetze `DEINE-SERVER-IP` mit der IP aus Schritt 2.3 Punkt 10.

Beim ersten Verbinden kommt die Frage "Are you sure you want to continue connecting?" - mit `yes` bestaetigen.

### 3.2 Setup-Skript hochladen

**Option A: SCP (empfohlen)**

Oeffne ein NEUES PowerShell-Fenster (das SSH-Fenster offen lassen):

```powershell
# Skript auf den Server kopieren:
scp -i "$env:USERPROFILE\.ssh\oracle-vpn" "C:\Users\chuck\ClaudeProjects\VPN\setup-server.sh" ubuntu@DEINE-SERVER-IP:~/setup-server.sh
```

**Option B: Direkt auf dem Server erstellen**

Falls SCP nicht funktioniert, kannst du das Skript direkt auf dem Server erstellen:

```bash
# Im SSH-Fenster auf dem Server:
nano ~/setup-server.sh
# Inhalt von setup-server.sh einfuegen (Rechtsklick = Einfuegen in SSH)
# Speichern: Ctrl+O, Enter, Ctrl+X
```

### 3.3 Skript ausfuehren

```bash
# Im SSH-Fenster auf dem Server:
chmod +x ~/setup-server.sh
sudo bash ~/setup-server.sh
```

Das Skript:
- Installiert WireGuard
- Generiert alle Schluessel
- Konfiguriert den Server
- Erstellt die Client-Konfiguration
- Startet WireGuard

Am Ende zeigt es die **Client-Konfiguration** an. Diese brauchst du im naechsten Schritt.

### 3.4 Client-Konfiguration sichern

Am Ende der Skript-Ausgabe siehst du die Client-Konfiguration. Es gibt zwei Wege, sie auf deinen PC zu bekommen:

**Option A: SCP (empfohlen)**

Im PowerShell-Fenster auf deinem PC:

```powershell
# Client-Config vom Server herunterladen:
scp -i "$env:USERPROFILE\.ssh\oracle-vpn" ubuntu@DEINE-SERVER-IP:/etc/wireguard/client.conf "C:\Users\chuck\ClaudeProjects\VPN\client.conf"
```

**Option B: Manuell kopieren**

1. Die Konfiguration aus der SSH-Ausgabe markieren und kopieren (von `[Interface]` bis `PersistentKeepalive = 25`)
2. Auf dem PC eine Datei `client.conf` erstellen und den Inhalt einfuegen
3. Speichern unter: `C:\Users\chuck\ClaudeProjects\VPN\client.conf`

---

## Teil 4: Windows einrichten

### 4.1 WireGuard installieren

**Option A: Ueber vpn-manager.ps1 (empfohlen)**

```powershell
# PowerShell als Administrator oeffnen!
cd C:\Users\chuck\ClaudeProjects\VPN
.\vpn-manager.ps1 install
```

**Option B: Manuell**

1. Gehe zu **https://www.wireguard.com/install/**
2. Lade den Windows-Installer herunter
3. Installiere WireGuard (Standard-Einstellungen)

### 4.2 Konfiguration importieren

**Option A: Ueber vpn-manager.ps1**

```powershell
# PowerShell als Administrator!
cd C:\Users\chuck\ClaudeProjects\VPN
.\vpn-manager.ps1 import
```

Das Skript findet die `client.conf` automatisch im aktuellen Verzeichnis.

**Option B: Ueber WireGuard GUI**

1. WireGuard GUI oeffnen (Startmenue > WireGuard)
2. Klicke auf **"Tunnel hinzufuegen"** (oder Ctrl+O)
3. Navigiere zu `C:\Users\chuck\ClaudeProjects\VPN\client.conf`
4. Datei auswaehlen und oeffnen

### 4.3 Verbinden

**Option A: Ueber vpn-manager.ps1**

```powershell
.\vpn-manager.ps1 connect
```

**Option B: Ueber WireGuard GUI**

1. WireGuard GUI oeffnen
2. Tunnel "client" auswaehlen
3. Auf **"Aktivieren"** klicken

### 4.4 Testen

```powershell
# Schnelltest: Zeigt deine aktuelle oeffentliche IP
.\vpn-manager.ps1 ip

# Ausfuehrlicher Test: Vergleicht IP mit und ohne VPN
.\vpn-manager.ps1 test
```

**Manueller Test im Browser:**
1. Gehe zu https://ifconfig.me
2. Die angezeigte IP sollte die IP deines Oracle Cloud Servers sein
3. Wenn dort deine normale Heim-IP steht, funktioniert das VPN nicht (siehe Troubleshooting)

---

## VPN-Manager Uebersicht

Alle Befehle (PowerShell als Administrator):

```powershell
.\vpn-manager.ps1 status      # VPN-Status anzeigen
.\vpn-manager.ps1 connect     # VPN verbinden
.\vpn-manager.ps1 disconnect  # VPN trennen
.\vpn-manager.ps1 ip          # Aktuelle oeffentliche IP
.\vpn-manager.ps1 test        # VPN-Funktionstest
.\vpn-manager.ps1 install     # WireGuard installieren
.\vpn-manager.ps1 import      # Config importieren
.\vpn-manager.ps1 help        # Hilfe anzeigen
```

---

## Troubleshooting

### Problem: Verbindung steht, aber kein Internet

**Symptom:** WireGuard zeigt "Aktiv" an, aber Webseiten laden nicht.

**Loesung 1: DNS pruefen**
```powershell
# Teste DNS-Aufloesung:
nslookup google.com 1.1.1.1
```
Falls das funktioniert, liegt es am DNS. Aendere in der `client.conf` die DNS-Zeile:
```
DNS = 1.1.1.1, 8.8.8.8, 9.9.9.9
```

**Loesung 2: IP-Forwarding auf dem Server pruefen**
```bash
# Auf dem Server:
cat /proc/sys/net/ipv4/ip_forward
# Muss "1" ausgeben. Falls "0":
sudo sysctl -w net.ipv4.ip_forward=1
```

**Loesung 3: iptables-Regeln pruefen**
```bash
# Auf dem Server:
sudo iptables -t nat -L POSTROUTING -v
# Muss eine MASQUERADE-Regel zeigen
```

### Problem: WireGuard verbindet sich nicht (Timeout)

**Symptom:** "Handshake did not complete" oder kein Handshake in der WireGuard GUI.

**Ursache 1: Oracle Cloud Security List (haeufigster Fehler!)**
- Gehe in die Oracle Cloud Console
- Pruefe ob die Ingress-Rule fuer UDP 51820 existiert (siehe Teil 2.4)
- Haeufiger Fehler: TCP statt UDP ausgewaehlt!

**Ursache 2: iptables auf dem Server blockiert**
```bash
# Auf dem Server: Eingehenden WireGuard-Traffic explizit erlauben
sudo iptables -I INPUT -p udp --dport 51820 -j ACCEPT
# Persistent machen:
sudo netfilter-persistent save
```

**Ursache 3: WireGuard laeuft nicht auf dem Server**
```bash
# Auf dem Server:
sudo systemctl status wg-quick@wg0
# Falls nicht aktiv:
sudo systemctl start wg-quick@wg0
# Logs pruefen:
sudo journalctl -xeu wg-quick@wg0
```

**Ursache 4: Falscher Port oder IP in client.conf**
- Pruefe ob `Endpoint = DEINE-SERVER-IP:51820` korrekt ist
- Die IP muss die oeffentliche IP des Oracle Servers sein

### Problem: Langsame Geschwindigkeit

**Loesung 1: MTU anpassen**

Fuege in der `client.conf` unter `[Interface]` hinzu:
```
MTU = 1420
```

**Loesung 2: Server-Auslastung pruefen**
```bash
# Auf dem Server:
top -n1 | head -5
free -h
```

### Problem: Verbindung bricht regelmaessig ab

**Loesung:** PersistentKeepalive ist bereits auf 25 Sekunden gesetzt (in der client.conf). Falls es trotzdem Probleme gibt:

1. Pruefe ob der Server noch laeuft (Oracle stoppt manchmal Idle-Instanzen)
2. Verbinde dich per SSH und pruefe:
```bash
sudo systemctl status wg-quick@wg0
sudo wg show
```

### Problem: "Permission denied" bei vpn-manager.ps1

**Loesung:** PowerShell muss als Administrator gestartet werden:
1. Rechtsklick auf PowerShell im Startmenue
2. "Als Administrator ausfuehren"

Falls die Ausfuehrung von Skripten blockiert ist:
```powershell
Set-ExecutionPolicy -ExecutionPolicy RemoteSigned -Scope CurrentUser
```

### Problem: SSH-Verbindung zum Server funktioniert nicht

**Loesung 1: Richtigen Key verwenden**
```powershell
ssh -i "$env:USERPROFILE\.ssh\oracle-vpn" -v ubuntu@DEINE-SERVER-IP
```
Das `-v` zeigt Debug-Informationen.

**Loesung 2: Benutzer pruefen**
- Oracle Ubuntu-Instanzen verwenden den Benutzer `ubuntu` (nicht `root`!)

**Loesung 3: Security List fuer SSH pruefen**
- Port 22 TCP muss in der Security List erlaubt sein (ist standardmaessig der Fall)

---

## Sicherheitshinweise

1. **Private Schluessel schuetzen:** Die Datei `client.conf` enthaelt deinen privaten Schluessel. Teile sie NICHT per E-Mail oder Messenger. Nutze SCP oder einen USB-Stick.

2. **Server absichern:**
   ```bash
   # Automatische Sicherheitsupdates aktivieren:
   sudo apt install unattended-upgrades
   sudo dpkg-reconfigure -plow unattended-upgrades
   ```

3. **SSH absichern:**
   ```bash
   # Passwort-Login deaktivieren (nur SSH-Keys erlauben):
   sudo sed -i 's/#PasswordAuthentication yes/PasswordAuthentication no/' /etc/ssh/sshd_config
   sudo systemctl restart sshd
   ```

4. **Regelmaessig updaten:**
   ```bash
   sudo apt update && sudo apt upgrade -y
   ```

---

## Weiteren Client hinzufuegen (z.B. Handy)

Um ein weiteres Geraet zu verbinden, musst du auf dem Server ein neues Schluesselpaar generieren:

```bash
# Auf dem Server:
# Neues Schluesselpaar generieren
CLIENT2_PRIVATE=$(wg genkey)
CLIENT2_PUBLIC=$(echo $CLIENT2_PRIVATE | wg pubkey)
CLIENT2_PSK=$(wg genpsk)

# Peer zum laufenden WireGuard hinzufuegen
sudo wg set wg0 peer $CLIENT2_PUBLIC preshared-key <(echo $CLIENT2_PSK) allowed-ips 10.66.66.3/32

# Peer auch in die Config-Datei eintragen (fuer Neustart-Persistenz)
sudo bash -c "cat >> /etc/wireguard/wg0.conf << EOF

# --- Client 2: Handy ---
[Peer]
PublicKey = $CLIENT2_PUBLIC
PresharedKey = $CLIENT2_PSK
AllowedIPs = 10.66.66.3/32
EOF"

# Server Public Key auslesen
SERVER_PUB=$(sudo grep PrivateKey /etc/wireguard/wg0.conf | awk '{print $3}' | wg pubkey)

# Client-Config anzeigen
cat << EOF

[Interface]
Address = 10.66.66.3/24
DNS = 1.1.1.1, 9.9.9.9
PrivateKey = $CLIENT2_PRIVATE

[Peer]
PublicKey = $SERVER_PUB
PresharedKey = $CLIENT2_PSK
AllowedIPs = 0.0.0.0/0
Endpoint = $(curl -4 -s ifconfig.me):51820
PersistentKeepalive = 25
EOF
```

Fuer ein Handy: Installiere die WireGuard-App und scanne den QR-Code (falls `qrencode` installiert ist, speichere die Config in eine Datei und nutze `qrencode -t ansiutf8 < config.conf`).

---

## Deinstallation

### Server entfernen

```bash
# WireGuard stoppen und deaktivieren:
sudo systemctl stop wg-quick@wg0
sudo systemctl disable wg-quick@wg0
sudo apt remove --purge wireguard wireguard-tools
sudo rm -rf /etc/wireguard
```

Oder einfach die Oracle Cloud Instanz loeschen (Compute > Instances > Terminate).

### Windows-Client entfernen

1. VPN trennen: `.\vpn-manager.ps1 disconnect`
2. WireGuard deinstallieren: Windows Einstellungen > Apps > WireGuard > Deinstallieren

---

## Dateien in diesem Ordner

| Datei | Beschreibung |
|-------|-------------|
| `setup-server.sh` | Server-Setup-Skript (auf dem VPS ausfuehren) |
| `vpn-manager.ps1` | Windows VPN-Manager (PowerShell) |
| `ANLEITUNG.md` | Diese Anleitung |
| `client.conf` | Client-Konfiguration (wird vom Server-Skript generiert) |
