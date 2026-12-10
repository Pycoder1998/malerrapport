"""Malerrapport-Server (läuft auf dem Orange Pi).

Start:  uvicorn app:app --host 127.0.0.1 --port 8410
"""
import hashlib
import json
import threading
from datetime import date, datetime
from pathlib import Path
from typing import List, Optional

from fastapi import Depends, FastAPI, Header, HTTPException, Query, Request
from fastapi.responses import FileResponse, RedirectResponse
from fastapi.staticfiles import StaticFiles
from pydantic import BaseModel, Field, field_validator

import db
import export
import material as mat
import offerte

app = FastAPI(title="Malerrapport", version="1.0")
conn = db.connect()
write_lock = threading.Lock()


# ---------------------------------------------------------------- Auth

def current_worker(authorization: str = Header(default="")):
    if not authorization.startswith("Bearer "):
        raise HTTPException(401, "Kein Zugangscode")
    row = conn.execute(
        "SELECT id, name, is_admin FROM workers WHERE token_hash = ? AND active = 1",
        (db.token_lookup_hash(authorization[7:]),)).fetchone()
    if not row:
        raise HTTPException(401, "Zugangscode ungültig")
    return row


def admin(worker=Depends(current_worker)):
    if not worker["is_admin"]:
        raise HTTPException(403, "Nur für Admin")
    return worker


# ---------------------------------------------------------------- Modelle

def parse_hhmm(v: str) -> int:
    try:
        h, m = v.strip().split(":")
        h, m = int(h), int(m)
    except Exception:
        raise ValueError(f"Zeit '{v}' ungültig (HH:MM)")
    if not (0 <= h <= 23 and 0 <= m <= 59):
        raise ValueError(f"Zeit '{v}' ungültig")
    return h * 60 + m


class EntryIn(BaseModel):
    worker_id: int
    start: str
    ende: str
    pause_min: int = Field(0, ge=0, le=600)

    @field_validator("start", "ende")
    @classmethod
    def _zeit(cls, v):
        mins = parse_hhmm(v)
        return f"{mins // 60:02d}:{mins % 60:02d}"

    def minutes(self) -> int:
        dauer = parse_hhmm(self.ende) - parse_hhmm(self.start)
        if dauer <= 0:
            raise HTTPException(422, f"Ende ({self.ende}) muss nach Beginn ({self.start}) sein")
        if self.pause_min >= dauer:
            raise HTTPException(422, "Pause ist länger als die Arbeitszeit")
        return dauer - self.pause_min


class MaterialIn(BaseModel):
    artikel: str = Field(..., min_length=1, max_length=200)
    menge: float = Field(..., ge=0)
    einheit: str = Field("", max_length=20)
    # True = Material, das ein anderer auf dieser Baustelle schon erfasst hat;
    # menge ist dann nur die zusätzliche Menge (oft 0)
    mitbenutzt: bool = False
    # True = Material für Regiearbeit (wird separat abgerechnet)
    regie: bool = False


class RegieIn(BaseModel):
    beschreibung: str = Field(..., min_length=1, max_length=500)
    worker_id: int
    minuten: int = Field(..., gt=0, le=24 * 60)


class ReportIn(BaseModel):
    id: str = Field(..., min_length=8, max_length=64)
    datum: date
    baustelle_id: Optional[int] = None
    kunde: str = Field(..., min_length=1, max_length=200)
    adresse: str = Field("", max_length=300)
    objekt: str = Field("", max_length=200)
    arbeiten: str = Field("", max_length=5000)
    bemerkungen: str = Field("", max_length=3000)
    eintraege: List[EntryIn] = Field(..., min_length=1)
    material: List[MaterialIn] = []
    regie: List[RegieIn] = []
    erledigt: List[int] = []   # IDs der Offert-Positionen, die mit diesem Rapport fertig sind


class PositionIn(BaseModel):
    nr: str = Field("", max_length=30)
    text: str = Field(..., min_length=1, max_length=1000)
    menge: Optional[float] = None
    einheit: str = Field("", max_length=20)


