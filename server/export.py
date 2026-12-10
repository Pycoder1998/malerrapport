"""PDF pro Rapport + Excel-Stundenübersicht."""
import calendar
import json
import os
import re
import tempfile
from datetime import date, datetime
from pathlib import Path

from openpyxl import Workbook
from openpyxl.styles import Alignment, Border, Font, PatternFill, Side
from openpyxl.utils import get_column_letter
from reportlab.lib import colors
from reportlab.lib.pagesizes import A4
from reportlab.lib.styles import ParagraphStyle, getSampleStyleSheet
from reportlab.lib.units import mm
from reportlab.platypus import Paragraph, SimpleDocTemplate, Spacer, Table, TableStyle

from db import OUT_DIR
import material as mat

FIRMA = os.environ.get("MR_FIRMA", "Malergeschäft")
MONATE = ["Januar", "Februar", "März", "April", "Mai", "Juni", "Juli",
          "August", "September", "Oktober", "November", "Dezember"]
WOCHENTAGE = ["Mo", "Di", "Mi", "Do", "Fr", "Sa", "So"]


def fmt_h(minutes: int) -> str:
    return f"{minutes / 60:.2f}"


def fmt_datum(iso: str) -> str:
    d = date.fromisoformat(iso)
    return f"{WOCHENTAGE[d.weekday()]}, {d.day:02d}.{d.month:02d}.{d.year}"


def safe_name(text: str, maxlen: int = 40) -> str:
    text = re.sub(r"[^\w\- ]+", "", text, flags=re.UNICODE).strip()
    text = re.sub(r"\s+", "_", text)
    return text[:maxlen] or "Rapport"


def _atomic_target(path: Path) -> Path:
    path.parent.mkdir(parents=True, exist_ok=True)
    fd, tmp = tempfile.mkstemp(dir=path.parent, prefix=".tmp_", suffix=path.suffix)
    os.close(fd)
    return Path(tmp)


# ---------------------------------------------------------------- PDF

