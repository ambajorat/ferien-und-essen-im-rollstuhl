#!/usr/bin/env python3
"""
SBB / opentransportdata.swiss – SIRI-SX Live-Aufzugsstörungen (CH).

Zieht den SIRI-SX-„unplanned"-Feed und schreibt alle aktuell offenen
Lift-Ausfälle in die lokale SQLite. Basis für den CH-Live-Layer in
`/lifts` bzw. dem geplanten Endpoint `/stations/liftstatus`.

Quelle (bestätigt per Mail Markus Meier, SKI, 03.09.2026):
  https://api.opentransportdata.swiss/la/siri-sx-unplanned
  → im XML jedes <PtSituationElement> mit <AlertCause>liftFailure</AlertCause>
    ist eine Aufzugsstörung. Feld <Affects>/<StopPlaces>/<AffectedStopPlace>
    liefert StopPlaceRef, PlaceName und Location (Lon/Lat).

Warum ein eigener Feed und kein Rückfall auf den grossen `siri-sx`?
  Der allgemeine `siri-sx` (114 MB, September 2026) enthielt in unserer
  Auswertung keine Lift-Störungen; das gesuchte `AlertCause=liftFailure`
  liegt ausschliesslich im „unplanned"-Feed. Deshalb hier explizit
  gegen `siri-sx-unplanned` gepollt.

Deployment (VPS):
    export OTD_TOKEN_UNPLANNED="<token mit siri-sx-unplanned-Abo>"
    python3 import_sbb_liftfailure.py

Persistenz: SQLite ~/aufzugsstatus/aufzugsstatus.db, Tabelle
`ch_lift_failures`. Beim Reingang aller im Feed enthaltenen
Situationen werden zuvor bekannte, im Feed fehlende Einträge auf
active=0 gesetzt (aber nicht gelöscht – für Historie/Analytics).

Poll-Frequenz: alle 5 Minuten via systemd-Timer (siehe
`sbb-liftfailure-import.{service,timer}`). Der Feed ist klein
(< 50 KB in der Regel; im September 2026 waren 5 Störungen aktiv).
"""
from __future__ import annotations
import gzip
import logging
import os
import re
import sqlite3
import sys
import urllib.error
import urllib.request
from datetime import datetime, timezone
from pathlib import Path
from xml.etree import ElementTree as ET

HIER = Path(__file__).resolve().parent
DB_PATH = Path(os.environ.get("AUFZUG_DB", HIER / "aufzugsstatus.db"))

FEED_URL = "https://api.opentransportdata.swiss/la/siri-sx-unplanned"
UA = "BarrierefreiUnterwegs-SiriSX-Import/1.0 (b@jorat.de)"

LOG = logging.getLogger("siri-sx")


# ---------- HTTP --------------------------------------------------------

def _http(url: str, token: str, timeout: int = 60) -> bytes:
    req = urllib.request.Request(url, headers={
        "User-Agent": UA,
        "Authorization": f"Bearer {token}",
        "Accept": "application/xml",
        "Accept-Encoding": "gzip",
    })
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        raw = resp.read()
        if resp.headers.get("Content-Encoding", "").lower() == "gzip":
            raw = gzip.decompress(raw)
        return raw


# ---------- XML-Parser (namespace-agnostisch) ---------------------------

def _lname(tag: str) -> str:
    """`{ns}Foo` → `Foo`, damit wir uns nicht am SIRI-Namespace festbeissen."""
    return tag.rsplit("}", 1)[-1] if "}" in tag else tag


def _find_children(el: ET.Element, name: str) -> list[ET.Element]:
    return [c for c in el if _lname(c.tag) == name]


def _find_child(el: ET.Element, name: str) -> ET.Element | None:
    for c in el:
        if _lname(c.tag) == name:
            return c
    return None


def _find_first(el: ET.Element, path: list[str]) -> ET.Element | None:
    """Descend along local-name path; return first match or None."""
    cur: ET.Element | None = el
    for name in path:
        if cur is None:
            return None
        cur = _find_child(cur, name)
    return cur


def _text(el: ET.Element | None) -> str | None:
    if el is None:
        return None
    txt = (el.text or "").strip()
    return txt or None


