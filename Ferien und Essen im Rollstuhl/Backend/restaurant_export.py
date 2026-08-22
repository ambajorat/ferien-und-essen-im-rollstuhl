#!/usr/bin/env python3
"""
Restaurant-Export für den „Essen im Rollstuhl"-Tab: bundesweit alle barrierefrei
getaggten Gastro-Orte (wheelchair=yes|limited) aus OpenStreetMap → eine kompakte
JSON-Datei im exakten `Restaurant`-Format der App. Die App lädt diese Datei einmal
und filtert den Umkreis lokal – kein Live-Overpass mehr für den Standardfall.

Nur Standardbibliothek. Aufruf:
    python3 restaurant_export.py                 # DE, gekachelt → barrierefreie-restaurants.json
    python3 restaurant_export.py --laender DE,AT
    python3 restaurant_export.py --no-cache

Datenlizenz: ODbL – Attribution „© OpenStreetMap-Mitwirkende" (in der App vorhanden).

WICHTIG: Das Mapping unten muss zu Models/Restaurant.swift (Restaurant.aus) passen.
Der App-Standardfilter ist `[amenity~...][wheelchair~yes|limited]`; genau diese
Menge bilden wir ab. „auch ungeprüfte" (ungetaggte) bleibt Live-Overpass.
"""
from __future__ import annotations
import argparse, json, sys, time, urllib.parse, urllib.request
from pathlib import Path

HIER = Path(__file__).resolve().parent
CACHE_DIR = HIER / ".cache-restaurants"
OUT = HIER / "barrierefreie-restaurants.json"

SERVER = [
    "https://overpass-api.de/api/interpreter",
    "https://overpass.kumi.systems/api/interpreter",
    "https://overpass.private.coffee/api/interpreter",
]
UA = "FerienUndEssenImRollstuhl/1.0 (ploetzlich-querschnitt.de)"
GASTRO = "restaurant|cafe|fast_food|bar|biergarten|pub|ice_cream"

COUNTRY_BBOX = {
    "DE": (47.2, 5.8, 55.1, 15.1),
    "AT": (46.3, 9.5, 49.1, 17.2),
    "CH": (45.8, 5.9, 47.9, 10.5),
}
CELL = 1.0
FEHLENDE_KACHELN = []   # Boxen ohne jeden Stand (weder Overpass noch Kachel-Cache)
CACHE_TTL_H = 24 * 8   # etwas mehr als eine Woche (wöchentlicher Lauf)


# ---- Overpass (gekachelt, Cache, Server-Race) ---------------------------

def _tiles(bbox, cell):
    s, w, n, o = bbox
    lat = s
    while lat < n:
        lon = w
        while lon < o:
            yield (round(lat, 4), round(lon, 4),
                   round(min(lat + cell, n), 4), round(min(lon + cell, o), 4))
            lon += cell
        lat += cell


def _fetch_tile(s, w, n, o, server_reihe=None):
    umkreis = f"{s},{w},{n},{o}"
    query = (
        f'[out:json][timeout:90];('
        f'nwr["amenity"~"{GASTRO}"]["wheelchair"~"yes|limited"]({umkreis});'
        f');out center tags;')
    body = ("data=" + urllib.parse.quote(query)).encode()
    letzter = None
    for url in (server_reihe or SERVER):
        try:
            req = urllib.request.Request(url, data=body, headers={"User-Agent": UA})
            with urllib.request.urlopen(req, timeout=120) as resp:
                return json.load(resp).get("elements", [])
        except Exception as e:
            letzter = e
            time.sleep(2)
    raise RuntimeError(str(letzter))


def _cache_file(iso):
    return CACHE_DIR / f"rest-{iso}.json"


def _cache_read(iso, ttl_h):
    f = _cache_file(iso)
    if not f.exists():
        return None, False
    try:
        els = json.loads(f.read_text())
    except Exception:
        return None, False
    frisch = (time.time() - f.stat().st_mtime) / 3600 <= ttl_h
    return els, frisch