def build_pdf(conn, report_id: str) -> str:
    r = conn.execute(
        "SELECT r.*, w.name AS author FROM reports r JOIN workers w ON w.id = r.author_id WHERE r.id = ?",
        (report_id,)).fetchone()
    entries = conn.execute(
        "SELECT e.*, w.name FROM entries e JOIN workers w ON w.id = e.worker_id "
        "WHERE e.report_id = ? ORDER BY e.id", (report_id,)).fetchall()
    material = json.loads(r["material"] or "[]")

    d = date.fromisoformat(r["datum"])
    rel = Path("Rapporte") / f"{d.year}" / f"{d.month:02d}" / \
        f"{r['datum']}_{r['nr']}_{safe_name(r['kunde'])}.pdf"
    target = OUT_DIR / rel

    ss = getSampleStyleSheet()
    h1 = ParagraphStyle("h1", parent=ss["Heading1"], fontSize=16, spaceAfter=2 * mm)
    h2 = ParagraphStyle("h2", parent=ss["Heading2"], fontSize=11.5, spaceBefore=5 * mm, spaceAfter=2 * mm)
    body = ParagraphStyle("body", parent=ss["BodyText"], fontSize=10, leading=13)
    small = ParagraphStyle("small", parent=body, fontSize=8.5, textColor=colors.grey)

    def p(text):
        return Paragraph((text or "–").replace("&", "&amp;").replace("<", "&lt;").replace("\n", "<br/>"), body)

    grid = TableStyle([
        ("FONTSIZE", (0, 0), (-1, -1), 9.5),
        ("GRID", (0, 0), (-1, -1), 0.4, colors.HexColor("#b0b0b0")),
        ("BACKGROUND", (0, 0), (-1, 0), colors.HexColor("#e8e8e8")),
        ("FONTNAME", (0, 0), (-1, 0), "Helvetica-Bold"),
        ("VALIGN", (0, 0), (-1, -1), "TOP"),
    ])

    story = [
        Paragraph(FIRMA.replace("&", "&amp;"), small),
        Paragraph(f"Arbeitsrapport Nr. {r['nr']}", h1),
    ]
    info = Table([
        ["Datum", fmt_datum(r["datum"])],
        ["Kunde", p(r["kunde"])],
        ["Adresse", p(r["adresse"])],
        ["Objekt / Baustelle", p(r["objekt"])],
    ], colWidths=[40 * mm, 130 * mm])
    info.setStyle(TableStyle([
        ("FONTSIZE", (0, 0), (-1, -1), 10),
        ("FONTNAME", (0, 0), (0, -1), "Helvetica-Bold"),
        ("VALIGN", (0, 0), (-1, -1), "TOP"),
        ("LINEBELOW", (0, 0), (-1, -1), 0.3, colors.HexColor("#d0d0d0")),
    ]))
    story += [info, Paragraph("Ausgeführte Arbeiten", h2), p(r["arbeiten"])]

    # Offert-Positionen, die mit diesem Rapport erledigt wurden
    erledigt = conn.execute(
        "SELECT nr, text, menge, einheit FROM positionen WHERE erledigt_rapport = ? ORDER BY sort, id",
        (report_id,)).fetchall()
    if erledigt:
        erows = [["Pos.", "Arbeit laut Offerte", "Menge"]]
        for e in erledigt:
            menge = f"{mat.fmt_menge(e['menge'])} {e['einheit']}".strip() if e["menge"] is not None else e["einheit"]
            erows.append([e["nr"], p(e["text"]), menge])
        et = Table(erows, colWidths=[18 * mm, 122 * mm, 30 * mm])
        et.setStyle(TableStyle(grid.getCommands() + [("ALIGN", (2, 0), (2, -1), "RIGHT")]))
        story += [Paragraph("Erledigt laut Offerte", h2), et]

    # Stunden
    rows = [["Mitarbeiter", "Beginn", "Ende", "Pause", "Stunden"]]
    total = 0
    for e in entries:
        rows.append([e["name"], e["start"], e["ende"], f"{e['pause_min']} min", fmt_h(e["minutes"])])
        total += e["minutes"]
    rows.append(["Total", "", "", "", fmt_h(total)])
    t = Table(rows, colWidths=[62 * mm, 25 * mm, 25 * mm, 28 * mm, 30 * mm])
    st = TableStyle(grid.getCommands() + [
        ("ALIGN", (1, 0), (-1, -1), "RIGHT"),
        ("FONTNAME", (0, -1), (-1, -1), "Helvetica-Bold"),
        ("BACKGROUND", (0, -1), (-1, -1), colors.HexColor("#f4f4f4")),
    ])
    t.setStyle(st)
    story += [Paragraph("Arbeitszeit", h2), t]

    # Regiearbeiten (nicht in der Offerte, nach Aufwand)
    regie = json.loads(r["regie"] or "[]") if "regie" in r.keys() else []
    if regie:
        rrows = [["Regiearbeit", "Mitarbeiter", "Stunden"]]
        rtotal = 0
        for rg in regie:
            rrows.append([p(rg["beschreibung"]), rg.get("worker_name", ""), fmt_h(rg["minuten"])])
            rtotal += rg["minuten"]
        rrows.append(["Total Regie", "", fmt_h(rtotal)])
        rt = Table(rrows, colWidths=[100 * mm, 40 * mm, 30 * mm])
        rt.setStyle(TableStyle(grid.getCommands() + [
            ("ALIGN", (2, 0), (2, -1), "RIGHT"),
            ("FONTNAME", (0, -1), (-1, -1), "Helvetica-Bold"),
            ("BACKGROUND", (0, -1), (-1, -1), colors.HexColor("#f4f4f4")),
        ]))
        story += [Paragraph("Regiearbeiten", h2),
                  Paragraph("Nicht in der Offerte enthalten – Abrechnung nach Aufwand. "
                            "Die Regiestunden sind in der Arbeitszeit oben enthalten.", small), rt]

    # Material
    story.append(Paragraph("Material", h2))
    if material:
        # wer hat gemeinsam genutztes Material auf dieser Baustelle erfasst?
        andere = {}
        if r["baustelle_id"]:
            others = [x for x in mat.alle_rapporte(conn, r["baustelle_id"], r["datum"]) if x["id"] != r["id"]]
            for art in (mat.zusammenfassen(others).get((("id", r["baustelle_id"]), r["datum"])) or {}).values():
                andere[(mat.norm(art["artikel"]), mat.norm(art["einheit"]))] = art["erfasst_von"]
        mrows = [["Artikel", "Menge", "Einheit", "Hinweis"]]
        for m in material:
            menge = float(m.get("menge") or 0)
            if m.get("mitbenutzt"):
                von = andere.get(mat.artikel_key(m)) or []
                hinweis = "gemeinsam genutzt" + (f" (erfasst von {', '.join(von)})" if von else "")
                menge_txt = f"+{mat.fmt_menge(menge)}" if menge > 0 else "–"
            else:
                hinweis, menge_txt = "", mat.fmt_menge(menge)
            if m.get("regie"):
                hinweis = ("Regie · " + hinweis) if hinweis else "Regie"
            mrows.append([p(m.get("artikel", "")), menge_txt, m.get("einheit", ""),
                          Paragraph(hinweis, small)])
        mt = Table(mrows, colWidths=[72 * mm, 20 * mm, 20 * mm, 58 * mm])
        mt.setStyle(TableStyle(grid.getCommands() + [("ALIGN", (1, 0), (1, -1), "RIGHT")]))
        story.append(mt)
    else:
        story.append(p("Kein Material erfasst."))

    if r["bemerkungen"]:
        story += [Paragraph("Bemerkungen", h2), p(r["bemerkungen"])]

    story += [Spacer(1, 8 * mm),
              Paragraph(f"Bestätigt und übermittelt von {r['author']} am "
                        f"{datetime.fromisoformat(r['created_at']).strftime('%d.%m.%Y %H:%M')}", small)]

    tmp = _atomic_target(target)
    SimpleDocTemplate(str(tmp), pagesize=A4, leftMargin=20 * mm, rightMargin=20 * mm,
                      topMargin=18 * mm, bottomMargin=18 * mm,
                      title=f"Rapport {r['nr']}", author=FIRMA).build(story)
    os.replace(tmp, target)
    return str(rel)


