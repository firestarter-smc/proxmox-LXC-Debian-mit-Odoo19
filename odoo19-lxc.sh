#!/usr/bin/env bash
# =============================================================================
# odoo19-lxc.sh - Odoo 19 (Nightly-.deb) + OCA DATEV in einem Debian-13-LXC
# Aufruf auf dem Proxmox-HOST als root:
#   bash -c "$(curl -fsSL https://raw.githubusercontent.com/<USER>/<REPO>/main/odoo19-lxc.sh)"
# Das Skript fragt alle Einstellungen ab; Enter uebernimmt den Standard in [ ].
# Standardwerte lassen sich per Umgebungsvariable vorbelegen, z.B.:
#   CTID=100 IP=192.168.171.79/23 GW=192.168.170.1 bash -c "$(curl -fsSL ...)"
# Ohne Abfrage (nur Standardwerte bzw. Umgebungsvariablen): ASSUME_YES=yes
# Das Skript loescht NIEMALS einen vorhandenen Container.
# =============================================================================
set -Eeuo pipefail

# ---------- Hilfsfunktionen ----------
msg()  { echo -e "\e[1;34m[INFO]\e[0m $*"; }
ok()   { echo -e "\e[1;32m[ OK ]\e[0m $*"; }
warn() { echo -e "\e[1;33m[WARN]\e[0m $*"; }
die()  { echo -e "\e[1;31m[FEHLER]\e[0m $*" >&2; exit 1; }
trap 'die "Abbruch in Zeile $LINENO (Befehl: $BASH_COMMAND). Container bleibt zur Analyse bestehen."' ERR

# ---------- Mindestpruefung vor den Abfragen ----------
[[ $EUID -eq 0 ]] || die "Bitte als root auf dem Proxmox-Host ausfuehren."
command -v pct   >/dev/null || die "pct nicht gefunden - das Skript gehoert auf den Proxmox-HOST."
command -v pveam >/dev/null || die "pveam nicht gefunden."

# ---------- Interaktive Abfrage ----------
ASSUME_YES="${ASSUME_YES:-no}"
INTERACTIVE=yes
[[ "$ASSUME_YES" == "yes" ]] && INTERACTIVE=no
[[ -r /dev/tty ]] || INTERACTIVE=no

ask() {  # ask VARIABLE "Frage" "Standard"
  local var="$1" prompt="$2" def="$3" reply=""
  if [[ "$INTERACTIVE" == "yes" ]]; then
    read -r -p "$(echo -e "\e[1m${prompt}\e[0m [${def:-leer}]: ")" reply </dev/tty || reply=""
  fi
  printf -v "$var" '%s' "${reply:-$def}"
}
ask_yn() {  # ask_yn VARIABLE "Frage" "yes|no"
  local yn_var="$1" yn_prompt="$2" yn_def="$3" yn_val=""
  while true; do
    ask yn_val "$yn_prompt (yes/no)" "$yn_def"
    case "${yn_val,,}" in
      y|yes|j|ja) printf -v "$yn_var" '%s' yes; return;;
      n|no|nein)  printf -v "$yn_var" '%s' no;  return;;
      *) [[ "$INTERACTIVE" == "yes" ]] || die "Ungueltiger Wert fuer $yn_var: '$yn_val'"
         warn "Bitte yes oder no eingeben.";;
    esac
  done
}

[[ "$INTERACTIVE" == "yes" ]] && echo -e "\n--- Einstellungen: Enter uebernimmt den Standard ---\n"

ask CTID             "Container-ID"                          "${CTID:-$(pvesh get /cluster/nextid)}"
ask CT_HOSTNAME      "Hostname"                              "${CT_HOSTNAME:-odoo}"
ask CORES            "CPU-Kerne"                             "${CORES:-2}"
ask RAM              "RAM in MB"                             "${RAM:-4096}"
ask SWAP             "Swap in MB"                            "${SWAP:-512}"
ask DISK             "Rootfs in GB"                          "${DISK:-20}"
if [[ "$INTERACTIVE" == "yes" ]]; then
  echo "Verfuegbare Storages fuer Container-Rootfs:"
  pvesm status --content rootdir | awk 'NR>1{printf "  %s (%s, %s belegt)\n",$1,$2,$NF}'
fi
ask STORAGE          "Storage fuer das Rootfs"               "${STORAGE:-local-lvm}"
ask TEMPLATE_STORAGE "Storage fuer das Template"             "${TEMPLATE_STORAGE:-local}"
ask BRIDGE           "Netzwerk-Bridge"                       "${BRIDGE:-vmbr0}"
ask IP               "IP (dhcp oder z.B. 192.168.171.79/23)" "${IP:-dhcp}"
if [[ "$IP" == "dhcp" ]]; then
  GW=""
else
  ask GW             "Gateway"                               "${GW:-}"
