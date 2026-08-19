#!/usr/bin/env python3
"""
Erzeugt webseite-repo/unterkuenfte.json frisch aus den kuratierten Daten
(baue_webseite.lade_inserate) + barrierefreie OSM-Hotels (osm_hotels, aus Cache)
und veröffentlicht sie via GitHub Pages (ambajorat/ferienhauser).

Wird vom Wochen-Agenten nach der Webseiten-Veröffentlichung aufgerufen.
OSM-Daten kommen aus dem Cache (.cache/), der separat (monatlich) aufgefrischt
wird – so bleibt der Wochenlauf schnell und robust (kein Live-Scrape).

Aufruf:
    python3 publish_unterkuenfte.py          # erzeugen + veröffentlichen
    python3 publish_unterkuenfte.py --dry     # nur erzeugen, nicht pushen
"""
from __future__ import annotations
import json, os, subprocess, sys
from datetime import datetime

HIER = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HIER)
import baue_webseite
import osm_hotels as oh

REPO = os.path.join(HIER, "webseite-repo")
LAENDER = ["DE", "AT", "CH", "DK", "NL", "IT"]
# Im Wochenlauf nie live scrapen – immer den (monatlich aufgefrischten) Cache nehmen.
CACHE_TTL = 24 * 3650


def osm_hotels_liste(kuratiert: list[dict]) -> list[dict]:
    seen, osm = set(), []
    for iso in LAENDER:
        try:
            elemente = oh.overpass(iso, use_cache=True, ttl_h=CACHE_TTL)
        except Exception as e:
            print(f"WARNUNG {iso}: {e} – überspringe", flush=True)
            continue
        for el in elemente:
            u = oh.to_unterkunft(el)
            if not u or u["url"] in seen:
                continue
            if not oh.ist_reichhaltig(el):     # nur reichhaltige in den Feed
                continue
            seen.add(u["url"]); osm.append(u)
    return [u for u in osm if not oh.ist_dublette(u, kuratiert)]


def main(push: bool = True) -> int:
    # Vorher fehlende Koordinaten nachziehen (robuster als der Erstversuch im Agenten),
    # damit neue Einträge nicht ohne Kartenpunkt/Fahrzeit in den Feed gehen.
    try:
        import sqlite3, geokodiere_nachlauf
        con = sqlite3.connect(baue_webseite.DB_PATH)
        geokodiere_nachlauf.nachlauf(con, maximal=60)
        con.close()
    except Exception as e:  # noqa: BLE001
        print(f"Geocoding-Nachlauf übersprungen: {e}", flush=True)
    kuratiert = baue_webseite.lade_inserate()
    # App-Feed bereinigen: Übersichts-/Suchseiten und Score-0-Einträge (Titel = URL) sind
    # keine Unterkünfte. Das Website-Logbuch (eigener Build) zeigt sie weiterhin.
    try:
        import geokodiere_nachlauf as gn
        vorher = len(kuratiert)
        kuratiert = [u for u in kuratiert
                     if (int(u.get("score") or 0) >= 1 or u.get("geeignet")) and not gn.ist_muell(u.get("titel"))]
        print(f"App-Feed: {vorher - len(kuratiert)} Übersichts-/Müll-Einträge ausgelassen", flush=True)
    except Exception as e:  # noqa: BLE001
        print(f"Feed-Filter übersprungen: {e}", flush=True)
    neu = osm_hotels_liste(kuratiert)
    merged = kuratiert + neu
    ziel = os.path.join(REPO, "unterkuenfte.json")
    with open(ziel, "w", encoding="utf-8") as f:
        json.dump(merged, f, ensure_ascii=False, indent=1)
    print(f"kuratiert {len(kuratiert)} + OSM {len(neu)} = {len(merged)} -> {ziel}", flush=True)

    if not push:
        return 0
    if not os.path.isdir(os.path.join(REPO, ".git")):
        print("kein webseite-repo -> nicht veröffentlicht")
        return 0

    def git(*a):
        subprocess.run(["git", "-C", REPO, *a], check=True, capture_output=True, text=True)

    try:
        git("pull", "--ff-only")               # bleibt fast-forward-fähig
    except Exception as e:
        print(f"WARNUNG pull: {e}")
    git("add", "unterkuenfte.json")
    r = subprocess.run(
        ["git", "-C", REPO, "commit", "-m",
         f"unterkuenfte.json: kuratiert + OSM-Hotels ({len(neu)}), {datetime.now():%d.%m.%Y %H:%M}"],
        capture_output=True, text=True)
    if "nothing to commit" in (r.stdout + r.stderr):
        print("keine Änderungen.")
        return 0
    git("push")
    print("unterkuenfte.json veröffentlicht.", flush=True)
    return 0


if __name__ == "__main__":
    sys.exit(main(push="--dry" not in sys.argv))