def overpass(iso, cell, use_cache, ttl_h):
    if use_cache:
        els, frisch = _cache_read(iso, ttl_h)
        if frisch:
            print(f"   {iso}: aus Cache ({len(els)} Elemente)", flush=True)
            return els
    bbox = COUNTRY_BBOX[iso]
    kacheln = list(_tiles(bbox, cell))
    tile_dir = CACHE_DIR / "kacheln"
    tile_dir.mkdir(parents=True, exist_ok=True)
    nach_id, fehler, ersetzt = {}, 0, 0
    fehlend = []
    import threading
    from concurrent.futures import ThreadPoolExecutor
    lock = threading.Lock()
    fertig = [0]

    def hole(s, w, n, o, reihe, tiefe=0):
        """Kachel holen; bei Fehlschlag einmal in 4 Teilkacheln zerlegen (kleinere
        Anfragen schaffen es bei überlastetem Overpass meist noch)."""
        try:
            return _fetch_tile(s, w, n, o, reihe)
        except Exception as e:
            if tiefe >= 1:
                raise
            mitte_lat, mitte_lon = round((s + n) / 2, 4), round((w + o) / 2, 4)
            teile = [(s, w, mitte_lat, mitte_lon), (s, mitte_lon, mitte_lat, o),
                     (mitte_lat, w, n, mitte_lon), (mitte_lat, mitte_lon, n, o)]
            out = []
            for ts, tw, tn, to in teile:
                time.sleep(0.5)
                out.extend(hole(ts, tw, tn, to, reihe, tiefe + 1))
            return out

    def arbeite(args):
        i, (s, w, n, o) = args
        worker = threading.current_thread().name
        k = int(worker.rsplit("_", 1)[-1]) % len(SERVER) if "_" in worker else 0
        reihe = SERVER[k:] + SERVER[:k]            # jeder Worker „gehört" zu einem Server
        tf = tile_dir / f"{iso}-{s}-{w}.json"
        try:
            els_k = hole(s, w, n, o, reihe)
            tf.write_text(json.dumps(els_k))
            quelle = "live"
        except Exception as e:
            if tf.exists():
                els_k = json.loads(tf.read_text()); quelle = "cache"
                print(f"   {iso} Kachel {i}/{len(kacheln)}: {e} -> alter Stand ({len(els_k)})", flush=True)
            else:
                els_k = []; quelle = "fehlt"
                print(f"   {iso} Kachel {i}/{len(kacheln)} FEHLT (kein Cache): {e}", flush=True)
        return i, els_k, quelle, (s, w, n, o)

    with ThreadPoolExecutor(max_workers=len(SERVER), thread_name_prefix="ov") as pool:
        for i, els_k, quelle, box in pool.map(arbeite, enumerate(kacheln, 1)):
            with lock:
                for el in els_k:
                    nach_id[f"{el['type']}/{el['id']}"] = el
                if quelle == "cache":
                    ersetzt += 1
                elif quelle == "fehlt":
                    fehler += 1; fehlend.append(box)
                fertig[0] += 1
                if fertig[0] % 10 == 0:
                    print(f"   {iso}: {fertig[0]}/{len(kacheln)} Kacheln, bisher {len(nach_id)} Objekte", flush=True)
    if ersetzt:
        print(f"   {iso}: {ersetzt} Kacheln aus Kachel-Cache übernommen", flush=True)
    els = list(nach_id.values())
    if fehler == 0:
        CACHE_DIR.mkdir(exist_ok=True)
        _cache_file(iso).write_text(json.dumps(els))
    elif not els:
        alt, _ = _cache_read(iso, 1e9)
        if alt is not None:
            print(f"   {iso}: alle Kacheln fehlgeschlagen → veralteter Cache ({len(alt)})", flush=True)
            return alt
    print(f"   {iso}: {len(els)} Objekte ({fehler} Kachel-Fehler)", flush=True)
    FEHLENDE_KACHELN.extend(fehlend)
    return els


# ---- Mapping OSM-Element → Restaurant (siehe Restaurant.aus in Restaurant.swift) ---

def _wc_status(tags):
    t = tags.get("wheelchair:toilets") or tags.get("toilets:wheelchair") or ""
    return {"yes": "barrierefrei", "limited": "eingeschraenkt", "no": "nein"}.get(t, "unbekannt")


def _zugang_status(tags):
    t = tags.get("wheelchair") or ""
    return {"yes": "stufenlos", "limited": "eingeschraenkt", "no": "nein"}.get(t, "unbekannt")


WC_PUNKTE = {"barrierefrei": 4, "eingeschraenkt": 2, "nein": 0, "unbekannt": 0}
ZG_PUNKTE = {"stufenlos": 3.0, "eingeschraenkt": 1.5, "nein": 0.0, "unbekannt": 0.0}