class BaustelleIn(BaseModel):
    kunde: str = Field(..., min_length=1, max_length=200)
    adresse: str = Field("", max_length=300)
    objekt: str = Field("", max_length=200)


# ---------------------------------------------------------------- Endpunkte

@app.get("/api/health")
def health():
    return {"ok": True}


@app.get("/api/me")
def me(w=Depends(current_worker)):
    return {"id": w["id"], "name": w["name"], "is_admin": bool(w["is_admin"])}


@app.get("/api/workers")
def workers(_=Depends(current_worker)):
    rows = conn.execute("SELECT id, name FROM workers WHERE active = 1 AND listed = 1 ORDER BY name").fetchall()
    return [dict(r) for r in rows]


@app.post("/api/reports")
def submit_report(rep: ReportIn, w=Depends(current_worker)):
    with write_lock:
        # Schon erhalten? (z.B. Handy hat Antwort nicht bekommen und sendet nochmal)
        old = conn.execute("SELECT nr, author_id FROM reports WHERE id = ?", (rep.id,)).fetchone()
        if old:
            if old["author_id"] != w["id"]:
                raise HTTPException(409, "Rapport-ID schon vergeben")
            return {"nr": old["nr"], "duplicate": True, "total_minutes": _report_minutes(rep.id)}

        active = {r["id"] for r in conn.execute("SELECT id FROM workers WHERE active = 1 AND listed = 1")}
        seen = set()
        calc = []
        for e in rep.eintraege:
            if e.worker_id not in active:
                raise HTTPException(422, f"Mitarbeiter {e.worker_id} unbekannt")
            if e.worker_id in seen:
                raise HTTPException(422, "Ein Mitarbeiter ist doppelt im Rapport")
            seen.add(e.worker_id)
            calc.append((e, e.minutes()))

        # Regie: nur Leute aus der Arbeitszeit, und nicht mehr Regie als gearbeitet
        namen = {r["id"]: r["name"] for r in conn.execute("SELECT id, name FROM workers")}
        arbeit = {e.worker_id: mins for e, mins in calc}
        regie_summe = {}
        for rg in rep.regie:
            if rg.worker_id not in arbeit:
                raise HTTPException(422, "Regiearbeit für jemanden ohne Arbeitszeit im Rapport")
            regie_summe[rg.worker_id] = regie_summe.get(rg.worker_id, 0) + rg.minuten
        for wid, mins in regie_summe.items():
            if mins > arbeit[wid]:
                raise HTTPException(422, f"Regie von {namen.get(wid, '?')} ist länger als die Arbeitszeit")
        regie_json = json.dumps([{**rg.model_dump(), "worker_name": namen.get(rg.worker_id, "")}
                                 for rg in rep.regie], ensure_ascii=False)

        if rep.baustelle_id is not None:
            b = conn.execute("SELECT * FROM baustellen WHERE id = ?", (rep.baustelle_id,)).fetchone()
            if not b:
                raise HTTPException(422, "Baustelle unbekannt")
            # Stammdaten immer von der Baustelle – so ist die Schreibweise überall gleich
            rep.kunde, rep.adresse, rep.objekt = b["kunde"], b["adresse"], b["objekt"]

        year = rep.datum.year
        last = conn.execute("SELECT COALESCE(MAX(CAST(substr(nr, 6) AS INTEGER)), 0) FROM reports "
                            "WHERE nr LIKE ?", (f"{year}-%",)).fetchone()[0]
        nr = f"{year}-{last + 1:04d}"
        now = datetime.now().isoformat(timespec="seconds")
        try:
            with conn:
                conn.execute(
                    "INSERT INTO reports (id, nr, author_id, datum, kunde, adresse, objekt, arbeiten,"
                    " bemerkungen, material, created_at, baustelle_id, regie)"
                    " VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?)",
                    (rep.id, nr, w["id"], rep.datum.isoformat(), rep.kunde.strip(), rep.adresse.strip(),
                     rep.objekt.strip(), rep.arbeiten.strip(), rep.bemerkungen.strip(),
                     json.dumps([m.model_dump() for m in rep.material], ensure_ascii=False), now,
                     rep.baustelle_id, regie_json))
                conn.executemany(
                    "INSERT INTO entries (report_id, worker_id, start, ende, pause_min, minutes)"
                    " VALUES (?,?,?,?,?,?)",
                    [(rep.id, e.worker_id, e.start, e.ende, e.pause_min, mins) for e, mins in calc])
                if rep.erledigt and rep.baustelle_id is not None:
                    conn.executemany(
                        "UPDATE positionen SET erledigt_am = ?, erledigt_von = ?, erledigt_rapport = ?"
                        " WHERE id = ? AND baustelle_id = ? AND erledigt_am IS NULL",
                        [(rep.datum.isoformat(), w["id"], rep.id, pid, rep.baustelle_id)
                         for pid in rep.erledigt])
            pdf = export.build_pdf(conn, rep.id)
            with conn:
                conn.execute("UPDATE reports SET pdf_path = ? WHERE id = ?", (pdf, rep.id))
            export.build_excel(conn)
        except HTTPException:
            raise
        except Exception as ex:  # Export kaputt -> Rapport trotzdem behalten, nachher `manage.py rebuild`
            print(f"[malerrapport] Exportfehler bei {nr}: {ex!r}")

        return {"nr": nr, "duplicate": False, "total_minutes": sum(m for _, m in calc)}


