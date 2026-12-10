"""Offerte (PDF): Positionen herauslesen + Links zum Ansehen.

Das Herauslesen ist bewusst nur ein *Vorschlag*: der Chef sieht die Liste in der
App, korrigiert sie und speichert erst dann. Darum darf der Parser lieber zu viel
als zu wenig finden.
"""
import hashlib
import hmac
import re
import secrets
import time
from pathlib import Path

import db

EINHEITEN = (
    r"m2|m²|m3|m³|m1|lm|lfm|m|"
    r"stk\.?|st\.?|stück|pce|pc|"
    r"std\.?|h|kg|lt\.?|l|"
    r"pausch\.?|psch\.?|pau\.?|gl\.?|le|fl\.?|ve"
)
# "12.50 m2", "1'250 m²", "3 Stk."
MENGE_EINHEIT = re.compile(
    r"(?<![\w.])(\d{1,3}(?:['’]\d{3})*(?:[.,]\d+)?|\d+(?:[.,]\d+)?)\s*(" + EINHEITEN + r")(?=\s|$)",
    re.IGNORECASE,
)
# Positionsnummer am Zeilenanfang: "1", "1.2", "100", "331.101", "2.1.3"
POS_NR = re.compile(r"^\s*(\d{1,3}(?:\.\d{1,4}){0,3})\s+(\S.*)$")
PREIS = re.compile(r"(?:CHF|Fr\.?)?\s*\d{1,3}(?:['’]\d{3})*[.,]\d{2}\b")
UEBERSPRINGEN = re.compile(
    r"\b(total|zwischentotal|übertrag|uebertrag|mwst|mwst\.|rabatt|skonto|seite|"
    r"summe|netto|brutto|gültig|zahlbar|offerte nr|datum|telefon|e-mail|www\.)\b",
    re.IGNORECASE,
)


def _menge(text: str):
    t = text.replace("'", "").replace("’", "").replace(",", ".")
    try:
        return float(t)
    except ValueError:
        return None


def _einheit(e: str) -> str:
    e = e.lower().rstrip(".")
    return {"m²": "m2", "m³": "m3", "st": "Stk", "stk": "Stk", "stück": "Stk", "pce": "Stk",
            "pc": "Stk", "lt": "l", "lfm": "lm", "m1": "lm", "std": "h", "psch": "Pausch",
            "pausch": "Pausch", "pau": "Pausch", "gl": "Pausch"}.get(e, e)


def _zeilen(pdf_path: Path):
    import pdfplumber  # erst hier: Server startet auch ohne
    with pdfplumber.open(str(pdf_path)) as pdf:
        for page in pdf.pages:
            for line in (page.extract_text() or "").splitlines():
                line = " ".join(line.split())
                if line:
                    yield line


def positionen_lesen(pdf_path: Path) -> list:
    """Vorschlag: [{nr, text, menge, einheit}, ...]"""
    out, cur = [], None

    def abschliessen():
        if cur and cur["text"].strip():
            cur["text"] = re.sub(r"\s{2,}", " ", cur["text"]).strip(" -–:")
            out.append(cur)

    for line in _zeilen(pdf_path):
        if UEBERSPRINGEN.search(line):
            abschliessen()
            cur = None
            continue
        m = POS_NR.match(line)
        me = MENGE_EINHEIT.search(line)
        # Eine neue Position: Nummer vorne, und (Punkt in der Nummer oder Menge in der Zeile).
        # So werden PLZ ("8840 Einsiedeln") oder Jahreszahlen nicht zu Positionen.
        if m and ("." in m.group(1) or me):
            abschliessen()
            rest = m.group(2)
            cur = {"nr": m.group(1), "text": "", "menge": None, "einheit": ""}
            me = MENGE_EINHEIT.search(rest)
            if me:
                cur["menge"] = _menge(me.group(1))
                cur["einheit"] = _einheit(me.group(2))
                rest = rest[:me.start()]
            cur["text"] = PREIS.sub("", rest).strip()
        elif m:
            # Kapitel-Überschrift ("2  Wände"): beendet die vorherige Position
            abschliessen()
            cur = None
        elif cur is not None:
            # Fortsetzungszeile: Menge nachtragen oder Text anhängen
            if me and cur["menge"] is None:
                cur["menge"] = _menge(me.group(1))
                cur["einheit"] = _einheit(me.group(2))
                line = line[:me.start()]
            line = PREIS.sub("", line).strip()
            if line and len(cur["text"]) < 400:
                cur["text"] += " " + line
    abschliessen()
    return out


# ---------------------------------------------------------------- PDF-Ordner + Links

OFFERTEN_DIR = db.DATA_DIR / "offerten"


def pdf_pfad(baustelle_id: int) -> Path:
    return OFFERTEN_DIR / f"{baustelle_id}.pdf"


def _schluessel() -> bytes:
    p = db.DATA_DIR / "link.key"
    if not p.exists():
        p.write_bytes(secrets.token_bytes(32))
    return p.read_bytes()


def link_token(baustelle_id: int, gueltig_s: int = 600) -> str:
    """Kurzlebiger Link, damit das PDF im Browser/PDF-Viewer aufgeht (ohne Zugangscode)."""
    ablauf = int(time.time()) + gueltig_s
    sig = hmac.new(_schluessel(), f"{baustelle_id}.{ablauf}".encode(), hashlib.sha256).hexdigest()[:32]
    return f"{ablauf}.{sig}"


def link_ok(baustelle_id: int, token: str) -> bool:
    try:
        ablauf, sig = token.split(".")
        if int(ablauf) < time.time():
            return False
    except ValueError:
        return False
    soll = hmac.new(_schluessel(), f"{baustelle_id}.{ablauf}".encode(), hashlib.sha256).hexdigest()[:32]
    return hmac.compare_digest(soll, sig)
