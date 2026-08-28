#!/usr/bin/env python3
"""MCP-Server „Barrierefrei unterwegs" – öffentlicher, lesender Zugriff auf die Daten
der App „Ferien und Essen im Rollstuhl".

Datensätze (DACH): barrierefreie Restaurants, barrierefreie Orte (Behindertenparkplätze,
Toiletten, Hotels) sowie redaktionell geprüfte rollstuhlgerechte Unterkünfte.

Start:
  python server.py                     # Streamable HTTP auf 127.0.0.1:8765 (Pfad /mcp)
  python server.py --transport stdio   # für lokale Nutzung, z. B. mit Claude Code

Umgebungsvariablen: MCP_HOST, MCP_PORT, MCP_DB (Pfad zur mit build_db.py gebauten SQLite-DB).
"""

import argparse
import json
import math
import os
import sqlite3

from mcp.server.mcpserver import MCPServer

DB_PFAD = os.environ.get(
    "MCP_DB", os.path.join(os.path.dirname(os.path.abspath(__file__)), "daten.db")
)

ATTRIBUTION = (
    "Datenquellen: © OpenStreetMap-Mitwirkende (ODbL) sowie eigene Recherche der App "
    "„Barrierefrei unterwegs / Ferien und Essen im Rollstuhl“ (https://apps.apple.com/de/app/id6799751232). "
    "Angaben ohne Gewähr – Barrierefreiheit vor Ort bitte im Zweifel telefonisch prüfen."
)

MAX_LIMIT = 50
MAX_UMKREIS_KM = 100.0

mcp = MCPServer(
    name="Barrierefrei unterwegs",
    instructions=(
        "Suche nach rollstuhlgerechten Restaurants, Behindertenparkplätzen, barrierefreien "
        "Toiletten, Hotels und geprüften Unterkünften in Deutschland, Österreich und der Schweiz. "
        "Für Umkreissuchen Koordinaten (lat/lon) des gesuchten Ortes übergeben; alternativ bei "
        "Restaurants nach Stadtnamen und bei Unterkünften nach Region suchen. "
        "Zusätzlich stehen die ChatGPT-Standardtools `search` (Freitext) und `fetch` (Details "
        "per id) zur Verfügung. Alle Angaben stammen aus OpenStreetMap und eigener Recherche "
        "und können veraltet sein."
    ),
)


def _db() -> sqlite3.Connection:
    verbindung = sqlite3.connect(f"file:{DB_PFAD}?mode=ro", uri=True)
    verbindung.row_factory = sqlite3.Row
    return verbindung


def _haversine_km(lat1: float, lon1: float, lat2: float, lon2: float) -> float:
    r = 6371.0
    p1, p2 = math.radians(lat1), math.radians(lat2)
    dp, dl = math.radians(lat2 - lat1), math.radians(lon2 - lon1)
    a = math.sin(dp / 2) ** 2 + math.cos(p1) * math.cos(p2) * math.sin(dl / 2) ** 2
    return 2 * r * math.asin(math.sqrt(a))


def _bbox(lat: float, lon: float, umkreis_km: float) -> tuple[float, float, float, float]:
    dlat = umkreis_km / 111.0
    dlon = umkreis_km / (111.0 * max(0.1, math.cos(math.radians(lat))))
    return lat - dlat, lat + dlat, lon - dlon, lon + dlon


def _clamp_limit(limit: int) -> int:
    return max(1, min(int(limit), MAX_LIMIT))


def _clamp_umkreis(umkreis_km: float) -> float:
    return max(0.1, min(float(umkreis_km), MAX_UMKREIS_KM))


def _mit_distanz_sortiert(zeilen, lat: float, lon: float, umkreis_km: float, limit: int):
    """Filtert Bounding-Box-Treffer auf den echten Umkreis und sortiert nach Distanz."""
    treffer = []
    for z in zeilen:
        d = _haversine_km(lat, lon, z["lat"], z["lon"])
        if d <= umkreis_km:
            eintrag = dict(z)
            eintrag["distanz_km"] = round(d, 2)
            treffer.append(eintrag)
    treffer.sort(key=lambda e: e["distanz_km"])
    return treffer[:limit]


