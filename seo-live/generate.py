#!/usr/bin/env python3
"""
SEO-Landingpage-Generator für barrierefrei-unterwegs.info

Liest drei Datenquellen auf dem VPS und erzeugt statische HTML-Seiten
pro Stadt/Region, optimiert für organische Google-Suche.

Datenquellen:
  - barrierefreie-restaurants.json (84k Einträge, GitHub Pages / VPS)
  - aufzugsstatus.db (Aufzüge an Bahnhöfen, VPS)
  - ferienhaus-agent SQLite (Unterkünfte, VPS)

Aufruf:
  python3 generate.py --output /var/www/barrierefrei-unterwegs/

Cron (wöchentlich So 10:00, nach dem Ferienhaus-Agenten):
  0 10 * * 0 cd /home/ambajorat/seo-generator && python3 generate.py --restaurants /home/ambajorat/ferienhaus-agent/barrierefreie-restaurants.json --aufzug-db /home/ambajorat/aufzugsstatus/data/aufzugsstatus.sqlite3 --ferien-json /home/ambajorat/ferienhaus-agent/webseite-repo/unterkuenfte.json --output /var/www/barrierefrei-unterwegs/ >> /tmp/seo-gen.log 2>&1
"""

import argparse
import json
import os
import sqlite3
import sys
import html
import re
from collections import defaultdict
from datetime import datetime, date
from pathlib import Path
from string import Template
from unicodedata import normalize

# ---------------------------------------------------------------------------
# Konfiguration
# ---------------------------------------------------------------------------

# Top-20-Städte/Regionen für den Pilot
STAEDTE_ESSEN = [
    "Hamburg", "Berlin", "München", "Köln", "Frankfurt am Main",
    "Stuttgart", "Düsseldorf", "Leipzig", "Dresden", "Hannover",
    "Nürnberg", "Bremen", "Dortmund", "Essen", "Duisburg",
    "Wien", "Zürich", "Bern", "Salzburg", "Graz",
]

# Für Unterkünfte: Regionen statt Städte
REGIONEN_FERIEN = [
    "Ostsee", "Nordsee", "Bayern", "Schwarzwald", "Bodensee",
    "Harz", "Eifel", "Allgäu", "Rügen", "Usedom",
    "Mosel", "Rhein", "Mecklenburgische Seenplatte",
    "Sächsische Schweiz", "Thüringer Wald",
    "Tirol", "Kärnten", "Steiermark", "Berner Oberland", "Graubünden",
]

# Für Aufzüge: größte Bahnhöfe (werden aus der DB dynamisch gefüllt,
# diese Liste ist der Fallback für die Top-20-Auswahl)
BAHNHOEFE_TOP = [
    "Hamburg Hbf", "Berlin Hbf", "München Hbf", "Köln Hbf",
    "Frankfurt (Main) Hbf", "Stuttgart Hbf", "Düsseldorf Hbf",
    "Leipzig Hbf", "Dresden Hbf", "Hannover Hbf",
    "Nürnberg Hbf", "Bremen Hbf", "Dortmund Hbf", "Essen Hbf",
    "Duisburg Hbf", "Zürich HB", "Wien Hbf", "Bern",
    "Salzburg Hbf", "Graz Hbf",
]

# Für E-Ladestationen: dieselben Top-20-Städte wie Parkplätze
STAEDTE_LADEN = [
    "Hamburg", "Berlin", "München", "Köln", "Frankfurt am Main",
    "Stuttgart", "Düsseldorf", "Leipzig", "Dresden", "Hannover",
    "Nürnberg", "Bremen", "Dortmund", "Essen", "Duisburg",
    "Wien", "Zürich", "Bern", "Salzburg", "Graz",
]

# VPS-Pfade (Defaults, per CLI überschreibbar)
DEFAULT_RESTAURANT_JSON = os.path.expanduser(
    "~/ferienhaus-agent/barrierefreie-restaurants.json"
)
DEFAULT_AUFZUG_DB = os.path.expanduser(
    "~/aufzugsstatus/data/aufzugsstatus.sqlite3"
)
DEFAULT_FERIEN_JSON = os.path.expanduser(
    "~/ferienhaus-agent/webseite-repo/unterkuenfte.json"
)
DEFAULT_ORTE_DB = os.path.expanduser(
    "~/mcp-server/daten.db"
)
DEFAULT_OUTPUT = "/var/www/barrierefrei-unterwegs/"

SITE_URL = "https://barrierefrei-unterwegs.info"
TEMPLATE_DIR = Path(__file__).parent / "templates"

# Bounding Boxes für Parkplatz-/Toilettenseiten (lat_min, lat_max, lon_min, lon_max)
STAEDTE_BBOX = {
    "Hamburg":          (53.38, 53.73, 9.73, 10.33),
    "Berlin":           (52.34, 52.68, 13.09, 13.76),
    "München":          (48.06, 48.25, 11.36, 11.72),
    "Köln":             (50.83, 51.08, 6.80, 7.16),
    "Frankfurt am Main":(50.05, 50.23, 8.55, 8.80),
    "Stuttgart":        (48.69, 48.87, 9.04, 9.32),
    "Düsseldorf":       (51.12, 51.35, 6.69, 6.94),
    "Leipzig":          (51.27, 51.42, 12.27, 12.50),
    "Dresden":          (50.97, 51.13, 13.58, 13.90),
    "Hannover":         (52.30, 52.45, 9.63, 9.88),
    "Nürnberg":         (49.38, 49.50, 10.96, 11.18),
    "Bremen":           (53.00, 53.17, 8.69, 8.99),
    "Dortmund":         (51.42, 51.58, 7.35, 7.60),
    "Essen":            (51.38, 51.52, 6.90, 7.12),
    "Duisburg":         (51.35, 51.52, 6.67, 6.85),
    "Wien":             (48.12, 48.32, 16.18, 16.58),
    "Zürich":           (47.32, 47.43, 8.46, 8.60),
    "Bern":             (46.92, 46.97, 7.39, 7.48),
    "Salzburg":         (47.77, 47.83, 12.98, 13.10),
    "Graz":             (47.03, 47.10, 15.39, 15.50),
}


