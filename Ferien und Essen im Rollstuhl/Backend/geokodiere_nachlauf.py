#!/usr/bin/env python3
"""
Geocoding-Nachlauf für die kuratierten Unterkünfte (Ferien-Agent, gesehene_inserate.db).

Holt Koordinaten für alle Feed-relevanten Inserate (Score ≥ 5 oder geeignet), die
noch keine haben – auch solche, bei denen ein früherer Versuch als NULL gecacht wurde.
Robuster als der Erstversuch: Ort sauber aus dem Titel („Name, Ort (Region)“),
Land aus der Region, Nominatim → Photon, als letzter Ausweg Seite laden und Ort
per Claude extrahieren. Ergebnis landet in Tabelle geo (url, lat, lon).

Aufruf (VPS, ~/ferienhaus-agent):  /usr/bin/python3 geokodiere_nachlauf.py [--max 200] [--dry-run]
Läuft auch als Teil von publish_unterkuenfte.py (vor dem Bauen des Feeds).
"""
from __future__ import annotations
import argparse, json, os, re, sqlite3, sys, time
from pathlib import Path

import requests

HIER = Path(__file__).resolve().parent
DB = HIER / "gesehene_inserate.db"
UA = "ferienhaus-logbuch (b@jorat.de)"

LAND_KW = [("dk", r"dänemark|bornholm|jütland|djursland|fünen|lolland|seeland"),
           ("nl", r"niederlande|zeeland|holland|texel|friesland|veluwe"),
           ("it", r"italien|südtirol|gardasee|toskana|ligurien|sardinien|sizilien|venetien|apulien|umbrien|dolomiten"),
           ("at", r"österreich|tirol|kärnten|salzburg|steiermark|vorarlberg|burgenland|kleinwalsertal|hohe tauern"),
           ("ch", r"schweiz|tessin|graubünden|wallis"), ("fr", r"frankreich|bretagne|provence|elsass|normandie"),
           ("es", r"spanien|mallorca|andalusien|teneriffa|kanaren"), ("pl", r"polen|masuren"),
           ("hr", r"kroatien|istrien|dalmatien"), ("se", r"schweden"), ("no", r"norwegen"), ("cz", r"tschechien|böhmen")]
LAND_NAME = {"dk": "Dänemark", "nl": "Niederlande", "it": "Italien", "at": "Österreich", "ch": "Schweiz", "fr": "Frankreich",
             "es": "Spanien", "pl": "Polen", "hr": "Kroatien", "se": "Schweden", "no": "Norwegen", "cz": "Tschechien", "de": "Deutschland"}


MUELL = re.compile(r"übersicht|suchergebnis|sammelseite|informationsseite|kein konkretes|keine konkrete|mehrere objekte|diverse|kategorie|filterseite|suchfilter|allgemein, kein|^https?://", re.I)


def ist_muell(titel: str) -> bool:
    """Keine Unterkunft: Übersichts-/Suchseiten oder Einträge, deren Titel nur die URL ist."""
    return bool(MUELL.search((titel or "").strip()))


def land_aus(region: str, titel: str) -> str:
    t = f"{region} {titel}".lower()
    for iso, pat in LAND_KW:
        if re.search(pat, t):
            return iso
    return "de"


def ort_aus_titel(titel: str) -> str:
    """„Ferienhaus X, Neukirchen beim Heiligen Blut (Bayerischer Wald)“ → „Neukirchen beim Heiligen Blut“
       „Landhaus Wilkens – Ostseebad Baabe (Rügen)“ → „Ostseebad Baabe“"""
    t = re.sub(r"\s*\(.*?\)\s*", " ", titel or "")          # Klammerzusätze raus
    t = re.sub(r"\s+", " ", t).strip(" –-,")
    for sep in (",", " – ", " - ", " | ", " in "):
        if sep in t:
            teil = t.rsplit(sep, 1)[-1].strip(" –-,")
            if 2 < len(teil) < 60:
                return teil
    return ""


def nominatim(q: str, cc: str | None):
    """Treffer nur, wenn das Land passt (sonst landet „Dahme“ in Brandenburg statt an der Ostsee)."""
    params = {"format": "json", "limit": 3, "q": q, "accept-language": "de", "addressdetails": 1}
    if cc:
        params["countrycodes"] = cc
    try:
        r = requests.get("https://nominatim.openstreetmap.org/search", params=params,
                         headers={"User-Agent": UA}, timeout=15)
        for d in r.json():
            if not cc or (d.get("address", {}).get("country_code") or "").lower() == cc:
                return float(d["lat"]), float(d["lon"])
    except Exception:
        pass
    finally:
        time.sleep(1.05)
    return None


def photon(q: str, cc: str | None):
    try:
        r = requests.get("https://photon.komoot.io/api/", params={"q": q, "limit": 3, "lang": "de"},
                         headers={"User-Agent": UA}, timeout=15)
        for f in r.json().get("features") or []:
            if cc and (f["properties"].get("countrycode") or "").lower() != cc:
                continue
            lon, lat = f["geometry"]["coordinates"]
            return float(lat), float(lon)
    except Exception:
        pass
    return None