def _antwort(ergebnisse: list[dict], **extra) -> dict:
    return {"anzahl": len(ergebnisse), "ergebnisse": ergebnisse, "hinweis": ATTRIBUTION, **extra}


def _restaurant_dict(z, mit_details: bool = False) -> dict:
    e = {
        "id": z["id"],
        "name": z["name"],
        "stadt": z["stadt"],
        "lat": z["lat"],
        "lon": z["lon"],
        "zugang": z["zugang"],
        "wc": z["wc"],
        "score": z["score"],
    }
    if mit_details or z["adresse"]:
        e["adresse"] = z["adresse"]
    if mit_details or z["oeffnungszeiten"]:
        e["oeffnungszeiten"] = z["oeffnungszeiten"]
    if mit_details:
        e["quelle"] = z["quelle"]
    return {k: v for k, v in e.items() if v is not None}


def _ort_dict(z) -> dict:
    e = {
        "id": z["id"],
        "art": z["art"],
        "name": z["name"],
        "lat": z["lat"],
        "lon": z["lon"],
        "eignung": z["eignung"],
        "kennzeichnungen": [k["text"] for k in json.loads(z["kennzeichnungen"] or "[]")],
        "details": json.loads(z["details"] or "[]"),
    }
    return {k: v for k, v in e.items() if v not in (None, [], "")}


def _unterkunft_dict(z, mit_details: bool = False) -> dict:
    e = {
        "titel": z["titel"],
        "url": z["url"],
        "region": z["region"],
        "typ": z["typ"],
        "score": z["score"],
        "haustier": z["haustier"],
        "lat": z["lat"],
        "lon": z["lon"],
        "highlights": z["highlights"],
    }
    if z["personen_max"]:
        e["personen_max"] = z["personen_max"]
    if z["schlafzimmer"]:
        e["schlafzimmer"] = z["schlafzimmer"]
    if mit_details:
        e["begruendung"] = z["begruendung"]
        e["geeignet"] = bool(z["geeignet"])
        e["gesehen_am"] = z["gesehen_am"]
        e["quelle"] = z["quelle"]
    return {k: v for k, v in e.items() if v is not None}


@mcp.tool()
def suche_restaurants(
    lat: float | None = None,
    lon: float | None = None,
    umkreis_km: float = 5.0,
    stadt: str | None = None,
    name: str | None = None,
    nur_stufenlos: bool = False,
    nur_barrierefreies_wc: bool = False,
    limit: int = 20,
) -> dict:
    """Sucht rollstuhlgerechte Restaurants und Cafés (DACH, ~84.000 Einträge).

    Entweder Koordinaten (lat/lon, Umkreissuche – empfohlen) oder eine Stadt bzw. einen
    Namen angeben. `zugang` ist "stufenlos" oder "eingeschraenkt" (eine Stufe/Rampe);
    `wc` gibt an, ob ein barrierefreies WC vorhanden ist ("barrierefrei", "eingeschraenkt",
    "nein", "unbekannt"). `score` (0–7) fasst beides zusammen, höher ist besser
    (7 = stufenlos mit barrierefreiem WC).

    Args:
        lat: Breitengrad des Suchmittelpunkts (z. B. der gesuchten Stadt).
        lon: Längengrad des Suchmittelpunkts.
        umkreis_km: Suchradius in km (max. 100).
        stadt: Alternativ/zusätzlich: Stadtname (Achtung: bei vielen OSM-Einträgen leer –
            Umkreissuche über Koordinaten findet mehr).
        name: Filter auf den Restaurantnamen (Teilstring).
        nur_stufenlos: Nur Restaurants mit stufenlosem Zugang.
        nur_barrierefreies_wc: Nur Restaurants mit barrierefreiem WC.
        limit: Maximale Trefferzahl (max. 50).
    """
    limit = _clamp_limit(limit)
    if lat is None and lon is None and not stadt and not name:
        return {"fehler": "Bitte lat/lon oder stadt oder name angeben."}
    if (lat is None) != (lon is None):
        return {"fehler": "lat und lon müssen gemeinsam angegeben werden."}

    bedingungen, parameter = [], []
    if nur_stufenlos:
        bedingungen.append("zugang = 'stufenlos'")
    if nur_barrierefreies_wc:
        bedingungen.append("wc = 'barrierefrei'")
    if stadt:
        bedingungen.append("stadt LIKE ? COLLATE NOCASE")
        parameter.append(f"%{stadt}%")
    if name:
        bedingungen.append("name LIKE ? COLLATE NOCASE")
        parameter.append(f"%{name}%")

    with _db() as db:
        if lat is not None:
            umkreis_km = _clamp_umkreis(umkreis_km)
            lat_min, lat_max, lon_min, lon_max = _bbox(lat, lon, umkreis_km)
            bedingungen.append("lat BETWEEN ? AND ? AND lon BETWEEN ? AND ?")
            parameter += [lat_min, lat_max, lon_min, lon_max]
            zeilen = db.execute(
                f"SELECT * FROM restaurants WHERE {' AND '.join(bedingungen)}", parameter
            ).fetchall()
            treffer = _mit_distanz_sortiert(
                [dict(z) | {"_row": z} for z in zeilen], lat, lon, umkreis_km, limit
            )
            ergebnisse = [
                _restaurant_dict(e["_row"]) | {"distanz_km": e["distanz_km"]} for e in treffer
            ]
        else:
            zeilen = db.execute(
                f"SELECT * FROM restaurants WHERE {' AND '.join(bedingungen)} "
                "ORDER BY score DESC, name LIMIT ?",
                parameter + [limit],
            ).fetchall()
            ergebnisse = [_restaurant_dict(z) for z in zeilen]
    return _antwort(ergebnisse)


