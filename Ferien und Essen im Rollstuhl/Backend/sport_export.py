#!/usr/bin/env python3
"""
Sportstätten-Export für den „In der Nähe"-Tab: Sportzentren, Sporthallen, Stadien,
Schwimmbäder, Fitnessstudios und Eisbahnen MIT Rollstuhl-Angabe (wheelchair=yes/
limited/designated) aus OpenStreetMap → barrierefreie-sport.json im exakten
`BarriereOrt`-Format der App (art = "sport").

BEWUSST EIGENE DATEI (nicht barrierefreie-orte.json): App-Versionen bis 2.4 dekodieren
die Orte-Datei strikt – ein unbekanntes `art` würde dort den ganzen Feed verwerfen.
Nur Versionen ab 2.4.1 laden zusätzlich diese Datei.

Nutzt die Kachel-/Cache-/Server-Logik aus poi_export.py (gleiches Verzeichnis).

    python3 sport_export.py --laender DE,AT,CH
    python3 sport_export.py --laender DE --no-cache

Datenlizenz: ODbL – „© OpenStreetMap-Mitwirkende" (in der App vorhanden).
WICHTIG: Mapping muss zu Models/BarriereOrt.swift (BarriereOrt.sport) passen.
"""
from __future__ import annotations
import argparse, collections, json, sys, time, urllib.parse, urllib.request
from pathlib import Path

import poi_export as pe

HIER = Path(__file__).resolve().parent
OUT = HIER / "barrierefreie-sport.json"

# Eigener Cache – NICHT mit den POI-Kacheln mischen.
pe.CACHE_DIR = HIER / ".cache-sport"

LEISURE = {
    "sports_centre": "Sportzentrum",
    "sports_hall": "Sporthalle",
    "stadium": "Stadion",
    "swimming_pool": "Schwimmbad",
    "fitness_centre": "Fitnessstudio",
    "ice_rink": "Eisbahn",
}
SPORT_DE = {
    "soccer": "Fußball", "swimming": "Schwimmen", "tennis": "Tennis", "fitness": "Fitness",
    "multi": "Mehrzweck", "basketball": "Basketball", "handball": "Handball",
    "volleyball": "Volleyball", "athletics": "Leichtathletik", "ice_skating": "Eislauf",
    "ice_hockey": "Eishockey", "gymnastics": "Turnen", "climbing": "Klettern",
    "equestrian": "Reiten", "table_tennis": "Tischtennis", "badminton": "Badminton",
    "boxing": "Boxen", "yoga": "Yoga", "bowling": "Bowling", "10pin": "Bowling",
    "squash": "Squash", "shooting": "Schießen", "rowing": "Rudern", "canoe": "Kanu",
    "sailing": "Segeln", "dance": "Tanz", "martial_arts": "Kampfsport", "judo": "Judo",
    "karate": "Karate", "golf": "Golf", "skateboard": "Skaten", "bouldering": "Bouldern",
    "archery": "Bogenschießen", "wheelchair_basketball": "Rollstuhlbasketball",
    "wheelchair_rugby": "Rollstuhlrugby", "boccia": "Boccia", "billiards": "Billard",
    "american_football": "American Football", "hockey": "Hockey", "field_hockey": "Hockey",
    "aquatics": "Wassersport", "diving": "Tauchen", "fencing": "Fechten",
}


def _fetch_tile(s, w, n, o, server_reihe=None):
    box = f"{s},{w},{n},{o}"
    arten = "|".join(LEISURE)
    query = (f'[out:json][timeout:90];'
             f'nwr["leisure"~"^({arten})$"]["wheelchair"~"^(yes|limited|designated)$"]({box});'
             f'out center tags;')
    body = ("data=" + urllib.parse.quote(query)).encode()
    letzter = None
    for url in (server_reihe or pe.SERVER):
        try:
            req = urllib.request.Request(url, data=body, headers={"User-Agent": pe.UA})
            with urllib.request.urlopen(req, timeout=120) as resp:
                return json.load(resp).get("elements", [])
        except Exception as e:
            letzter = e
            time.sleep(2)
    raise RuntimeError(str(letzter))


pe._fetch_tile = _fetch_tile   # overpass() ruft die Modul-Funktion → unsere Abfrage


def _sportarten(tags):
    roh = [x.strip() for x in (tags.get("sport") or "").split(";") if x.strip()]
    namen = []
    for s in roh:
        n = SPORT_DE.get(s, s.replace("_", " ").capitalize())
        if n not in namen:
            namen.append(n)
    return namen[:4]


def _adresse(tags):
    strasse = f'{tags.get("addr:street", "")} {tags.get("addr:housenumber", "")}'.strip()
    ort = f'{tags.get("addr:postcode", "")} {tags.get("addr:city", "")}'.strip()
    return ", ".join(t for t in (strasse, ort) if t)


