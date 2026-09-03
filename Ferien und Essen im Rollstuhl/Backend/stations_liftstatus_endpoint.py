"""
Drop-in-Snippet für den FastAPI-Server auf dem VPS:
neuer Endpoint `GET /stations/liftstatus` – liefert aktuell aktive
Aufzugsstörungen für einen Schweizer Bahnhof aus Tabelle
`ch_lift_failures` (gefüllt von import_sbb_liftfailure.py, Quelle
SIRI-SX-unplanned von opentransportdata.swiss).

Rückgabe ist eine LISTE – ein Bahnhof kann mehrere defekte Aufzüge
haben (siehe Zürich HB mit >20 Liften). Leere Liste = keine bekannten
Störungen (nicht 404, weil „Bahnhof unbekannt" und „Bahnhof aktuell
ohne Störung" zwei semantisch verschiedene Antworten sind).

Einbau:
1. Datei neben api.py legen (z. B.
   /home/ambajorat/aufzugsstatus/stations_liftstatus.py).
2. In api.py:
       from stations_liftstatus import router as stations_liftstatus_router
       app.include_router(stations_liftstatus_router)
3. Service neu starten:  sudo systemctl restart aufzugsstatus-api

Verwendung:
    GET /stations/liftstatus?name=Kilchberg+ZH       -> 200 [ … ]
    GET /stations/liftstatus?osm_node_id=12157691830 -> 200 [ … ]  (Einzel-Lift)
    GET /stations/liftstatus?name=Berlin+Hbf         -> 200 []      (DE → leer)

Zusätzlich `GET /lifts/failures` – alle aktuell aktiven CH-Störungen
als flache Liste, für Karten-Marker in iOS/Android (App holt einmal,
mergt lokal per osm_node_id mit /lifts). Response klein genug für
komplette Übertragung (typisch < 30 Einträge, September 2026: 5).
"""
from __future__ import annotations
import os, sqlite3
from pathlib import Path
from fastapi import APIRouter, HTTPException, Query
from pydantic import BaseModel

DB_PATH = Path(os.environ.get("AUFZUG_DB",
                              "/home/ambajorat/aufzugsstatus/aufzugsstatus.db"))

router = APIRouter()


class LiftStoerung(BaseModel):
    """Eine aktive Aufzugsstörung. Alle Felder ausser situation_number
    können null sein – SIRI-SX ist nicht immer vollständig (z. B. hat
    Fribourg im Testfeed keine Koordinaten geliefert)."""
    situation_number: str
    station_name: str | None = None
    facility_name: str | None = None       # z. B. "Gleis 1, Zugang Bahnhofstrasse"
    osm_node_id: int | None = None         # OSM-Aufzug-Node, für Karten-Match
    lat: float | None = None
    lon: float | None = None
    summary: str | None = None             # Fahrgast-Summary (DE bevorzugt)
    recommendation: str | None = None      # z. B. Contact-Center-Handicap-Hinweis
    duration: str | None = None            # "Die Einschränkung dauert bis …"
    since: str | None = None               # ValidityPeriod/StartTime (ISO)
    valid_to: str | None = None            # geplantes Ende (ISO)


def _row_to_model(row: sqlite3.Row) -> LiftStoerung:
    return LiftStoerung(
        situation_number=row["situation_number"],
        station_name=row["station_name"],
        facility_name=row["facility_name"],
        osm_node_id=row["osm_node_id"],
        lat=row["lat"], lon=row["lon"],
        summary=row["pax_summary"] or row["summary"],
        recommendation=row["pax_recommendation"],
        duration=row["pax_duration"],
        since=row["valid_from"],
        valid_to=row["valid_to"],
    )


@router.get("/stations/liftstatus", response_model=list[LiftStoerung])
def stations_liftstatus(
    name: str | None = Query(None, min_length=2,
                             description="Bahnhofsname (case-insensitive, Substring)"),
    osm_node_id: int | None = Query(None,
                                    description="OSM-Node-ID eines konkreten Aufzugs"),
) -> list[LiftStoerung]:
    """Aktive Störungen für Bahnhof oder einzelnen Aufzug. Mindestens
    ein Parameter Pflicht."""
    if not name and osm_node_id is None:
        raise HTTPException(status_code=400,
                            detail="Parameter 'name' oder 'osm_node_id' benötigt")
    with sqlite3.connect(DB_PATH) as conn:
        conn.row_factory = sqlite3.Row
        if osm_node_id is not None:
            rows = conn.execute(
                "SELECT * FROM ch_lift_failures "
                "WHERE active = 1 AND osm_node_id = ? "
                "ORDER BY valid_from DESC",
                (osm_node_id,),
            ).fetchall()
        else:
            # 1) Name-EXACT (case-insensitive) 2) Substring-Fallback.
            rows = conn.execute(
                "SELECT * FROM ch_lift_failures "
                "WHERE active = 1 AND LOWER(station_name) = LOWER(?) "
                "ORDER BY valid_from DESC",
                (name,),
            ).fetchall()
            if not rows:
                rows = conn.execute(
                    "SELECT * FROM ch_lift_failures "
                    "WHERE active = 1 AND LOWER(station_name) LIKE LOWER(?) "
                    "ORDER BY LENGTH(station_name) ASC, valid_from DESC",
                    (f"%{name}%",),
                ).fetchall()
    return [_row_to_model(r) for r in rows]


@router.get("/lifts/failures", response_model=list[LiftStoerung])
def lifts_failures() -> list[LiftStoerung]:
    """Alle aktuell aktiven CH-Aufzugsstörungen. Kleine Response
    (typisch < 30 Einträge), gedacht für Karten-Layer, der die
    Störungen lokal per `osm_node_id` mit Aufzug-Bestand mergt.
    Cache-Empfehlung Client: 5 Minuten (deckt sich mit Poll-Intervall)."""
    with sqlite3.connect(DB_PATH) as conn:
        conn.row_factory = sqlite3.Row
        rows = conn.execute(
            "SELECT * FROM ch_lift_failures WHERE active = 1 "
            "ORDER BY station_name, valid_from DESC"
        ).fetchall()
    return [_row_to_model(r) for r in rows]