# ---------------------------------------------------------------- Excel

THIN = Side(style="thin", color="B0B0B0")
BORDER = Border(left=THIN, right=THIN, top=THIN, bottom=THIN)
HEAD_FILL = PatternFill("solid", fgColor="E8E8E8")
WEEKEND_FILL = PatternFill("solid", fgColor="F3F3F3")
TOTAL_FILL = PatternFill("solid", fgColor="FFF2CC")
BOLD = Font(bold=True)


def build_excel(conn) -> str:
    rows = conn.execute("""
        SELECT r.datum, r.nr, r.kunde, r.objekt, w.name, e.start, e.ende, e.pause_min, e.minutes
        FROM entries e
        JOIN reports r ON r.id = e.report_id
        JOIN workers w ON w.id = e.worker_id
        ORDER BY r.datum, r.nr, w.name
    """).fetchall()

    wb = Workbook()
    wb.remove(wb.active)

    # Monatsblätter: neuester Monat zuerst
    months = sorted({r["datum"][:7] for r in rows}, reverse=True)
    for ym in months:
        y, m = map(int, ym.split("-"))
        ndays = calendar.monthrange(y, m)[1]
        ws = wb.create_sheet(f"{MONATE[m - 1][:3]} {y}")
        ws["A1"] = f"Stunden {MONATE[m - 1]} {y}"
        ws["A1"].font = Font(bold=True, size=14)

        per = {}  # name -> {tag: minuten}
        for r in rows:
            if r["datum"][:7] != ym:
                continue
            day = int(r["datum"][8:10])
            per.setdefault(r["name"], {}).setdefault(day, 0)
            per[r["name"]][day] += r["minutes"]
        names = sorted(per)

        hr = 3
        ws.cell(hr, 1, "Mitarbeiter")
        for day in range(1, ndays + 1):
            wd = date(y, m, day).weekday()
            c = ws.cell(hr, 1 + day, f"{WOCHENTAGE[wd]}\n{day}")
            c.fill = WEEKEND_FILL if wd >= 5 else HEAD_FILL
        ws.cell(hr, 1).fill = HEAD_FILL
        ws.cell(hr, ndays + 2, "Total h").fill = HEAD_FILL
        for col in range(1, ndays + 3):
            c = ws.cell(hr, col)
            c.font = BOLD
            c.border = BORDER
            c.alignment = Alignment(horizontal="center", vertical="center", wrap_text=True)
        ws.row_dimensions[hr].height = 30

        for i, name in enumerate(names):
            row = hr + 1 + i
            ws.cell(row, 1, name).border = BORDER
            for day in range(1, ndays + 1):
                c = ws.cell(row, 1 + day)
                if day in per[name]:
                    c.value = round(per[name][day] / 60, 2)
                c.number_format = "0.00"
                c.border = BORDER
                if date(y, m, day).weekday() >= 5:
                    c.fill = WEEKEND_FILL
            tc = ws.cell(row, ndays + 2,
                         f"=SUM({get_column_letter(2)}{row}:{get_column_letter(ndays + 1)}{row})")
            tc.number_format = "0.00"
            tc.font = BOLD
            tc.fill = TOTAL_FILL
            tc.border = BORDER

        # Summenzeile
        srow = hr + 1 + len(names)
        ws.cell(srow, 1, "Total").font = BOLD
        ws.cell(srow, 1).border = BORDER
        for col in range(2, ndays + 3):
            L = get_column_letter(col)
            c = ws.cell(srow, col, f"=SUM({L}{hr + 1}:{L}{srow - 1})" if names else 0)
            c.number_format = '0.00;-0.00;""'
            c.font = BOLD
            c.fill = TOTAL_FILL
            c.border = BORDER

        ws.column_dimensions["A"].width = 22
        for day in range(1, ndays + 1):
            ws.column_dimensions[get_column_letter(1 + day)].width = 6
        ws.column_dimensions[get_column_letter(ndays + 2)].width = 10
        ws.freeze_panes = ws.cell(hr + 1, 2)
        ws.page_setup.orientation = "landscape"
        ws.page_setup.fitToWidth = 1
        ws.sheet_properties.pageSetUpPr.fitToPage = True

    # Regie: Stunden + Material, die nicht in der Offerte sind
    wr = wb.create_sheet("Regie")
    wr.append(["Datum", "Rapport", "Kunde", "Objekt", "Art", "Beschreibung / Artikel",
               "Mitarbeiter", "Stunden", "Menge", "Einheit"])
    for c in wr[1]:
        c.font = BOLD
        c.fill = HEAD_FILL
        c.border = BORDER
    for r in conn.execute("SELECT nr, datum, kunde, objekt, regie, material FROM reports "
                          "ORDER BY datum DESC, nr DESC"):
        for rg in json.loads(r["regie"] or "[]"):
            wr.append([date.fromisoformat(r["datum"]), r["nr"], r["kunde"], r["objekt"], "Arbeit",
                       rg["beschreibung"], rg.get("worker_name", ""), round(rg["minuten"] / 60, 2), None, None])
        for m in json.loads(r["material"] or "[]"):
            if m.get("regie"):
                wr.append([date.fromisoformat(r["datum"]), r["nr"], r["kunde"], r["objekt"], "Material",
                           m.get("artikel", ""), "", None, m.get("menge"), m.get("einheit", "")])
    for row in wr.iter_rows(min_row=2):
        row[0].number_format = "DD.MM.YYYY"
        row[7].number_format = "0.00"
    for col, w in zip("ABCDEFGHIJ", [12, 11, 24, 24, 9, 40, 16, 9, 8, 8]):
        wr.column_dimensions[col].width = w
    wr.freeze_panes = "A2"
    if wr.max_row > 1:
        wr.auto_filter.ref = f"A1:J{wr.max_row}"

    # Offert-Positionen: was ist erledigt, was ist noch offen
    wp = wb.create_sheet("Offert-Positionen")
    wp.append(["Kunde", "Objekt", "Pos.", "Arbeit", "Menge", "Einheit", "Erledigt am", "Erledigt von"])
    for c in wp[1]:
        c.font = BOLD
        c.fill = HEAD_FILL
        c.border = BORDER
    gruen = PatternFill("solid", fgColor="E2F0D9")
    for r in conn.execute("""
        SELECT b.kunde, b.objekt, p.nr, p.text, p.menge, p.einheit, p.erledigt_am, w.name
        FROM positionen p JOIN baustellen b ON b.id = p.baustelle_id
        LEFT JOIN workers w ON w.id = p.erledigt_von
        WHERE b.aktiv = 1 ORDER BY b.kunde, p.sort, p.id"""):
        wp.append([r["kunde"], r["objekt"], r["nr"], r["text"], r["menge"], r["einheit"],
                   date.fromisoformat(r["erledigt_am"]) if r["erledigt_am"] else "offen", r["name"] or ""])
        row = wp[wp.max_row]
        row[6].number_format = "DD.MM.YYYY"
        if r["erledigt_am"]:
            for c in row:
                c.fill = gruen
    for col, w in zip("ABCDEFGH", [24, 24, 8, 50, 8, 8, 12, 16]):
        wp.column_dimensions[col].width = w
    wp.freeze_panes = "A2"
    if wp.max_row > 1:
        wp.auto_filter.ref = f"A1:H{wp.max_row}"

    # Material pro Baustelle und Tag – jeder Artikel nur einmal gezählt
    wm = wb.create_sheet("Material pro Baustelle")
    wm.append(["Datum", "Kunde", "Objekt", "Artikel", "Menge", "Einheit", "Erfasst von",
               "Mitbenutzt von", "Hinweis"])
    for c in wm[1]:
        c.font = BOLD
        c.fill = HEAD_FILL
        c.border = BORDER
    alle = mat.alle_rapporte(conn)
    namen = {}
    for r in alle:
        namen.setdefault((mat.baustelle_key(r), r["datum"]), (r["kunde"], r["objekt"]))
    gelb = PatternFill("solid", fgColor="FFF2CC")
    tage = mat.zusammenfassen(alle)
    for (bkey, datum) in sorted(tage, key=lambda k: (k[1], namen[k][0].lower()), reverse=True):
        kunde, objekt = namen[(bkey, datum)]
        for a in sorted(tage[(bkey, datum)].values(), key=lambda a: mat.norm(a["artikel"])):
            doppelt = a["eigene_eintraege"] > 1
            wm.append([date.fromisoformat(datum), kunde, objekt, a["artikel"], round(a["menge"], 2),
                       a["einheit"], ", ".join(a["erfasst_von"]), ", ".join(a["mitbenutzt_von"]),
                       "möglicherweise doppelt erfasst – bitte prüfen" if doppelt else ""])
            row = wm[wm.max_row]
            row[0].number_format = "DD.MM.YYYY"
            row[4].number_format = "0.##"
            if doppelt:
                for c in row:
                    c.fill = gelb
    for col, w in zip("ABCDEFGHI", [12, 24, 24, 28, 9, 9, 18, 18, 40]):
        wm.column_dimensions[col].width = w
    wm.freeze_panes = "A2"
    if wm.max_row > 1:
        wm.auto_filter.ref = f"A1:I{wm.max_row}"

    # Alle Einträge
    ws = wb.create_sheet("Alle Einträge")
    head = ["Datum", "Rapport", "Kunde", "Objekt", "Mitarbeiter", "Beginn", "Ende", "Pause (min)", "Stunden"]
    ws.append(head)
    for c in ws[1]:
        c.font = BOLD
        c.fill = HEAD_FILL
        c.border = BORDER
    for r in rows:
        ws.append([date.fromisoformat(r["datum"]), r["nr"], r["kunde"], r["objekt"], r["name"],
                   r["start"], r["ende"], r["pause_min"], round(r["minutes"] / 60, 2)])
    for row in ws.iter_rows(min_row=2):
        row[0].number_format = "DD.MM.YYYY"
        row[8].number_format = "0.00"
    for col, w in zip("ABCDEFGHI", [12, 11, 26, 26, 20, 8, 8, 11, 9]):
        ws.column_dimensions[col].width = w
    ws.freeze_panes = "A2"
    if rows:
        ws.auto_filter.ref = f"A1:I{len(rows) + 1}"

    if not months:
        wb.move_sheet(ws, 0)

    target = OUT_DIR / "Stundenuebersicht.xlsx"
    tmp = _atomic_target(target)
    wb.save(tmp)
    os.replace(tmp, target)
    return "Stundenuebersicht.xlsx"