def sport_ort(el):
    tags = el.get("tags", {})
    lat = el.get("lat") or el.get("center", {}).get("lat")
    lon = el.get("lon") or el.get("center", {}).get("lon")
    if lat is None or lon is None:
        return None
    leisure = tags.get("leisure", "")
    typ = LEISURE.get(leisure)
    roll = tags.get("wheelchair")
    if not typ or roll not in ("yes", "limited", "designated"):
        return None
    if tags.get("access") in ("private", "no"):
        return None
    name = (tags.get("name") or "").strip()
    # Unbenannte Becken/Studios sind fast immer private Gartenpools o. Ä.
    if not name and leisure in ("swimming_pool", "fitness_centre"):
        return None

    marken = [{"text": typ, "stil": "neutral"}]
    sp = _sportarten(tags)
    if sp:
        marken.append({"text": ", ".join(sp), "stil": "neutral"})
    wc = tags.get("toilets:wheelchair") or tags.get("wheelchair:toilets")
    if wc == "yes":
        marken.append({"text": "Rolli-WC", "stil": "gut"})
    g = pe._gebuehr(tags)
    if g:
        marken.append(g)

    details = []
    beschr = (tags.get("wheelchair:description:de") or tags.get("wheelchair:description") or "").strip()
    if beschr:
        details.append(beschr)
    a = _adresse(tags)
    if a:
        details.append(a)
    z = (tags.get("opening_hours") or "").strip()
    if z:
        details.append(z)
    op = (tags.get("operator") or "").strip()
    if op and op != name:
        details.append(op)

    return dict(id=f"osm-{el['type']}-{el['id']}", art="sport", name=name or typ,
                lat=lat, lon=lon, eignung=pe._eignung(roll),
                kennzeichnungen=marken, details=details)


def _norm_name(s):
    s = (s or "").lower()
    for w in ("sportzentrum ", "sporthalle ", "schwimmbad ", "hallenbad ", "freibad ",
              "stadion ", "fitnessstudio ", "sportplatz "):
        s = s.replace(w, "")
    return " ".join(s.split())


def _ohne_dubletten(zusatz, basis):
    """Zusatz-Einträge ohne OSM-Dublette (< 150 m und ähnlicher Name)."""
    def dist(a, b):
        import math
        x = (b["lon"] - a["lon"]) * math.cos(math.radians((a["lat"] + b["lat"]) / 2)) * 111_320
        y = (b["lat"] - a["lat"]) * 110_540
        return (x * x + y * y) ** 0.5
    raster = {}
    for o in basis:
        raster.setdefault((round(o["lat"], 2), round(o["lon"], 2)), []).append(o)
    neu = []
    for z in zusatz:
        if z.get("art") != "sport":
            continue
        zelle = (round(z["lat"], 2), round(z["lon"], 2))
        kandidaten = [o for dy in (-0.01, 0, 0.01) for dx in (-0.01, 0, 0.01)
                      for o in raster.get((round(zelle[0] + dy, 2), round(zelle[1] + dx, 2)), [])]
        zn = _norm_name(z["name"])
        doppelt = any(dist(z, o) < 150 and
                      (zn in _norm_name(o["name"]) or _norm_name(o["name"]) in zn)
                      for o in kandidaten if _norm_name(o["name"]) and zn)
        if not doppelt:
            neu.append(z)
    return neu


def main():
    try:
        sys.stdout.reconfigure(line_buffering=True)
    except Exception:
        pass
    ap = argparse.ArgumentParser()
    ap.add_argument("--laender", default="DE,AT,CH")
    ap.add_argument("--cell-grad", type=float, default=pe.CELL)
    ap.add_argument("--no-cache", action="store_true")
    ap.add_argument("--cache-ttl-hours", type=float, default=pe.CACHE_TTL_H)
    ap.add_argument("--vorher", help="zuletzt publizierter Feed: füllt Kacheln ohne jeden Stand auf")
    ap.add_argument("--zusatz", help="quellen-sport.json (accessibility.cloud) einmischen, Dubletten gegen OSM raus")
    args = ap.parse_args()
    laender = [x.strip().upper() for x in args.laender.split(",") if x.strip()]

    orte, gesehen = [], set()
    for iso in laender:
        print(f"→ {iso}: frage Overpass (Sport) …", flush=True)
        for el in pe.overpass(iso, args.cell_grad, not args.no_cache, args.cache_ttl_hours):
            o = sport_ort(el)
            if o and o["id"] not in gesehen:
                gesehen.add(o["id"])
                orte.append(o)

    if args.vorher and pe.FEHLENDE_KACHELN:
        try:
            alt = json.loads(Path(args.vorher).read_text(encoding="utf-8"))
            ids = {x["id"] for x in orte}
            in_box = lambda x: any(s <= x["lat"] <= n and w <= x["lon"] <= o
                                   for s, w, n, o in pe.FEHLENDE_KACHELN)
            nach = [x for x in alt if x["id"] not in ids and in_box(x)]
            orte.extend(nach)
            print(f"   {len(nach)} Einträge aus dem letzten Feed nachgefüllt", flush=True)
        except Exception as e:
            print(f"   WARNUNG: --vorher nicht nutzbar: {e}", flush=True)

    if args.zusatz:
        try:
            zusatz = json.loads(Path(args.zusatz).expanduser().read_text(encoding="utf-8"))
            vorher_n = len(orte)
            orte.extend(_ohne_dubletten(zusatz, orte))
            print(f"   Zusatzquellen: {len(orte) - vorher_n} von {len(zusatz)} übernommen "
                  f"(Rest Dubletten zu OSM)", flush=True)
        except Exception as e:
            print(f"   WARNUNG: --zusatz nicht nutzbar: {e}", flush=True)

    OUT.write_text(json.dumps(orte, ensure_ascii=False, separators=(",", ":")))
    e = collections.Counter(o["eignung"] for o in orte)
    print(f"\ngeschrieben: {OUT.name}  ({len(orte)} Sportstätten, "
          f"{OUT.stat().st_size / 1e6:.1f} MB)  {dict(e)}")


if __name__ == "__main__":
    main()