@mcp.tool()
def suche_orte(
    art: str,
    lat: float,
    lon: float,
    umkreis_km: float = 5.0,
    nur_barrierefrei: bool = True,
    limit: int = 20,
) -> dict:
    """Sucht barrierefreie Orte im Umkreis: Behindertenparkplätze, Toiletten oder Hotels.

    Umfasst ~106.000 Behindertenparkplätze, ~31.000 barrierefreie öffentliche Toiletten
    und ~9.000 rollstuhlgerechte Hotels aus OpenStreetMap (DACH).

    Args:
        art: "parkplatz", "toilette" oder "hotel".
        lat: Breitengrad des Suchmittelpunkts.
        lon: Längengrad des Suchmittelpunkts.
        umkreis_km: Suchradius in km (max. 100).
        nur_barrierefrei: Nur Einträge mit Eignung "barrierefrei" (sonst auch "eingeschraenkt").
        limit: Maximale Trefferzahl (max. 50).
    """
    art = art.strip().lower()
    if art not in ("parkplatz", "toilette", "hotel"):
        return {"fehler": "art muss 'parkplatz', 'toilette' oder 'hotel' sein."}
    limit = _clamp_limit(limit)
    umkreis_km = _clamp_umkreis(umkreis_km)
    lat_min, lat_max, lon_min, lon_max = _bbox(lat, lon, umkreis_km)

    sql = "SELECT * FROM orte WHERE art = ? AND lat BETWEEN ? AND ? AND lon BETWEEN ? AND ?"
    parameter = [art, lat_min, lat_max, lon_min, lon_max]
    if nur_barrierefrei:
        sql += " AND eignung = 'barrierefrei'"
    with _db() as db:
        zeilen = db.execute(sql, parameter).fetchall()
    treffer = _mit_distanz_sortiert(
        [dict(z) | {"_row": z} for z in zeilen], lat, lon, umkreis_km, limit
    )
    ergebnisse = [_ort_dict(e["_row"]) | {"distanz_km": e["distanz_km"]} for e in treffer]
    return _antwort(ergebnisse)


@mcp.tool()
def naechste_toilette(lat: float, lon: float) -> dict:
    """Findet die nächstgelegenen barrierefreien öffentlichen Toiletten (bis 25 km Umkreis).

    Kurzform von suche_orte(art="toilette") – liefert die 5 nächsten Treffer.

    Args:
        lat: Breitengrad des Standorts.
        lon: Längengrad des Standorts.
    """
    return suche_orte(art="toilette", lat=lat, lon=lon, umkreis_km=25.0, limit=5)


