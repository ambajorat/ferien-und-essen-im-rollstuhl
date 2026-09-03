"""
Patch für api.py auf dem VPS:
Ersetzt `search_stations()` und `stations_near()` so, dass der
`defekt`-Zähler auch aktive SBB-SIRI-SX-Störungen mitzählt (Tabelle
`ch_lift_failures`, gefüllt von import_sbb_liftfailure.py).

Vorher: `SUM(state='INACTIVE')` – CH-OSM-Aufzüge stehen auf UNKNOWN,
deshalb defekt=0 auch bei aktiver Störung ("Kilchberg alle OK").

Neu: gleicher SUM plus ein LEFT-JOIN-Subquery, der pro
station_name die aktiven SBB-Störungen zählt. Match ist
deterministisch über lifts.source_id (String) ↔
ch_lift_failures.osm_node_id (Integer, als String vergleichen).

Einbau: die zwei Funktionen unten 1:1 in api.py ersetzen, dann
`sudo systemctl restart aufzugsstatus-api`.
"""
from __future__ import annotations
from math import cos, radians
from fastapi import Query
# (die restlichen Imports sind in api.py schon vorhanden – db, NearbyStation, _haversine_km)


# ---------------------------------------------------------------------
# ERSETZT die bestehende search_stations()-Funktion (aktuell Zeile 109 ff)
# ---------------------------------------------------------------------

@app.get("/stations/search")                                    # noqa: F821
def search_stations(q: str, limit: int = Query(20, le=100)):
    """Bahnhofssuche über beide Quellen (stations-Tabelle + brokenlifts-Namen).

    `defekt` = FaSta/brokenlifts-INACTIVE + aktive SBB-SIRI-SX-Störungen
    (Match über OSM-Node-ID – lifts.source_id ↔ ch_lift_failures.osm_node_id).
    """
    sql = """
      SELECT l.station_name AS name,
             MAX(l.station_number) AS station_number,
             COUNT(*) AS lifts,
             SUM(CASE WHEN l.state='INACTIVE' THEN 1 ELSE 0 END)
             + COALESCE((
                 SELECT COUNT(*)
                   FROM ch_lift_failures c
                  WHERE c.active = 1
                    AND c.osm_node_id IS NOT NULL
                    AND EXISTS (
                          SELECT 1 FROM lifts x
                           WHERE x.station_name = l.station_name
                             AND x.source LIKE 'osm-%'
                             AND CAST(x.source_id AS INTEGER) = c.osm_node_id)
               ), 0) AS defekt
        FROM lifts l
       WHERE l.station_name LIKE ?
       GROUP BY l.station_name
       ORDER BY l.station_name
       LIMIT ?
    """
    with db() as con:                                           # noqa: F821
        rows = con.execute(sql, (f"%{q}%", limit)).fetchall()
    return [dict(r) for r in rows]


# ---------------------------------------------------------------------
# ERSETZT die bestehende stations_near()-Funktion (aktuell Zeile 241 ff)
# ---------------------------------------------------------------------

@app.get("/stations/near", response_model=list[NearbyStation],  # noqa: F821
         summary="Bahnhöfe im Umkreis (nach Distanz)")
def stations_near(
    lat: float = Query(..., ge=-90, le=90, description="Breitengrad (WGS84)"),
    lon: float = Query(..., ge=-180, le=180, description="Längengrad (WGS84)"),
    radius_km: float = Query(25.0, gt=0, le=200, description="Suchradius in km"),
    limit: int = Query(20, gt=0, le=100, description="Maximale Trefferanzahl"),
) -> list[NearbyStation]:                                       # noqa: F821
    """Bahnhöfe im Umkreis, sortiert nach Distanz (Haversine).

    `defekt` deckt jetzt zusätzlich zu FaSta/KVB-INACTIVE auch aktive
    SBB-Lift-Störungen ab (Tabelle ch_lift_failures, Match über
    osm_node_id ↔ lifts.source_id).
    """
    dlat = radius_km / 111.0
    dlon = radius_km / (111.0 * max(0.1, cos(radians(lat))))
    lat_min, lat_max = lat - dlat, lat + dlat
    lon_min, lon_max = lon - dlon, lon + dlon

    sql = """
      SELECT
        COALESCE(l.station_name, 'Bahnhof ' || CAST(l.station_number AS TEXT)) AS name,
        l.station_number,
        COUNT(*) AS lifts,
        SUM(CASE WHEN l.state = 'INACTIVE' THEN 1 ELSE 0 END)
        + COALESCE((
            SELECT COUNT(*)
              FROM ch_lift_failures c
             WHERE c.active = 1
               AND c.osm_node_id IS NOT NULL
               AND EXISTS (
                     SELECT 1 FROM lifts x
                      WHERE x.station_name = l.station_name
                        AND x.source LIKE 'osm-%'
                        AND CAST(x.source_id AS INTEGER) = c.osm_node_id)
          ), 0) AS defekt,
        AVG(l.lat) AS lat_avg,
        AVG(l.lon) AS lon_avg
      FROM lifts l
      WHERE l.lat IS NOT NULL AND l.lon IS NOT NULL
        AND l.lat BETWEEN ? AND ?
        AND l.lon BETWEEN ? AND ?
      GROUP BY l.station_name
    """
    with db() as con:                                           # noqa: F821
        rows = con.execute(sql, (lat_min, lat_max, lon_min, lon_max)).fetchall()

    treffer: list[NearbyStation] = []
    for r in rows:
        d = _haversine_km(lat, lon, r["lat_avg"], r["lon_avg"])  # noqa: F821
        if d <= radius_km:
            treffer.append(NearbyStation(                        # noqa: F821
                name=r["name"],
                station_number=r["station_number"],
                lifts=r["lifts"],
                defekt=r["defekt"],
                distance_km=round(d, 2),
                lat=round(r["lat_avg"], 6),
                lon=round(r["lon_avg"], 6),
            ))
    treffer.sort(key=lambda t: t.distance_km)
    return treffer[:limit]
