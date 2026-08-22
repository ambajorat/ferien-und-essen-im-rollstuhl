#!/usr/bin/env python3
"""
POI-Export für den „In der Nähe"-Tab: barrierefreie Toiletten, Behindertenparkplätze
und Hotels bundesweit aus OpenStreetMap → eine kompakte JSON-Datei im exakten
`BarriereOrt`-Format der App. Die App lädt diese Datei einmal und filtert den
Umkreis lokal – kein Live-Overpass mehr zur Laufzeit.

Nur Standardbibliothek. Aufruf:
    python3 poi_export.py                 # DE, gekachelt → barrierefreie-orte.json
    python3 poi_export.py --laender DE,AT
    python3 poi_export.py --no-cache

Datenlizenz: ODbL – Attribution „© OpenStreetMap-Mitwirkende" (in der App vorhanden).

WICHTIG: Das Mapping unten muss zu Models/BarriereOrt.swift (BarriereOrt.aus) passen.
"""
from __future__ import annotations
import argparse, json, math, re, sys, time, urllib.parse, urllib.request
from pathlib import Path

HIER = Path(__file__).resolve().parent
CACHE_DIR = HIER / ".cache-poi"
OUT = HIER / "barrierefreie-orte.json"

SERVER = [
    "https://overpass-api.de/api/interpreter",
    "https://overpass.kumi.systems/api/interpreter",
    "https://overpass.private.coffee/api/interpreter",
]
UA = "FerienUndEssenImRollstuhl/1.0 (ploetzlich-querschnitt.de)"
GASTRO = "restaurant|cafe|fast_food|bar|biergarten|pub|ice_cream"
HOTEL = "hotel|guest_house|hostel|motel|resort"

COUNTRY_BBOX = {
    "DE": (47.2, 5.8, 55.1, 15.1),
    "AT": (46.3, 9.5, 49.1, 17.2),
    "CH": (45.8, 5.9, 47.9, 10.5),
}
CELL = 1.0
FEHLENDE_KACHELN = []   # Boxen ohne jeden Stand (weder Overpass noch Kachel-Cache)
CACHE_TTL_H = 24 * 8   # etwas mehr als ein Woche (wöchentlicher Lauf)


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
        f'nwr["amenity"="toilets"]["wheelchair"~"yes|limited"]({umkreis});'
        f'nwr["amenity"~"{GASTRO}"]["wheelchair:toilets"~"yes|limited"]({umkreis});'
        f'nwr["amenity"~"{GASTRO}"]["toilets:wheelchair"~"yes|limited"]({umkreis});'
        f'nwr["amenity"="parking"]["capacity:disabled"]({umkreis});'
        f'nwr["amenity"="parking"]["wheelchair"~"yes|designated"]({umkreis});'
        f'nwr["amenity"="parking_space"]["parking_space"="disabled"]({umkreis});'
        f'nwr["amenity"="parking_space"]["wheelchair"="designated"]({umkreis});'
        f'nwr["tourism"~"{HOTEL}"]["wheelchair"~"yes|limited"]({umkreis});'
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
    return CACHE_DIR / f"poi-{iso}.json"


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


# ---- Mapping OSM-Element → BarriereOrt (siehe BarriereOrt.swift) ---------

GASTRO_SET = set(GASTRO.split("|"))
HOTEL_SET = set(HOTEL.split("|"))
HOTEL_LABEL = {"guest_house": "Pension", "hostel": "Hostel", "motel": "Motel", "resort": "Resort"}


def _eignung(tag):
    return {"yes": "barrierefrei", "designated": "barrierefrei",
            "limited": "eingeschraenkt"}.get(tag, "unbekannt")


def _gebuehr(tags):
    f = tags.get("fee")
    if f in ("yes", "some"):
        return {"text": "kostenpflichtig", "stil": "warnung"}
    if f == "no":
        return {"text": "kostenlos", "stil": "gut"}
    return None


def _zusatz(tags):
    d = []
    if tags.get("changing_table") == "yes":
        d.append("Wickeltisch")
    z = (tags.get("opening_hours") or "").strip()
    if z:
        d.append(z)
    return d