# ---------------------------------------------------------------------------
# Hilfsfunktionen
# ---------------------------------------------------------------------------

def slugify(text: str) -> str:
    """Erzeugt einen URL-sicheren Slug aus deutschem Text."""
    text = normalize("NFKD", text).encode("ascii", "ignore").decode()
    text = text.lower().strip()
    text = re.sub(r"[^a-z0-9]+", "-", text)
    return text.strip("-")


def esc(text) -> str:
    """HTML-Escape."""
    if text is None:
        return ""
    return html.escape(str(text))


def load_template(name: str) -> Template:
    """Lädt ein HTML-Template aus dem templates/-Ordner."""
    path = TEMPLATE_DIR / name
    return Template(path.read_text(encoding="utf-8"))


def score_label(score) -> str:
    """Bewertungslabel für Restaurant-Score."""
    try:
        s = float(score)
    except (TypeError, ValueError):
        return "Keine Bewertung"
    if s >= 8:
        return "Sehr gut geeignet"
    elif s >= 6:
        return "Gut geeignet"
    elif s >= 4:
        return "Eingeschränkt geeignet"
    else:
        return "Wenig geeignet"


def score_farbe(score) -> str:
    try:
        s = float(score)
    except (TypeError, ValueError):
        return "#888"
    if s >= 8:
        return "#2ecc40"
    elif s >= 6:
        return "#ff851b"
    elif s >= 4:
        return "#ffdc00"
    else:
        return "#888"


def aufzug_status_text(state: str) -> tuple[str, str]:
    """Gibt (Text, CSS-Klasse) für den Aufzugsstatus zurück."""
    s = (state or "").upper()
    if s == "ACTIVE":
        return "In Betrieb", "status-ok"
    elif s == "INACTIVE":
        return "Außer Betrieb", "status-defekt"
    else:
        return "Status unbekannt", "status-unbekannt"


def heute() -> str:
    return date.today().strftime("%d.%m.%Y")


def karten_daten(items: list, name_key="name", max_marker=300) -> tuple[str, float, float]:
    """Erzeugt JSON für Leaflet-Marker und berechnet den Kartenmittelpunkt."""
    with_coords = [i for i in items if i.get("lat") and i.get("lon")]
    marker = [
        {"n": (i.get(name_key) or i.get("titel") or i.get("name") or i.get("description") or ""),
         "a": i["lat"], "o": i["lon"]}
        for i in with_coords[:max_marker]
    ]
    if with_coords:
        center_lat = sum(i["lat"] for i in with_coords) / len(with_coords)
        center_lon = sum(i["lon"] for i in with_coords) / len(with_coords)
    else:
        center_lat, center_lon = 51.1657, 10.4515  # DE-Mitte
    return json.dumps(marker, ensure_ascii=False), center_lat, center_lon


# ---------------------------------------------------------------------------
# Daten laden
# ---------------------------------------------------------------------------

def lade_restaurants(pfad: str) -> dict[str, list]:
    """Lädt Restaurant-JSON und gruppiert nach Stadt."""
    print(f"  Lade Restaurants aus {pfad} ...")
    with open(pfad, "r", encoding="utf-8") as f:
        daten = json.load(f)

    nach_stadt = defaultdict(list)
    for r in daten:
        stadt = (r.get("stadt") or r.get("city") or "").strip()
        if not stadt:
            continue
        nach_stadt[stadt].append(r)

    print(f"  → {len(daten)} Restaurants in {len(nach_stadt)} Städten")
    return dict(nach_stadt)


def lade_aufzuege(db_pfad: str) -> dict[str, list]:
    """Lädt Aufzugsdaten und gruppiert nach Bahnhof."""
    print(f"  Lade Aufzüge aus {db_pfad} ...")
    if not os.path.exists(db_pfad):
        raise FileNotFoundError(db_pfad)
    con = sqlite3.connect(f"file:{db_pfad}?mode=ro", uri=True)
    con.row_factory = sqlite3.Row

    # Stations mit Aufzügen
    try:
        rows = con.execute("""
            SELECT s.name AS station_name,
                   l.id AS lift_id,
                   l.description,
                   l.state,
                   l.source,
                   l.lat, l.lon,
                   l.updated_at
            FROM stations s
            JOIN lifts l ON l.station_number = s.station_number
            ORDER BY s.name, l.description
        """).fetchall()
    except sqlite3.OperationalError as e:
        print(f"  ⚠ Aufzug-DB-Fehler: {e}")
        con.close()
        return {}

    nach_bahnhof = defaultdict(list)
    for row in rows:
        nach_bahnhof[row["station_name"]].append(dict(row))

    con.close()
    print(f"  → {len(rows)} Aufzüge an {len(nach_bahnhof)} Bahnhöfen")
    return dict(nach_bahnhof)


def lade_unterkuenfte(json_pfad: str) -> dict[str, list]:
    """Lädt Unterkünfte aus JSON und gruppiert nach Region."""
    print(f"  Lade Unterkünfte aus {json_pfad} ...")
    if not os.path.exists(json_pfad):
        raise FileNotFoundError(json_pfad)

    with open(json_pfad, "r", encoding="utf-8") as f:
        daten = json.load(f)

    # Score-Filter: nur ab 5
    daten = [u for u in daten if float(u.get("score", 0) or 0) >= 5]
    # Sortieren: beste zuerst
    daten.sort(key=lambda u: -float(u.get("score", 0) or 0))

    nach_region = defaultdict(list)
    for u in daten:
        region = (u.get("region") or "").strip()
        if not region:
            continue
        nach_region[region].append(u)

    print(f"  → {len(daten)} Unterkünfte (Score ≥ 5) in {len(nach_region)} Regionen")
    return dict(nach_region)


