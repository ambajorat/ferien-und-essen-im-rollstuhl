#!/usr/bin/env python3
"""
Restaurant-Agent: sucht wöchentlich im Web nach neuen barrierefreien Restaurants
in Hamburg und legt sie als Vorschläge (status=offen, einreicher=Agent) in Supabase
an. Freigabe passiert im OSM-Push-Tool („Hamburg-Liste → Website & App"):
dort wird der Eintrag in hamburg-daten.json geschrieben → Website + App.

Ablauf:  Brave-Suche → Seitentext → Claude extrahiert Restaurants (nur mit
         expliziter Barrierefreiheits-Aussage) → Dubletten (Liste, offene
         Vorschläge, eigene Historie) → Geocoding (OSM-Feed, sonst Nominatim)
         → Supabase-Vorschlag mit Quelle.

Aufruf (VPS, ~/ferienhaus-agent):  /usr/bin/python3 restaurant_agent.py [--max-neu 15] [--dry-run]
Umgebung: BRAVE_API_KEY, ANTHROPIC_API_KEY (Cron-Env), SUPABASE_URL +
SUPABASE_SERVICE_KEY (aus ~/osm-push-tool/.env, wird tolerant eingelesen).
"""
from __future__ import annotations
import argparse, json, math, os, re, sqlite3, sys, time
from datetime import datetime
from pathlib import Path

import requests
from bs4 import BeautifulSoup

HIER = Path(__file__).resolve().parent
DB = HIER / "restaurant_agent.db"
LOG = HIER / "restaurant_agent.log"
LISTE = HIER / "restaurants-repo" / "hamburg-daten.json"     # Klon von ambajorat/restaurants
OSM_FEED = HIER / "barrierefreie-restaurants.json"            # bundesweiter OSM-Feed (poi-Cron)
ENV_TOOL = Path.home() / "osm-push-tool" / ".env"
MODEL = "claude-sonnet-4-6"
UA = "BarrierefreiUnterwegs-Agent/1.0 (ploetzlich-querschnitt.de)"
HH = (53.39, 9.73, 53.74, 10.33)

SUCHEN = [
    "barrierefreie Restaurants Hamburg Rollstuhl",
    "rollstuhlgerechtes Restaurant Hamburg",
    "Hamburg Restaurant barrierefrei Toilette rollstuhlgerecht",
    "Hamburg Café barrierefrei Rollstuhl Empfehlung",
    "Hamburg neue Restaurants barrierefrei 2026",
    "Hamburg Restaurant stufenlos rollstuhlgerechtes WC",
]
DOMAINS_SPERRE = ("tripadvisor.", "yelp.", "facebook.", "instagram.", "booking.", "wheelmap.org",
                  "google.", "youtube.", "tiktok.", "pinterest.", "amazon.")


def log(msg):
    z = f"{datetime.now():%Y-%m-%d %H:%M:%S} {msg}"
    print(z, flush=True)
    with LOG.open("a", encoding="utf-8") as f:
        f.write(z + "\n")


# ---- Umgebung ---------------------------------------------------------------

def lade_env_tolerant(pfad: Path):
    if not pfad.exists():
        return
    for zeile in pfad.read_text(encoding="utf-8").splitlines():
        m = re.match(r"^\s*([A-Z_][A-Z0-9_]*)\s*=\s*(.*?)\s*$", zeile)
        if m and m.group(1) not in os.environ:
            os.environ[m.group(1)] = m.group(2).strip().strip('"').strip("'")


# ---- Historie (sqlite) --------------------------------------------------------

def db_init():
    con = sqlite3.connect(DB)
    con.executescript("""
      CREATE TABLE IF NOT EXISTS urls (url TEXT PRIMARY KEY, gesehen_am TEXT);
      CREATE TABLE IF NOT EXISTS kandidaten (norm TEXT PRIMARY KEY, name TEXT, ergebnis TEXT, gesehen_am TEXT);
    """)
    return con


