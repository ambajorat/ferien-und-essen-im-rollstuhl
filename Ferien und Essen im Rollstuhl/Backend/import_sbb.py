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
import json, logging, math, os, sqlite3, sys, time, urllib.error, urllib.request
from collections import defaultdict
from pathlib import Path
from datetime import datetime, timezone

HIER = Path(__file__).resolve().parent
DB_PATH = Path(os.environ.get("AUFZUG_DB", HIER / "aufzugsstatus.db"))
STATIONS_CACHE = HIER / "sbb_stations.json"

# Öffentliche Opendatasoft-API der SBB (v2 ist der stabile, offen dokumentierte Pfad).
SBB_AUFZUEGE = "https://data.sbb.ch/api/v2/catalog/datasets/aufzugzustand/exports/json"
SBB_DIENSTSTELLEN = (
    "https://data.sbb.ch/api/v2/catalog/datasets/"
    "dienststellen-gemass-opentransportdataswiss/exports/json"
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
    # v2-Export kann {"data": …} sein oder eine reine Liste.
    if isinstance(daten, dict) and "data" in daten:
        daten = daten["data"]
    lookup: dict[str, dict] = {}
    for row in daten:
        # 'aktiv' ist optional; nur wenn explizit False → Skip.
        if row.get("aktiv") is False or str(row.get("aktiv") or "").lower() == "false":
            continue
        bpuic = str(row.get("bpuic") or row.get("didok") or "").strip()
        name = (row.get("bezeichnung_offiziell")
                or row.get("designationofficial")
                or row.get("name") or "").strip()
        lat, lon = _geo(row)
        if not bpuic or lat is None or lon is None:
            continue
        lookup[bpuic] = {"name": name, "lat": lat, "lon": lon}
    STATIONS_CACHE.write_text(json.dumps(lookup, ensure_ascii=False), encoding="utf-8")
    LOG.info("SBB-Stationen im Cache: %d", len(lookup))
    return lookup

def _geo(row: dict) -> tuple[float | None, float | None]:
    """SBB-Datensätze nennen die Koordinaten mal so, mal so – hier vereinheitlicht."""
    for key in ("geopos", "geo_point_2d", "wgs84", "geo_point_epsg4326"):
        v = row.get(key)
        if isinstance(v, dict):
            for lat_k in ("lat", "latitude"):
                for lon_k in ("lon", "lng", "longitude"):
                    if lat_k in v and lon_k in v:
                        try:
                            return float(v[lat_k]), float(v[lon_k])
                        except (TypeError, ValueError):
                            pass
        if isinstance(v, (list, tuple)) and len(v) == 2:
            try:
                return float(v[0]), float(v[1])
            except (TypeError, ValueError):
                pass
    # Getrennte Felder als letzter Ausweg.
    for lat_k, lon_k in (("y_wgs84", "x_wgs84"), ("latitude", "longitude"), ("lat", "lon")):
        if row.get(lat_k) is not None and row.get(lon_k) is not None:
            try:
                return float(row[lat_k]), float(row[lon_k])
            except (TypeError, ValueError):
                pass
    return None, None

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

# ---------- Merge mit vorhandenen OSM-Bahnhöfen ---------------------------
#
# OSM-Schweiz hat für den gleichen Bahnhof „Zürich Hauptbahnhof" – SBB nennt
# ihn „Zürich HB". Ohne Merge kriegt die App zwei getrennte Einträge zu sehen.
# Wir suchen daher für jede SBB-Station den nächstgelegenen bereits bekannten
# Bahnhof im Umkreis (Radius unten) und übernehmen dessen Namen als Kanon.
# Zusätzlich löschen wir die alten OSM-Lifts dieses Bahnhofs (SBB liefert
# den echten Bestand mit Live-Status – die geratenen OSM-Punkte werden
# überflüssig). Der Prozess ist idempotent: er läuft alle 5 Min und heilt
# auch das kurzzeitige Duplikatfenster nach dem wöchentlichen OSM-Refresh.

MERGE_RADIUS_KM = 0.3   # 300 m: eng genug für „am selben Bahnhof"

def haversine_km(a_lat: float, a_lon: float, b_lat: float, b_lon: float) -> float:
    r = 6371.0
    p1, p2 = math.radians(a_lat), math.radians(b_lat)
    dp = math.radians(b_lat - a_lat)
    dl = math.radians(b_lon - a_lon)
    h = math.sin(dp/2)**2 + math.cos(p1)*math.cos(p2)*math.sin(dl/2)**2
    return 2 * r * math.asin(math.sqrt(h))

def bekannte_bahnhoefe(conn: sqlite3.Connection) -> list[tuple[str, float, float]]:
    """Alle Bahnhöfe (name, lat, lon) aus lifts, gemittelt über die dortigen
    Lifts. SBB-Quellen ignorieren wir, damit unser Match nicht zirkulär wird."""
    rows = conn.execute("""
        SELECT station_name, AVG(lat), AVG(lon)
        FROM lifts
        WHERE station_name IS NOT NULL
          AND lat IS NOT NULL AND lon IS NOT NULL
          AND source <> 'sbb'
        GROUP BY station_name
    """).fetchall()
    return [(n, la, lo) for n, la, lo in rows if la is not None and lo is not None]

def kanon_name(bekannt: list[tuple[str, float, float]],
               sbb_name: str, lat: float, lon: float) -> tuple[str, str | None]:
    """Nächstgelegener bekannter Bahnhof im Merge-Radius, sonst SBB-Name.
    Rückgabe: (name_der_gilt, name_des_osm_treffers_für_lift_purge_oder_None)."""
    naechster: tuple[str, float] | None = None
    for name, la, lo in bekannt:
        d = haversine_km(lat, lon, la, lo)
        if d <= MERGE_RADIUS_KM and (naechster is None or d < naechster[1]):
            naechster = (name, d)
    if naechster is None:
        return sbb_name, None
    return naechster[0], naechster[0]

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

def upsert_alle(conn: sqlite3.Connection, rows: list[dict],
                stationen: dict[str, dict]) -> tuple[int, int, int]:
    """Fügt SBB-Lifts ein und räumt kollidierende OSM-Lifts weg.
    Rückgabe: (upserts_ok, ohne_geo, geloeschte_osm_lifts)."""
    conn.executescript(DDL)
    jetzt = datetime.now(timezone.utc).isoformat(timespec="seconds")

    # 1) Gruppen bilden: BPUIC → Rows. Bahnhöfe ohne BPUIC bleiben eigenständig.
    gruppen: dict[str, list[dict]] = defaultdict(list)
    for r in rows:
        aks = (r.get("aks_id") or "").strip()
        if not aks:
            continue
        bpuic = (r.get("bpuic") or "").strip()
        # Ohne BPUIC keine Merge-Chance; gehen als eigene Bucket in.
        schluessel = bpuic or f"noid:{aks}"
        gruppen[schluessel].append(r)

    bekannt = bekannte_bahnhoefe(conn)
    LOG.info("Bekannte Bahnhöfe (nicht-SBB) mit Geo: %d", len(bekannt))

    ok = 0
    ohne_geo = 0
    geloescht = 0
    schon_bereinigt: set[str] = set()

    # 2) Pro Gruppe: Kanon-Name ermitteln, ggf. OSM-Lifts wegräumen, upserten.
    for schluessel, gruppe in gruppen.items():
        beispiel = gruppe[0]
        bpuic = (beispiel.get("bpuic") or "").strip()
        sbb_name = (beispiel.get("bezeichnung_offiziell") or "").strip() or None
        geo = stationen.get(bpuic) or {}
        lat_g = geo.get("lat")
        lon_g = geo.get("lon")

        # Kanon-Namen finden (nur wenn wir Koordinaten haben).
        name_final = sbb_name
        osm_treffer: str | None = None
        if lat_g is not None and lon_g is not None and sbb_name:
            name_final, osm_treffer = kanon_name(bekannt, sbb_name, lat_g, lon_g)
        elif sbb_name is None:
            LOG.warning("SBB-Row ohne Bezeichnung übersprungen: %r", beispiel.get("aks_id"))
            continue

        # OSM-Lifts an diesem Kanon-Bahnhof einmal (pro Lauf) löschen.
        if osm_treffer and osm_treffer not in schon_bereinigt:
            n = conn.execute(
                "DELETE FROM lifts WHERE station_name = ? AND source <> 'sbb'",
                (osm_treffer,)
            ).rowcount or 0
            if n:
                LOG.info("OSM-Lifts am Bahnhof %r entfernt (durch SBB ersetzt): %d",
                         osm_treffer, n)
            geloescht += n
            schon_bereinigt.add(osm_treffer)

        # Alle Lifts der Gruppe unter dem Kanon-Namen upserten.
        for r in gruppe:
            aks   = (r.get("aks_id") or "").strip()
            desc  = (r.get("description") or "").strip() or None
            state = normalisiere_state(r.get("operational"))
            stand = (r.get("ts") or "").strip() or jetzt
            if lat_g is None:
                ohne_geo += 1
            conn.execute(UPSERT, (
                f"sbb:{aks}",
                aks,
                int(bpuic) if bpuic.isdigit() else None,
                name_final,
                desc,
                lat_g, lon_g,
                state,
                stand,
                jetzt,
                jetzt,
            ))
            ok += 1

    conn.commit()
    return ok, ohne_geo, geloescht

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
        ok, ohne_geo, geloescht = upsert_alle(conn, rows, stationen)
    LOG.info("Upsert fertig: %d Zeilen, %d ohne Koordinaten, %d alte OSM-Lifts ersetzt",
             ok, ohne_geo, geloescht)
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