# ---------------------------------------------------------------------------
# Seiten generieren
# ---------------------------------------------------------------------------

def finde_match(name: str, daten: dict, alias_map: dict = None) -> tuple[str, list]:
    """Findet den besten Match in den Daten (exakt, case-insensitive, Prefix)."""
    # Exakt
    if name in daten:
        return name, daten[name]
    # Case-insensitive exakt
    lower = name.lower()
    for key, val in daten.items():
        if key.lower() == lower:
            return key, val
    # Prefix-Match: "Ostsee" findet "Ostsee / Rügen" etc.
    # Sammle alle Treffer und vereinige sie
    prefix_matches = []
    for key, val in daten.items():
        key_lower = key.lower()
        # Key beginnt mit Suchbegriff (z.B. "Ostsee" → "Ostsee / Rügen")
        if key_lower.startswith(lower):
            prefix_matches.append((key, val))
        # Oder Suchbegriff ist ein eigenes Wort im Key (z.B. "Rügen" in "Ostsee / Rügen")
        elif f"/ {lower}" in key_lower or f"({lower}" in key_lower:
            prefix_matches.append((key, val))
    if prefix_matches:
        # Alle Einträge zusammenführen
        merged = []
        for _, val in prefix_matches:
            merged.extend(val)
        display_name = name  # Anzeige bleibt der Suchbegriff
        return display_name, merged
    return name, []


def generiere_essen_seite(stadt: str, restaurants: list, tmpl: Template,
                          output_dir: Path) -> str | None:
    """Generiert eine Restaurant-Stadtseite. Gibt den relativen Pfad zurück."""
    if not restaurants:
        return None

    slug = slugify(stadt)
    rel_path = f"essen/{slug}/index.html"
    out_path = output_dir / "essen" / slug
    out_path.mkdir(parents=True, exist_ok=True)

    # Sortieren: beste Bewertung zuerst
    def sort_key(r):
        try:
            return -float(r.get("score", 0) or 0)
        except (ValueError, TypeError):
            return 0
    restaurants.sort(key=sort_key)

    # Statistiken
    total = len(restaurants)
    mit_wc = sum(1 for r in restaurants if (r.get("wc") or "").lower() not in ("", "nein", "unbekannt"))
    geeignet = sum(1 for r in restaurants if float(r.get("score", 0) or 0) >= 6)

    # Restaurant-Zeilen (max 200 für die Seite, Rest in der App)
    zeilen = []
    for r in restaurants[:200]:
        name = esc(r.get("name") or r.get("titel") or "Unbenannt")
        adresse = esc(r.get("adresse") or r.get("strasse") or "")
        score = r.get("score", 0) or 0
        wc = esc(r.get("wc") or "k.A.")
        zugang = esc(r.get("zugang") or "k.A.")
        zeilen.append(f"""<tr>
<td class="name">{name}</td>
<td class="adresse">{adresse}</td>
<td class="score" style="color:{score_farbe(score)}">{score_label(score)}</td>
<td class="detail">{zugang}</td>
<td class="detail">{wc}</td>
</tr>""")

    rest_hinweis = ""
    if total > 200:
        rest_hinweis = f'<p class="rest-hinweis">Hier sind die 200 bestbewerteten von {total} Ergebnissen. Alle {total} Restaurants findest du in der <a href="{SITE_URL}/#app">App</a>.</p>'

    # Schema.org JSON-LD
    schema = json.dumps({
        "@context": "https://schema.org",
        "@type": "ItemList",
        "name": f"Rollstuhlgerechte Restaurants in {stadt}",
        "description": f"{total} rollstuhlgerechte Restaurants in {stadt}, bewertet nach Barrierefreiheit.",
        "numberOfItems": total,
        "itemListElement": [
            {
                "@type": "ListItem",
                "position": i + 1,
                "item": {
                    "@type": "Restaurant",
                    "name": r.get("name") or r.get("titel") or "Unbenannt",
                    "address": r.get("adresse") or r.get("strasse") or "",
                }
            }
            for i, r in enumerate(restaurants[:10])
        ]
    }, ensure_ascii=False, indent=2)

    content = tmpl.substitute(
        stadt=esc(stadt),
        titel=f"Rollstuhlgerechte Restaurants in {stadt}",
        meta_description=f"{total} rollstuhlgerechte Restaurants in {stadt} – mit Bewertung für Zugang, WC und Platz. Finde barrierefreie Restaurants in {stadt}.",
        canonical=f"{SITE_URL}/essen/{slug}/",
        breadcrumb_parent="Essen",
        breadcrumb_parent_url=f"{SITE_URL}/essen/",
        h1=f"Rollstuhlgerechte Restaurants in {stadt}",
        intro=f"""In {stadt} haben wir <strong>{total} Restaurants</strong> auf Barrierefreiheit geprüft.
Davon sind <strong>{geeignet}</strong> gut oder sehr gut geeignet für Rollstuhlfahrer.
{mit_wc} haben ein barrierefreies WC.""",
        stats_total=str(total),
        stats_geeignet=str(geeignet),
        stats_wc=str(mit_wc),
        karten_json=karten_daten(restaurants)[0],
        center_lat=str(karten_daten(restaurants)[1]),
        center_lon=str(karten_daten(restaurants)[2]),
        tabelle="\n".join(zeilen),
        rest_hinweis=rest_hinweis,
        schema_json=schema,
        kategorie="essen",
        datum=heute(),
        site_url=SITE_URL,
    )

    (out_path / "index.html").write_text(content, encoding="utf-8")
    return rel_path


