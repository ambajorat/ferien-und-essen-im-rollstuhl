#!/usr/bin/env python3
"""Regionalschutz für Feeds: Hamburg (5 km um City) darf nie leer sein – eine einzelne
fehlgeschlagene Kachel darf keine Region still löschen. Exit 0 = ok, 1 = unvollständig."""
import json, math, sys
datei = sys.argv[1]
minimum = int(sys.argv[2]) if len(sys.argv) > 2 else 50
try:
    o = json.load(open(datei, encoding="utf-8"))
    n = sum(1 for x in o if math.hypot((x["lat"] - 53.5503) * 111000, (x["lon"] - 9.9937) * 111000 * 0.594) <= 5000)
except Exception as e:
    print("Regionalschutz: Datei nicht lesbar (%s)" % e)
    sys.exit(1)
status = "ok" if n >= minimum else "UNVOLLSTAENDIG"
print("Regionalschutz %s: %d Eintraege im Hamburg-Umkreis (min %d) -> %s" % (datei, n, minimum, status))
sys.exit(0 if n >= minimum else 1)
