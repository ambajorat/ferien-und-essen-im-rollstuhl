#!/usr/bin/env python3
"""
Zusatzquellen für den Sport-Feed aus accessibility.cloud (Sozialhelden):
frei lizenzierte Sportstätten-Einträge (Schwimmbäder, Sporthallen, Fitnessstudios,
Stadien …) wie Ginto.Guide (Schweiz) oder Infoportal Barrierefrei Dresden.
OSM-/Wheelmap-Quellen sind ausgeschlossen (haben wir über sport_export.py),
„alle Rechte vorbehalten" (z. B. Reisen für Alle) ebenfalls – bis eine Freigabe vorliegt.

Ergebnis: quellen-sport.json im App-Format (BarriereOrt, art="sport");
`sport_export.py --zusatz quellen-sport.json` mischt es in barrierefreie-sport.json
(Dubletten gegen OSM raus).

Nutzt Token/HTTP/Kacheln/Lizenzfilter aus quellen_export.py (gleiches Verzeichnis).
Token: ACCESSIBILITY_CLOUD_TOKEN oder ~/.accessibility_cloud_token

Aufruf:  python3 quellen_sport.py [--laender DE,AT,CH] [--zoom 10] [--nur-zaehlen]
         python3 quellen_sport.py --liste-kategorien   # zeigt die Sport-Kategorien der API
"""
from __future__ import annotations
import argparse, collections, json, re, sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import quellen_export as qe

HIER = Path(__file__).resolve().parent
OUT = HIER / "quellen-sport.json"

# Kategorie-IDs werden zur Laufzeit aus der API ermittelt (robust gegen Umbenennungen).
# Ganze Wortteile (getrennt durch _), damit z. B. „transport" NICHT als „sport" gilt.
SPORT_MUSTER = re.compile(
    r"(^|_)(sport|sports|gym|fitness|swim|swimming|pool|stadium|ice_?rink|bowling|climbing|"
    r"bouldering|tennis|golf|skating|riding|equestrian|martial_arts|yoga|squash|sports_center|"
    r"sports_centre|sports_hall)(_|$)", re.I)
# Nicht gemeint: Verkehr/Parken, Sportgeschäfte, Wettbüros, Physiopraxen
SPERRE_KATEGORIE = re.compile(
    r"transport|parking|station|stop|shop|store|betting|physio|massage|nutrition", re.I)

TYP_DE = {
    "gym": "Fitnessstudio", "fitness": "Fitnessstudio", "fitness_centre": "Fitnessstudio",
    "swimming_pool": "Schwimmbad", "public_swimming_pool": "Schwimmbad", "swimming": "Schwimmbad",
    "stadium": "Stadion", "sports_centre": "Sportzentrum", "sports_hall": "Sporthalle",
    "sport": "Sportstätte", "sports": "Sportstätte", "sports_center": "Sportzentrum",
    "swimming": "Schwimmbad", "ice_rink": "Eisbahn",
    "bowling": "Bowlingbahn", "climbing": "Kletterhalle", "bouldering": "Boulderhalle",
    "tennis": "Tennisanlage", "golf": "Golfplatz", "riding": "Reitanlage",
    "equestrian": "Reitanlage", "martial_arts": "Kampfsportschule", "yoga": "Yogastudio",
    "squash": "Squashhalle", "billard": "Billardsalon", "skating": "Skateanlage",
}


def sport_kategorien():
    """IDs aller Sport-Kategorien aus der API (inkl. deutscher Anzeigenamen)."""
    res = qe.get("categories.json", limit=10000)
    treffer = {}
    for c in res.get("results", []):
        cid = c.get("_id") or ""
        if not SPORT_MUSTER.search(cid) or SPERRE_KATEGORIE.search(cid):
            continue
        label = c.get("translations", {}).get("_id", {})
        name_de = label.get("de") if isinstance(label, dict) else None
        treffer[cid] = TYP_DE.get(cid) or name_de or cid.replace("_", " ").capitalize()
    return treffer