def generiere_aufzuege_seite(bahnhof: str, aufzuege: list, tmpl: Template,
                              output_dir: Path) -> str | None:
    """Generiert eine Bahnhofs-Aufzugseite."""
    if not aufzuege:
        return None

    slug = slugify(bahnhof)
    rel_path = f"aufzuege/{slug}/index.html"
    out_path = output_dir / "aufzuege" / slug
    out_path.mkdir(parents=True, exist_ok=True)

    total = len(aufzuege)
    aktiv = sum(1 for a in aufzuege if (a.get("state") or "").upper() == "ACTIVE")
    defekt = sum(1 for a in aufzuege if (a.get("state") or "").upper() == "INACTIVE")
    unbekannt = total - aktiv - defekt

    zeilen = []
    for a in aufzuege:
        desc = esc(a.get("description") or "Aufzug")
        status_text, status_class = aufzug_status_text(a.get("state"))
        source = esc(a.get("source") or "")
        updated = esc(a.get("updated_at") or "")
        zeilen.append(f"""<tr>
<td class="name">{desc}</td>
<td class="status {status_class}">{status_text}</td>
<td class="detail">{source}</td>
<td class="detail">{updated}</td>
</tr>""")

    if defekt > 0:
        status_summary = f'<span class="status-defekt">⚠ {defekt} Aufzug{"" if defekt == 1 else "züge"} außer Betrieb</span>'
    elif aktiv == total:
        status_summary = '<span class="status-ok">✓ Alle Aufzüge in Betrieb</span>'
    else:
        status_summary = f'{aktiv} in Betrieb, {unbekannt} ohne Statusmeldung'

    schema = json.dumps({
        "@context": "https://schema.org",
        "@type": "TrainStation",
        "name": bahnhof,
        "description": f"Aufzugsstatus am Bahnhof {bahnhof}: {total} Aufzüge, {aktiv} in Betrieb.",
        "amenityFeature": [
            {
                "@type": "LocationFeatureSpecification",
                "name": "Aufzüge",
                "value": total,
            }
        ]
    }, ensure_ascii=False, indent=2)

    content = tmpl.substitute(
        stadt=esc(bahnhof),
        titel=f"Aufzugsstatus {bahnhof}",
        meta_description=f"Aktueller Aufzugsstatus am Bahnhof {bahnhof}: {total} Aufzüge, Live-Status. Barrierefreier Zugang zum Bahnhof {bahnhof}.",
        canonical=f"{SITE_URL}/aufzuege/{slug}/",
        breadcrumb_parent="Aufzüge",
        breadcrumb_parent_url=f"{SITE_URL}/aufzuege/",
        h1=f"Aufzugsstatus {bahnhof}",
        intro=f"""Am Bahnhof {bahnhof} gibt es <strong>{total} Aufzüge</strong>.
{status_summary}. Die Daten werden regelmäßig aktualisiert.""",
        stats_total=str(total),
        stats_geeignet=str(aktiv),
        stats_wc=str(defekt),
        karten_json=karten_daten(aufzuege, name_key="description")[0],
        center_lat=str(karten_daten(aufzuege, name_key="description")[1]),
        center_lon=str(karten_daten(aufzuege, name_key="description")[2]),
        tabelle="\n".join(zeilen),
        rest_hinweis="",
        schema_json=schema,
        kategorie="aufzuege",
        datum=heute(),
        site_url=SITE_URL,
    )

    (out_path / "index.html").write_text(content, encoding="utf-8")
    return rel_path


def generiere_ferien_seite(region: str, unterkuenfte: list, tmpl: Template,
                            output_dir: Path) -> str | None:
    """Generiert eine Unterkünfte-Regionsseite."""
    if not unterkuenfte:
        return None

    slug = slugify(region)
    rel_path = f"ferien/{slug}/index.html"
    out_path = output_dir / "ferien" / slug
    out_path.mkdir(parents=True, exist_ok=True)

    total = len(unterkuenfte)
    mit_haustier = sum(1 for u in unterkuenfte if (u.get("haustier") or "").strip().lower() in ("ja", "yes", "true", "1"))
    top_score = sum(1 for u in unterkuenfte if float(u.get("score", 0) or 0) >= 8)

    zeilen = []
    for u in unterkuenfte[:100]:
        name = esc(u.get("titel") or u.get("name") or "Unbenannt")
        url = esc(u.get("url") or "")
        score = u.get("score", 0) or 0
        personen = u.get("personen_max") or u.get("personen") or ""
        personen_str = esc(str(personen)) if personen else "k.A."
        schlafzimmer = esc(str(u.get("schlafzimmer") or "k.A."))
        haustier_raw = (u.get("haustier") or "").strip().lower()
        haustier = "Ja" if haustier_raw in ("ja", "yes", "true", "1") else ("k.A." if not haustier_raw else "Nein")
        typ = esc(u.get("typ") or "Unterkunft")
        link = f'<a href="{url}" rel="nofollow noopener" target="_blank">{name}</a>' if url else name
        zeilen.append(f"""<tr>
<td class="name">{link}</td>
<td class="detail">{typ}</td>
<td class="score" style="color:{score_farbe(score)}">{score_label(score)}</td>
<td class="detail">{personen_str} Pers.</td>
<td class="detail">{haustier}</td>
</tr>""")

    rest_hinweis = ""
    if total > 100:
        rest_hinweis = f'<p class="rest-hinweis">Die 100 bestbewerteten von {total} Unterkünften. Alle findest du in der <a href="{SITE_URL}/#app">App</a>.</p>'

    schema = json.dumps({
        "@context": "https://schema.org",
        "@type": "ItemList",
        "name": f"Barrierefreie Ferienhäuser {region}",
        "description": f"{total} barrierefreie Unterkünfte in der Region {region}.",
        "numberOfItems": total,
    }, ensure_ascii=False, indent=2)

    content = tmpl.substitute(
        stadt=esc(region),
        titel=f"Barrierefreie Ferienhäuser {region}",
        meta_description=f"{total} barrierefreie Ferienhäuser und Unterkünfte in {region} – geprüft auf Rollstuhlgerechtigkeit mit Bewertung.",
        canonical=f"{SITE_URL}/ferien/{slug}/",
        breadcrumb_parent="Ferien",
        breadcrumb_parent_url=f"{SITE_URL}/ferien/",
        h1=f"Barrierefreie Ferienhäuser {region}",
        intro=f"""In der Region {region} haben wir <strong>{total} barrierefreie Unterkünfte</strong> gefunden und bewertet.
{top_score} davon haben die Bestnote. {mit_haustier} erlauben Haustiere.""",
        stats_total=str(total),
        stats_geeignet=str(top_score),
        stats_wc=str(mit_haustier),
        karten_json=karten_daten(unterkuenfte, name_key="titel")[0],
        center_lat=str(karten_daten(unterkuenfte, name_key="titel")[1]),
        center_lon=str(karten_daten(unterkuenfte, name_key="titel")[2]),
        tabelle="\n".join(zeilen),
        rest_hinweis=rest_hinweis,
        schema_json=schema,
        kategorie="ferien",
        datum=heute(),
        site_url=SITE_URL,
    )

    (out_path / "index.html").write_text(content, encoding="utf-8")
    return rel_path


