#!/usr/bin/env python3
"""
SBB Aufzugzustand → aufzugsstatus-Datenbank.

Zieht alle 5 Minuten den öffentlichen SBB-Datensatz `aufzugzustand`
(Zustand aller Lifte in SBB-Bahnhöfen, aktuell nur Zürich, wächst
schrittweise auf weitere Bahnhöfe) und upsertet die Aufzüge in die
SQLite-Datenbank des aufzugsstatus-Services.

Datenquelle: https://data.sbb.ch/explore/dataset/aufzugzustand/
  Endpoint  : https://data.sbb.ch/api/explore/v2.1/catalog/datasets/aufzugzustand/exports/json
  Auth      : keiner (öffentlich, Opendatasoft-Plattform).
  Lizenz    : CC BY (opendata.swiss).
  Intervall : alle 5 Minuten (Serverseitig).

Koordinaten stehen im Aufzugzustand-Datensatz nicht drin. Wir laden sie
einmalig aus dem SBB-Dienststellen-Datensatz (Bahnhof-Master) und cachen
sie in sbb_stations.json.  Kein API-Key nötig.

Der User hat für den API-Manager (opentransportdata.swiss) einen Bearer-
Token erzeugt – der ist hier nicht nötig, da wir data.sbb.ch nutzen.
Wer über opentransportdata.swiss will, kann OTD_TOKEN via Env setzen;
der Code sendet ihn dann als Authorization-Header und schaltet auf den
CKAN-Endpoint um.  Standardweg ist der einfachere data.sbb.ch-Pfad.

Deployment (VPS):
    scp Backend/import_sbb.py root@92.205.191.144:/home/ambajorat/aufzugsstatus/
    systemctl edit --force --full sbb-import.service   (siehe unten)
    systemctl edit --force --full sbb-import.timer     (siehe unten)
    systemctl daemon-reload && systemctl enable --now sbb-import.timer
"""
from __future__ import annotations
import json, logging, os, sqlite3, sys, time, urllib.error, urllib.request
from pathlib import Path
from datetime import datetime, timezone

HIER = Path(__file__).resolve().parent
DB_PATH = Path(os.environ.get("AUFZUG_DB", HIER / "aufzugsstatus.db"))
STATIONS_CACHE = HIER / "sbb_stations.json"

# Öffentliche Opendatasoft-API der SBB.
SBB_AUFZUEGE = "https://data.sbb.ch/api/explore/v2.1/catalog/datasets/aufzugzustand/exports/json"
SBB_DIENSTSTELLEN = (
    "https://data.sbb.ch/api/explore/v2.1/catalog/datasets/"
    "dienststellen-gemas-opentransportdatach/exports/json"
    "?select=bpuic,bezeichnung_offiziell,geopos&where=aktiv=true"
)
# Alternativ (falls Opendatasoft-Pfad mal umzieht): CKAN via opentransportdata.swiss.
OTD_AUFZUEGE = "https://api.opentransportdata.swiss/aufzugzustand/v2/records?limit=10000"

UA = "BarrierefreiUnterwegs-SBB-Import/1.0 (b@jorat.de)"
LOG = logging.getLogger("sbb")

# ---------- HTTP-Basics ---------------------------------------------------

def _http_json(url: str, token: str | None = None, timeout: int = 60):
    req = urllib.request.Request(url, headers={
        "Accept": "application/json",
        "User-Agent": UA,
    })
    if token:
        req.add_header("Authorization", f"Bearer {token}")
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return json.loads(resp.read().decode("utf-8"))

# ---------- Station-Master (Koordinaten) ----------------------------------

def lade_stationen(force: bool = False) -> dict[str, dict]:
    """DIDOK-/BPUIC-Lookup mit Name + lat/lon. Cache 30 Tage frisch."""
    if STATIONS_CACHE.exists() and not force:
        alter_tage = (time.time() - STATIONS_CACHE.stat().st_mtime) / 86400
        if alter_tage < 30:
            return json.loads(STATIONS_CACHE.read_text(encoding="utf-8"))

    LOG.info("Lade SBB-Dienststellen …")
    daten = _http_json(SBB_DIENSTSTELLEN, timeout=180)
    lookup: dict[str, dict] = {}
    for row in daten:
        bpuic = str(row.get("bpuic") or "").strip()
        name = (row.get("bezeichnung_offiziell") or "").strip()
        geo = row.get("geopos") or {}
        lat = geo.get("lat") if isinstance(geo, dict) else None
        lon = geo.get("lon") if isinstance(geo, dict) else None
        if not bpuic or lat is None or lon is None:
            continue
        lookup[bpuic] = {"name": name, "lat": float(lat), "lon": float(lon)}
    STATIONS_CACHE.write_text(json.dumps(lookup, ensure_ascii=False), encoding="utf-8")
    LOG.info("SBB-Stationen im Cache: %d", len(lookup))
    return lookup

# ---------- Aufzugzustand → Aufzug-Rows -----------------------------------

def normalisiere_state(operational: str | None) -> str:
    """SBB liefert 'true'/'false' als String. Alles andere → UNKNOWN."""
    if operational is None:
        return "UNKNOWN"
    v = str(operational).strip().lower()
    if v in ("true", "1", "in operation", "operational", "yes", "ok"):
        return "ACTIVE"
    if v in ("false", "0", "out of operation", "not operational", "no"):
        return "INACTIVE"
    return "UNKNOWN"