def _report_minutes(report_id: str) -> int:
    return conn.execute("SELECT COALESCE(SUM(minutes),0) FROM entries WHERE report_id = ?",
                        (report_id,)).fetchone()[0]


@app.get("/api/reports/mine")
def my_reports(limit: int = Query(50, le=200), w=Depends(current_worker)):
    rows = conn.execute("""
        SELECT r.id, r.nr, r.datum, r.kunde, r.objekt,
               (SELECT COALESCE(SUM(minutes),0) FROM entries e WHERE e.report_id = r.id) AS total_minutes
        FROM reports r WHERE r.author_id = ? ORDER BY r.datum DESC, r.nr DESC LIMIT ?
    """, (w["id"], limit)).fetchall()
    return [dict(r) for r in rows]


@app.get("/api/hours/me")
def my_hours(month: str = Query(..., pattern=r"^\d{4}-\d{2}$"), w=Depends(current_worker)):
    row = conn.execute("""
        SELECT COALESCE(SUM(e.minutes),0) AS minutes, COUNT(DISTINCT r.datum) AS tage
        FROM entries e JOIN reports r ON r.id = e.report_id
        WHERE e.worker_id = ? AND substr(r.datum,1,7) = ?
    """, (w["id"], month)).fetchone()
    return {"month": month, "minutes": row["minutes"], "tage": row["tage"]}


# ---------------------------------------------------------------- Baustellen

@app.get("/api/baustellen")
def baustellen(_=Depends(current_worker)):
    rows = conn.execute("""
        SELECT b.id, b.kunde, b.adresse, b.objekt, b.offerte_am,
               (SELECT MAX(datum) FROM reports r WHERE r.baustelle_id = b.id) AS zuletzt,
               (SELECT COUNT(*) FROM positionen p WHERE p.baustelle_id = b.id) AS positionen,
               (SELECT COUNT(*) FROM positionen p WHERE p.baustelle_id = b.id
                                                    AND p.erledigt_am IS NOT NULL) AS erledigt
        FROM baustellen b WHERE b.aktiv = 1
        ORDER BY COALESCE(zuletzt, b.created_at) DESC
    """).fetchall()
    return [dict(r) for r in rows]


