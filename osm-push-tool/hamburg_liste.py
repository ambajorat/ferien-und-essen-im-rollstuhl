"""Pflege der kuratierten Hamburg-Liste (hamburg-daten.json im Repo ambajorat/restaurants).

Master-Format (wie index.html der Website):
  {name, district, lat, lon, src: "tested"|"web", wc: "yes"|"limited"|"no"|"unknown",
   zugang: Freitext, sitzen: Freitext, toilette: Freitext}
hamburg.json (App) wird daraus per GitHub Action gebaut – hier NICHT anfassen.

Repo-Klon auf dem VPS: HAMBURG_REPO (Default ~/ferienhaus-agent/restaurants-repo),
Push per Deploy-Key (SSH-Alias github-restaurants). Nur Standardbibliothek.
"""
from __future__ import annotations
import json
import math
import os
import re
import subprocess
from pathlib import Path

REPO = Path(os.environ.get("HAMBURG_REPO", os.path.expanduser("~/ferienhaus-agent/restaurants-repo")))
DATEI = REPO / "hamburg-daten.json"
HH_BBOX = (53.39, 9.73, 53.74, 10.33)          # s, w, n, o
FELDER = ("name", "district", "lat", "lon", "src", "wc", "zugang", "sitzen", "toilette")


def _git(*args):
    return subprocess.run(["git", "-C", str(REPO), *args], check=True,
                          capture_output=True, text=True, timeout=60).stdout


def in_hamburg(lat, lon) -> bool:
    try:
        lat, lon = float(lat), float(lon)
    except (TypeError, ValueError):
        return False
    s, w, n, o = HH_BBOX
    return s <= lat <= n and w <= lon <= o


def lade(frisch=True) -> list[dict]:
    if frisch:
        try:
            _git("pull", "--ff-only", "-q")
        except Exception:
            pass                                    # offline/rebase-Fall: lokaler Stand
    return json.loads(DATEI.read_text(encoding="utf-8"))


FUELL = {"restaurant", "café", "cafe", "bistro", "ristorante", "gasthaus", "bar", "im", "am", "in", "an", "der",
         "die", "das", "the", "und", "and", "&", "hamburg", "hotel", "by"}


def _tokens(name: str) -> set:
    s = re.sub(r"\(.*?\)", " ", (name or "").lower())
    return {t for t in re.findall(r"[a-z0-9äöüß]+", s) if t not in FUELL and len(t) >= 2}


def gleicher_name(a: str, b: str) -> bool:
    """„Café vju“ ≈ „Café vju im Energiebunker“ – kürzerer Name (ohne Füllwörter) ⊂ längerer."""
    ta, tb = _tokens(a), _tokens(b)
    if not ta or not tb:
        return False
    kurz, lang = (ta, tb) if len(ta) <= len(tb) else (tb, ta)
    return kurz <= lang and any(len(t) >= 3 for t in kurz)


def _abstand_m(a_lat, a_lon, b_lat, b_lon) -> float:
    dlat = (a_lat - b_lat) * 111_000
    dlon = (a_lon - b_lon) * 111_000 * math.cos(math.radians(a_lat))
    return math.hypot(dlat, dlon)


def dublette(name, lat=None, lon=None, liste=None):
    """Bestehender Eintrag, wenn Name ähnlich (Teilstring) und – falls Koordinaten
    vorhanden – näher als 200 m. Rückgabe: der bestehende Eintrag oder None."""
    liste = liste if liste is not None else lade(frisch=False)
    for e in liste:
        if not gleicher_name(name, e.get("name")):
            continue
        if lat is None or lon is None or e.get("lat") is None:
            return e
        if _abstand_m(float(lat), float(lon), float(e["lat"]), float(e["lon"])) < 200:
            return e
    return None


def uebernehmen(eintrag: dict, commit_msg: str | None = None) -> str:
    """Hängt einen Eintrag an hamburg-daten.json an, committet und pusht.
    Rückgabe: kurzer Commit-Hash. Wirft bei Fehlern (Dublette, Git)."""
    e = {k: eintrag.get(k) for k in FELDER if eintrag.get(k) not in (None, "")}
    for pflicht in ("name", "lat", "lon", "src", "wc"):
        if pflicht not in e:
            raise ValueError(f"Pflichtfeld fehlt: {pflicht}")
    e["lat"], e["lon"] = round(float(e["lat"]), 7), round(float(e["lon"]), 7)
    if not in_hamburg(e["lat"], e["lon"]):
        raise ValueError("Koordinaten liegen nicht in Hamburg.")
    if e["src"] not in ("tested", "web"):
        raise ValueError("src muss tested oder web sein.")
    if e["wc"] not in ("yes", "limited", "no", "unknown"):
        raise ValueError("wc muss yes/limited/no/unknown sein.")

    _git("pull", "--rebase", "-q")
    liste = json.loads(DATEI.read_text(encoding="utf-8"))
    if (d := dublette(e["name"], e["lat"], e["lon"], liste)):
        raise ValueError(f"Schon in der Liste: {d['name']}")
    liste.append(e)
    DATEI.write_text(json.dumps(liste, ensure_ascii=False, indent=1) + "\n", encoding="utf-8")
    _git("add", DATEI.name)
    _git("commit", "-q", "-m", commit_msg or f"Hamburg: {e['name']} ({'getestet' if e['src']=='tested' else 'recherchiert'})")
    _git("push", "-q")
    return _git("rev-parse", "--short", "HEAD").strip()