def hole_aufzuege(token: str | None) -> list[dict]:
    """Aktuelle Aufzugzustand-Rows von der SBB (nur Typ T11 = Lift)."""
    url = OTD_AUFZUEGE if token else SBB_AUFZUEGE
    rows = _http_json(url, token=token, timeout=120)
    # Opendatasoft-Export liefert direkt eine Liste; CKAN packt sie in {"data": …}.
    if isinstance(rows, dict) and "data" in rows:
        rows = rows["data"]
    return [r for r in rows if str(r.get("type") or "").upper() == "T11"]

# ---------- SQLite-Upsert -------------------------------------------------

DDL = """
CREATE TABLE IF NOT EXISTS lifts (
  id TEXT PRIMARY KEY,
  source TEXT NOT NULL,
  source_id TEXT NOT NULL,
  type TEXT NOT NULL DEFAULT 'ELEVATOR',
  station_number INTEGER,
  station_name TEXT,
  description TEXT,
  lat REAL, lon REAL,
  operator TEXT,
  state TEXT NOT NULL DEFAULT 'UNKNOWN',
  state_explanation TEXT,
  state_since TEXT,
  last_seen TEXT NOT NULL,
  updated_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_lifts_station ON lifts(station_number);
CREATE INDEX IF NOT EXISTS idx_lifts_source ON lifts(source);
"""

UPSERT = """
INSERT INTO lifts (id, source, source_id, type, station_number, station_name,
                   description, lat, lon, operator, state, state_since,
                   last_seen, updated_at)
VALUES (?, 'sbb', ?, 'ELEVATOR', ?, ?, ?, ?, ?, 'SBB',
        ?, ?, ?, ?)
ON CONFLICT(id) DO UPDATE SET
  station_number = excluded.station_number,
  station_name   = excluded.station_name,
  description    = excluded.description,
  lat            = COALESCE(excluded.lat, lifts.lat),
  lon            = COALESCE(excluded.lon, lifts.lon),
  state          = excluded.state,
  state_since    = CASE WHEN lifts.state <> excluded.state
                        THEN excluded.state_since ELSE lifts.state_since END,
  last_seen      = excluded.last_seen,
  updated_at     = excluded.updated_at
"""

def upsert_alle(conn: sqlite3.Connection, rows: list[dict], stationen: dict[str, dict]) -> tuple[int, int]:
    conn.executescript(DDL)
    jetzt = datetime.now(timezone.utc).isoformat(timespec="seconds")
    ohne_geo = 0
    ok = 0
    for r in rows:
        aks = (r.get("aks_id") or "").strip()
        if not aks:
            continue
        bpuic = (r.get("bpuic") or "").strip()
        name  = (r.get("bezeichnung_offiziell") or "").strip()
        desc  = (r.get("description") or "").strip() or None
        state = normalisiere_state(r.get("operational"))
        stand = (r.get("ts") or "").strip() or jetzt
        geo   = stationen.get(bpuic) or {}
        lat   = geo.get("lat")
        lon   = geo.get("lon")
        if lat is None:
            ohne_geo += 1
        conn.execute(UPSERT, (
            f"sbb:{aks}",                  # id
            aks,                           # source_id
            int(bpuic) if bpuic.isdigit() else None,
            name or None,
            desc,
            lat, lon,
            state,
            stand,                         # state_since (grob)
            jetzt,                         # last_seen
            jetzt,                         # updated_at
        ))
        ok += 1
    conn.commit()
    return ok, ohne_geo

# ---------- Main ----------------------------------------------------------

def main() -> int:
    logging.basicConfig(level=logging.INFO,
                        format="%(asctime)s %(levelname)s %(name)s %(message)s")
    token = os.environ.get("OTD_TOKEN") or None
    try:
        stationen = lade_stationen()
    except (urllib.error.URLError, urllib.error.HTTPError, TimeoutError) as e:
        LOG.error("Konnte Dienststellen nicht laden: %s", e)
        stationen = {}
    try:
        rows = hole_aufzuege(token)
    except (urllib.error.URLError, urllib.error.HTTPError, TimeoutError) as e:
        LOG.error("Aufzugzustand-Abruf fehlgeschlagen: %s", e)
        return 1
    LOG.info("SBB-Aufzüge geladen: %d (Zurich + wachsend)", len(rows))
    with sqlite3.connect(DB_PATH) as conn:
        ok, ohne_geo = upsert_alle(conn, rows, stationen)
    LOG.info("Upsert fertig: %d Zeilen, davon %d ohne Koordinaten", ok, ohne_geo)
    return 0

if __name__ == "__main__":
    sys.exit(main())


# --- systemd-Beispiel (nicht Teil des Python-Codes) -----------------------
#
# /etc/systemd/system/sbb-import.service
# ---------------------------------------
# [Unit]
# Description=SBB Aufzugzustand → aufzugsstatus.db
# After=network-online.target
# Wants=network-online.target
#
# [Service]
# Type=oneshot
# User=ambajorat
# WorkingDirectory=/home/ambajorat/aufzugsstatus
# Environment=AUFZUG_DB=/home/ambajorat/aufzugsstatus/aufzugsstatus.db
# ExecStart=/usr/bin/python3 /home/ambajorat/aufzugsstatus/import_sbb.py
# Nice=10
#
# /etc/systemd/system/sbb-import.timer
# -------------------------------------
# [Unit]
# Description=SBB Aufzugzustand alle 5 Minuten
#
# [Timer]
# OnBootSec=2min
# OnUnitActiveSec=5min
# Unit=sbb-import.service
# Persistent=true
#
# [Install]
# WantedBy=timers.target
