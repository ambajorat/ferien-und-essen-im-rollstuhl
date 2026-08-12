#!/usr/bin/env python3
"""
OSM-Hotel-Agent: holt barrierefreie Hotels aus OpenStreetMap/Wheelmap und
schreibt sie im `unterkuenfte.json`-Schema der App.

Nur Standardbibliothek – kein pip nötig. Aufruf:

    python3 osm_hotels.py                # nur neue OSM-Hotels -> osm-hotels.json
    python3 osm_hotels.py --merge        # zusätzlich unterkuenfte.with-osm.json
    python3 osm_hotels.py --merge --write # unterkuenfte.json IN PLACE aktualisieren
    python3 osm_hotels.py --laender DE,AT,CH

Datenlizenz: ODbL – Attribution „© OpenStreetMap-Mitwirkende" ist Pflicht
(in der App unter Info › Datenquellen bereits vorhanden).
"""
from __future__ import annotations
import argparse, datetime, json, math, re, sys, time, urllib.parse, urllib.request
from pathlib import Path

HIER = Path(__file__).resolve().parent
UNTERKUENFTE = HIER / "unterkuenfte.json"
CACHE_DIR = HIER / ".cache"
CACHE_TTL_STUNDEN = 168          # 7 Tage – passt zum wöchentlichen Lauf

SERVER = [
    "https://overpass-api.de/api/interpreter",
    "https://overpass.kumi.systems/api/interpreter",
    "https://overpass.private.coffee/api/interpreter",
]
USER_AGENT = "FerienUndEssenImRollstuhl/1.0 (ploetzlich-querschnitt.de)"
TOURISM = "hotel|guest_house|hostel|motel|resort"
# Länder wie die kuratierten Quellen (DE + Nachbarn).
DEFAULT_LAENDER = ["DE", "AT", "CH", "DK", "NL", "IT"]

# Grobe Bounding-Boxen (Süd, West, Nord, Ost) fürs Kacheln.
# Eine landesweite Overpass-Abfrage in einem Request läuft ins 504-Timeout,
# deshalb zerlegen wir jedes Land in ein Raster kleiner Kacheln.
COUNTRY_BBOX = {
    "DE": (47.2, 5.8, 55.1, 15.1),
    "AT": (46.3, 9.5, 49.1, 17.2),
    "CH": (45.8, 5.9, 47.9, 10.5),
    "DK": (54.5, 8.0, 57.8, 12.9),
    "NL": (50.7, 3.3, 53.6, 7.3),
    "IT": (36.6, 6.6, 47.1, 18.6),
}
CELL_GRAD = 1.0                  # Kantenlänge einer Kachel in Grad

TYP_LABEL = {"guest_house": "Pension", "hostel": "Hostel",
             "motel": "Motel", "resort": "Resort"}


def _tiles(bbox: tuple, cell: float):
    """Zerlegt eine Bounding-Box in ein Raster von (s, w, n, o)-Kacheln."""
    s, w, n, o = bbox
    lat = s
    while lat < n:
        lon = w
        while lon < o:
            yield (round(lat, 4), round(lon, 4),
                   round(min(lat + cell, n), 4), round(min(lon + cell, o), 4))
            lon += cell
        lat += cell


def _fetch_tile(s, w, n, o) -> list[dict]:
    """Eine Kachel abfragen; Server der Reihe nach, erster Erfolg gewinnt."""
    query = (f'[out:json][timeout:60];'
             f'(nwr["tourism"~"{TOURISM}"]["wheelchair"~"yes|limited"]({s},{w},{n},{o}););'
             f'out center tags;')
    body = ("data=" + urllib.parse.quote(query)).encode()
    letzter = None
    for url in SERVER:
        try:
            req = urllib.request.Request(url, data=body, headers={"User-Agent": USER_AGENT})
            with urllib.request.urlopen(req, timeout=90) as resp:
                return json.load(resp).get("elements", [])
        except Exception as e:
            letzter = e
            time.sleep(2)
    raise RuntimeError(str(letzter))


# --- Cache (Ausfallsicherheit + schnelle Iteration) ------------------------

def _cache_datei(iso: str) -> Path:
    return CACHE_DIR / f"overpass-{iso}.json"


def _cache_lesen(iso: str, ttl_h: float):
    """→ (elemente, frisch). frisch=False, wenn älter als ttl_h oder fehlend."""
    f = _cache_datei(iso)
    if not f.exists():
        return None, False
    try:
        elemente = json.loads(f.read_text())
    except Exception:
        return None, False
    alter_h = (time.time() - f.stat().st_mtime) / 3600
    return elemente, alter_h <= ttl_h


