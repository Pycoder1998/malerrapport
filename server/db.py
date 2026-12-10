"""SQLite-Datenbank für Malerrapport."""
import hashlib
import os
import secrets
import sqlite3
from pathlib import Path

DATA_DIR = Path(os.environ.get("MR_DATA_DIR", Path(__file__).parent / "data")).resolve()
DB_PATH = DATA_DIR / "malerrapport.db"
OUT_DIR = DATA_DIR / "export"  # alles hier drin wird auf den PC synchronisiert

SCHEMA = """
CREATE TABLE IF NOT EXISTS workers (
    id         INTEGER PRIMARY KEY AUTOINCREMENT,
    name       TEXT NOT NULL UNIQUE,
    token_hash TEXT NOT NULL UNIQUE,
    is_admin   INTEGER NOT NULL DEFAULT 0,
    active     INTEGER NOT NULL DEFAULT 1,
    listed     INTEGER NOT NULL DEFAULT 1   -- 0 = nur PC-Sync, erscheint nicht als Mitarbeiter
);
CREATE TABLE IF NOT EXISTS reports (
    id           TEXT PRIMARY KEY,          -- UUID vom Handy (Idempotenz)
    nr           TEXT NOT NULL UNIQUE,      -- z.B. 2026-0007
    author_id    INTEGER NOT NULL REFERENCES workers(id),
    datum        TEXT NOT NULL,             -- YYYY-MM-DD
    kunde        TEXT NOT NULL,
    adresse      TEXT NOT NULL DEFAULT '',
    objekt       TEXT NOT NULL DEFAULT '',
    arbeiten     TEXT NOT NULL DEFAULT '',
    bemerkungen  TEXT NOT NULL DEFAULT '',
    material     TEXT NOT NULL DEFAULT '[]',-- JSON-Liste
    created_at   TEXT NOT NULL,
    pdf_path     TEXT NOT NULL DEFAULT ''
);
CREATE TABLE IF NOT EXISTS entries (
    id         INTEGER PRIMARY KEY AUTOINCREMENT,
    report_id  TEXT NOT NULL REFERENCES reports(id) ON DELETE CASCADE,
    worker_id  INTEGER NOT NULL REFERENCES workers(id),
    start      TEXT NOT NULL,   -- HH:MM
    ende       TEXT NOT NULL,   -- HH:MM
    pause_min  INTEGER NOT NULL DEFAULT 0,
    minutes    INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS baustellen (
    id         INTEGER PRIMARY KEY AUTOINCREMENT,
    kunde      TEXT NOT NULL,
    adresse    TEXT NOT NULL DEFAULT '',
    objekt     TEXT NOT NULL DEFAULT '',
    aktiv      INTEGER NOT NULL DEFAULT 1,
    created_at TEXT NOT NULL,
    created_by INTEGER REFERENCES workers(id)
);
CREATE TABLE IF NOT EXISTS positionen (
    id               INTEGER PRIMARY KEY AUTOINCREMENT,
    baustelle_id     INTEGER NOT NULL REFERENCES baustellen(id),
    sort             INTEGER NOT NULL DEFAULT 0,
    nr               TEXT NOT NULL DEFAULT '',
    text             TEXT NOT NULL,
    menge            REAL,
    einheit          TEXT NOT NULL DEFAULT '',
    erledigt_am      TEXT,            -- Datum des Rapports
    erledigt_von     INTEGER REFERENCES workers(id),
    erledigt_rapport TEXT
);
CREATE INDEX IF NOT EXISTS idx_reports_datum ON reports(datum);
CREATE INDEX IF NOT EXISTS idx_entries_worker ON entries(worker_id);
"""


def connect() -> sqlite3.Connection:
    DATA_DIR.mkdir(parents=True, exist_ok=True)
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    conn = sqlite3.connect(DB_PATH, check_same_thread=False)
    conn.row_factory = sqlite3.Row
    conn.execute("PRAGMA foreign_keys = ON")
    conn.execute("PRAGMA journal_mode = WAL")
    conn.executescript(SCHEMA)
    _migrate(conn)
    return conn


def _migrate(conn: sqlite3.Connection) -> None:
    """Ältere Datenbanken nachrüsten (Spalten kommen nur dazu, nie weg)."""
    cols = {r["name"] for r in conn.execute("PRAGMA table_info(reports)")}
    if "baustelle_id" not in cols:
        conn.execute("ALTER TABLE reports ADD COLUMN baustelle_id INTEGER REFERENCES baustellen(id)")
    if "regie" not in cols:
        conn.execute("ALTER TABLE reports ADD COLUMN regie TEXT NOT NULL DEFAULT '[]'")
    bcols = {r["name"] for r in conn.execute("PRAGMA table_info(baustellen)")}
    if "offerte_am" not in bcols:
        conn.execute("ALTER TABLE baustellen ADD COLUMN offerte_am TEXT")
    conn.execute("CREATE INDEX IF NOT EXISTS idx_reports_baustelle ON reports(baustelle_id, datum)")
    conn.execute("CREATE INDEX IF NOT EXISTS idx_positionen_baustelle ON positionen(baustelle_id, sort)")
    conn.commit()


def hash_token(token: str) -> str:
    return hashlib.sha256(token.encode()).hexdigest()


def new_token() -> str:
    # gut abtippbar: 4x4 Zeichen ohne verwechselbare Buchstaben
    alphabet = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"
    raw = "".join(secrets.choice(alphabet) for _ in range(16))
    return "-".join(raw[i:i + 4] for i in range(0, 16, 4))


def normalize_token(token: str) -> str:
    """Bindestriche/Leerzeichen egal, Gross/Klein egal."""
    return token.strip().upper().replace(" ", "").replace("-", "")


def token_lookup_hash(token: str) -> str:
    return hash_token(normalize_token(token))
