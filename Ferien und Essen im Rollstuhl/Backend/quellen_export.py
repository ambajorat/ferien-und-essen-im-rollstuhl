#!/usr/bin/env python3
"""
Zusatzquellen für den Essen-Feed aus accessibility.cloud (Sozialhelden):
frei lizenzierte Gastro-Einträge (ODbL / CC-BY / dl-de-by / CC0 …) wie Ginto.Guide
(Schweiz), Infoportal Barrierefrei Dresden, barrierefrei.konstanz.de. OSM-/Wheelmap-
Quellen werden ausgeschlossen (haben wir über Overpass), „alle Rechte vorbehalten“
(z. B. Reisen für Alle) ebenfalls – bis eine Freigabe vorliegt.

Ergebnis: quellen-restaurants.json im App-Format (Restaurant.swift) mit Quellen-
hinweis in `notiz`; `restaurant_export.py --zusatz quellen-restaurants.json` bzw.
publish_feeds.sh mischen es in barrierefreie-restaurants.json (Dubletten gegen OSM raus).

Token: Umgebungsvariable ACCESSIBILITY_CLOUD_TOKEN oder Datei ~/.accessibility_cloud_token
Aufruf:  python3 quellen_export.py [--laender DE,AT,CH] [--zoom 10] [--nur-zaehlen]
"""
from __future__ import annotations
import argparse, json, math, os, re, sys, time, urllib.parse, urllib.request
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

HIER = Path(__file__).resolve().parent
OUT = HIER / "quellen-restaurants.json"
BASE = "https://accessibility-cloud-v2.freetls.fastly.net"
UA = "BarrierefreiUnterwegs/1.0 (ploetzlich-querschnitt.de)"
COUNTRY_BBOX = {"DE": (47.2, 5.8, 55.1, 15.1), "AT": (46.3, 9.5, 49.1, 17.2), "CH": (45.8, 5.9, 47.9, 10.5)}
GASTRO = ["restaurant", "cafe", "bar", "pub", "biergarten", "fastfood", "food", "organic_food", "ice_cream"]
# Lizenzen, die eine Übernahme in den (ODbL-)Feed mit Namensnennung erlauben
FREIE_LIZENZ = re.compile(r"odbl|cc[- ]?by|cc0|pddl|dl-de|datenlizenz|open data licence|open government|creative commons", re.I)
# Quellen ohne Barrierefreiheits-Substanz für uns (Assistenzhunde-Verzeichnis) oder Tests
SPERRE_NAME = re.compile(r"dogmap|pfoten|wheelmap|openstreetmap|osm|test|demo|survey|clean your cup|vozejk", re.I)


def token() -> str:
    t = os.environ.get("ACCESSIBILITY_CLOUD_TOKEN") or ""
    f = Path.home() / ".accessibility_cloud_token"
    if not t and f.exists():
        t = f.read_text().strip()
    if not t:
        raise SystemExit("Kein Token: ACCESSIBILITY_CLOUD_TOKEN setzen oder ~/.accessibility_cloud_token anlegen")
    return t


def get(path, **p):
    p["appToken"] = token()
    req = urllib.request.Request(f"{BASE}/{path}?" + urllib.parse.urlencode(p),
                                 headers={"Accept": "application/json", "User-Agent": UA})
    for versuch in range(3):
        try:
            with urllib.request.urlopen(req, timeout=120) as r:
                return json.load(r)
        except Exception as e:
            if versuch == 2:
                raise
            time.sleep(2 + 3 * versuch)


# ---- Quellen mit freier Lizenz ermitteln ------------------------------------

def freie_quellen():
    s = get("sources.json", limit=1000, includeRelated="license,organization")
    lic = s.get("related", {}).get("licenses", {})
    org = s.get("related", {}).get("organizations", {})
    frei = {}
    for q in s.get("results", []):
        l = lic.get(q.get("licenseId"), {})
        lname = l.get("shortName") or l.get("name") or ""
        if SPERRE_NAME.search(q.get("name") or ""):
            continue
        if not FREIE_LIZENZ.search(lname):
            continue
        frei[q["_id"]] = {"name": q.get("name"), "lizenz": lname,
                          "organisation": org.get(q.get("organizationId"), {}).get("name")}
    return frei


# ---- Kacheln (Slippy-Map, z=10 ≈ 20–35 km) ----------------------------------

def tile_xy(lat, lon, z):
    n = 2 ** z
    x = int((lon + 180) / 360 * n)
    y = int((1 - math.log(math.tan(math.radians(lat)) + 1 / math.cos(math.radians(lat))) / math.pi) / 2 * n)
    return x, y


def kacheln(bbox, z):
    s, w, n, o = bbox
    x0, y1 = tile_xy(s, w, z); x1, y0 = tile_xy(n, o, z)
    return [(x, y) for x in range(x0, x1 + 1) for y in range(y0, y1 + 1)]


# ---- A11yJSON → Restaurant (Models/Restaurant.swift) ---------------------------