# ---------------------------------------------------------------------------
# Index-Seiten (Übersicht aller Städte pro Kategorie)
# ---------------------------------------------------------------------------

def generiere_index_seite(kategorie: str, titel: str, beschreibung: str,
                          seiten: list[tuple[str, str, int]],
                          output_dir: Path):
    """Erzeugt eine Übersichtsseite für eine Kategorie."""
    tmpl = load_template("index.html")
    slug = kategorie
    out_path = output_dir / slug
    out_path.mkdir(parents=True, exist_ok=True)

    links = []
    for name, rel_path, count in sorted(seiten, key=lambda x: x[0]):
        url = f"{SITE_URL}/{rel_path.replace('/index.html', '/')}"
        links.append(
            f'<li><a href="{url}">{esc(name)}</a> <span class="count">{count} Einträge</span></li>'
        )

    content = tmpl.substitute(
        titel=titel,
        meta_description=beschreibung,
        canonical=f"{SITE_URL}/{slug}/",
        h1=titel,
        intro=beschreibung,
        liste="\n".join(links),
        kategorie=kategorie,
        datum=heute(),
        site_url=SITE_URL,
    )

    (out_path / "index.html").write_text(content, encoding="utf-8")


# ---------------------------------------------------------------------------
# Sitemap
# ---------------------------------------------------------------------------

# ---------------------------------------------------------------------------
# Parkplätze & Toiletten
# ---------------------------------------------------------------------------

def lade_orte(db_pfad: str, art: str) -> dict[str, list]:
    """Lädt Orte (parkplatz/toilette) aus daten.db und gruppiert per Bounding Box nach Stadt."""
    print(f"  Lade {art} aus {db_pfad} ...")
    if not os.path.exists(db_pfad):
        raise FileNotFoundError(db_pfad)
    con = sqlite3.connect(f"file:{db_pfad}?mode=ro", uri=True)
    con.row_factory = sqlite3.Row

    nach_stadt = {}
    total = 0
    for stadt, (lat1, lat2, lon1, lon2) in STAEDTE_BBOX.items():
        rows = con.execute("""
            SELECT id, name, lat, lon, eignung, kennzeichnungen, details
            FROM orte
            WHERE art = ? AND lat BETWEEN ? AND ? AND lon BETWEEN ? AND ?
            ORDER BY lat, lon
        """, (art, lat1, lat2, lon1, lon2)).fetchall()
        if rows:
            nach_stadt[stadt] = [dict(r) for r in rows]
            total += len(rows)

    con.close()
    print(f"  → {total} {art} in {len(nach_stadt)} Städten")
    return nach_stadt