def _pick_lang(el: ET.Element, child_name: str,
               langs: tuple[str, ...] = ("de", "en", "fr", "it")) -> str | None:
    """Findet ein wiederholtes multilinguales Feld (z. B. Summary) und
    wählt die bevorzugte Sprache."""
    kinder = _find_children(el, child_name)
    if not kinder:
        return None
    nach_lang: dict[str, str] = {}
    fallback: str | None = None
    for k in kinder:
        txt = _text(k)
        if not txt:
            continue
        lang = None
        for a, v in k.attrib.items():
            if _lname(a) == "lang":
                lang = v.lower()
                break
        if lang:
            nach_lang[lang] = txt
        elif fallback is None:
            fallback = txt
    for l in langs:
        if l in nach_lang:
            return nach_lang[l]
    return fallback or (next(iter(nach_lang.values())) if nach_lang else None)


def _iter_situations(root: ET.Element) -> list[ET.Element]:
    """Sammle alle PtSituationElement egal wo im Baum sie sitzen."""
    return [el for el in root.iter() if _lname(el.tag) == "PtSituationElement"]


_OSM_NODE_RE = re.compile(r"openstreetmap\.org:node:(\d+)", re.I)


def _first_affected_stop(situation: ET.Element) -> dict[str, object]:
    """Extrahiere alle Bahnhofs-Infos aus dem ersten AffectedStopPlace:
    Ref, Name, Facility (OSM-Node + Klartext-Name), Location aus Consequences."""
    affects = _find_child(situation, "Affects")
    stop_places_el = _find_first(situation, ["Affects", "StopPlaces"])
    stops = _find_children(stop_places_el, "AffectedStopPlace") if stop_places_el is not None else []
    out: dict[str, object] = {}
    if stops:
        if len(stops) > 1:
            LOG.debug("Situation hat %d AffectedStopPlaces – nur der erste wird gespeichert.",
                      len(stops))
        first = stops[0]
        out["stop_place_ref"] = _text(_find_child(first, "StopPlaceRef"))
        out["station_name"] = (_pick_lang(first, "PlaceName")
                               or _pick_lang(first, "StopPlaceName"))
        facility = _find_first(first, ["AffectedFacilities", "AffectedFacility"])
        if facility is not None:
            fac_ref = _text(_find_child(facility, "FacilityRef"))
            out["facility_ref"] = fac_ref
            out["facility_name"] = _pick_lang(facility, "FacilityName")
            m = _OSM_NODE_RE.search(fac_ref or "")
            out["osm_node_id"] = int(m.group(1)) if m else None
    # Koordinaten liegen typischerweise unter Consequences/Consequence/Affects/
    # StopPoints/AffectedStopPoint/Location. Nimm erste gefundene Location.
    lat_f, lon_f = _first_location(situation)
    out["lat"] = lat_f
    out["lon"] = lon_f
    return out


def _first_location(situation: ET.Element) -> tuple[float | None, float | None]:
    """Iteriere über alle <Location> im Baum, nimm erste mit Longitude/Latitude."""
    for el in situation.iter():
        if _lname(el.tag) != "Location":
            continue
        lat = _text(_find_child(el, "Latitude"))
        lon = _text(_find_child(el, "Longitude"))
        if lat and lon:
            try:
                return float(lat), float(lon)
            except ValueError:
                continue
    return None, None


def _passenger_text(situation: ET.Element, size: str = "L") -> dict[str, str | None]:
    """Ziehe TextualContent der gewünschten Grösse aus PassengerInformationAction.
    Fällt schrittweise auf L → M → S zurück, wenn die bevorzugte Grösse fehlt."""
    reihenfolge = [size] + [g for g in ("L", "M", "S") if g != size]
    kandidat: ET.Element | None = None
    for tc in situation.iter():
        if _lname(tc.tag) != "TextualContent":
            continue
        s = _text(_find_child(tc, "TextualContentSize")) or ""
        if s == reihenfolge[0]:
            kandidat = tc
            break
    if kandidat is None:
        # Fallback: erste beliebige TextualContent
        for tc in situation.iter():
            if _lname(tc.tag) == "TextualContent":
                kandidat = tc
                break
    if kandidat is None:
        return {"pax_summary": None, "pax_recommendation": None, "pax_duration": None}
    def sub(container_name: str, text_name: str) -> str | None:
        container = _find_child(kandidat, container_name)
        return _pick_lang(container, text_name) if container is not None else None
    return {
        "pax_summary":        sub("SummaryContent",        "SummaryText"),
        "pax_recommendation": sub("RecommendationContent", "RecommendationText"),
        "pax_duration":       sub("DurationContent",       "DurationText"),
    }


