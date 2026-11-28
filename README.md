# Odoo 19 im Proxmox-LXC (Debian 13) – Installationsskript

Das Skript `odoo19-lxc.sh` legt auf einem **Proxmox-Host** einen **LXC-Container** (keine VM) mit Debian 13 an und installiert darin Odoo 19 aus dem Nightly-`.deb`. Optional kommen die OCA-Module für den DATEV-Export (`l10n-germany`, `server-ux`) dazu.

Das Skript ist ein eigenes Hilfsskript. Es gehört nicht zum Projekt *community-scripts* und nutzt deren Hilfsfunktionen nicht.

## Inhalt

1. [Voraussetzungen](#1-voraussetzungen)
2. [Skript bereitstellen und aufrufen](#2-skript-bereitstellen-und-aufrufen)
3. [Abfragen und Standardwerte](#3-abfragen-und-standardwerte)
4. [Was das Skript macht](#4-was-das-skript-macht)
5. [Nach der Installation](#5-nach-der-installation)
6. [Bekannte Einschränkungen](#6-bekannte-einschränkungen)
7. [Fehlersuche](#7-fehlersuche)
8. [Snapshot, Zurücksetzen, Löschen](#8-snapshot-zurücksetzen-löschen)
9. [Sicherheitshinweise](#9-sicherheitshinweise)

---

## 1. Voraussetzungen

- Proxmox VE, Ausführung als **root direkt auf dem Host** (nicht im Container).
- Internetzugang des Hosts und des späteren Containers.
- Genug freier Speicher auf dem gewählten Storage (Standard: 20 GB auf `local-lvm`). Prüfen mit `pvesm status`. Bei Thin-Pools zusätzlich mit `lvs -a` auf die Spalte `Data%` achten.
- Ein Terminal für die Abfragen. Ohne Terminal nutzt das Skript die Standardwerte.

## 2. Skript bereitstellen und aufrufen

### 2.1 Skript auf GitHub ablegen

1. Auf `https://github.com/new` ein **öffentliches** Repository anlegen, z. B. `proxmox-scripts`. Bei einem privaten Repository funktioniert der `curl`-Einzeiler ohne Token nicht.
2. Im Repository **Add file → Upload files** wählen, `odoo19-lxc.sh` hochladen und mit **Commit changes** bestätigen.
3. Spätere Änderungen direkt auf GitHub über das Stift-Symbol einchecken. Die URL bleibt gleich.

### 2.2 Aufruf auf dem Proxmox-Host

```bash
bash -c "$(curl -fsSL https://raw.githubusercontent.com/firestarter-smc/proxmox-VM-Debian-mit-Odoo19/main/odoo19-lxc.sh)"
```

URL vorher prüfen, ohne etwas auszuführen:

```bash
curl -fsSL https://raw.githubusercontent.com/firestarter-smc/proxmox-VM-Debian-mit-Odoo19/main/odoo19-lxc.sh | head -n 5
```

Ein 404 bedeutet: Benutzername, Repository-Name oder Branch stimmen nicht.

### 2.3 Aufruf mit vorbelegten Werten

Umgebungsvariablen erscheinen in den Abfragen als Standard. Beispiel mit fester IP:

```bash
CTID=101 IP=192.168.171.79/23 GW=192.168.170.1 DNS=192.168.170.1 \
bash -c "$(curl -fsSL https://raw.githubusercontent.com/firestarter-smc/proxmox-VM-Debian-mit-Odoo19/main/odoo19-lxc.sh)"
```

### 2.4 Aufruf ohne Abfragen

```bash
ASSUME_YES=yes CTID=101 \
bash -c "$(curl -fsSL https://raw.githubusercontent.com/firestarter-smc/proxmox-VM-Debian-mit-Odoo19/main/odoo19-lxc.sh)"
```

`ASSUME_YES=yes` überspringt alle Fragen und die Rückfrage am Ende. Es gelten dann die Standardwerte bzw. die gesetzten Umgebungsvariablen.

## 3. Abfragen und Standardwerte

Das Skript fragt die Werte nacheinander ab. **Enter übernimmt den Standard** in eckigen Klammern. Eine Abfrage sieht so aus: `CPU-Kerne [2]:`.

| Variable | Standard | Bedeutung |
|---|---|---|
| `CTID` | nächste freie ID | Container-ID (Zahl ≥ 100) |
| `CT_HOSTNAME` | `odoo` | Hostname |
| `CORES` | `2` | CPU-Kerne |
| `RAM` | `4096` | Arbeitsspeicher in MB |
| `SWAP` | `512` | Swap in MB |
| `DISK` | `20` | Rootfs in GB |
| `STORAGE` | `local-lvm` | Speicher für das Rootfs (verfügbare Storages werden aufgelistet) |
| `TEMPLATE_STORAGE` | `local` | Speicher für das Template |
| `BRIDGE` | `vmbr0` | Netzwerk-Bridge |
| `IP` | `dhcp` | `dhcp` oder statisch, z. B. `192.168.171.79/23` |
| `GW` | leer | Gateway, wird **nur bei statischer IP** abgefragt |
| `DNS` | `1.1.1.1` | Nameserver |
| `ODOO_VERSION` | `19.0` | Nightly-Zweig |
| `INSTALL_OCA` | `yes` | OCA-Repos `l10n-germany` und `server-ux` klonen |
| `OCA_BRANCH` | wie `ODOO_VERSION` | Branch der OCA-Repos, wird nur bei `INSTALL_OCA=yes` abgefragt |
| `PROXY_MODE` | `True` | Wert für `proxy_mode` (True bei Cloudflare-Tunnel / Reverse-Proxy) |
| `SNAPSHOT` | `yes` | Snapshot `odoo-fertig` am Ende anlegen |
| `ASSUME_YES` | `no` | `yes` überspringt alle Fragen; reine Umgebungsvariable, wird nicht abgefragt |

Eingaben werden geprüft: Zahlenfelder müssen Zahlen sein, `IP` muss `dhcp` oder `a.b.c.d/xx` sein, `PROXY_MODE` muss `True` oder `False` sein, bei statischer IP ist ein Gateway Pflicht. Ja/Nein-Fragen akzeptieren `yes`, `y`, `ja`, `j`, `no`, `n`, `nein`.

Nach den Abfragen zeigt das Skript eine Zusammenfassung und fragt einmal `Fortfahren? [j/N]`.

## 4. Was das Skript macht

### 4.1 Auf dem Proxmox-Host

1. **Vorprüfung:** läuft als root, `pct` und `pveam` vorhanden.
2. **Abfragen** und Prüfung der Eingaben (Abschnitt 3).
3. **Schutz vor Überschreiben:** Existiert die CTID bereits, bricht das Skript ab. **Es löscht nie einen vorhandenen Container.** Ein alter Container muss bewusst von Hand entfernt werden (`pct stop <ID>; pct destroy <ID> --purge`, endgültig!).
4. **Template:** `pveam update`, dann das neueste `debian-13-standard`-Template ermitteln und nur herunterladen, falls es lokal fehlt.
5. **Container anlegen:** unprivilegiert, `nesting=1`, `onboot=1`, zufälliges Root-Passwort.
6. **Start** und Warten auf Netzwerk/DNS (höchstens 60 s).

### 4.2 Im Container

Das Skript erzeugt ein Installationsskript, kopiert es per `pct push` in den Container, führt es aus und löscht es danach wieder.

1. **System aktualisieren** (`apt update`, `apt upgrade`).
2. **Pakete:** `postgresql`, `git`, `curl`, `wget`, `equivs`, `python3-pypdf`, `python3-ldap`, `python3-chardet`.
3. **Dummy-Paket `python3-pypdf2`:** Das Odoo-19-.deb verlangt `python3-pypdf2`. Debian 13 liefert es nicht mehr, `apt install` scheitert sonst mit „not installable“. Ein leeres, mit `equivs` gebautes Paket erfüllt die Abhängigkeit. Odoo 19 nutzt `pypdf`; der `PyPDF2`-Import in `odoo/tools/pdf/__init__.py` steht in einem `try/except ImportError`.
4. **Odoo installieren:** `odoo_<Version>.latest_all.deb` von `nightly.odoo.com` laden und mit `apt` installieren. Die installierte Version steht danach in `/opt/Odoo_version.txt`.
5. **OCA-Repos** (wenn gewünscht) nach `/opt/odoo-addons/` klonen: `l10n-germany` (enthält `datev_export`, `datev_export_dtvf`, `datev_import_csv_dtvf`) und `server-ux` (enthält `date_range`, das `datev_export_dtvf` braucht). Scheitert ein Clone, etwa weil der Branch fehlt, warnt das Skript und macht ohne dieses Repo weiter.
6. **`/etc/odoo/odoo.conf`:** Alte Zeilen für `addons_path`, `proxy_mode` und `admin_passwd` werden entfernt und neu gesetzt.
7. **Dienst:** `systemctl enable` und `restart`, danach Warten auf Port 8069. Lauscht Odoo nicht, zeigt das Skript das Journal und bricht ab.

### 4.3 Abschluss

IP des Containers ermitteln, optional Snapshot `odoo-fertig` anlegen und eine Zusammenfassung mit URL, Root-Passwort und Odoo-Master-Passwort ausgeben. **Die Passwörter werden nur einmal angezeigt und nicht gespeichert.**

### 4.4 Optional: QEMU Guest Agent

Wer `qemu-guest-agent` trotzdem installieren möchte, ergänzt im Installationsteil hinter den Basispaketen:

```bash
echo ">> QEMU Guest Agent"
apt-get install -y -qq qemu-guest-agent || echo "WARNUNG: qemu-guest-agent konnte nicht installiert werden"
```

Das ist **in einem LXC-Container wirkungslos**: Der Agent braucht den virtuellen seriellen Kanal einer VM, den ein Container nicht hat. Das Paket wird installiert, der Dienst startet aber nicht. Proxmox liest bei Containern die Informationen direkt aus. Für eine echte VM wäre ein anderer Ablauf nötig (`qm create`, `--agent enabled=1`, Installation im Gast per SSH oder Cloud-Init).

## 5. Nach der Installation

1. **Datenbank anlegen:** `http://<IP>:8069` im Browser öffnen, Master-Passwort aus der Skriptausgabe eingeben, Datenbankname, E-Mail und Passwort festlegen, Land **Deutschland** wählen (lädt `l10n_de`).
2. **DATEV-Module installieren:** Entwicklermodus aktivieren, unter **Apps** die Liste aktualisieren, den Filter „Apps“ entfernen und nach `datev` suchen. Installationsreihenfolge:
   - `datev_export`
   - `datev_export_dtvf` (zieht `date_range` aus `server-ux` nach)
   - `datev_import_csv_dtvf`
3. **DATEV konfigurieren:** In den Einstellungen der Buchhaltung nach „DATEV“ suchen und die benötigten Werte (z. B. Berater- und Mandantennummer) eintragen. Wo genau die Menüs liegen, hängt vom Modul ab.
4. **Cloudflare-Tunnel** (falls genutzt): Im Ingress-Eintrag für den Hostnamen `http://<IP>:8069` eintragen, **ohne nginx** und ohne Port 80, das vermeidet Redirect-Loops. Das Skript setzt dafür `proxy_mode = True`. Danach den Tunnel bzw. das Add-on neu starten.

## 6. Bekannte Einschränkungen

- **Nightly-Build:** Das Odoo-.deb ist ein laufend wechselnder Stand. Zwei Läufe an verschiedenen Tagen liefern nicht dieselbe Version.
- **OCA-Branch:** Dass `19.0` in `l10n-germany` und `server-ux` existiert, wurde bei der manuellen Installation am 27.11.2026 festgestellt. Ob das später so bleibt, prüft das Skript beim Klonen selbst.
- **Mailversand:** Nicht eingerichtet. Odoo versucht `localhost` als SMTP-Server und scheitert mit „Relay access denied“. Die DATEV-Tests stört das nicht. Für den Echtbetrieb unter *Einstellungen → Technisch → Ausgehende Mail-Server* einen SMTP-Server eintragen.
- **wkhtmltopdf:** Wird nicht installiert, PDF-Berichte (z. B. Rechnungen) können dadurch fehlen oder schlecht aussehen. Ob ein passendes Paket für Debian 13 verfügbar ist, wurde nicht geprüft.
- **Speicher:** Thin-Pools können überbucht sein (Warnung „Sum of all thin volume sizes exceeds the size of thin pool“). Das ist nur kritisch, wenn der Pool wirklich vollläuft.
- **Guest Agent:** In LXC ohne Wirkung (Abschnitt 4.4).

## 7. Fehlersuche

| Symptom | Ursache / Maßnahme |
|---|---|
| `CT <ID> existiert bereits` | Anderen `CTID` wählen oder den alten Container bewusst selbst löschen. |
| `python3-pypdf2 ... not installable` bei manueller Installation | Debian 13 kennt das Paket nicht. Das Skript löst es mit dem Dummy-Paket (Abschnitt 4.2). |
| `wget`/`curl` meldet 404 für das Odoo-.deb | Dateiname im Browser unter `https://nightly.odoo.com/<Version>/nightly/deb/` nachsehen. |
| `Remote branch 19.0 not found` | Der OCA-Zweig existiert (noch) nicht. Das Skript überspringt das Repo und warnt. |
| Odoo startet nicht / Port 8069 leer | `journalctl -u odoo -n 50 --no-pager` und `tail -n 50 /var/log/odoo/odoo-server.log` im Container. Nach dem Start ca. 10 s warten. |
| `datev_export_dtvf` lässt sich nicht installieren | Prüfen, ob `/opt/odoo-addons/server-ux` im `addons_path` steht und `date_range` dort liegt (`ls /opt/odoo-addons/server-ux`). Danach `systemctl restart odoo` und Apps-Liste aktualisieren. |
| Redirect-Loop über Cloudflare | Ingress muss `http://<IP>:8069` sein, kein nginx davor, `proxy_mode = True` gesetzt. |
| `pct: command not found` | Befehl nur auf dem Proxmox-Host ausführen, nicht im Container. |
| Perl-Warnungen zu `locale` | Harmlos. |
| Fehler „Mail-Zustellung fehlgeschlagen“ im Log | Siehe Abschnitt 6 (Mailversand). |

## 8. Snapshot, Zurücksetzen, Löschen

```bash
pct listsnapshot <ID>                 # Snapshots anzeigen
pct rollback <ID> odoo-fertig         # auf den Stand nach der Installation zurück
                                      # (alle späteren Änderungen gehen verloren)
pct delsnapshot <ID> odoo-fertig      # Snapshot löschen, wenn nicht mehr gebraucht
pct stop <ID>; pct destroy <ID> --purge   # Container ENDGÜLTIG löschen
```

Ein Snapshot wächst mit jeder Änderung im Container. Bei knappem Thin-Pool sollte er nicht dauerhaft liegen bleiben.

## 9. Sicherheitshinweise

- `curl | bash` führt alles, was in der Datei steht, als root auf dem Host aus. Nur Skripte aus einem Repository verwenden, das du selbst kontrollierst, und die Datei im Zweifel vorher lesen.
- Root-Passwort und Odoo-Master-Passwort werden zufällig erzeugt und nur einmal ausgegeben. Sofort notieren.
- Das Master-Passwort steht in `/etc/odoo/odoo.conf` im Klartext, bis Odoo es in der Oberfläche durch einen Hash ersetzt. Den Hash nicht weitergeben.
- Odoo lauscht standardmäßig auf `0.0.0.0:8069`. Ohne Firewall ist es im lokalen Netz direkt erreichbar. Für den Zugriff von außen nur den Tunnel oder einen Reverse-Proxy verwenden.