def mappe(f, quelle, typen):
    """A11yJSON-Feature → BarriereOrt (art='sport'); nil ohne klare Rollstuhl-Aussage."""
    p = f.get("properties", {})
    g = f.get("geometry", {}).get("coordinates") or []
    if len(g) < 2:
        return None
    lon, lat = float(g[0]), float(g[1])
    name = p.get("name")
    if isinstance(name, dict):
        name = name.get("de") or name.get("en") or next(iter(name.values()), None)
    if not name or not str(name).strip():
        return None
    acc = p.get("accessibility") or {}
    voll = (acc.get("accessibleWith") or {}).get("wheelchair")
    teil = (acc.get("partiallyAccessibleWith") or {}).get("wheelchair")
    if voll is True:
        eignung = "barrierefrei"
    elif teil is True:
        eignung = "eingeschraenkt"
    else:
        return None                     # keine (positive) Aussage → wie bei OSM auslassen

    # Nur echte Sport-Kategorien (die API liefert teils auch Unterkategorien mit)
    if p.get("category") not in typen:
        return None
    typ = typen[p["category"]]
    marken = [{"text": typ, "stil": "neutral"}]
    # Rolli-WC aus Restrooms (Ort- oder Bereichsebene)
    rr = list(acc.get("restrooms") or [])
    for a in acc.get("areas") or []:
        if isinstance(a, dict):
            rr += list(a.get("restrooms") or [])
    if any(isinstance(r, dict) and r.get("isAccessibleWithWheelchair") is True for r in rr):
        marken.append({"text": "Rolli-WC", "stil": "gut"})

    def s_(v):
        if isinstance(v, dict):
            v = v.get("de") or v.get("en") or next(iter(v.values()), "")
        return str(v or "").strip()
    adr = p.get("address") or {}
    if not isinstance(adr, dict):
        adr = {"text": str(adr)}
    strasse = " ".join(x for x in (s_(adr.get("street")), s_(adr.get("house"))) if x).strip(" ,")
    ort = " ".join(x for x in (s_(adr.get("postalCode")), s_(adr.get("city"))) if x).strip()
    details = []
    adresse = ", ".join(x for x in (strasse, ort) if x)
    if adresse and adresse != ",":
        details.append(adresse)
    details.append(f"Quelle: {quelle['name']} ({quelle['lizenz']})")

    return {"id": f"ac-{p.get('sourceId')}-{p.get('_id')}", "art": "sport",
            "name": str(name).strip(), "lat": round(lat, 7), "lon": round(lon, 7),
            "eignung": eignung, "kennzeichnungen": marken, "details": details}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--laender", default="DE,AT,CH")
    ap.add_argument("--zoom", type=int, default=10)
    ap.add_argument("--nur-zaehlen", action="store_true")
    ap.add_argument("--liste-kategorien", action="store_true")
    a = ap.parse_args()
    try:
        sys.stdout.reconfigure(line_buffering=True)
    except Exception:
        pass

    typen = sport_kategorien()
    if a.liste_kategorien:
        for k, v in sorted(typen.items()):
            print(f"  {k} → {v}")
        return
    print(f"{len(typen)} Sport-Kategorien:", ", ".join(sorted(typen)))

    frei = qe.freie_quellen()
    print(f"{len(frei)} frei lizenzierte Quellen:",
          ", ".join(f"{q['name']} [{q['lizenz']}]" for q in frei.values()))
    ids = ",".join(frei)
    alle_kacheln = []
    for iso in [x.strip().upper() for x in a.laender.split(",") if x.strip()]:
        alle_kacheln += qe.kacheln(qe.COUNTRY_BBOX[iso], a.zoom)
    alle_kacheln = sorted(set(alle_kacheln))
    print(f"{len(alle_kacheln)} Kacheln (z={a.zoom})")

    nach_id = {}
    def hole(xy):
        x, y = xy
        return xy, qe.get("place-infos.json", x=x, y=y, z=a.zoom, includeSourceIds=ids,
                          includeCategories=",".join(typen), limit=1000,
                          includePlacesWithoutAccessibility=0)
    with ThreadPoolExecutor(max_workers=4) as pool:
        for i, (xy, r) in enumerate(pool.map(hole, alle_kacheln), 1):
            for f in r.get("features", []):
                q = frei.get(f["properties"].get("sourceId"))
                if not q:
                    continue
                m = mappe(f, q, typen)
                if m:
                    nach_id[m["id"]] = m
            if i % 100 == 0:
                print(f"   {i}/{len(alle_kacheln)} Kacheln, bisher {len(nach_id)} Einträge")
    liste = list(nach_id.values())
    print("Einträge je Quelle:", dict(collections.Counter(
        next((d for d in x["details"] if d.startswith("Quelle:")), "?") for x in liste)))
    print("Eignung:", dict(collections.Counter(x["eignung"] for x in liste)))
    if not a.nur_zaehlen:
        OUT.write_text(json.dumps(liste, ensure_ascii=False, separators=(",", ":")), encoding="utf-8")
        print(f"geschrieben: {OUT.name} ({len(liste)} Einträge, {OUT.stat().st_size/1e6:.1f} MB)")


if __name__ == "__main__":
    main()