def extract_lift_failures(xml_bytes: bytes) -> list[dict]:
    """XML → Liste normalisierter Aufzug-Störungen."""
    root = ET.fromstring(xml_bytes)
    ergebnis: list[dict] = []
    for sit in _iter_situations(root):
        cause = _text(_find_child(sit, "AlertCause"))
        if cause != "liftFailure":
            continue
        situation_number = _text(_find_child(sit, "SituationNumber"))
        if not situation_number:
            LOG.warning("Situation ohne SituationNumber übersprungen.")
            continue
        version_txt = _text(_find_child(sit, "Version"))
        try:
            version = int(version_txt) if version_txt else None
        except ValueError:
            version = None
        validity = _find_child(sit, "ValidityPeriod")
        publication = _find_child(sit, "PublicationWindow")
        rec = {
            "situation_number": situation_number,
            "version": version,
            "versioned_at": _text(_find_child(sit, "VersionedAtTime")),
            "progress": _text(_find_child(sit, "Progress")),
            "summary": _pick_lang(sit, "Summary"),
            "description": _pick_lang(sit, "Description"),
            "valid_from": _text(_find_child(validity, "StartTime")) if validity is not None else None,
            "valid_to": _text(_find_child(validity, "EndTime")) if validity is not None else None,
            "publication_from": _text(_find_child(publication, "StartTime")) if publication is not None else None,
            "publication_to": _text(_find_child(publication, "EndTime")) if publication is not None else None,
        }
        rec.update(_first_affected_stop(sit))
        rec.update(_passenger_text(sit, size="L"))
        ergebnis.append(rec)
    return ergebnis


# ---------- SQLite ------------------------------------------------------

DDL = """
CREATE TABLE IF NOT EXISTS ch_lift_failures (
  situation_number    TEXT PRIMARY KEY,
  version             INTEGER,
  versioned_at        TEXT,
  progress            TEXT,
  summary             TEXT,
  description         TEXT,
  stop_place_ref      TEXT,
  station_name        TEXT,
  facility_ref        TEXT,
  facility_name       TEXT,
  osm_node_id         INTEGER,
  lat                 REAL,
  lon                 REAL,
  valid_from          TEXT,
  valid_to            TEXT,
  publication_from    TEXT,
  publication_to      TEXT,
  pax_summary         TEXT,
  pax_recommendation  TEXT,
  pax_duration        TEXT,
  active              INTEGER NOT NULL DEFAULT 1,
  first_seen_at       TEXT NOT NULL,
  last_seen_at        TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_clf_active  ON ch_lift_failures(active);
CREATE INDEX IF NOT EXISTS idx_clf_stopref ON ch_lift_failures(stop_place_ref);
-- Indexe auf neuen Spalten legt _ensure_columns idempotent nach ALTER TABLE an.
"""

# Nachziehen von Spalten in bereits existierenden DBs (idempotent).
NEUE_SPALTEN = [
    ("facility_ref",       "TEXT"),
    ("facility_name",      "TEXT"),
    ("osm_node_id",        "INTEGER"),
    ("pax_summary",        "TEXT"),
    ("pax_recommendation", "TEXT"),
    ("pax_duration",       "TEXT"),
]

def _ensure_columns(conn: sqlite3.Connection) -> None:
    existing = {row[1] for row in conn.execute("PRAGMA table_info(ch_lift_failures)")}
    for name, typ in NEUE_SPALTEN:
        if name not in existing:
            conn.execute(f"ALTER TABLE ch_lift_failures ADD COLUMN {name} {typ}")
    conn.execute("CREATE INDEX IF NOT EXISTS idx_clf_osmnode    ON ch_lift_failures(osm_node_id)")
    conn.execute("CREATE INDEX IF NOT EXISTS idx_clf_stationame ON ch_lift_failures(station_name)")

