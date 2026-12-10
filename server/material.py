"""Gemeinsames Material: alles, was auf einer Baustelle an einem Tag verbraucht wurde.

Jeder Rapport hat seine eigene Materialliste. Ein Eintrag mit ``mitbenutzt: true``
heisst "ich habe Material verwendet, das ein anderer schon erfasst hat" – seine
Menge ist nur die *zusätzliche* Menge (oft 0). Gezählt wird pro Baustelle + Tag:
Summe aller Mengen je Artikel.
"""
import json


def norm(text: str) -> str:
    return " ".join((text or "").lower().split())


def artikel_key(m: dict) -> tuple:
    return (norm(m.get("artikel", "")), norm(m.get("einheit", "")))


def baustelle_key(r) -> tuple:
    """Baustelle aus der Liste – sonst (ältere Rapporte) Kunde + Objekt als Text."""
    if r["baustelle_id"]:
        return ("id", r["baustelle_id"])
    return ("text", norm(r["kunde"]), norm(r["objekt"]))


def zusammenfassen(rows) -> dict:
    """rows: Rapporte mit baustelle_id, kunde, objekt, datum, material, author, nr.

    Ergebnis: {(baustelle_key, datum): {artikel_key: {...}}}
    """
    out = {}
    for r in rows:
        tag = out.setdefault((baustelle_key(r), r["datum"]), {})
        for m in json.loads(r["material"] or "[]"):
            k = artikel_key(m)
            if not k[0]:
                continue
            a = tag.setdefault(k, {
                "artikel": m.get("artikel", "").strip(),
                "einheit": m.get("einheit", "").strip(),
                "menge": 0.0,
                "erfasst_von": [],   # wer eine eigene Menge eingetragen hat
                "mitbenutzt_von": [],
                "eigene_eintraege": 0,
            })
            a["menge"] += float(m.get("menge") or 0)
            if m.get("mitbenutzt"):
                if r["author"] not in a["mitbenutzt_von"]:
                    a["mitbenutzt_von"].append(r["author"])
            else:
                a["eigene_eintraege"] += 1
                if r["author"] not in a["erfasst_von"]:
                    a["erfasst_von"].append(r["author"])
    return out


def alle_rapporte(conn, baustelle_id=None, datum=None):
    sql = ("SELECT r.id, r.nr, r.baustelle_id, r.kunde, r.adresse, r.objekt, r.datum, r.material, "
           "w.name AS author FROM reports r JOIN workers w ON w.id = r.author_id")
    cond, args = [], []
    if baustelle_id is not None:
        cond.append("r.baustelle_id = ?"); args.append(baustelle_id)
    if datum is not None:
        cond.append("r.datum = ?"); args.append(datum)
    if cond:
        sql += " WHERE " + " AND ".join(cond)
    return conn.execute(sql + " ORDER BY r.datum, r.nr", args).fetchall()


def fmt_menge(x: float) -> str:
    return str(int(x)) if float(x).is_integer() else f"{x:.2f}".rstrip("0").rstrip(".")
