# Malerrapport

Rapport uf de Baustell im Handy schriibä → bestätigä → landet als PDF + Excel-Stundäliste im Ordner uf em Büro-PC.

```
 Handy (Flutter, Android/iOS)  ──HTTPS──>  Orange Pi (FastAPI + SQLite)  <──HTTPS──  Büro-PC (pc_sync.py)
   Entwürf offline, Warteschlang            PDF pro Rapport, Excel neu          holt neui Dateie i Ordner
```

## Ordner

| Ordner      | Was |
|-------------|-----|
| `server/`   | Server fürs Orange Pi: API, PDF, Excel, `manage.py` zum Mitarbeiter verwaltä |
| `pc-sync/`  | Chliis Programm für dä PC vom Vater (nur Python-Standardbibliothek) |
| `app/`      | Flutter-App (nur `lib/` + `pubspec.yaml`, `android/`/`ios/` macht s'Script) |

## 1. Server uf em Orange Pi

**Schnäll:** `sudo server/install_pi.sh`. Das macht alles unä automatisch, und nachher gaht `malerrapport add "Name"` zum Mitarbeiter alegä.

Vo Hand:

```bash
sudo mkdir -p /opt/malerrapport && sudo chown robin: /opt/malerrapport
cp -r server /opt/malerrapport/
python -m venv /opt/malerrapport/venv
/opt/malerrapport/venv/bin/pip install -r /opt/malerrapport/server/requirements.txt

# Mitarbeiter alegä (Code wird eimal azeigt – notierä!)
cd /opt/malerrapport/server
export MR_DATA_DIR=/opt/malerrapport/data
../venv/bin/python manage.py add "Hans Muster"
../venv/bin/python manage.py add "Büro-PC" --sync-only     # Code für pc_sync

# Dienst
sudo cp malerrapport.service /etc/systemd/system/      # MR_FIRMA drin apassä
sudo systemctl enable --now malerrapport
```

Ufs Pi chunnt nüt schwärs: PDF + Excel bruuchä pro Rapport es paar hundert Millisekundä, das gaht au mit de begrenztä CPU-Frequänz.

**Vo usse erreichbar mache** (d'Arbeiter sind uf Mobilnetz):

- **Caddy** uf em Pi (`Caddyfile.example`): Router-Port 80/443 → 192.168.1.250, Domain/DynDNS, HTTPS automatisch.
- **Oder über d'Droplet**: Reverse-Tunnel (WireGuard oder `ssh -R`) vom Pi zur Droplet, Caddy dört. Denn muäsch dihei kei Port ufmache.

Ohni HTTPS nöd i Betrieb nä: dä Zugangscode gaht bi jedere Afrog mit.

## 2. PC vom Vater

1. Python 3 installierä (python.org, bi Windows «Add to PATH» aklickä).
2. `pc-sync/` irgendwo hi kopierä, eimal `python pc_sync.py` starte → macht `pc_sync.ini`.
3. In `pc_sync.ini`: Server, Code vom «Büro-PC»-Konto, Zielordner.
4. Verknüpfig vo `start_sync.bat` in `shell:startup` legä → lauft bi jedere Amäldig unsichtbar.

Im Zielordner:
```
Rapporte/2026/12/2026-12-07_2026-0001_Familie_Kälin.pdf
Stundenuebersicht.xlsx        ← pro Monet es Blatt (Mitarbeiter × Tag, Totals), plus «Alle Einträge»
```
S'Excel wird bi jedem Rapport komplett neu gmacht. Wenn's de Vater vo Hand änderet, wird sini Version vor äm Überschriibä als `… (eigene Änderungen …).xlsx` gsicheret. Isch's grad offä, wird's spöter aktualisiert. Uf em PC wird nie öppis glöscht.

## 3. App bauä (Flutter ≥ 3.47, testet mit 3.50.2)

```bash
cd app
./setup_platforms.sh ch.deinname      # flutter create + Internet-Berechtigung + App-Name
flutter run                           # testä
flutter build apk --release           # Android
flutter build ipa                     # iOS, nur uf em Mac mit Xcode + Apple-Developer-Account
```

## Wiä d'App funktioniert

- Ersts Mal: Server-Adresse + persönlichä Zugangscode.
- **Neuer Rapport**: Datum, Kunde, Adresse, Objekt, ausgeführti Arbetä, Mitarbeiter mit Beginn/Ende/Pause, Material, Bemerkigä. Stundä werdä live grächnet.
- Entwürf bliibed uf em Handy, au ohni Netz.
- **Bestätigä & sendä**: nachher gsperrt. Ohni Netz chunnt er i d'Warteschlang und gaht automatisch, sobald d'App wieder offä isch und Internet hät.
- Dä Server vergit d'Rapport-Nr. (`2026-0001`, …). Doppelts Sendä (z.B. Funkloch grad bi de Antwort) git kei doppleti Rapport.
- Obä gsehsch dini Stundä vom aktuellä Monet.

## Verwaltig (`manage.py`)

```
add NAME [--admin|--sync-only]   new-code NAME   deactivate NAME   activate NAME   list   rebuild
```
`deactivate` sperrt dä Zugang, d'Stundä bliibed im Excel. `rebuild` macht alli PDFs + Excel neu (z.B. nach äm Firmänamä ändere).