FUELL = {"restaurant", "café", "cafe", "bistro", "ristorante", "gasthaus", "bar", "im", "am", "in", "an", "der",
         "die", "das", "the", "und", "and", "&", "hamburg", "hotel", "by"}


def tokens(name: str) -> set[str]:
    """Bedeutungstragende Wörter eines Namens (Klammerzusätze & Füllwörter raus)."""
    s = re.sub(r"\(.*?\)", " ", (name or "").lower())
    return {t for t in re.findall(r"[a-z0-9äöüß]+", s) if t not in FUELL and len(t) >= 2}


def norm(name: str) -> str:
    return "".join(sorted(tokens(name)))


def gleicher_name(a: str, b: str) -> bool:
    """„Café vju“ ≈ „Café vju im Energiebunker“, „Kleinhuis Restaurant“ ≈ „Kleinhuis' Restaurant (Baseler Hof)“."""
    ta, tb = tokens(a), tokens(b)
    if not ta or not tb:
        return False
    kurz, lang = (ta, tb) if len(ta) <= len(tb) else (tb, ta)
    return kurz <= lang and any(len(t) >= 3 for t in kurz)


# ---- Suche & Text -----------------------------------------------------------

def brave(query, n=10):
    r = requests.get("https://api.search.brave.com/res/v1/web/search",
                     params={"q": query, "count": n, "country": "DE", "search_lang": "de"},
                     headers={"Accept": "application/json", "X-Subscription-Token": os.environ["BRAVE_API_KEY"]},
                     timeout=20)
    r.raise_for_status()
    return [x["url"] for x in r.json().get("web", {}).get("results", []) if x.get("url")]


def seitentext(url, max_zeichen=9000):
    r = requests.get(url, headers={"User-Agent": UA}, timeout=25)
    r.raise_for_status()
    soup = BeautifulSoup(r.text, "html.parser")
    for t in soup(["script", "style", "nav", "footer", "header", "aside", "form"]):
        t.decompose()
    text = re.sub(r"\n{3,}", "\n\n", soup.get_text("\n", strip=True))
    return text[:max_zeichen]


# ---- Claude: Restaurants extrahieren ----------------------------------------

PROMPT = """Du liest einen Webtext und extrahierst Restaurants/Cafés in HAMBURG, für die der
Text EXPLIZIT etwas zur Barrierefreiheit für Rollstuhlfahrer sagt (Zugang, Stufen,
Rampe, rollstuhlgerechtes WC, Platz). Erfinde nichts; wenn der Text zu einem Punkt
nichts sagt, lass das Feld leer bzw. wc="unknown". Nur Hamburg, keine anderen Städte.

Antworte NUR mit einem JSON-Array (ohne Markdown). Pro Restaurant:
{{
  "name": "Name wie im Text",
  "stadtteil": "z. B. Ottensen (oder leer)",
  "adresse": "Straße Hausnummer, falls genannt (sonst leer)",
  "wc": "yes" | "limited" | "no" | "unknown",
  "zugang": "kurzer Freitext, z. B. 'ebenerdig, breite Tür' oder 'eine Stufe' (oder leer)",
  "sitzen": "kurzer Freitext zu Platz/Rangieren (oder leer)",
  "toilette": "kurzer Freitext zum WC (oder leer)",
  "beleg": "wörtliches Zitat aus dem Text (max. 25 Wörter), das die Aussage belegt"
}}
Leeres Array [], wenn nichts passt.

URL: {url}
TEXT:
{text}"""


def extrahiere(client, url, text):
    resp = client.messages.create(model=MODEL, max_tokens=1500,
                                  messages=[{"role": "user", "content": PROMPT.format(url=url, text=text)}])
    raw = "".join(b.text for b in resp.content if b.type == "text")
    raw = re.sub(r"```json|```", "", raw).strip()
    try:
        d = json.loads(raw)
        return d if isinstance(d, list) else []
    except json.JSONDecodeError:
        return []