fi
ask DNS              "DNS-Server"                            "${DNS:-1.1.1.1}"
ask ODOO_VERSION     "Odoo-Version (Nightly-Zweig)"          "${ODOO_VERSION:-19.0}"
ask_yn INSTALL_OCA   "OCA-Repos l10n-germany + server-ux klonen" "${INSTALL_OCA:-yes}"
if [[ "$INSTALL_OCA" == "yes" ]]; then
  ask OCA_BRANCH     "Branch der OCA-Repos"                  "${OCA_BRANCH:-$ODOO_VERSION}"
else
  OCA_BRANCH="${OCA_BRANCH:-$ODOO_VERSION}"
fi
ask PROXY_MODE       "proxy_mode (True/False; True bei Cloudflare-Tunnel)" "${PROXY_MODE:-True}"
ask_yn SNAPSHOT      "Snapshot 'odoo-fertig' am Ende anlegen" "${SNAPSHOT:-yes}"

# ---------- Eingaben pruefen ----------
[[ "$CTID" =~ ^[0-9]+$ && "$CTID" -ge 100 ]] || die "CTID muss eine Zahl >= 100 sein."
for v in CORES RAM SWAP DISK; do
  [[ "${!v}" =~ ^[0-9]+$ ]] || die "$v muss eine Zahl sein (aktuell: '${!v}')."
done
[[ "$PROXY_MODE" =~ ^(True|False)$ ]] || die "PROXY_MODE muss True oder False sein."
[[ "$IP" == "dhcp" || "$IP" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+/[0-9]+$ ]] \
  || die "IP muss 'dhcp' oder im Format a.b.c.d/xx angegeben sein."

# ---------- Vorpruefungen ----------
if pct status "$CTID" &>/dev/null; then
  die "CT $CTID existiert bereits. Anderen CTID waehlen oder den CT bewusst selbst loeschen."
fi
if [[ "$IP" != "dhcp" && -z "$GW" ]]; then
  die "Bei statischer IP muss ein Gateway angegeben werden (z.B. 192.168.170.1)."
fi
pvesm status | awk 'NR>1{print $1}' | grep -qx "$STORAGE" || die "Storage '$STORAGE' nicht gefunden."

cat <<EOT

  Es wird angelegt:
    CT-ID .......... $CTID ($CT_HOSTNAME)
    Ressourcen ..... $CORES Kerne, $RAM MB RAM, $SWAP MB Swap, $DISK GB auf $STORAGE
    Netzwerk ....... $BRIDGE, IP=$IP, GW=${GW:-automatisch}, DNS=$DNS
    Odoo ........... $ODOO_VERSION (Nightly), OCA-Module: $INSTALL_OCA (Branch $OCA_BRANCH)
    proxy_mode ..... $PROXY_MODE      Snapshot: $SNAPSHOT

EOT
if [[ "$ASSUME_YES" != "yes" ]]; then
  read -r -p "Fortfahren? [j/N] " ANSWER </dev/tty
  [[ "$ANSWER" =~ ^[jJyY]$ ]] || die "Abgebrochen."
fi

# ---------- Template ----------
msg "Aktualisiere Template-Liste"
pveam update >/dev/null
TEMPLATE="$(pveam available --section system | awk '/debian-13-standard/ {print $2}' | sort -V | tail -n1)"
[[ -n "$TEMPLATE" ]] || die "Kein Debian-13-Template gefunden."
msg "Template: $TEMPLATE"
if ! pveam list "$TEMPLATE_STORAGE" | grep -q "$TEMPLATE"; then
  pveam download "$TEMPLATE_STORAGE" "$TEMPLATE"
fi

# ---------- Container anlegen ----------
ROOT_PW="$(openssl rand -base64 18)"
ODOO_MASTER_PW="$(openssl rand -base64 18 | tr -d '/+=')"
NET0="name=eth0,bridge=${BRIDGE},ip=${IP}"
[[ -n "$GW" ]] && NET0+=",gw=${GW}"

msg "Lege Container $CTID an"
pct create "$CTID" "${TEMPLATE_STORAGE}:vztmpl/${TEMPLATE}" \
  --hostname "$CT_HOSTNAME" \
  --cores "$CORES" --memory "$RAM" --swap "$SWAP" \
  --rootfs "${STORAGE}:${DISK}" \
  --net0 "$NET0" \
  --nameserver "$DNS" \
  --features nesting=1 \
  --unprivileged 1 --onboot 1 \
  --password "$ROOT_PW" >/dev/null
pct start "$CTID"

msg "Warte auf Netzwerk im Container"
for i in $(seq 1 30); do
  pct exec "$CTID" -- getent hosts deb.debian.org &>/dev/null && break
  sleep 2
  [[ $i -eq 30 ]] && die "Container hat nach 60 s kein Netz/DNS."
done
ok "Netzwerk steht"