@mcp.tool()
def suche_unterkuenfte(
    region: str | None = None,
    text: str | None = None,
    typ: str | None = None,
    personen: int | None = None,
    haustier_erlaubt: bool = False,
    lat: float | None = None,
    lon: float | None = None,
    umkreis_km: float = 50.0,
    limit: int = 10,
) -> dict:
    """Sucht redaktionell geprüfte rollstuhlgerechte Unterkünfte (~3.500 Einträge, DACH).

    Jede Unterkunft wurde anhand der Website auf Pflichtkriterien geprüft (stufenloser
    Zugang, befahrbare Dusche, Türbreiten, unterfahrbares Waschbecken …). `score` (0–10)
    bewertet die Belegbarkeit der Barrierefreiheit; `begruendung` (über details-Tool)
    erklärt die Einstufung.

    Args:
        region: Regionsname, Teilstring (z. B. "Nordsee", "Allgäu", "Bodensee").
        text: Volltextsuche in Titel und Highlights.
        typ: "hotel", "ferienhaus", "ferienwohnung" oder "sonstiges".
        personen: Mindestanzahl Personen (filtert nur Einträge mit bekannter Kapazität).
        haustier_erlaubt: Nur Unterkünfte, die Haustiere ausdrücklich erlauben.
        lat: Optional: Breitengrad für Umkreissuche.
        lon: Optional: Längengrad für Umkreissuche.
        umkreis_km: Suchradius in km bei Umkreissuche (max. 100).
        limit: Maximale Trefferzahl (max. 50).
    """
    limit = _clamp_limit(limit)
    bedingungen, parameter = ["geeignet = 1"], []
    if region:
        bedingungen.append("region LIKE ? COLLATE NOCASE")
        parameter.append(f"%{region}%")
    if text:
        bedingungen.append("(titel LIKE ? COLLATE NOCASE OR highlights LIKE ? COLLATE NOCASE)")
        parameter += [f"%{text}%", f"%{text}%"]
    if typ:
        bedingungen.append("typ = ?")
        parameter.append(typ.strip().lower())
    if personen:
        bedingungen.append("personen_max >= ?")
        parameter.append(int(personen))
    if haustier_erlaubt:
        bedingungen.append("haustier = 'ja'")

    with _db() as db:
        if lat is not None and lon is not None:
            umkreis_km = _clamp_umkreis(umkreis_km)
            lat_min, lat_max, lon_min, lon_max = _bbox(lat, lon, umkreis_km)
            bedingungen.append("lat BETWEEN ? AND ? AND lon BETWEEN ? AND ?")
            parameter += [lat_min, lat_max, lon_min, lon_max]
            zeilen = db.execute(
                f"SELECT * FROM unterkuenfte WHERE {' AND '.join(bedingungen)}", parameter
            ).fetchall()
            treffer = _mit_distanz_sortiert(
                [dict(z) | {"_row": z} for z in zeilen], lat, lon, umkreis_km, limit
            )
            ergebnisse = [
                _unterkunft_dict(e["_row"]) | {"distanz_km": e["distanz_km"]} for e in treffer
            ]
        else:
            zeilen = db.execute(
                f"SELECT * FROM unterkuenfte WHERE {' AND '.join(bedingungen)} "
                "ORDER BY score DESC, titel LIMIT ?",
                parameter + [limit],
            ).fetchall()
            ergebnisse = [_unterkunft_dict(z) for z in zeilen]
    return _antwort(ergebnisse)


@mcp.tool()
def details(id: str) -> dict:
    """Liefert den vollständigen Datensatz zu einem Treffer.

    Args:
        id: Die `id` eines Restaurants oder Ortes (z. B. "osm-node-123") oder die `url`
            einer Unterkunft.
    """
    ergebnisse = []
    with _db() as db:
        z = db.execute("SELECT * FROM restaurants WHERE id = ?", (id,)).fetchone()
        if z:
            ergebnisse.append({"typ": "restaurant"} | _restaurant_dict(z, mit_details=True))
        # dieselbe OSM-Id kann zusätzlich als Ort geführt sein (z. B. Toilette im Restaurant)
        z = db.execute("SELECT * FROM orte WHERE id = ?", (id,)).fetchone()
        if z:
            ergebnisse.append({"typ": "ort"} | _ort_dict(z))
        z = db.execute("SELECT * FROM unterkuenfte WHERE url = ?", (id,)).fetchone()
        if z:
            ergebnisse.append({"typ": "unterkunft"} | _unterkunft_dict(z, mit_details=True))
    if not ergebnisse:
        return {"fehler": f"Kein Eintrag mit id/url {id!r} gefunden."}
    return _antwort(ergebnisse)


