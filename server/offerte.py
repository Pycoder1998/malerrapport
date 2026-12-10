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
            "pc": "Stk", "lt": "l", "lfm": "lm", "m1": "lm", "std": "h", "psch": "Psch",
            "pausch": "Psch", "pau": "Psch", "gl": "Psch"}.get(e, e)


# Magisoft & Co.: Einheit + Menge am Zeilenende ("... streichen. m2 98", "Psch. 7", "h 1.5")
EINHEIT_MENGE_ENDE = re.compile(
    r"(?:^|\s)(" + EINHEITEN + r")\s+(\d{1,3}(?:['’]\d{3})*(?:[.,]\d+)?|\d+(?:[.,]\d+)?)\s*$",
    re.IGNORECASE,
)
TABELLENKOPF = re.compile(r"^pos\.?\s+(beschreibung|text|bezeichnung)", re.IGNORECASE)


def _seiten(pdf_path: Path):
    import pdfplumber  # erst hier: Server startet auch ohne
    with pdfplumber.open(str(pdf_path)) as pdf:
        for page in pdf.pages:
            yield [" ".join(l.split()) for l in (page.extract_text() or "").splitlines() if l.strip()]


def _zeilen(pdf_path: Path):
    """Alle Zeilen ohne Kopf-/Fusszeilen, die sich auf mehreren Seiten wiederholen."""
    seiten = list(_seiten(pdf_path))
    wiederholt = set()
    if len(seiten) > 1:
        zaehler = {}
        for zeilen in seiten:
            for z in set(zeilen):
                zaehler[z] = zaehler.get(z, 0) + 1
        wiederholt = {z for z, n in zaehler.items() if n >= 2}
    for zeilen in seiten:
        for z in zeilen:
            if z not in wiederholt:
                yield z


def _nr_wert(nr: str):
    try:
        return tuple(int(t) for t in nr.split("."))
    except ValueError:
        return None


def _menge_einheit(text: str):
    """(menge, einheit, rest) – Einheit+Menge am Ende (Magisoft) oder Menge+Einheit im Text."""
    ende = EINHEIT_MENGE_ENDE.search(text)
    if ende:
        return _menge(ende.group(2)), _einheit(ende.group(1)), text[:ende.start()]
    me = MENGE_EINHEIT.search(text)
    if me:
        return _menge(me.group(1)), _einheit(me.group(2)), text[:me.start()]
    return None, "", text


def positionen_lesen(pdf_path: Path) -> list:
    """Vorschlag: [{nr, text, menge, einheit}, ...]

    Kennt zwei Aufbauten:
      * Menge vor Einheit in der Zeile ("2.1  Wände ... 86.5 m2  14.20  1'228.30")
      * Einheit vor Menge am Zeilenende, Text läuft darunter weiter (Magisoft:
        "4 Türfutter ... 1x Vorlack Psch. 7" / "und 1x Acryllack RAL 9010 streichen.")
    Nummern ohne Menge und Einheit (z.B. "1 Ganze Wohnung") sind Kapitel und fallen weg.
    """
    bloecke, cur = [], None

    def abschliessen():
        if cur and cur["text"].strip():
            cur["text"] = re.sub(r"\s{2,}", " ", cur["text"]).strip(" -–:")
            bloecke.append(cur)

    for line in _zeilen(pdf_path):
        if TABELLENKOPF.match(line):
            continue
        if UEBERSPRINGEN.search(line):
            abschliessen()
            cur = None
            continue
        m = POS_NR.match(line)
        # neue Position nur, wenn die Nummer weiterzählt (sonst Text wie "1 Vorlack ...")
        if m and cur is not None:
            neu, alt = _nr_wert(m.group(1)), _nr_wert(cur["nr"])
            if neu is not None and alt is not None and neu <= alt:
                m = None
        if m:
            abschliessen()
            menge, einheit, rest = _menge_einheit(m.group(2))
            cur = {"nr": m.group(1), "text": PREIS.sub("", rest).strip(),
                   "menge": menge, "einheit": einheit}
        elif cur is not None:
            if cur["menge"] is None and not cur["einheit"]:
                menge, einheit, line = _menge_einheit(line)
                cur["menge"], cur["einheit"] = menge, einheit
            line = PREIS.sub("", line).strip()
            if line and len(cur["text"]) < 600:
                cur["text"] += " " + line
    abschliessen()
    return [b for b in bloecke if b["menge"] is not None or b["einheit"]]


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
