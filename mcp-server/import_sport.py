#!/usr/bin/env python3
"""
Sportstätten in die Connector-Datenbank (daten.db, Tabelle `orte`, art='sport').

Quelle ist der fertige App-Feed barrierefreie-sport.json (aus sport_export.py),
damit App und Connector exakt dieselben Daten haben.

    python3 import_sport.py ~/ferienhaus-agent/barrierefreie-sport.json
    python3 import_sport.py FEED --db ~/mcp-server/daten.db

Ohne sudo starten (sonst zeigt ~ auf /root).
"""
import argparse, json, sqlite3, sys
from pathlib import Path

ap = argparse.ArgumentParser()
ap.add_argument("feed")
ap.add_argument("--db", default=str(Path.home() / "mcp-server" / "daten.db"))
args = ap.parse_args()

orte = json.loads(Path(args.feed).expanduser().read_text(encoding="utf-8"))
orte = [o for o in orte if o.get("art") == "sport"]
if len(orte) < 100:
    sys.exit(f"Abbruch: nur {len(orte)} Sportstätten im Feed – Feed unvollständig?")

con = sqlite3.connect(Path(args.db).expanduser())
spalten = [r[1] for r in con.execute("PRAGMA table_info(orte)")]
if not spalten:
    sys.exit("Tabelle `orte` nicht gefunden – falsche Datenbank?")

def wert(o, s):
    v = o.get(s)
    return json.dumps(v, ensure_ascii=False) if isinstance(v, (list, dict)) else v

nutzbar = [s for s in spalten if s in orte[0]]
fehlend = [s for s in spalten if s not in orte[0]]
print(f"Spalten: {nutzbar}" + (f"  (bleiben leer: {fehlend})" if fehlend else ""))

with con:
    vorher = con.execute("SELECT COUNT(*) FROM orte WHERE art='sport'").fetchone()[0]
    con.execute("DELETE FROM orte WHERE art='sport'")
    con.executemany(
        f"INSERT OR REPLACE INTO orte ({','.join(nutzbar)}) VALUES ({','.join('?' * len(nutzbar))})",
        [[wert(o, s) for s in nutzbar] for o in orte])
print(f"orte/sport: {vorher} → {len(orte)}")