def overpass(iso: str, cell: float = CELL_GRAD,
             use_cache: bool = True, ttl_h: float = CACHE_TTL_STUNDEN) -> list[dict]:
    """Barrierefreie Beherbergung eines Landes – gekachelt, mit Cache & Fallback."""
    if use_cache:
        elemente, frisch = _cache_lesen(iso, ttl_h)
        if frisch:
            print(f"   {iso}: aus Cache ({len(elemente)} Elemente)", flush=True)
            return elemente

    bbox = COUNTRY_BBOX.get(iso)
    if bbox is None:
        raise ValueError(f"Keine Bounding-Box für {iso} hinterlegt (COUNTRY_BBOX ergänzen).")

    kacheln = list(_tiles(bbox, cell))
    nach_id: dict[str, dict] = {}

    def _lauf(liste: list) -> list:
        """Fragt eine Kachelliste ab; gibt die fehlgeschlagenen Kacheln zurück."""
        rest = []
        for i, (s, w, n, o) in enumerate(liste, 1):
            try:
                for el in _fetch_tile(s, w, n, o):
                    nach_id[f"{el['type']}/{el['id']}"] = el   # Dublette über Kachelgrenzen
            except Exception:
                rest.append((s, w, n, o))
            if i % 10 == 0:
                print(f"   {iso}: {i}/{len(liste)} Kacheln, bisher {len(nach_id)} Objekte", flush=True)
            time.sleep(0.7)
        return rest

    fehlend = _lauf(kacheln)
    if fehlend:                                  # überlastete Server: einmal wiederholen
        print(f"   {iso}: {len(fehlend)} Kacheln fehlgeschlagen → Wiederholung …", flush=True)
        time.sleep(3)
        fehlend = _lauf(fehlend)

    elemente = list(nach_id.values())
    fehlerquote = len(fehlend) / max(1, len(kacheln))
    if elemente and fehlerquote < 0.2:
        # Weitgehend vollständig → cachen (Fallback für spätere Ausfälle).
        CACHE_DIR.mkdir(exist_ok=True)
        _cache_datei(iso).write_text(json.dumps(elemente))
    elif not elemente:
        # Totalausfall → veralteten Cache nutzen, statt leer zu liefern.
        alt, _ = _cache_lesen(iso, ttl_h=1e9)
        if alt is not None:
            print(f"   {iso}: alle Kacheln fehlgeschlagen → veralteter Cache ({len(alt)})", flush=True)
            return alt
    print(f"   {iso}: {len(elemente)} Objekte "
          f"({len(fehlend)} Kacheln endgültig fehlgeschlagen)", flush=True)
    return elemente


def ist_reichhaltig(el: dict) -> bool:
    """Hat der Eintrag echte Info? (Barrierefreiheits-Beschreibung, rollstuhl-
    gerechtes WC oder ≥4 Sterne). Filter für den kuratierten Feed – flache
    „nur wheelchair=yes"-Einträge fliegen raus."""
    t = el.get("tags", {})
    if t.get("wheelchair:description:de") or t.get("wheelchair:description"):
        return True
    # Explizit getaggtes Rollstuhl-WC ist ein starkes Signal (z. B. 25hours Köln).
    if (t.get("toilets:wheelchair") or t.get("wheelchair:toilets")) in ("yes", "limited"):
        return True
    m = re.match(r"\d+", t.get("stars", "") or "")
    return bool(m and int(m.group()) >= 4)


def to_unterkunft(el: dict) -> dict | None:
    """Overpass-Element -> unterkuenfte.json-Eintrag (oder None)."""
    tags = el.get("tags", {})
    roll = tags.get("wheelchair")
    if roll not in ("yes", "limited"):
        return None
    lat = el.get("lat") or el.get("center", {}).get("lat")
    lon = el.get("lon") or el.get("center", {}).get("lon")
    if lat is None or lon is None:
        return None

    score = 6 if roll == "yes" else 4
    m = re.match(r"\d+", tags.get("stars", "") or "")
    sterne = int(m.group()) if m else 0
    if sterne >= 3:
        score = min(8, score + 1)

    typ_label = TYP_LABEL.get(tags.get("tourism", ""), "Hotel")
    name = tags.get("name") or typ_label
    stadt = tags.get("addr:city") or tags.get("addr:suburb") or ""
    beschr = tags.get("wheelchair:description:de") or tags.get("wheelchair:description") or ""

    return {
        "url": f"https://www.openstreetmap.org/{el['type']}/{el['id']}",
        "titel": name,
        "quelle": "OpenStreetMap/Wheelmap (live)",
        "score": score,
        "geeignet": score >= 6,
        "gesehen_am": datetime.date.today().isoformat(),
        "region": stadt,
        "typ": "hotel",
        "lat": lat,
        "lon": lon,
        "begruendung": beschr or (f"Als rollstuhlgerecht getaggt (wheelchair={roll}). "
                                  "Vor Buchung direkt gegenprüfen."),
        "highlights": (f"{sterne} Sterne · " if sterne else "") + f"{typ_label} · Quelle: OpenStreetMap",
    }


# --- Dubletten-Erkennung gegen kuratierte Einträge -------------------------

