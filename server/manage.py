#!/usr/bin/env python3
"""Verwaltung: Mitarbeiter anlegen, Codes erneuern, Export neu bauen.

  python manage.py add "Hans Muster"            -> Mitarbeiter + Zugangscode
  python manage.py add "Papi" --admin           -> Admin: PC-Sync + kann selber Rapporte schreiben
  python manage.py add "Büro-PC" --sync-only     -> nur PC-Sync, erscheint nicht als Mitarbeiter
  python manage.py list
  python manage.py new-code "Hans Muster"       -> neuer Code (alter wird ungültig)
  python manage.py deactivate "Hans Muster"     -> kann sich nicht mehr anmelden, Stunden bleiben
  python manage.py activate "Hans Muster"
  python manage.py rebuild                      -> alle PDFs + Excel neu erzeugen
  python manage.py baustellen                   -> aktive Baustellen auflisten
  python manage.py baustelle-aus 7              -> Baustelle 7 abschliessen (verschwindet aus der App)
"""
import argparse
import sys

import db
import export


def main():
    ap = argparse.ArgumentParser(description="Malerrapport-Verwaltung")
    sub = ap.add_subparsers(dest="cmd", required=True)
    a = sub.add_parser("add"); a.add_argument("name"); a.add_argument("--admin", action="store_true")
    a.add_argument("--sync-only", action="store_true", help="nur für PC-Sync, kein Mitarbeiter")
    sub.add_parser("list")
    for c in ("new-code", "deactivate", "activate"):
        sub.add_parser(c).add_argument("name")
    sub.add_parser("rebuild")
    sub.add_parser("baustellen")
    sub.add_parser("baustelle-aus").add_argument("id", type=int)
    args = ap.parse_args()
    conn = db.connect()

    if args.cmd == "add":
        token = db.new_token()
        try:
            with conn:
                conn.execute("INSERT INTO workers (name, token_hash, is_admin, listed) VALUES (?,?,?,?)",
                             (args.name.strip(), db.token_lookup_hash(token),
                              int(args.admin or args.sync_only), int(not args.sync_only)))
        except Exception as e:
            sys.exit(f"Fehler: {e}")
        role = " (nur PC-Sync)" if args.sync_only else (" (Admin)" if args.admin else "")
        print(f"{args.name} angelegt{role}.\nZugangscode: {token}")

    elif args.cmd == "list":
        for r in conn.execute("SELECT * FROM workers ORDER BY name"):
            flags = ("Admin " if r["is_admin"] else "") + ("" if r["listed"] else "Sync ") + ("" if r["active"] else "INAKTIV")
            print(f"{r['id']:>3}  {r['name']:<25} {flags}")

    elif args.cmd == "new-code":
        token = db.new_token()
        with conn:
            n = conn.execute("UPDATE workers SET token_hash = ? WHERE name = ?",
                             (db.token_lookup_hash(token), args.name)).rowcount
        if not n:
            sys.exit("Mitarbeiter nicht gefunden")
        print(f"Neuer Zugangscode für {args.name}: {token}")

    elif args.cmd in ("deactivate", "activate"):
        with conn:
            n = conn.execute("UPDATE workers SET active = ? WHERE name = ?",
                             (int(args.cmd == "activate"), args.name)).rowcount
        print("ok" if n else "Mitarbeiter nicht gefunden")

    elif args.cmd == "baustellen":
        for r in conn.execute("SELECT * FROM baustellen WHERE aktiv = 1 ORDER BY id"):
            print(f"{r['id']:>4}  {r['kunde']:<28} {r['objekt']:<28} {r['adresse']}")

    elif args.cmd == "baustelle-aus":
        with conn:
            n = conn.execute("UPDATE baustellen SET aktiv = 0 WHERE id = ?", (args.id,)).rowcount
        print("abgeschlossen" if n else "Baustelle nicht gefunden")

    elif args.cmd == "rebuild":
        ids = [r["id"] for r in conn.execute("SELECT id FROM reports")]
        for rid in ids:
            pdf = export.build_pdf(conn, rid)
            with conn:
                conn.execute("UPDATE reports SET pdf_path = ? WHERE id = ?", (pdf, rid))
        export.build_excel(conn)
        print(f"{len(ids)} PDFs + Stundenuebersicht.xlsx neu erzeugt in {db.OUT_DIR}")


if __name__ == "__main__":
    main()