def _ort(el):
    tags = el.get("tags", {})
    lat = el.get("lat") or el.get("center", {}).get("lat")
    lon = el.get("lon") or el.get("center", {}).get("lon")
    if lat is None or lon is None:
        return None
    oid = f"osm-{el['type']}-{el['id']}"
    amenity = tags.get("amenity", "")

    if amenity == "toilets":
        roll = tags.get("wheelchair")
        if roll not in ("yes", "limited"):
            return None
        euro = tags.get("centralkey") == "eurokey" or tags.get("access") == "key" \
            or tags.get("toilets:access") == "key"
        marken = [{"text": "Euro-Schlüssel", "stil": "warnung"} if euro
                  else {"text": "öffentlich", "stil": "gut"}]
        g = _gebuehr(tags)
        if g and not euro:
            marken.append(g)
        return dict(id=oid, art="toilette", name=tags.get("name") or "Öffentliche Toilette",
                    lat=lat, lon=lon, eignung=_eignung(roll),
                    kennzeichnungen=marken, details=_zusatz(tags))

    if amenity in GASTRO_SET:
        wc = tags.get("wheelchair:toilets") or tags.get("toilets:wheelchair")
        if wc not in ("yes", "limited"):
            return None
        return dict(id=oid, art="toilette", name=tags.get("name") or "Restaurant",
                    lat=lat, lon=lon, eignung=_eignung(wc),
                    kennzeichnungen=[{"text": "im Restaurant", "stil": "neutral"}],
                    details=_zusatz(tags))

    if amenity in ("parking", "parking_space"):
        anzahl = tags.get("capacity:disabled")
        ist = (tags.get("parking_space") == "disabled" or tags.get("wheelchair") in ("designated", "yes")
               or (anzahl not in (None, "0", "no")))
        if not ist:
            return None
        parkhaus = tags.get("parking") in ("multi-storey", "underground")
        marken = []
        if parkhaus:
            marken.append({"text": "Parkhaus", "stil": "neutral"})
        g = _gebuehr(tags)
        if g:
            marken.append(g)
        details = []
        if anzahl and anzahl != "yes":
            details.append("1 Behindertenplatz" if anzahl == "1" else f"{anzahl} Behindertenplätze")
        z = (tags.get("opening_hours") or "").strip()
        if z:
            details.append(z)
        name = tags.get("name") or ("Parkhaus" if parkhaus else "Behindertenparkplatz")
        return dict(id=oid, art="parkplatz", name=name, lat=lat, lon=lon,
                    eignung="barrierefrei", kennzeichnungen=marken, details=details)

    tourism = tags.get("tourism", "")
    if tourism in HOTEL_SET:
        roll = tags.get("wheelchair")
        if roll not in ("yes", "limited"):
            return None
        typ = HOTEL_LABEL.get(tourism, "Hotel")
        marken = [{"text": typ, "stil": "neutral"}]
        m = re.match(r"\d+", tags.get("stars", "") or "")
        if m and int(m.group()) > 0:
            marken.append({"text": "★" * min(int(m.group()), 5), "stil": "gut"})
        details = []
        z = tags.get("rooms")
        if z and z.isdigit() and int(z) > 0:
            details.append(f"{int(z)} Zimmer")
        beschr = (tags.get("wheelchair:description:de") or tags.get("wheelchair:description") or "").strip()
        if beschr:
            details.append(beschr)
        return dict(id=oid, art="hotel", name=tags.get("name") or typ, lat=lat, lon=lon,
                    eignung=_eignung(roll), kennzeichnungen=marken, details=details)
    return None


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
    args = ap.parse_args()
    laender = [x.strip().upper() for x in args.laender.split(",") if x.strip()]

    orte, gesehen = [], set()
    for iso in laender:
        print(f"→ {iso}: frage Overpass …", flush=True)
        for el in overpass(iso, args.cell_grad, not args.no_cache, args.cache_ttl_hours):
            o = _ort(el)
            if o and o["id"] not in gesehen:
                gesehen.add(o["id"])
                orte.append(o)

    if args.vorher and FEHLENDE_KACHELN:
        try:
            alt = json.loads(Path(args.vorher).read_text(encoding="utf-8"))
            ids = {x["id"] for x in orte}
            def in_box(x):
                return any(s <= x["lat"] <= n and w <= x["lon"] <= o for s, w, n, o in FEHLENDE_KACHELN)
            nachgefuellt = [x for x in alt if x["id"] not in ids and in_box(x)]
            orte.extend(nachgefuellt)
            print(f"   {len(nachgefuellt)} Einträge aus dem letzten Feed für {len(FEHLENDE_KACHELN)} fehlende Kacheln übernommen", flush=True)
        except Exception as e:
            print(f"   WARNUNG: --vorher nicht nutzbar: {e}", flush=True)
    OUT.write_text(json.dumps(orte, ensure_ascii=False, separators=(",", ":")))
    mb = OUT.stat().st_size / 1e6
    import collections
    c = collections.Counter(o["art"] for o in orte)
    print(f"\ngeschrieben: {OUT.name}  ({len(orte)} Orte, {mb:.1f} MB)  {dict(c)}")


if __name__ == "__main__":
    main()
