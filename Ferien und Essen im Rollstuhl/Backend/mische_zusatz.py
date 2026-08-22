#!/usr/bin/env python3
"""Einmalig: Zusatzquellen (quellen-restaurants.json) in den publizierten Restaurant-Feed
mischen – gleiche Dubletten-Regel wie restaurant_export --zusatz (Name ähnlich + < 150 m)."""
import json, math, subprocess
from pathlib import Path
H = Path.home() / "ferienhaus-agent"
feed_p = H / "restaurants-repo/barrierefreie-restaurants.json"
liste = json.loads(feed_p.read_text(encoding="utf-8"))
zusatz = json.loads((H / "quellen-restaurants.json").read_text(encoding="utf-8"))
vorher_ids = {r["id"] for r in liste}
liste = [r for r in liste if not r["id"].startswith("ac-")]           # alte Zusatz-Einträge ersetzen
def norm(n): return "".join(c for c in (n or "").lower() if c.isalnum())
raster = {}
for r in liste: raster.setdefault((round(r["lat"], 2), round(r["lon"], 2)), []).append(r)
neu, dub = [], 0
for z in zusatz:
    zn = norm(z["name"]); ist = False
    for dy in (-0.01, 0, 0.01):
        for dx in (-0.01, 0, 0.01):
            for r in raster.get((round(z["lat"]+dy, 2), round(z["lon"]+dx, 2)), []):
                rn = norm(r["name"])
                if rn and zn and (zn in rn or rn in zn) and math.hypot((r["lat"]-z["lat"])*111000, (r["lon"]-z["lon"])*70000) < 150:
                    ist = True; break
            if ist: break
        if ist: break
    if ist: dub += 1
    else: neu.append(z)
liste.extend(neu)
feed_p.write_text(json.dumps(liste, ensure_ascii=False, separators=(",", ":")), encoding="utf-8")
print(f"Zusatzquellen: {len(neu)} übernommen, {dub} Dubletten zu OSM übersprungen → {len(liste)} gesamt")
repo = H / "restaurants-repo"
subprocess.run(["git", "-C", str(repo), "pull", "--ff-only", "-q"], check=False)
subprocess.run(["git", "-C", str(repo), "add", "barrierefreie-restaurants.json"], check=True)
if subprocess.run(["git", "-C", str(repo), "diff", "--cached", "--quiet"]).returncode != 0:
    subprocess.run(["git", "-C", str(repo), "commit", "-q", "-m", f"barrierefreie-restaurants.json: +{len(neu)} Zusatzquellen (accessibility.cloud, frei lizenziert)"], check=True)
    subprocess.run(["git", "-C", str(repo), "push", "-q"], check=True); print("veröffentlicht")