# ---- Dubletten & Geocoding ---------------------------------------------------

def in_hh(lat, lon):
    return HH[0] <= lat <= HH[2] and HH[1] <= lon <= HH[3]


def lade_liste():
    try:
        return json.loads(LISTE.read_text(encoding="utf-8"))
    except Exception as e:
        log(f"WARNUNG: hamburg-daten.json nicht lesbar ({e}) – Dublettenprüfung nur gegen Vorschläge")
        return []


def lade_osm_hh():
    try:
        return [r for r in json.loads(OSM_FEED.read_text(encoding="utf-8")) if in_hh(r["lat"], r["lon"])]
    except Exception:
        return []


def offene_vorschlaege(sb):
    r = requests.get(sb["url"] + "/rest/v1/vorschlaege", params={"select": "name,status", "status": "in.(offen,uebernommen,abgelehnt)"},
                     headers=sb["h"], timeout=20)
    r.raise_for_status()
    return {x["name"] for x in r.json()}


def name_treffer(name, kandidaten, key="name"):
    for k in kandidaten:
        if gleicher_name(name, k.get(key)):
            return k
    return None


def nominatim(name, adresse):
    q = f"{adresse}, Hamburg" if adresse else f"{name}, Hamburg"
    try:
        r = requests.get("https://nominatim.openstreetmap.org/search",
                         params={"q": q, "format": "json", "limit": 1, "countrycodes": "de"},
                         headers={"User-Agent": UA}, timeout=15)
        time.sleep(1.1)                                   # Nominatim: max 1 req/s
        t = r.json()
        if t:
            lat, lon = float(t[0]["lat"]), float(t[0]["lon"])
            if in_hh(lat, lon):
                return lat, lon
    except Exception:
        pass
    return None, None


# ---- Supabase ------------------------------------------------------------------

def supabase():
    lade_env_tolerant(ENV_TOOL)
    url, key = os.environ.get("SUPABASE_URL", "").rstrip("/"), os.environ.get("SUPABASE_SERVICE_KEY", "")
    if not url or not key:
        raise SystemExit("SUPABASE_URL / SUPABASE_SERVICE_KEY fehlen (Ferien-Projekt? → ~/osm-push-tool/.env)")
    return {"url": url, "h": {"apikey": key, "Authorization": "Bearer " + key, "Content-Type": "application/json",
                              "Prefer": "return=minimal"}}


ZUGANG_ENUM = lambda t: ("nein" if re.search(r"\bstufen?\b(?!los)|treppe|nicht (barrierefrei|zugänglich)", (t or "").lower())
                         else "stufenlos" if re.search(r"ebenerdig|stufenlos|barrierefrei|rampe|aufzug|fahrstuhl|einfach", (t or "").lower())
                         else "eingeschraenkt" if t else None)
WC_ENUM = {"yes": "barrierefrei", "limited": "eingeschraenkt", "no": "nein"}


def vorschlag_anlegen(sb, k, lat, lon, url, dry):
    notiz = {"district": k.get("stadtteil") or "", "zugang": k.get("zugang") or "", "sitzen": k.get("sitzen") or "",
             "toilette": k.get("toilette") or "",
             "quelle_text": f"Quelle: {url}\n„{k.get('beleg') or ''}“"}
    daten = {"name": k["name"].strip(), "stadt": "Hamburg", "adresse": (k.get("adresse") or None),
             "lat": lat, "lon": lon, "zugang": ZUGANG_ENUM(k.get("zugang")), "wc": WC_ENUM.get(k.get("wc")),
             "notiz": json.dumps(notiz, ensure_ascii=False), "einreicher": "Agent (Websuche)",
             "status": "offen", "osm_freigabe": False}
    if dry:
        return
    r = requests.post(sb["url"] + "/rest/v1/vorschlaege", headers=sb["h"], json=daten, timeout=20)
    r.raise_for_status()