def _restaurant(el):
    tags = el.get("tags", {})
    name = tags.get("name")
    if not name:
        return None
    lat = el.get("lat") or el.get("center", {}).get("lat")
    lon = el.get("lon") or el.get("center", {}).get("lon")
    if lat is None or lon is None:
        return None
    wc = _wc_status(tags)
    zugang = _zugang_status(tags)
    # Score exakt wie Restaurant.aus: WC-Punkte + Zugangs-Punkte; nil nur wenn beides unbekannt.
    score = None if (wc == "unbekannt" and zugang == "unbekannt") else WC_PUNKTE[wc] + ZG_PUNKTE[zugang]
    adresse = " ".join(p for p in (tags.get("addr:street"), tags.get("addr:housenumber")) if p) or None
    # Kompakt: optionale nil-Felder (district/platz/notiz …) weglassen – Swift
    # dekodiert fehlende Optionals als nil. Pflichtfelder (z. B. stadt) bleiben immer.
    r = {
        "id": f"osm-{el['type']}-{el['id']}",
        "name": name,
        "stadt": tags.get("addr:city") or "",
        "lat": lat,
        "lon": lon,
        "quelle": "osm",
        "wc": wc,
        "zugang": zugang,
    }
    if score is not None:
        r["score"] = score
    if adresse:
        r["adresse"] = adresse
    # Öffnungszeiten roh (OSM opening_hours) – die App macht sie lesbar und
    # zeigt „jetzt geöffnet" (Oeffnungszeiten.swift), wie im Nähe-Tab.
    oz = (tags.get("opening_hours") or "").strip()
    if oz and len(oz) <= 200:
        r["oeffnungszeiten"] = oz
    return r


def main():
    try:
        sys.stdout.reconfigure(line_buffering=True)
    except Exception:
        pass
    ap = argparse.ArgumentParser()
    ap.add_argument("--laender", default="DE")
    ap.add_argument("--cell-grad", type=float, default=CELL)
    ap.add_argument("--no-cache", action="store_true")
    ap.add_argument("--cache-ttl-hours", type=float, default=CACHE_TTL_H)
    ap.add_argument("--vorher", help="zuletzt publizierter Feed: füllt Kacheln ohne jeden Stand auf")
    ap.add_argument("--zusatz", help="Zusatzquellen (quellen_export.py), werden gegen OSM dedupliziert eingemischt")
    args = ap.parse_args()
    laender = [x.strip().upper() for x in args.laender.split(",") if x.strip()]

    liste, gesehen = [], set()
    for iso in laender:
        print(f"→ {iso}: frage Overpass …", flush=True)
        for el in overpass(iso, args.cell_grad, not args.no_cache, args.cache_ttl_hours):
            r = _restaurant(el)
            if r and r["id"] not in gesehen:
                gesehen.add(r["id"])
                liste.append(r)

    if args.vorher and FEHLENDE_KACHELN:
        try:
            alt = json.loads(Path(args.vorher).read_text(encoding="utf-8"))
            ids = {x["id"] for x in liste}
            def in_box(x):
                return any(s <= x["lat"] <= n and w <= x["lon"] <= o for s, w, n, o in FEHLENDE_KACHELN)
            nachgefuellt = [x for x in alt if x["id"] not in ids and in_box(x)]
            liste.extend(nachgefuellt)
            print(f"   {len(nachgefuellt)} Einträge aus dem letzten Feed für {len(FEHLENDE_KACHELN)} fehlende Kacheln übernommen", flush=True)
        except Exception as e:
            print(f"   WARNUNG: --vorher nicht nutzbar: {e}", flush=True)
    if args.zusatz and Path(args.zusatz).exists():
        import math
        zusatz = json.loads(Path(args.zusatz).read_text(encoding="utf-8"))
        # Dubletten: ähnlicher Name + < 150 m zu einem OSM-Eintrag → OSM behält Vorrang
        def norm(n): return "".join(c for c in (n or "").lower() if c.isalnum())
        raster = {}
        for r in liste:
            raster.setdefault((round(r["lat"], 2), round(r["lon"], 2)), []).append(r)
        neu_z, dub = [], 0
        for z in zusatz:
            zn = norm(z["name"]); ist_dub = False
            for dy in (-0.01, 0, 0.01):
                for dx in (-0.01, 0, 0.01):
                    for r in raster.get((round(z["lat"] + dy, 2), round(z["lon"] + dx, 2)), []):
                        rn = norm(r["name"])
                        if rn and zn and (zn in rn or rn in zn) and \
                           math.hypot((r["lat"] - z["lat"]) * 111000, (r["lon"] - z["lon"]) * 70000) < 150:
                            ist_dub = True; break
                    if ist_dub: break
                if ist_dub: break
            if ist_dub: dub += 1
            else: neu_z.append(z)
        liste.extend(neu_z)
        print(f"   Zusatzquellen: {len(neu_z)} übernommen, {dub} Dubletten zu OSM übersprungen", flush=True)
    OUT.write_text(json.dumps(liste, ensure_ascii=False, separators=(",", ":")))
    mb = OUT.stat().st_size / 1e6
    print(f"\ngeschrieben: {OUT.name}  ({len(liste)} Restaurants, {mb:.1f} MB)")


if __name__ == "__main__":
    main()