def generiere_orte_seite(stadt: str, orte: list, art: str, tmpl: Template,
                          output_dir: Path) -> str | None:
    """Generiert eine Parkplatz- oder Toiletten-Stadtseite."""
    if not orte:
        return None

    slug = slugify(stadt)
    kategorie = {"ladestation": "ladestationen", "sport": "sport",
                 "parkplatz": "parkplaetze"}.get(art, "toiletten")
    rel_path = f"{kategorie}/{slug}/index.html"
    out_path = output_dir / kategorie / slug
    out_path.mkdir(parents=True, exist_ok=True)

    total = len(orte)

    # Kennzeichnungen parsen (JSON-String)
    def parse_kennzeichnungen(k):
        if not k:
            return ""
        try:
            items = json.loads(k)
            return ", ".join(i.get("text", "") for i in items if i.get("text"))
        except (json.JSONDecodeError, TypeError):
            return str(k)

    def parse_details(d):
        if not d:
            return ""
        try:
            items = json.loads(d)
            return "; ".join(str(i) for i in items if i)
        except (json.JSONDecodeError, TypeError):
            return str(d)

    # Statistiken
    barrierefrei = sum(1 for o in orte if (o.get("eignung") or "").lower() == "barrierefrei")

    # Dritte Stat: kostenlos/öffentlich aus Kennzeichnungen parsen
    def hat_kennzeichnung(o, *begriffe):
        k = o.get("kennzeichnungen") or ""
        kl = k.lower()
        return any(b in kl for b in begriffe)

    stat2_count = barrierefrei
    th_cols = '<th scope="col">Standort</th><th scope="col">Eignung</th><th scope="col">Merkmale</th><th scope="col">Details</th>'
    if art == "parkplatz":
        stat3_count = sum(1 for o in orte if hat_kennzeichnung(o, "kostenlos"))
        art_label = "Behindertenparkplätze"
        art_singular = "Behindertenparkplatz"
        h1 = f"Behindertenparkplätze in {stadt}"
        meta_desc = f"{total} Behindertenparkplätze in {stadt} – Standorte auf der Karte. Barrierefreie Parkplätze in {stadt} finden."
        intro = f"""In {stadt} haben wir <strong>{total} {art_label}</strong> erfasst.
{barrierefrei} davon sind als barrierefrei gekennzeichnet."""
    elif art == "ladestation":
        stat2_count = sum(1 for o in orte if hat_kennzeichnung(o, "24/7"))
        stat3_count = sum(1 for o in orte if hat_kennzeichnung(o, "kostenlos"))
        art_label = "E-Ladestationen"
        art_singular = "E-Ladestation"
        h1 = f"E-Ladestationen in {stadt}"
        meta_desc = (f"{total} E-Ladestationen in {stadt} auf der Karte – mit Schwerbehindertenausweis "
                     f"(aG, Bl, H) darfst du dort auch parken.")
        intro = f"""In {stadt} haben wir <strong>{total} E-Ladestationen</strong> erfasst,
{stat2_count} davon rund um die Uhr zugänglich. Mit Schwerbehindertenausweis darfst du hier parken."""
    elif art == "sport":
        stat3_count = sum(1 for o in orte if hat_kennzeichnung(o, "rolli-wc"))
        art_label = "Barrierefreie Sportstätten"
        art_singular = "Sportstätte"
        h1 = f"Barrierefreie Sportstätten in {stadt}"
        meta_desc = (f"{total} rollstuhlgerechte Sportstätten in {stadt}: Schwimmbäder, Sporthallen, "
                     f"Fitnessstudios und Stadien mit Rollstuhl-Angabe auf der Karte.")
        intro = f"""In {stadt} haben wir <strong>{total} Sportstätten</strong> mit Rollstuhl-Angabe erfasst –
Schwimmbäder, Hallen, Fitnessstudios und Stadien. {barrierefrei} davon sind vollständig rollstuhlgerecht,
{stat3_count} haben ein Rolli-WC."""
    else:
        stat3_count = sum(1 for o in orte if hat_kennzeichnung(o, "öffentlich", "oeffentlich"))
        art_label = "Barrierefreie Toiletten"
        art_singular = "Barrierefreie Toilette"
        h1 = f"Barrierefreie Toiletten in {stadt}"
        meta_desc = f"{total} barrierefreie Toiletten in {stadt} – Standorte und Ausstattung. Rollstuhlgerechte WCs in {stadt} finden."
        intro = f"""In {stadt} haben wir <strong>{total} {art_label}</strong> erfasst.
{barrierefrei} davon sind als barrierefrei gekennzeichnet."""

    zeilen = []
    for o in orte[:300]:
        name = esc(o.get("name") or art_singular)
        lat = o.get("lat", 0)
        lon = o.get("lon", 0)
        maps_url = f"https://www.openstreetmap.org/?mlat={lat}&amp;mlon={lon}#map=18/{lat}/{lon}"
        eignung = esc(o.get("eignung") or "k.A.")
        eignung_class = "status-ok" if eignung.lower() == "barrierefrei" else ""
        kennz = esc(parse_kennzeichnungen(o.get("kennzeichnungen")))
        details = esc(parse_details(o.get("details")))
        zeilen.append(f"""<tr>
<td class="name"><a href="{maps_url}" target="_blank" rel="noopener">{name}</a></td>
<td class="{eignung_class}">{eignung}</td>
<td class="detail">{kennz}</td>
<td class="detail">{details}</td>
</tr>""")

    rest_hinweis = ""
    if total > 300:
        rest_hinweis = f'<p class="rest-hinweis">Die ersten 300 von {total} Ergebnissen. Alle findest du in der <a href="{SITE_URL}/#app">App</a>.</p>'

    schema = json.dumps({
        "@context": "https://schema.org",
        "@type": "ItemList",
        "name": h1,
        "description": meta_desc,
        "numberOfItems": total,
    }, ensure_ascii=False, indent=2)

    # Karten-Daten (max 300 Marker)
    # Gleichmäßige Stichprobe über alle Orte (nicht nur die ersten 300)
    import random as _rnd
    karten_auswahl = orte if len(orte) <= 500 else _rnd.sample(orte, 500)
    karten_json = json.dumps([
        {"n": o.get("name") or art_singular,
         "a": o.get("lat", 0), "o": o.get("lon", 0)}
        for o in karten_auswahl
    ], ensure_ascii=False)

    # Mittelpunkt der Stadt
    bbox = STAEDTE_BBOX.get(stadt, (52.5, 52.5, 13.4, 13.4))
    center_lat = (bbox[0] + bbox[1]) / 2
    center_lon = (bbox[2] + bbox[3]) / 2

    content = tmpl.substitute(
        stadt=esc(stadt),
        titel=h1,
        meta_description=meta_desc,
        canonical=f"{SITE_URL}/{kategorie}/{slug}/",
        breadcrumb_parent=art_label,
        breadcrumb_parent_url=f"{SITE_URL}/{kategorie}/",
        h1=h1,
        intro=intro,
        stats_total=str(total),
        stats_geeignet=str(stat2_count),
        stats_wc=str(stat3_count),
        karten_json=karten_json,
        center_lat=str(center_lat),
        center_lon=str(center_lon),
        tabelle="\n".join(zeilen),
        rest_hinweis=rest_hinweis,
        schema_json=schema,
        kategorie=kategorie,
        datum=heute(),
        site_url=SITE_URL,
    )

    (out_path / "index.html").write_text(content, encoding="utf-8")
    return rel_path