# ---- Hauptlauf ---------------------------------------------------------------------

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--max-neu", type=int, default=15, help="max. neue Vorschläge pro Lauf")
    ap.add_argument("--max-urls", type=int, default=25)
    ap.add_argument("--dry-run", action="store_true")
    a = ap.parse_args()

    for k in ("BRAVE_API_KEY", "ANTHROPIC_API_KEY"):
        if not os.environ.get(k):
            raise SystemExit(f"{k} fehlt")
    import anthropic
    client = anthropic.Anthropic()
    sb = supabase()
    con = db_init()

    liste, osm_hh = lade_liste(), lade_osm_hh()
    bekannt = offene_vorschlaege(sb)
    log(f"Start – Liste {len(liste)}, OSM-HH {len(osm_hh)}, bekannte Vorschläge {len(bekannt)}"
        + (" [DRY-RUN]" if a.dry_run else ""))

    # 1) URLs sammeln
    urls, gesehen = [], {r[0] for r in con.execute("SELECT url FROM urls")}
    for q in SUCHEN:
        try:
            for u in brave(q):
                if u in gesehen or u in urls or any(d in u for d in DOMAINS_SPERRE):
                    continue
                urls.append(u)
        except Exception as e:
            log(f"  Suche fehlgeschlagen „{q}“: {e}")
        time.sleep(1.0)
    urls = urls[:a.max_urls]
    log(f"{len(urls)} neue URLs")

    # 2) Extrahieren + prüfen
    neu = 0
    for url in urls:
        if neu >= a.max_neu:
            break
        try:
            text = seitentext(url)
            kandidaten = extrahiere(client, url, text) if len(text) > 300 else []
        except Exception as e:
            log(f"  {url}: FEHLER {e}")
            kandidaten = []
        if not a.dry_run:
            con.execute("INSERT OR IGNORE INTO urls VALUES (?,?)", (url, datetime.now().isoformat()))
            con.commit()
        log(f"  {url} → {len(kandidaten)} Kandidat(en)")

        for k in kandidaten:
            if neu >= a.max_neu:
                break
            name = (k.get("name") or "").strip()
            n = norm(name)
            if len(n) < 3:
                continue
            if con.execute("SELECT 1 FROM kandidaten WHERE norm=?", (n,)).fetchone():
                continue                                       # schon mal bewertet
            ergebnis = None
            if name_treffer(name, liste):
                ergebnis = "in-liste"
            elif any(gleicher_name(name, b) for b in bekannt):
                ergebnis = "schon-vorgeschlagen"
            else:
                lat = lon = None
                if (t := name_treffer(name, osm_hh)):
                    lat, lon = t["lat"], t["lon"]
                    k.setdefault("stadtteil", "")
                    if not k.get("adresse") and t.get("adresse"):
                        k["adresse"] = t["adresse"]
                    if k.get("wc") in (None, "unknown") and t.get("wc") in ("barrierefrei", "eingeschraenkt"):
                        k["wc"] = "yes" if t["wc"] == "barrierefrei" else "limited"
                else:
                    lat, lon = nominatim(name, k.get("adresse"))
                try:
                    vorschlag_anlegen(sb, k, lat, lon, url, a.dry_run)
                    neu += 1
                    bekannt.add(name)
                    ergebnis = "vorgeschlagen"
                    log(f"    + {name} ({k.get('stadtteil') or '?'}, wc={k.get('wc')}, {'geo' if lat else 'ohne geo'})")
                except Exception as e:
                    ergebnis = f"fehler: {e}"
                    log(f"    ! {name}: {e}")
            if not a.dry_run:
                con.execute("INSERT OR REPLACE INTO kandidaten VALUES (?,?,?,?)",
                            (n, name, ergebnis, datetime.now().isoformat()))
                con.commit()
    log(f"Fertig – {neu} neue Vorschläge (Review: https://osm-push.ploetzlich-querschnitt.de)")


if __name__ == "__main__":
    main()
