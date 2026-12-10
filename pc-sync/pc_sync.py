#!/usr/bin/env python3
"""Malerrapport PC-Sync – holt neue Rapporte (PDF) und die Stundenübersicht (Excel)
vom Server in einen Ordner auf diesem PC. Nur Python-Standardbibliothek.

Konfiguration: pc_sync.ini im gleichen Ordner (wird beim ersten Start angelegt).
Start:  python pc_sync.py          (läuft dauernd, prüft alle X Sekunden)
        python pc_sync.py --once   (einmal synchronisieren und beenden)

Es wird nie etwas auf dem PC gelöscht.
"""
import configparser
import hashlib
import json
import os
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from datetime import datetime
from pathlib import Path

HERE = Path(getattr(sys, "frozen", False) and sys.executable or __file__).resolve().parent
INI = HERE / "pc_sync.ini"
STATE = HERE / ".pc_sync_state.json"

DEFAULT_INI = """[sync]
# Adresse vom Server (mit https://)
server = https://cipher-messenger.ch:8443/rapport
# Zugangscode vom Sync-Konto (manage.py add "Büro-PC" --sync-only)
code = XXXX-XXXX-XXXX-XXXX
# Zielordner auf diesem PC
ordner = C:\\Users\\Papi\\Documents\\Rapporte
# Wie oft prüfen (Sekunden)
intervall = 60
"""


def log(msg):
    line = f"{datetime.now():%d.%m.%Y %H:%M:%S}  {msg}"
    print(line, flush=True)
    try:
        with open(HERE / "pc_sync.log", "a", encoding="utf-8") as f:
            f.write(line + "\n")
    except OSError:
        pass


def load_config():
    if not INI.exists():
        INI.write_text(DEFAULT_INI, encoding="utf-8")
        log(f"Konfiguration angelegt: {INI} – bitte ausfüllen und neu starten.")
        sys.exit(1)
    cp = configparser.ConfigParser()
    cp.read(INI, encoding="utf-8")
    s = cp["sync"]
    return s["server"].rstrip("/"), s["code"].strip(), Path(s["ordner"]).expanduser(), int(s.get("intervall", "60"))


def api(server, code, path, params=None):
    url = server + path + ("?" + urllib.parse.urlencode(params) if params else "")
    req = urllib.request.Request(url, headers={"Authorization": f"Bearer {code}"})
    return urllib.request.urlopen(req, timeout=60)


def sha256_file(p: Path) -> str:
    h = hashlib.sha256()
    with open(p, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 16), b""):
            h.update(chunk)
    return h.hexdigest()


def load_state():
    try:
        return json.loads(STATE.read_text(encoding="utf-8"))
    except Exception:
        return {}


def sync_once(server, code, ordner: Path, state: dict) -> int:
    with api(server, code, "/api/admin/files") as r:
        files = json.load(r)
    neu = 0
    for f in files:
        rel = f["path"]
        target = (ordner / rel).resolve()
        if not target.is_relative_to(ordner.resolve()):
            continue  # Sicherheit: nichts ausserhalb vom Zielordner schreiben
        if state.get(rel) == f["sha256"] and target.exists():
            continue
        if target.exists() and sha256_file(target) == f["sha256"]:
            state[rel] = f["sha256"]
            continue
        target.parent.mkdir(parents=True, exist_ok=True)
        tmp = target.with_name(".download_" + target.name)
        with api(server, code, "/api/admin/file", {"path": rel}) as r, open(tmp, "wb") as out:
            while chunk := r.read(1 << 16):
                out.write(chunk)
        if sha256_file(tmp) != f["sha256"]:
            tmp.unlink(missing_ok=True)
            log(f"Prüfsumme falsch, nächstes Mal nochmal: {rel}")
            continue
        try:
            # Datei wurde auf dem PC von Hand geändert? Dann zuerst eine Kopie davon sichern.
            if target.exists() and rel in state and sha256_file(target) != state[rel]:
                backup = target.with_name(f"{target.stem} (eigene Änderungen {datetime.now():%Y-%m-%d_%H%M}){target.suffix}")
                os.replace(target, backup)
                log(f"Von Hand geänderte Datei gesichert als: {backup.name}")
            os.replace(tmp, target)
        except PermissionError:
            # typisch: Excel hat die Datei offen
            tmp.unlink(missing_ok=True)
            log(f"{target.name} ist geöffnet – wird aktualisiert, sobald sie geschlossen ist.")
            continue
        state[rel] = f["sha256"]
        neu += 1
        log(f"geholt: {rel}")
    STATE.write_text(json.dumps(state, indent=1), encoding="utf-8")
    return neu


def main():
    server, code, ordner, intervall = load_config()
    ordner.mkdir(parents=True, exist_ok=True)
    state = load_state()
    once = "--once" in sys.argv
    log(f"PC-Sync gestartet: {server} -> {ordner}")
    fehler_gemeldet = False
    while True:
        try:
            sync_once(server, code, ordner, state)
            if fehler_gemeldet:
                log("Verbindung wieder ok.")
                fehler_gemeldet = False
        except urllib.error.HTTPError as e:
            if e.code in (401, 403):
                log("Zugangscode ungültig oder kein Sync-Konto – pc_sync.ini prüfen.")
                if once:
                    sys.exit(2)
            elif not fehler_gemeldet:
                log(f"Serverfehler {e.code}")
                fehler_gemeldet = True
        except (urllib.error.URLError, OSError, TimeoutError) as e:
            if not fehler_gemeldet:
                log(f"Server nicht erreichbar ({e}) – versuche weiter.")
                fehler_gemeldet = True
        if once:
            break
        time.sleep(intervall)


if __name__ == "__main__":
    main()