WC_PUNKTE = {"barrierefrei": 4, "eingeschraenkt": 2, "nein": 0, "unbekannt": 0}
ZG_PUNKTE = {"stufenlos": 3.0, "eingeschraenkt": 1.5, "nein": 0.0, "unbekannt": 0.0}


def _tri(v):
    return None if v is None else bool(v)


def mappe(f, quelle):
    p = f.get("properties", {}); g = f.get("geometry", {}).get("coordinates") or []
    if len(g) < 2:
        return None
    lon, lat = float(g[0]), float(g[1])
    name = p.get("name")
    if isinstance(name, dict):
        name = name.get("de") or name.get("en") or next(iter(name.values()), None)
    if not name or not str(name).strip():
        return None
    acc = p.get("accessibility") or {}
    voll = _tri((acc.get("accessibleWith") or {}).get("wheelchair"))
    teil = _tri((acc.get("partiallyAccessibleWith") or {}).get("wheelchair"))
    zugang = "stufenlos" if voll else "eingeschraenkt" if teil else "nein" if voll is False else "unbekannt"
    # WC: Restrooms auf Ort- oder Bereichsebene
    wc = "unbekannt"
    rr = list(acc.get("restrooms") or [])
    for a in acc.get("areas") or []:
        if isinstance(a, dict):
            rr += list(a.get("restrooms") or [])
    for r in rr:
        if not isinstance(r, dict):
            continue
        v = _tri(r.get("isAccessibleWithWheelchair"))
        if v is True:
            wc = "barrierefrei"; break
        if v is False:
            wc = "nein"
    if zugang == "unbekannt" and wc == "unbekannt":
        return None                                    # keine Aussage → nichts wert
    adr = p.get("address") or {}
    if not isinstance(adr, dict):
        adr = {"text": str(adr)}
    def s_(v):                                         # Felder sind teils lokalisierte Dicts
        if isinstance(v, dict):
            v = v.get("de") or v.get("en") or next(iter(v.values()), "")
        return str(v or "").strip()
    strasse = " ".join(x for x in (s_(adr.get("street")), s_(adr.get("house"))) if x).strip(" ,")
    stadt = s_(adr.get("city"))
    score = WC_PUNKTE[wc] + ZG_PUNKTE[zugang]
    r = {"id": f"ac-{p.get('sourceId')}-{p.get('_id')}", "name": str(name).strip(), "stadt": stadt,
         "lat": round(lat, 7), "lon": round(lon, 7), "quelle": "recherchiert", "wc": wc, "zugang": zugang,
         "score": int(score) if float(score).is_integer() else score,
         "notiz": f"Quelle: {quelle['name']} ({quelle['lizenz']})"}
    if strasse and strasse != ",":
        r["adresse"] = strasse
    return r


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--laender", default="DE,AT,CH")
    ap.add_argument("--zoom", type=int, default=10)
    ap.add_argument("--nur-zaehlen", action="store_true")
    a = ap.parse_args()
    try:
        sys.stdout.reconfigure(line_buffering=True)
    except Exception:
        pass

    frei = freie_quellen()
    print(f"{len(frei)} frei lizenzierte Quellen:", ", ".join(f"{q['name']} [{q['lizenz']}]" for q in frei.values()))
    ids = ",".join(frei)
    alle_kacheln = []
    for iso in [x.strip().upper() for x in a.laender.split(",") if x.strip()]:
        alle_kacheln += kacheln(COUNTRY_BBOX[iso], a.zoom)
    alle_kacheln = sorted(set(alle_kacheln))
    print(f"{len(alle_kacheln)} Kacheln (z={a.zoom})")

    nach_id, fehler = {}, 0
    def hole(xy):
        x, y = xy
        return get("place-infos.json", x=x, y=y, z=a.zoom, includeSourceIds=ids,
                   includeCategories=",".join(GASTRO), limit=1000, includePlacesWithoutAccessibility=0)
    with ThreadPoolExecutor(max_workers=4) as pool:
        for i, res in enumerate(pool.map(lambda xy: (xy, (lambda: hole(xy))()) if True else None, alle_kacheln), 1):
            xy, r = res
            for f in r.get("features", []):
                q = frei.get(f["properties"].get("sourceId"))
                if not q:
                    continue
                m = mappe(f, q)
                if m:
                    nach_id[m["id"]] = m
            if i % 100 == 0:
                print(f"   {i}/{len(alle_kacheln)} Kacheln, bisher {len(nach_id)} Einträge")
    liste = list(nach_id.values())
    import collections
    print("Einträge je Quelle:", dict(collections.Counter(x["notiz"] for x in liste)))
    print("Zugang:", dict(collections.Counter(x["zugang"] for x in liste)), "WC:", dict(collections.Counter(x["wc"] for x in liste)))
    if not a.nur_zaehlen:
        OUT.write_text(json.dumps(liste, ensure_ascii=False, separators=(",", ":")), encoding="utf-8")
        print(f"geschrieben: {OUT.name} ({len(liste)} Einträge, {OUT.stat().st_size/1e6:.1f} MB)")


if __name__ == "__main__":
    main()