def _osm_url(id_: str) -> str:
    """Baut aus einer id wie 'osm-node-123' den OSM-Link."""
    teile = id_.split("-", 2)
    if len(teile) == 3 and teile[0] == "osm":
        return f"https://www.openstreetmap.org/{teile[1]}/{teile[2]}"
    return ""


@mcp.tool()
def search(query: str) -> dict:
    """Freitext-Suche über alle Datensätze – für ChatGPT-Deep-Research-Konnektoren.

    Durchsucht Restaurants (Name, Stadt, Adresse), Orte (Name) und Unterkünfte
    (Titel, Region, Highlights) mit demselben Suchbegriff und liefert bis zu 15
    gemischte Treffer im ChatGPT-Standard-Format `{results: [{id, title, url}]}`.

    Für gezielte Umkreis-/Kriteriensuchen sind die spezialisierten Tools
    (`suche_restaurants`, `naechste_toilette`, `suche_unterkuenfte` …) präziser –
    dieses Tool ist der universelle Freitext-Einstieg.

    Args:
        query: Suchbegriff, z. B. „Café Freiburg" oder „Ferienhaus Nordsee".
    """
    q = f"%{query.strip()}%"
    if len(query.strip()) < 2:
        return {"results": []}
    ergebnisse = []
    with _db() as db:
        for z in db.execute(
            "SELECT id, name, stadt, adresse, zugang, wc, score FROM restaurants "
            "WHERE name LIKE ? COLLATE NOCASE OR stadt LIKE ? COLLATE NOCASE OR adresse LIKE ? COLLATE NOCASE "
            "ORDER BY score DESC LIMIT 6",
            (q, q, q),
        ):
            ort = z["stadt"] or z["adresse"] or ""
            ergebnisse.append({
                "id": z["id"],
                "title": f"{z['name']}{' – ' + ort if ort else ''} (Restaurant)",
                "url": _osm_url(z["id"]),
            })
        for z in db.execute(
            "SELECT id, art, name, eignung FROM orte WHERE name LIKE ? COLLATE NOCASE "
            "AND eignung = 'barrierefrei' LIMIT 5",
            (q,),
        ):
            ergebnisse.append({
                "id": z["id"],
                "title": f"{z['name'] or z['art'].capitalize()} ({z['art']})",
                "url": _osm_url(z["id"]),
            })
        for z in db.execute(
            "SELECT url, titel, region, typ, score FROM unterkuenfte "
            "WHERE geeignet = 1 AND (titel LIKE ? COLLATE NOCASE OR region LIKE ? COLLATE NOCASE OR highlights LIKE ? COLLATE NOCASE) "
            "ORDER BY score DESC LIMIT 4",
            (q, q, q),
        ):
            ergebnisse.append({
                "id": z["url"],
                "title": f"{z['titel']}{' – ' + z['region'] if z['region'] else ''} (Unterkunft)",
                "url": z["url"],
            })
    return {"results": ergebnisse}