@app.post("/api/baustellen")
def baustelle_anlegen(b: BaustelleIn, w=Depends(current_worker)):
    kunde, adresse, objekt = b.kunde.strip(), b.adresse.strip(), b.objekt.strip()
    with write_lock:
        # gleiche Baustelle schon da? (Gross/Klein und Leerzeichen egal)
        for r in conn.execute("SELECT * FROM baustellen WHERE aktiv = 1"):
            if mat.norm(r["kunde"]) == mat.norm(kunde) and mat.norm(r["objekt"]) == mat.norm(objekt):
                return {"id": r["id"], "kunde": r["kunde"], "adresse": r["adresse"],
                        "objekt": r["objekt"], "neu": False}
        with conn:
            cur = conn.execute(
                "INSERT INTO baustellen (kunde, adresse, objekt, created_at, created_by) VALUES (?,?,?,?,?)",
                (kunde, adresse, objekt, datetime.now().isoformat(timespec="seconds"), w["id"]))
        return {"id": cur.lastrowid, "kunde": kunde, "adresse": adresse, "objekt": objekt, "neu": True}


@app.get("/api/baustellen/{baustelle_id}/material")
def baustelle_material(baustelle_id: int, datum: date, ohne_rapport: str = "",
                       _=Depends(current_worker)):
    """Was andere auf dieser Baustelle an diesem Tag schon an Material erfasst haben."""
    rows = [r for r in mat.alle_rapporte(conn, baustelle_id, datum.isoformat()) if r["id"] != ohne_rapport]
    tage = mat.zusammenfassen(rows)
    out = []
    for artikel in (tage.get((("id", baustelle_id), datum.isoformat())) or {}).values():
        out.append({
            "artikel": artikel["artikel"],
            "einheit": artikel["einheit"],
            "menge": artikel["menge"],
            "von": artikel["erfasst_von"] + [n for n in artikel["mitbenutzt_von"]
                                             if n not in artikel["erfasst_von"]],
        })
    return sorted(out, key=lambda a: mat.norm(a["artikel"]))


# ---------------------------------------------------------------- Offerte + Positionen

def _baustelle(baustelle_id: int):
    b = conn.execute("SELECT * FROM baustellen WHERE id = ?", (baustelle_id,)).fetchone()
    if not b:
        raise HTTPException(404, "Baustelle nicht gefunden")
    return b


@app.get("/api/baustellen/{baustelle_id}/positionen")
def positionen(baustelle_id: int, _=Depends(current_worker)):
    b = _baustelle(baustelle_id)
    rows = conn.execute("""
        SELECT p.id, p.nr, p.text, p.menge, p.einheit, p.erledigt_am, w.name AS erledigt_von
        FROM positionen p LEFT JOIN workers w ON w.id = p.erledigt_von
        WHERE p.baustelle_id = ? ORDER BY p.sort, p.id
    """, (baustelle_id,)).fetchall()
    return {"hat_pdf": offerte.pdf_pfad(baustelle_id).exists(), "offerte_am": b["offerte_am"],
            "positionen": [dict(r) for r in rows]}


@app.post("/api/baustellen/{baustelle_id}/offerte")
async def offerte_hochladen(baustelle_id: int, request: Request, _=Depends(admin)):
    """PDF speichern und Positionen als Vorschlag zurückgeben (noch nicht gespeichert)."""
    _baustelle(baustelle_id)
    daten = await request.body()
    if len(daten) > 25 * 1024 * 1024:
        raise HTTPException(413, "PDF ist zu gross (max. 25 MB)")
    if not daten.startswith(b"%PDF"):
        raise HTTPException(422, "Das ist kein PDF")
    offerte.OFFERTEN_DIR.mkdir(parents=True, exist_ok=True)
    ziel = offerte.pdf_pfad(baustelle_id)
    tmp = ziel.with_suffix(".tmp")
    tmp.write_bytes(daten)
    tmp.replace(ziel)
    with write_lock, conn:
        conn.execute("UPDATE baustellen SET offerte_am = ? WHERE id = ?",
                     (datetime.now().isoformat(timespec="seconds"), baustelle_id))
    try:
        vorschlag = offerte.positionen_lesen(ziel)
    except Exception as ex:
        print(f"[malerrapport] Offerte lesen fehlgeschlagen: {ex!r}")
        vorschlag = []
    return {"vorschlag": vorschlag}


