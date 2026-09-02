"""
Drop-in-Snippet für den FastAPI-Server auf dem VPS:
neuer Endpoint `GET /stations/access` – liefert die BehiG-Rollstuhl-
Zugänglichkeit eines Bahnhofs (aus Tabelle `wheelchair_access`, gefüllt
von import_bfr.py).

Einbau:
1. Dieses Modul neben main.py legen (z. B.
   /home/ambajorat/aufzugsstatus/stations_access.py).
2. In main.py hinzufügen:
       from stations_access import router as stations_access_router
       app.include_router(stations_access_router)
3. Service neu starten:  sudo systemctl restart aufzugsstatus-api

Verwendung von der App (iOS/Android bereits gepatcht):
    GET /stations/access?name=Zürich+HB              -> 200 mit JSON oder 404
    GET /stations/access?name=Zürich&didok=8503000   -> exakter DIDOK-Match
"""
from __future__ import annotations
import os, sqlite3
from pathlib import Path
from fastapi import APIRouter, HTTPException, Query
from pydantic import BaseModel

# Muss zum Pfad in main.py / import_bfr.py passen.
DB_PATH = Path(os.environ.get("AUFZUG_DB",
                              "/home/ambajorat/aufzugsstatus/aufzugsstatus.db"))

router = APIRouter()


class RollstuhlZugang(BaseModel):
    level: str                    # autonom | mit_assistenz | nicht_barrierefrei
    kanten_gesamt: int
    kanten_autonom: int
    kanten_assistenz: int
    valid_from: str | None = None
    valid_to: str | None = None


@router.get("/stations/access", response_model=RollstuhlZugang)
def stations_access(
    name: str = Query(..., min_length=2, description="Bahnhofsname (Fuzzy-Match)"),
    didok: int | None = Query(None, description="Exakte DIDOK/BPUIC – wenn bekannt bevorzugt"),
) -> RollstuhlZugang:
    """Ein DB-Roundtrip. Bevorzugt DIDOK, sonst LOWER-Exact, sonst LIKE."""
    with sqlite3.connect(DB_PATH) as conn:
        conn.row_factory = sqlite3.Row
        row = None
        # 1) Exakter DIDOK – schnellster Weg.
        if didok:
            row = conn.execute(
                "SELECT * FROM wheelchair_access WHERE didok = ?", (didok,)
            ).fetchone()
        # 2) Name-EXACT (case-insensitive).
        if row is None:
            row = conn.execute(
                "SELECT * FROM wheelchair_access WHERE LOWER(name) = LOWER(?) LIMIT 1",
                (name,)
            ).fetchone()
        # 3) Name-Substring – für „Zürich HB" ↔ „Zürich HB, Bahnhof".
        if row is None:
            row = conn.execute(
                """SELECT * FROM wheelchair_access
                   WHERE LOWER(name) LIKE LOWER(?)
                   ORDER BY LENGTH(name) ASC LIMIT 1""",
                (f"%{name}%",)
            ).fetchone()
    if row is None:
        raise HTTPException(status_code=404, detail="Bahnhof nicht in BehiG-Datensatz")
    return RollstuhlZugang(
        level=row["level"],
        kanten_gesamt=row["kanten_gesamt"],
        kanten_autonom=row["kanten_autonom"],
        kanten_assistenz=row["kanten_assistenz"],
        valid_from=row["valid_from"],
        valid_to=row["valid_to"],
    )