def norm(name: str) -> str:
    s = (name or "").lower()
    for w in ("hotel ", "restaurant ", "pension ", "gasthof ", "gasthaus "):
        s = s.replace(w, "")
    return re.sub(r"[^a-z0-9äöüß]", "", s)


def haversine_m(a_lat, a_lon, b_lat, b_lon) -> float:
    R = 6371000
    p1, p2 = math.radians(a_lat), math.radians(b_lat)
    dp = math.radians(b_lat - a_lat)
    dl = math.radians(b_lon - a_lon)
    h = math.sin(dp / 2) ** 2 + math.cos(p1) * math.cos(p2) * math.sin(dl / 2) ** 2
    return 2 * R * math.asin(math.sqrt(h))


def ist_dublette(neu: dict, bestehende: list[dict]) -> bool:
    n_name = norm(neu["titel"])
    for b in bestehende:
        if b.get("lat") is None or b.get("lon") is None:
            continue
        if haversine_m(neu["lat"], neu["lon"], b["lat"], b["lon"]) < 150:
            bn = norm(b.get("titel", ""))
            if n_name and bn and (n_name in bn or bn in n_name):
                return True
    return False


def main() -> int:
    try:
        sys.stdout.reconfigure(line_buffering=True)   # Fortschritt live sehen
    except Exception:
        pass
    ap = argparse.ArgumentParser()
    ap.add_argument("--laender", default=",".join(DEFAULT_LAENDER),
                    help="Kommaliste ISO3166-1, z.B. DE,AT,CH")
    ap.add_argument("--merge", action="store_true", help="Merge-Preview schreiben")
    ap.add_argument("--write", action="store_true",
                    help="unterkuenfte.json IN PLACE aktualisieren (impliziert --merge)")
    ap.add_argument("--cell-grad", type=float, default=CELL_GRAD,
                    help="Kantenlänge einer Kachel in Grad (kleiner = mehr, leichtere Requests)")
    ap.add_argument("--no-cache", action="store_true", help="Cache ignorieren, frisch laden")
    ap.add_argument("--cache-ttl-hours", type=float, default=CACHE_TTL_STUNDEN,
                    help="Wie lange gecachte Overpass-Daten gültig bleiben")
    ap.add_argument("--alle", action="store_true",
                    help="auch flache OSM-Hotels aufnehmen (Standard: nur reichhaltige – "
                         "mit Barrierefreiheits-Beschreibung oder ≥4 Sternen)")
    args = ap.parse_args()
    laender = [x.strip().upper() for x in args.laender.split(",") if x.strip()]

    kuratiert = json.loads(UNTERKUENFTE.read_text()) if UNTERKUENFTE.exists() else []
    print(f"Kuratierte Einträge: {len(kuratiert)} "
          f"(davon Hotels: {sum(1 for u in kuratiert if u.get('typ') == 'hotel')})")

    if args.alle:
        print("Filter: AUS (--alle) – auch flache Einträge")
    else:
        print("Filter: nur reichhaltige (Beschreibung oder ≥4 Sterne)")

    osm_hotels: list[dict] = []
    gesehen: set[str] = set()
    duenn_gesamt = 0
    for iso in laender:
        print(f"→ {iso}: frage Overpass …", flush=True)
        elemente = overpass(iso, cell=args.cell_grad,
                            use_cache=not args.no_cache, ttl_h=args.cache_ttl_hours)
        neu = duenn = 0
        for el in elemente:
            u = to_unterkunft(el)
            if not u or u["url"] in gesehen:
                continue
            if not args.alle and not ist_reichhaltig(el):
                duenn += 1
                continue
            gesehen.add(u["url"])
            osm_hotels.append(u)
            neu += 1
        duenn_gesamt += duenn
        print(f"   {iso}: {len(elemente)} Elemente → {neu} Hotels "
              f"({duenn} zu dünn übersprungen)")
        time.sleep(1)
    if duenn_gesamt:
        print(f"Insgesamt {duenn_gesamt} flache Einträge übersprungen "
              f"(mit --alle würden sie aufgenommen).")

    # Dubletten gegen kuratierte Liste entfernen
    ohne_dubletten = [u for u in osm_hotels if not ist_dublette(u, kuratiert)]
    dubletten = len(osm_hotels) - len(ohne_dubletten)
    print(f"\nOSM-Hotels gesamt: {len(osm_hotels)} · Dubletten zu kuratiert: {dubletten} "
          f"· neu: {len(ohne_dubletten)}")

    out = HIER / "osm-hotels.json"
    out.write_text(json.dumps(ohne_dubletten, ensure_ascii=False, indent=1))
    print(f"geschrieben: {out.name} ({len(ohne_dubletten)} Einträge)")

    if args.merge or args.write:
        merged = kuratiert + ohne_dubletten
        ziel = UNTERKUENFTE if args.write else HIER / "unterkuenfte.with-osm.json"
        ziel.write_text(json.dumps(merged, ensure_ascii=False, indent=1))
        print(f"geschrieben: {ziel.name} ({len(merged)} Einträge)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
