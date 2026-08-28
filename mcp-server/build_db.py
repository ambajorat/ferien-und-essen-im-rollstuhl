#!/usr/bin/env python3
"""Baut die SQLite-Datenbank für den MCP-Server aus den drei publizierten Feeds.

Quellen (identisch mit dem, was die Apps laden):
  - barrierefreie-restaurants.json  (~84.000 Restaurants, DACH)
  - barrierefreie-orte.json         (~146.000 Orte: Parkplätze, Toiletten, Hotels)
  - unterkuenfte.json               (~4.500 geprüfte Unterkünfte)

Aufruf:
  python build_db.py                          # liest aus ../Ferien und Essen im Rollstuhl/Seed
  python build_db.py --seed-dir /pfad/zu/dir  # liest lokale JSON-Dateien
  python build_db.py --download               # lädt die öffentlichen Feeds herunter (für den VPS)
"""

import argparse
import json
import os
import sqlite3
import sys
import urllib.request

FEED_URLS = {
    "barrierefreie-restaurants.json": "https://restaurants.ploetzlich-querschnitt.de/barrierefreie-restaurants.json",
    "barrierefreie-orte.json": "https://ferienhaeuser.ploetzlich-querschnitt.de/barrierefreie-orte.json",
    "unterkuenfte.json": "https://ferienhaeuser.ploetzlich-querschnitt.de/unterkuenfte.json",
}

STANDARD_SEED_DIR = os.path.join(
    os.path.dirname(os.path.abspath(__file__)), "..", "Ferien und Essen im Rollstuhl", "Seed"
)

SCHEMA = """
DROP TABLE IF EXISTS restaurants;
DROP TABLE IF EXISTS orte;
DROP TABLE IF EXISTS unterkuenfte;

CREATE TABLE restaurants (
    id TEXT PRIMARY KEY,
    name TEXT NOT NULL,
    stadt TEXT,
    adresse TEXT,
    lat REAL NOT NULL,
    lon REAL NOT NULL,
    quelle TEXT,
    wc TEXT,
    zugang TEXT,
    score REAL,
    oeffnungszeiten TEXT
);
CREATE INDEX idx_restaurants_geo ON restaurants(lat, lon);
CREATE INDEX idx_restaurants_stadt ON restaurants(stadt COLLATE NOCASE);

CREATE TABLE orte (
    id TEXT PRIMARY KEY,
    art TEXT NOT NULL,
    name TEXT,
    lat REAL NOT NULL,
    lon REAL NOT NULL,
    eignung TEXT,
    kennzeichnungen TEXT,  -- JSON-Liste
    details TEXT           -- JSON-Liste
);
CREATE INDEX idx_orte_geo ON orte(art, lat, lon);

CREATE TABLE unterkuenfte (
    url TEXT PRIMARY KEY,
    titel TEXT NOT NULL,
    region TEXT,
    typ TEXT,
    personen_max INTEGER,
    schlafzimmer INTEGER,
    haustier TEXT,
    score REAL,
    geeignet INTEGER,
    lat REAL,
    lon REAL,
    begruendung TEXT,
    highlights TEXT,
    bild TEXT,
    quelle TEXT,
    gesehen_am TEXT,
    weitere_quellen TEXT   -- JSON-Liste
);
CREATE INDEX idx_unterkuenfte_geo ON unterkuenfte(lat, lon);
CREATE INDEX idx_unterkuenfte_region ON unterkuenfte(region COLLATE NOCASE);
"""


def lade_feed(name: str, seed_dir: str | None, download: bool):
    if download:
        url = FEED_URLS[name]
        print(f"lade {url} …")
        with urllib.request.urlopen(url, timeout=120) as antwort:
            return json.load(antwort)
    pfad = os.path.join(seed_dir or STANDARD_SEED_DIR, name)
    print(f"lese {pfad} …")
    with open(pfad, encoding="utf-8") as f:
        return json.load(f)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--seed-dir", default=None, help="Verzeichnis mit den drei Feed-JSON-Dateien")
    parser.add_argument("--download", action="store_true", help="Feeds von den öffentlichen URLs laden")
    parser.add_argument("--out", default=os.path.join(os.path.dirname(os.path.abspath(__file__)), "daten.db"))
    args = parser.parse_args()

    restaurants = lade_feed("barrierefreie-restaurants.json", args.seed_dir, args.download)
    orte = lade_feed("barrierefreie-orte.json", args.seed_dir, args.download)
    unterkuenfte = lade_feed("unterkuenfte.json", args.seed_dir, args.download)

    tmp = args.out + ".neu"
    if os.path.exists(tmp):
        os.remove(tmp)
    db = sqlite3.connect(tmp)
    db.executescript(SCHEMA)

    db.executemany(
        "INSERT OR REPLACE INTO restaurants VALUES (?,?,?,?,?,?,?,?,?,?,?)",
        (
            (
                r["id"], r["name"], r.get("stadt") or None, r.get("adresse") or None,
                r["lat"], r["lon"], r.get("quelle"), r.get("wc"), r.get("zugang"),
                r.get("score"), r.get("oeffnungszeiten") or None,
            )
            for r in restaurants
            if r.get("lat") and r.get("lon")
        ),
    )

    db.executemany(
        "INSERT OR REPLACE INTO orte VALUES (?,?,?,?,?,?,?,?)",
        (
            (
                o["id"], o["art"], o.get("name") or None, o["lat"], o["lon"],
                o.get("eignung"),
                json.dumps(o.get("kennzeichnungen") or [], ensure_ascii=False),
                json.dumps(o.get("details") or [], ensure_ascii=False),
            )
            for o in orte
            if o.get("lat") and o.get("lon")
        ),
    )

    db.executemany(
        "INSERT OR REPLACE INTO unterkuenfte VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)",
        (
            (
                u["url"], u.get("titel") or u["url"], u.get("region") or None, u.get("typ") or None,
                u.get("personen_max") or None, u.get("schlafzimmer") or None, u.get("haustier") or None,
                u.get("score"), 1 if u.get("geeignet") else 0,
                u.get("lat") or None, u.get("lon") or None,
                u.get("begruendung") or None, u.get("highlights") or None, u.get("bild") or None,
                u.get("quelle"), u.get("gesehen_am"),
                json.dumps(u.get("weitere_quellen") or [], ensure_ascii=False),
            )
            for u in unterkuenfte
        ),
    )

    db.commit()
    zaehler = {
        t: db.execute(f"SELECT COUNT(*) FROM {t}").fetchone()[0]
        for t in ("restaurants", "orte", "unterkuenfte")
    }
    db.close()
    os.replace(tmp, args.out)  # atomarer Tausch, damit der laufende Server nie eine halbe DB sieht
    print(f"fertig: {args.out} – {zaehler}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