def ortsangabe_via_claude(titel: str, region: str) -> tuple[str, str] | None:
    """Titel + Region → („Maishofen, Salzburg“, „at“). Winziger Prompt, keine Seite nötig.
    Löst Fälle wie „ChaletMandl bei Zell am See (Maishofen, Österreich)“ oder „Dahme (Ostsee)“."""
    if not os.environ.get("ANTHROPIC_API_KEY"):
        return None
    try:
        import anthropic
        resp = anthropic.Anthropic().messages.create(
            model="claude-sonnet-4-6", max_tokens=80,
            messages=[{"role": "user", "content":
                "Aus dem Titel einer Ferienunterkunft und der Region: In welchem Ort liegt sie? "
                "Antworte NUR als JSON {\"ort\": \"Ort, Bundesland/Provinz\", \"land\": \"ISO-2 klein\"}. "
                "Der Ort muss eindeutig geocodierbar sein (bei Namensdoppeln Bundesland/Region dazu). "
                "Wenn kein Ort erkennbar: {\"ort\": \"\", \"land\": \"\"}.\n\n"
                f"Titel: {titel}\nRegion: {region}"}])
        raw = "".join(b.text for b in resp.content if b.type == "text")
        j = json.loads(re.sub(r"```json|```", "", raw).strip())
        ort, land = (j.get("ort") or "").strip(), (j.get("land") or "").strip().lower()
        return (ort, land) if ort else None
    except Exception:
        return None


def ort_von_seite(url: str) -> str:
    """Letzter Ausweg: Seite laden und Claude nach Ort/PLZ fragen (nur wenn API-Key da)."""
    if not os.environ.get("ANTHROPIC_API_KEY"):
        return ""
    try:
        import anthropic
        from bs4 import BeautifulSoup
        html = requests.get(url, headers={"User-Agent": UA}, timeout=20).text
        soup = BeautifulSoup(html, "html.parser")
        for t in soup(["script", "style", "nav", "footer"]):
            t.decompose()
        text = re.sub(r"\n{2,}", "\n", soup.get_text("\n", strip=True))[:6000]
        resp = anthropic.Anthropic().messages.create(
            model="claude-sonnet-4-6", max_tokens=80,
            messages=[{"role": "user", "content":
                "Wo liegt diese Unterkunft? Antworte NUR mit „PLZ Ort, Land“ (oder „Ort, Land“), "
                "ohne weiteren Text. Wenn unklar: „?“.\n\n" + text}])
        a = "".join(b.text for b in resp.content if b.type == "text").strip()
        return "" if a.startswith("?") or len(a) > 80 else a
    except Exception:
        return ""


def nachlauf(con: sqlite3.Connection, maximal: int = 200, dry: bool = False, log=print) -> int:
    con.execute("CREATE TABLE IF NOT EXISTS geo (url TEXT PRIMARY KEY, lat REAL, lon REAL)")
    offen = con.execute("""SELECT i.url, i.titel, i.bewertung FROM inserate i
                           LEFT JOIN geo g ON g.url = i.url
                           WHERE (g.lat IS NULL) AND (i.score >= 1 OR i.geeignet = 1)
                           ORDER BY i.score DESC""").fetchall()
    offen = [r for r in offen if not ist_muell(r[1])]
    log(f"Geocoding-Nachlauf: {len(offen)} Einträge ohne Koordinaten (max {maximal})")
    gefunden = 0
    for url, titel, bewertung in offen[:maximal]:
        try:
            region = json.loads(bewertung or "{}").get("region", "") or ""
        except (json.JSONDecodeError, AttributeError):
            region = ""
        cc = land_aus(region, titel or "")
        treffer = None
        quelle = ""
        # 1. Claude liest Ort + Land aus Titel/Region (robust gegen „bei“, Klammern, Doppelnamen)
        if (o := ortsangabe_via_claude(titel or "", region)):
            ort_c, land_c = o
            cc_c = land_c if land_c in LAND_NAME else cc
            treffer = nominatim(f"{ort_c}, {LAND_NAME[cc_c]}", cc_c) or photon(ort_c, cc_c)
            quelle = "claude"
        # 2. Heuristik aus dem Titel (ohne Claude)
        if not treffer and (ort := ort_aus_titel(titel or "")):
            treffer = nominatim(f"{ort}, {LAND_NAME[cc]}", cc) or photon(ort, cc)
            quelle = "titel"
        # 3. Seite laden → Claude → geocodieren
        if not treffer and (seite_ort := ort_von_seite(url)):
            treffer = nominatim(seite_ort, None) or photon(seite_ort, None)
            quelle = "seite"
        if treffer:
            gefunden += 1
            log(f"  ✓ {titel[:55]:<55} → {treffer[0]:.4f},{treffer[1]:.4f}  [{quelle}]")
            if not dry:
                con.execute("INSERT OR REPLACE INTO geo (url, lat, lon) VALUES (?,?,?)", (url, *treffer))
                con.commit()
        else:
            log(f"  ✗ {titel[:55]:<55} (region={region!r})")
    log(f"Geocoding-Nachlauf: {gefunden}/{min(len(offen), maximal)} gefunden")
    return gefunden


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--max", type=int, default=200)
    ap.add_argument("--dry-run", action="store_true")
    a = ap.parse_args()
    con = sqlite3.connect(DB)
    nachlauf(con, a.max, a.dry_run)


if __name__ == "__main__":
    main()