@app.put("/api/baustellen/{baustelle_id}/positionen")
def positionen_speichern(baustelle_id: int, liste: List[PositionIn], _=Depends(admin)):
    """Positionen ersetzen. Schon erledigte bleiben erledigt (gleiche Nr. + Text)."""
    _baustelle(baustelle_id)
    with write_lock:
        alt = {(mat.norm(r["nr"]), mat.norm(r["text"])): r
               for r in conn.execute("SELECT * FROM positionen WHERE baustelle_id = ?", (baustelle_id,))}
        with conn:
            conn.execute("DELETE FROM positionen WHERE baustelle_id = ?", (baustelle_id,))
            for i, p in enumerate(liste):
                a = alt.get((mat.norm(p.nr), mat.norm(p.text)))
                conn.execute(
                    "INSERT INTO positionen (baustelle_id, sort, nr, text, menge, einheit,"
                    " erledigt_am, erledigt_von, erledigt_rapport) VALUES (?,?,?,?,?,?,?,?,?)",
                    (baustelle_id, i, p.nr.strip(), p.text.strip(), p.menge, p.einheit.strip(),
                     a["erledigt_am"] if a else None, a["erledigt_von"] if a else None,
                     a["erledigt_rapport"] if a else None))
        export.build_excel(conn)
    return positionen(baustelle_id)


@app.get("/api/baustellen/{baustelle_id}/offerte-link")
def offerte_link(baustelle_id: int, _=Depends(current_worker)):
    if not offerte.pdf_pfad(baustelle_id).exists():
        raise HTTPException(404, "Keine Offerte hochgeladen")
    return {"pfad": f"/api/offerte/{baustelle_id}.pdf?t={offerte.link_token(baustelle_id)}"}


@app.get("/api/offerte/{baustelle_id}.pdf", include_in_schema=False)
def offerte_pdf(baustelle_id: int, t: str = ""):
    if not offerte.link_ok(baustelle_id, t) or not offerte.pdf_pfad(baustelle_id).exists():
        raise HTTPException(404, "Link abgelaufen")
    b = _baustelle(baustelle_id)
    return FileResponse(offerte.pdf_pfad(baustelle_id), media_type="application/pdf",
                        filename=f"Offerte {b['kunde']}.pdf", content_disposition_type="inline")


# ---------------------------------------------------------------- PC-Sync (Admin)

@app.get("/api/admin/files")
def list_files(_=Depends(admin)):
    out = []
    for p in sorted(db.OUT_DIR.rglob("*")):
        if p.is_file() and not p.name.startswith(".tmp_"):
            out.append({"path": p.relative_to(db.OUT_DIR).as_posix(),
                        "size": p.stat().st_size,
                        "sha256": _sha256(p)})
    return out


_hash_cache = {}


def _sha256(p: Path) -> str:
    st = p.stat()
    key = (str(p), st.st_mtime_ns, st.st_size)
    if key not in _hash_cache:
        _hash_cache[key] = hashlib.sha256(p.read_bytes()).hexdigest()
    return _hash_cache[key]


@app.get("/api/admin/file")
def get_file(path: str, _=Depends(admin)):
    target = (db.OUT_DIR / path).resolve()
    if not target.is_relative_to(db.OUT_DIR) or not target.is_file():
        raise HTTPException(404, "Datei nicht gefunden")
    return FileResponse(target)


# ---------------------------------------------------------------- Web-App (iPhone)

WEB_DIR = Path(__file__).parent / "web"
if (WEB_DIR / "index.html").exists():
    app.mount("/app", StaticFiles(directory=WEB_DIR, html=True), name="web")

    @app.get("/", include_in_schema=False)
    def _start():
        return RedirectResponse("app/")
