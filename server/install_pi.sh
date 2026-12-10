#!/usr/bin/env bash
# Malerrapport-Server uf em Orange Pi installierä (Arch Linux ARM).
#   sudo ./install_pi.sh
# Nomal laufä lah = Update (Date bliibed erhaltä).
set -euo pipefail

ZIEL=/opt/malerrapport
PORT=8410
FIRMA="${MR_FIRMA:-Malergeschäft}"
BENUTZER="${SUDO_USER:-$(logname 2>/dev/null || echo root)}"
HIER="$(cd "$(dirname "$0")" && pwd)"

[ "$(id -u)" = 0 ] || { echo "Bitte mit sudo startä"; exit 1; }

echo "== Python"
# Nur prüefä, nüt installierä: es einzelnes `pacman -S` wär uf Arch es
# Teil-Update und cha s'System kaputt machä.
command -v python >/dev/null || { echo "Python fehlt: zersch 'pacman -Syu python'"; exit 1; }
python -c 'import venv' || { echo "Python-venv fehlt"; exit 1; }

echo "== Datei nach $ZIEL"
mkdir -p "$ZIEL/server" "$ZIEL/data"
cp "$HIER"/{app.py,db.py,export.py,material.py,manage.py,requirements.txt} "$ZIEL/server/"
rm -rf "$ZIEL/server/web"
[ -f "$HIER/web/index.html" ] && cp -r "$HIER/web" "$ZIEL/server/web" && echo "   Web-App (iPhone) dabei"
chown -R "$BENUTZER": "$ZIEL"

echo "== Python-Umgebig"
[ -d "$ZIEL/venv" ] || sudo -u "$BENUTZER" python -m venv "$ZIEL/venv"
sudo -u "$BENUTZER" "$ZIEL/venv/bin/pip" install -q --upgrade pip
sudo -u "$BENUTZER" "$ZIEL/venv/bin/pip" install -q -r "$ZIEL/server/requirements.txt"

echo "== Dienst"
cat > /etc/systemd/system/malerrapport.service <<EOF
[Unit]
Description=Malerrapport-Server
After=network-online.target
Wants=network-online.target

[Service]
User=$BENUTZER
WorkingDirectory=$ZIEL/server
Environment=MR_DATA_DIR=$ZIEL/data
Environment="MR_FIRMA=$FIRMA"
ExecStart=$ZIEL/venv/bin/uvicorn app:app --host 127.0.0.1 --port $PORT --workers 1 --proxy-headers
Restart=on-failure

[Install]
WantedBy=multi-user.target
EOF
systemctl daemon-reload
systemctl enable --now malerrapport
systemctl restart malerrapport
sleep 2
curl -fs "http://127.0.0.1:$PORT/api/health" >/dev/null && echo "   Server lauft uf 127.0.0.1:$PORT" \
  || { echo "   Server startet nöd:"; journalctl -u malerrapport -n 20 --no-pager; exit 1; }

# Kürzel zum Verwaltä: `malerrapport add "Name"` usw.
cat > /usr/local/bin/malerrapport <<EOF
#!/bin/sh
cd $ZIEL/server && exec sudo -u $BENUTZER env MR_DATA_DIR=$ZIEL/data $ZIEL/venv/bin/python manage.py "\$@"
EOF
chmod +x /usr/local/bin/malerrapport

echo
echo "Fertig. Nächschti Schritt:"
echo "  malerrapport add \"Robin\" --admin        # Mitarbeiter mit Code"
echo "  malerrapport add \"Büro-PC\" --sync-only  # Code für dä PC vom Vater"
echo "  Web-App fürs iPhone: https://cipher-messenger.ch:8443/rapport/app/"