def generiere_sitemap(alle_seiten: list[str], output_dir: Path):
    """Erzeugt eine sitemap-seo.xml für die generierten Seiten."""
    today = date.today().isoformat()
    urls = [f"""  <url>
    <loc>{SITE_URL}/{p.replace('/index.html', '/')}</loc>
    <lastmod>{today}</lastmod>
    <changefreq>weekly</changefreq>
  </url>""" for p in alle_seiten]

    # Index-Seiten
    for kat in ("essen", "ferien", "aufzuege", "parkplaetze", "toiletten", "ladestationen", "sport"):
        if not (output_dir / kat / "index.html").exists():
            continue
        urls.insert(0, f"""  <url>
    <loc>{SITE_URL}/{kat}/</loc>
    <lastmod>{today}</lastmod>
    <changefreq>weekly</changefreq>
  </url>""")

    sitemap = f"""<?xml version="1.0" encoding="UTF-8"?>
<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">
{chr(10).join(urls)}
</urlset>"""

    (output_dir / "sitemap-seo.xml").write_text(sitemap, encoding="utf-8")
    print(f"\n  Sitemap: {len(urls)} URLs → sitemap-seo.xml")


# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------

def main():
    parser = argparse.ArgumentParser(description="SEO-Landingpage-Generator")
    parser.add_argument("--output", default=DEFAULT_OUTPUT, help="Zielverzeichnis")
    parser.add_argument("--restaurants", default=DEFAULT_RESTAURANT_JSON, help="Pfad zur Restaurant-JSON")
    parser.add_argument("--aufzug-db", default=DEFAULT_AUFZUG_DB, help="Pfad zur Aufzug-DB")
    parser.add_argument("--ferien-json", default=DEFAULT_FERIEN_JSON, help="Pfad zur unterkuenfte.json")
    parser.add_argument("--orte-db", default=DEFAULT_ORTE_DB, help="Pfad zur daten.db (Parkplätze/Toiletten)")
    parser.add_argument("--dry-run", action="store_true", help="Nur Statistiken ausgeben")
    args = parser.parse_args()

    output_dir = Path(args.output)
    print(f"SEO-Generator – {heute()}")
    print(f"Ziel: {output_dir}\n")

    alle_seiten = []

    # --- Restaurants ---
    print("═══ RESTAURANTS ═══")
    try:
        restaurants = lade_restaurants(args.restaurants)
        tmpl_essen = load_template("essen.html")
        essen_seiten = []
        for stadt in STAEDTE_ESSEN:
            match_name, daten = finde_match(stadt, restaurants)
            if not daten:
                print(f"  ⏭ {stadt}: keine Daten")
                continue
            rel = generiere_essen_seite(match_name, daten, tmpl_essen, output_dir)
            if rel:
                essen_seiten.append((match_name, rel, len(daten)))
                alle_seiten.append(rel)
                print(f"  ✓ {match_name}: {len(daten)} Restaurants")

        if essen_seiten:
            generiere_index_seite(
                "essen",
                "Rollstuhlgerechte Restaurants in Deutschland, Österreich und der Schweiz",
                f"Barrierefreie Restaurants in {len(essen_seiten)} Städten – mit Bewertung für Zugang, WC und Platz.",
                essen_seiten, output_dir
            )
    except FileNotFoundError:
        print(f"  ⚠ Restaurant-JSON nicht gefunden: {args.restaurants}")

    # --- Aufzüge ---
    print("\n═══ AUFZÜGE ═══")
    try:
        aufzuege = lade_aufzuege(args.aufzug_db)
        tmpl_aufzuege = load_template("aufzuege.html")
        aufzug_seiten = []
        for bhf in BAHNHOEFE_TOP:
            match_name, daten = finde_match(bhf, aufzuege)
            if not daten:
                print(f"  ⏭ {bhf}: keine Daten")
                continue
            rel = generiere_aufzuege_seite(match_name, daten, tmpl_aufzuege, output_dir)
            if rel:
                aufzug_seiten.append((match_name, rel, len(daten)))
                alle_seiten.append(rel)
                print(f"  ✓ {match_name}: {len(daten)} Aufzüge")

        if aufzug_seiten:
            generiere_index_seite(
                "aufzuege",
                "Aufzugsstatus an Bahnhöfen – Live-Daten",
                f"Aktueller Aufzugsstatus an {len(aufzug_seiten)} Bahnhöfen in Deutschland, Österreich und der Schweiz.",
                aufzug_seiten, output_dir
            )
    except FileNotFoundError:
        print(f"  ⚠ Aufzug-DB nicht gefunden: {args.aufzug_db}")

    # --- Ferien ---
    print("\n═══ UNTERKÜNFTE ═══")
    try:
        unterkuenfte = lade_unterkuenfte(args.ferien_json)
        tmpl_ferien = load_template("ferien.html")
        ferien_seiten = []
        for region in REGIONEN_FERIEN:
            match_name, daten = finde_match(region, unterkuenfte)
            if not daten:
                print(f"  ⏭ {region}: keine Daten")
                continue
            rel = generiere_ferien_seite(match_name, daten, tmpl_ferien, output_dir)
            if rel:
                ferien_seiten.append((match_name, rel, len(daten)))
                alle_seiten.append(rel)
                print(f"  ✓ {match_name}: {len(daten)} Unterkünfte")

        if ferien_seiten:
            generiere_index_seite(
                "ferien",
                "Barrierefreie Ferienhäuser und Unterkünfte",
                f"Geprüfte barrierefreie Unterkünfte in {len(ferien_seiten)} Regionen – bewertet auf Rollstuhlgerechtigkeit.",
                ferien_seiten, output_dir
            )
    except FileNotFoundError:
        print(f"  ⚠ unterkuenfte.json nicht gefunden: {args.ferien_json}")

    # --- Parkplätze ---
    print("\n═══ PARKPLÄTZE ═══")
    try:
        parkplaetze = lade_orte(args.orte_db, "parkplatz")
        tmpl_orte = load_template("parkplaetze.html")
        park_seiten = []
        for stadt in STAEDTE_BBOX:
            daten = parkplaetze.get(stadt, [])
            if not daten:
                print(f"  ⏭ {stadt}: keine Daten")
                continue
            rel = generiere_orte_seite(stadt, daten, "parkplatz", tmpl_orte, output_dir)
            if rel:
                park_seiten.append((stadt, rel, len(daten)))
                alle_seiten.append(rel)
                print(f"  ✓ {stadt}: {len(daten)} Parkplätze")

        if park_seiten:
            generiere_index_seite(
                "parkplaetze",
                "Behindertenparkplätze in Deutschland, Österreich und der Schweiz",
                f"Barrierefreie Parkplätze in {len(park_seiten)} Städten – Standorte und Merkmale.",
                park_seiten, output_dir
            )
    except FileNotFoundError:
        print(f"  ⚠ daten.db nicht gefunden: {args.orte_db}")

    # --- Toiletten ---
    print("\n═══ TOILETTEN ═══")
    try:
        toiletten = lade_orte(args.orte_db, "toilette")
        tmpl_toil = load_template("toiletten.html")
        toil_seiten = []
        for stadt in STAEDTE_BBOX:
            daten = toiletten.get(stadt, [])
            if not daten:
                print(f"  ⏭ {stadt}: keine Daten")
                continue
            rel = generiere_orte_seite(stadt, daten, "toilette", tmpl_toil, output_dir)
            if rel:
                toil_seiten.append((stadt, rel, len(daten)))
                alle_seiten.append(rel)
                print(f"  ✓ {stadt}: {len(daten)} Toiletten")

        if toil_seiten:
            generiere_index_seite(
                "toiletten",
                "Barrierefreie Toiletten in Deutschland, Österreich und der Schweiz",
                f"Rollstuhlgerechte WCs in {len(toil_seiten)} Städten – Standorte und Ausstattung.",
                toil_seiten, output_dir
            )
    except FileNotFoundError:
        print(f"  ⚠ daten.db nicht gefunden: {args.orte_db}")

    # --- Ladestationen ---
    print("\n═══ LADESTATIONEN ═══")
    try:
        ladestationen = lade_orte(args.orte_db, "ladestation")
        tmpl_laden = load_template("ladestationen.html")
        laden_seiten = []
        for stadt in STAEDTE_LADEN:
            daten = ladestationen.get(stadt, [])
            if not daten:
                print(f"  ⏭ {stadt}: keine Daten")
                continue
            rel = generiere_orte_seite(stadt, daten, "ladestation", tmpl_laden, output_dir)
            if rel:
                laden_seiten.append((stadt, rel, len(daten)))
                alle_seiten.append(rel)
                print(f"  ✓ {stadt}: {len(daten)} Ladestationen")

        if laden_seiten:
            generiere_index_seite(
                "ladestationen",
                "E-Ladestationen in Deutschland, Österreich und der Schweiz",
                f"E-Ladestationen in {len(laden_seiten)} Städten – mit Behindertenausweis auch hier parken.",
                laden_seiten, output_dir
            )
    except FileNotFoundError:
        print(f"  ⚠ daten.db nicht gefunden: {args.orte_db}")

    # --- Sportstätten ---
    print("\n═══ SPORTSTÄTTEN ═══")
    try:
        sport = lade_orte(args.orte_db, "sport")
        tmpl_sport = load_template("sport.html")
        sport_seiten = []
        for stadt in STAEDTE_BBOX:
            daten = sport.get(stadt, [])
            if not daten:
                print(f"  ⏭ {stadt}: keine Daten")
                continue
            rel = generiere_orte_seite(stadt, daten, "sport", tmpl_sport, output_dir)
            if rel:
                sport_seiten.append((stadt, rel, len(daten)))
                alle_seiten.append(rel)
                print(f"  ✓ {stadt}: {len(daten)} Sportstätten")

        if sport_seiten:
            generiere_index_seite(
                "sport",
                "Barrierefreie Sportstätten in Deutschland, Österreich und der Schweiz",
                f"Rollstuhlgerechte Schwimmbäder, Sporthallen, Fitnessstudios und Stadien in {len(sport_seiten)} Städten.",
                sport_seiten, output_dir
            )
    except FileNotFoundError:
        print(f"  ⚠ daten.db nicht gefunden: {args.orte_db}")

    # --- Sitemap ---
    if alle_seiten:
        generiere_sitemap(alle_seiten, output_dir)

    print(f"\n{'═'*50}")
    print(f"Fertig. {len(alle_seiten)} Seiten generiert.")
    if alle_seiten:
        print(f"Sitemap: {output_dir}/sitemap-seo.xml")
        print(f"\nNächster Schritt: sitemap-seo.xml in die bestehende")
        print(f"sitemap.xml einbinden oder in der Search Console einreichen.")


if __name__ == "__main__":
    main()