UPSERT = """
INSERT INTO ch_lift_failures (
  situation_number, version, versioned_at, progress,
  summary, description, stop_place_ref, station_name,
  facility_ref, facility_name, osm_node_id, lat, lon,
  valid_from, valid_to, publication_from, publication_to,
  pax_summary, pax_recommendation, pax_duration,
  active, first_seen_at, last_seen_at)
VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 1, ?, ?)
ON CONFLICT(situation_number) DO UPDATE SET
  version            = excluded.version,
  versioned_at       = excluded.versioned_at,
  progress           = excluded.progress,
  summary            = excluded.summary,
  description        = excluded.description,
  stop_place_ref     = excluded.stop_place_ref,
  station_name       = excluded.station_name,
  facility_ref       = excluded.facility_ref,
  facility_name      = excluded.facility_name,
  osm_node_id        = excluded.osm_node_id,
  lat                = excluded.lat,
  lon                = excluded.lon,
  valid_from         = excluded.valid_from,
  valid_to           = excluded.valid_to,
  publication_from   = excluded.publication_from,
  publication_to     = excluded.publication_to,
  pax_summary        = excluded.pax_summary,
  pax_recommendation = excluded.pax_recommendation,
  pax_duration       = excluded.pax_duration,
  active             = 1,
  last_seen_at       = excluded.last_seen_at
"""


def upsert(conn: sqlite3.Connection, records: list[dict]) -> int:
    conn.executescript(DDL)
    _ensure_columns(conn)
    jetzt = datetime.now(timezone.utc).isoformat(timespec="seconds")
    seen: list[str] = []
    for r in records:
        conn.execute(UPSERT, (
            r["situation_number"], r.get("version"), r.get("versioned_at"),
            r.get("progress"), r.get("summary"), r.get("description"),
            r.get("stop_place_ref"), r.get("station_name"),
            r.get("facility_ref"), r.get("facility_name"), r.get("osm_node_id"),
            r.get("lat"), r.get("lon"),
            r.get("valid_from"), r.get("valid_to"),
            r.get("publication_from"), r.get("publication_to"),
            r.get("pax_summary"), r.get("pax_recommendation"), r.get("pax_duration"),
            jetzt, jetzt,
        ))
        seen.append(r["situation_number"])
    # Vom Feed verschwundene → als beendet markieren (aber nicht löschen).
    if seen:
        placeholders = ",".join("?" for _ in seen)
        conn.execute(
            f"UPDATE ch_lift_failures SET active = 0 "
            f"WHERE active = 1 AND situation_number NOT IN ({placeholders})",
            seen,
        )
    else:
        conn.execute("UPDATE ch_lift_failures SET active = 0 WHERE active = 1")
    conn.commit()
    return len(seen)


# ---------- Main --------------------------------------------------------

def main() -> int:
    logging.basicConfig(level=logging.INFO,
                        format="%(asctime)s %(levelname)s %(name)s %(message)s")
    token = os.environ.get("OTD_TOKEN_UNPLANNED") or os.environ.get("OTD_TOKEN")
    if not token:
        LOG.error("OTD_TOKEN_UNPLANNED (oder OTD_TOKEN) nicht gesetzt.")
        return 2
    try:
        raw = _http(FEED_URL, token)
    except urllib.error.HTTPError as e:
        LOG.error("SIRI-SX HTTP %s: %s", e.code, e.reason)
        return 1
    except (urllib.error.URLError, TimeoutError) as e:
        LOG.error("SIRI-SX Netzfehler: %s", e); return 1
    LOG.info("SIRI-SX geladen: %.1f KB", len(raw) / 1024)
    try:
        records = extract_lift_failures(raw)
    except ET.ParseError as e:
        LOG.error("SIRI-SX XML kaputt: %s", e); return 1
    LOG.info("Lift-Störungen im Feed: %d", len(records))
    with sqlite3.connect(DB_PATH) as conn:
        n = upsert(conn, records)
    LOG.info("Aktiv nach Poll: %d (Tabelle ch_lift_failures)", n)
    return 0


if __name__ == "__main__":
    sys.exit(main())