@mcp.tool()
def fetch(id: str) -> dict:
    """Liefert den vollständigen Datensatz zu einer id – für ChatGPT-Deep-Research.

    ChatGPT ruft dieses Tool mit einer id aus einem vorherigen `search`-Ergebnis
    auf. Antwortformat entspricht dem Standard `{id, title, text, url, metadata}`.

    Args:
        id: Die id aus einem `search`-Treffer (z. B. „osm-node-…" oder eine URL).
    """
    with _db() as db:
        z = db.execute("SELECT * FROM restaurants WHERE id = ?", (id,)).fetchone()
        if z:
            zeilen = [
                f"# {z['name']}",
                f"**Adresse:** {z['adresse'] or (z['stadt'] or 'unbekannt')}",
                f"**Zugang:** {z['zugang']}  ·  **WC:** {z['wc']}",
                f"**Score (0–7, höher = besser):** {z['score']}",
            ]
            if z["oeffnungszeiten"]:
                zeilen.append(f"**Öffnungszeiten:** {z['oeffnungszeiten']}")
            zeilen.append(f"**Quelle:** {z['quelle']}  ·  Koordinaten: {z['lat']}, {z['lon']}")
            return {"id": z["id"], "title": z["name"], "url": _osm_url(z["id"]),
                    "text": "\n".join(zeilen), "metadata": {"typ": "restaurant"}}
        z = db.execute("SELECT * FROM orte WHERE id = ?", (id,)).fetchone()
        if z:
            kzn = ", ".join(k["text"] for k in json.loads(z["kennzeichnungen"] or "[]"))
            det = " · ".join(json.loads(z["details"] or "[]"))
            zeilen = [
                f"# {z['name'] or z['art'].capitalize()}",
                f"**Art:** {z['art']}  ·  **Eignung:** {z['eignung']}",
                f"**Koordinaten:** {z['lat']}, {z['lon']}",
            ]
            if kzn: zeilen.append(f"**Merkmale:** {kzn}")
            if det: zeilen.append(f"**Details:** {det}")
            return {"id": z["id"], "title": z["name"] or z["art"], "url": _osm_url(z["id"]),
                    "text": "\n".join(zeilen), "metadata": {"typ": "ort", "art": z["art"]}}
        z = db.execute("SELECT * FROM unterkuenfte WHERE url = ?", (id,)).fetchone()
        if z:
            zeilen = [
                f"# {z['titel']}",
                f"**Typ:** {z['typ']}  ·  **Region:** {z['region'] or '—'}",
                f"**Score (0–10, höher = besser):** {z['score']}",
            ]
            if z["personen_max"]: zeilen.append(f"**Personen (max):** {z['personen_max']}")
            if z["schlafzimmer"]: zeilen.append(f"**Schlafzimmer:** {z['schlafzimmer']}")
            if z["haustier"]: zeilen.append(f"**Haustier erlaubt:** {z['haustier']}")
            if z["highlights"]: zeilen.append(f"\n**Highlights:** {z['highlights']}")
            if z["begruendung"]: zeilen.append(f"\n**Redaktionsbegründung:** {z['begruendung']}")
            zeilen.append(f"\n**Website:** {z['url']}  ·  **Gesehen am:** {z['gesehen_am']}")
            return {"id": z["url"], "title": z["titel"], "url": z["url"],
                    "text": "\n".join(zeilen), "metadata": {"typ": "unterkunft"}}
    return {"id": id, "title": "Nicht gefunden", "url": "", "text": f"Kein Eintrag mit id {id!r} gefunden.", "metadata": {}}


@mcp.tool()
def statistik() -> dict:
    """Übersicht über den Datenbestand: Anzahl Einträge je Datensatz und Kategorie."""
    with _db() as db:
        return {
            "restaurants": db.execute("SELECT COUNT(*) FROM restaurants").fetchone()[0],
            "restaurants_stufenlos": db.execute(
                "SELECT COUNT(*) FROM restaurants WHERE zugang='stufenlos'"
            ).fetchone()[0],
            "restaurants_mit_barrierefreiem_wc": db.execute(
                "SELECT COUNT(*) FROM restaurants WHERE wc='barrierefrei'"
            ).fetchone()[0],
            "orte_je_art": dict(
                db.execute("SELECT art, COUNT(*) FROM orte GROUP BY art").fetchall()
            ),
            "unterkuenfte_geeignet": db.execute(
                "SELECT COUNT(*) FROM unterkuenfte WHERE geeignet=1"
            ).fetchone()[0],
            "abdeckung": "Deutschland, Österreich, Schweiz",
            "hinweis": ATTRIBUTION,
        }


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--transport",
        choices=["streamable-http", "stdio"],
        default="streamable-http",
    )
    args = parser.parse_args()
    if not os.path.exists(DB_PFAD):
        raise SystemExit(
            f"Datenbank {DB_PFAD} fehlt – zuerst `python build_db.py` (oder --download) ausführen."
        )
    if args.transport == "stdio":
        mcp.run(transport="stdio")
    else:
        # Zustandslos + JSON-Antworten: einfach hinter nginx zu betreiben, kein Sitzungs-Zustand.
        mcp.run(
            transport="streamable-http",
            host=os.environ.get("MCP_HOST", "127.0.0.1"),
            port=int(os.environ.get("MCP_PORT", "8765")),
            stateless_http=True,
            json_response=True,
        )


if __name__ == "__main__":
    main()