# ---------- Installationsskript fuer den Container erzeugen ----------
INNER="$(mktemp)"
{
  printf 'ODOO_VERSION=%q\nINSTALL_OCA=%q\nOCA_BRANCH=%q\nPROXY_MODE=%q\nODOO_MASTER_PW=%q\n' \
    "$ODOO_VERSION" "$INSTALL_OCA" "$OCA_BRANCH" "$PROXY_MODE" "$ODOO_MASTER_PW"
  cat <<'INNER_EOF'
set -Eeuo pipefail
export DEBIAN_FRONTEND=noninteractive LC_ALL=C.UTF-8 LANG=C.UTF-8

echo ">> System aktualisieren"
apt-get update -qq
apt-get upgrade -y -qq

echo ">> Basispakete"
apt-get install -y -qq ca-certificates curl wget git locales postgresql equivs \
  python3-pypdf python3-ldap python3-chardet
echo ">> QEMU Guest Agent"
apt-get install -y -qq qemu-guest-agent || echo "WARNUNG: qemu-guest-agent konnte nicht installiert werden"

# Debian 13 hat python3-pypdf2 nicht mehr, das Odoo-.deb verlangt es aber.
# Odoo 19 nutzt pypdf, daher reicht ein leeres Paket, das die Abhaengigkeit erfuellt.
echo ">> Dummy-Paket python3-pypdf2"
cd /tmp
cat > pypdf2-dummy <<'EOF'
Section: misc
Priority: optional
Standards-Version: 3.9.2
Package: python3-pypdf2
Version: 99.0
Depends: python3-pypdf
Description: Dummy, provided by python3-pypdf
EOF
equivs-build pypdf2-dummy >/dev/null
apt-get install -y -qq ./python3-pypdf2_99.0_all.deb

echo ">> Odoo ${ODOO_VERSION} herunterladen und installieren"
curl -fL --proto '=https' "https://nightly.odoo.com/${ODOO_VERSION}/nightly/deb/odoo_${ODOO_VERSION}.latest_all.deb" -o /tmp/odoo.deb
apt-get install -y -qq /tmp/odoo.deb
rm -f /tmp/odoo.deb
dpkg-query -W -f='${Version}\n' odoo > /opt/Odoo_version.txt

ADDONS="/usr/lib/python3/dist-packages/odoo/addons,/usr/lib/python3/dist-packages/addons"
if [[ "$INSTALL_OCA" == "yes" ]]; then
  echo ">> OCA-Repositories (Branch ${OCA_BRANCH})"
  mkdir -p /opt/odoo-addons
  for repo in l10n-germany server-ux; do
    if git clone --depth 1 -b "$OCA_BRANCH" "https://github.com/OCA/${repo}.git" "/opt/odoo-addons/${repo}"; then
      ADDONS="${ADDONS},/opt/odoo-addons/${repo}"
    else
      echo "WARNUNG: ${repo} (Branch ${OCA_BRANCH}) konnte nicht geklont werden - uebersprungen"
    fi
  done
  chown -R odoo:odoo /opt/odoo-addons
fi

echo ">> /etc/odoo/odoo.conf anpassen"
CONF=/etc/odoo/odoo.conf
sed -i -E '/^;?\s*(addons_path|proxy_mode|admin_passwd)\s*=/d' "$CONF"
cat >> "$CONF" <<EOF
admin_passwd = ${ODOO_MASTER_PW}
addons_path = ${ADDONS}
proxy_mode = ${PROXY_MODE}
EOF

systemctl enable odoo >/dev/null 2>&1
systemctl restart odoo
for i in $(seq 1 30); do ss -tln | grep -q ':8069 ' && break; sleep 2; done
ss -tln | grep -q ':8069 ' || { echo "Odoo lauscht nicht auf 8069"; journalctl -u odoo -n 30 --no-pager; exit 1; }
echo ">> Odoo laeuft auf Port 8069"
INNER_EOF
} > "$INNER"

msg "Installiere Odoo im Container (dauert einige Minuten)"
pct push "$CTID" "$INNER" /root/odoo-setup.sh --perms 700
rm -f "$INNER"
pct exec "$CTID" -- bash /root/odoo-setup.sh
pct exec "$CTID" -- rm -f /root/odoo-setup.sh

# ---------- Abschluss ----------
CT_IP="$(pct exec "$CTID" -- hostname -I | awk '{print $1}')"
if [[ "$SNAPSHOT" == "yes" ]]; then
  msg "Erzeuge Snapshot 'odoo-fertig'"
  pct snapshot "$CTID" odoo-fertig || warn "Snapshot fehlgeschlagen (Speicherplatz?)"
fi
trap - ERR

cat <<EOT

==================== FERTIG ====================
 Odoo URL .............. http://${CT_IP}:8069
 Container ............. CT ${CTID} (${CT_HOSTNAME})
 Root-Passwort (CT) .... ${ROOT_PW}
 Odoo Master-Passwort .. ${ODOO_MASTER_PW}

 Cloudflared-Ingress: http://${CT_IP}:8069 (kein nginx, kein Port 80)
 Danach im Browser Datenbank anlegen, Entwicklermodus,
 Apps-Liste aktualisieren, 'datev' suchen.
 Passwoerter jetzt notieren - sie werden nicht gespeichert.
================================================
EOT
