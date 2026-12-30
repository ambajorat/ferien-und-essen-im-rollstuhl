#!/usr/bin/env python3
"""Startseite: Bahnreisen mit Aufzugsprüfung (Version 3.1). Idempotent, legt Sicherung an.

- „Neu"-Kasten (Sportstätten) → „Neu in 3.1: Bahnreisen mit Aufzugsprüfung"
- „Fünf Dinge, die die App kann" → „Sechs Dinge", neuer Bereich „Bahnreisen"
- Screenshot „Bahnreise" als erstes Bild, Link zum App-Datenschutz im Fuß

Erst ausführen, wenn 3.1 im App Store ist. screen-reise-1.webp liegt neben dem Skript.
Aufruf auf dem VPS:  sudo python3 startseite_reise.py
"""
import os, re, shutil, sys, urllib.request
from pathlib import Path

WEB = Path(os.environ.get("WEB", "/var/www/barrierefrei-unterwegs"))
IDX = WEB / "index.html"
BILD = Path(__file__).resolve().parent / "screen-reise-1.webp"
REPO = "https://github.com/ambajorat/ferien-und-essen-im-rollstuhl"

t = IDX.read_text(encoding="utf-8")
if 'id="bereich-reise"' in t:
    sys.exit("Bahnreisen sind schon drin – nichts zu tun.")
if not BILD.exists():
    sys.exit(f"Bild fehlt: {BILD}")

# Den Quelltext nur verlinken, wenn das Repo wirklich öffentlich ist
try:
    offen = urllib.request.urlopen(REPO, timeout=15).status == 200
except Exception:
    offen = False
CODE = f' Der Programmcode ist offen: <a href="{REPO}">GitHub</a>.' if offen else ""

NEU = f'''<section id="neu" class="neu">
      <h2>Neu in 3.1: Bahnreisen mit Aufzugsprüfung</h2>
      <p class="unter">Verbindung suchen und vorher sehen, ob du zum Gleis und wieder weg kommst.</p>
      <p>Die App prüft jeden Einstieg, Umstieg und Ausstieg: Läuft der Aufzug zum Gleis? Ist der Bahnsteig ohne Stufen erreichbar? Grün heißt: Weg frei nach den vorliegenden Daten. Rot heißt: gestört. Was niemand bestätigt, zeigt die App als unklar.</p>
      <p>Bei Bahnhöfen der Deutschen Bahn stehen auch Bahnsteighöhe und mobiler Hublift dabei, soweit gemeldet. In mehreren Städten sind Aufzüge von U-Bahn und Stadtbahn dabei, am vollständigsten in Hamburg, Köln und München. Strecken, Bahnhöfe und einzelne Reisen lassen sich merken, ebenso, dass die Einstiegshilfe angemeldet ist.</p>
      <p class="klein">Die App meldet die Einstiegshilfe nicht für dich an, das geht weiter über die Mobilitätsservice-Zentrale der Bahn (<a href="tel:+493065212888">030 65212888</a>). Aufzüge fallen auch kurzfristig aus, also vor der Abfahrt noch einmal nachsehen. Verbindungen: <a href="https://transitous.org/sources">Transitous und Quellen</a>. Bahnsteige: DB InfraGO, OpenStation.{CODE}</p>
    </section>'''

BEREICH = '''<li id="bereich-reise">
          <h3>Bahnreisen</h3>
          <div>
            <p>Von Tür zu Gleis gedacht: Zu jeder Verbindung zeigt die App, ob die Aufzüge auf deinem Weg laufen, mit wählbarer Umsteigezeit von 5 bis 45 Minuten. Gemerkte Reisen prüft sie beim Öffnen neu.</p>
            <p class="zahl">Bahnsteigdaten für 5.600 Bahnhöfe in Deutschland.</p>
            <p class="klein">Nur in der App, ab Version 3.1.</p>
          </div>
        </li>
        <li>
          <h3>Aufzüge</h3>'''

FIG = ('<figure><a href="/img/screen-reise-1.webp"><img src="/img/screen-reise-1.webp" width="600" height="1090" '
       'alt="App-Ansicht Verbindung: Pinneberg, Hamburg Hbf und Frankfurt Hbf, an jedem Halt mit grünem Hinweis, '
       'dass das Gleis erreichbar ist" loading="lazy"></a><figcaption>Bahnreise</figcaption></figure>\n        ')


def ersetze(alt, neu, pflicht=True):
    global t
    if t.count(alt) != 1:
        if pflicht:
            sys.exit(f"Abbruch, Stelle nicht eindeutig gefunden: {alt[:70]!r}. Nichts geändert.")
        print(f"Hinweis, übersprungen: {alt[:70]!r}")
        return
    t = t.replace(alt, neu)


m = re.search(r'<section id="neu" class="neu">.*?</section>', t, re.S)
if not m:
    sys.exit("Abbruch: Neu-Kasten nicht gefunden. Nichts geändert.")
t = t[:m.start()] + NEU + t[m.end():]

ersetze("<h2>Fünf Dinge, die die App kann</h2>", "<h2>Sechs Dinge, die die App kann</h2>")
ersetze('Jeder Bereich ist auch ohne App im Browser nutzbar', 'Fast jeder Bereich ist auch ohne App im Browser nutzbar')
ersetze("<li>\n          <h3>Aufzüge</h3>", BEREICH)
ersetze('<div class="screens" aria-label="Screenshots der App">\n        ',
        '<div class="screens" aria-label="Screenshots der App">\n        ' + FIG)
ersetze(".screens{grid-template-columns:repeat(5,1fr)}", ".screens{grid-template-columns:repeat(6,1fr)}")

ersetze("Eine App für diese vier Fragen. ",
        "Eine App für diese vier Fragen – und neu in 3.1 für die ganze Bahnreise mit geprüften Aufzügen. ", False)
ersetze("Aufzüge mit Live-Status in Deutschland und – neu in 2.3 – auch in der Schweiz (SBB SIRI-SX).",
        "Aufzüge mit Live-Status in Deutschland und der Schweiz.", False)
ersetze("und – neu in 2.3 – in der Schweiz (SBB SIRI-SX:", "und in der Schweiz (SBB SIRI-SX:", False)
ersetze("Neu in 2.3: Live-Aufzugsstörungen für Schweizer Bahnhöfe (SBB SIRI-SX) direkt in Karte und Detailansicht.",
        "Neu in 3.1: Bahnreisen planen und vorher sehen, ob die Aufzüge laufen.", False)
ersetze("Live-Status von Bahnhofs-Aufzügen in Deutschland und ab Version 2.3 auch in der Schweiz (SBB SIRI-SX)",
        "Bahnreisen mit Aufzugsprüfung, Live-Status von Bahnhofs-Aufzügen in Deutschland und der Schweiz", False)
ersetze("84.000 Restaurants in DACH, 42.000 davon",
        "84.000 Restaurants in DACH mit Angaben zur Zugänglichkeit, 42.000 davon", False)
ersetze('<a href="https://ploetzlich-querschnitt.de/datenschutz/">Datenschutz</a> ·',
        '<a href="https://ploetzlich-querschnitt.de/datenschutz/">Datenschutz</a> ·\n'
        '        <a href="https://ploetzlich-querschnitt.de/datenschutzerklaerung-app-barrierefrei-unterwegs/">'
        'Datenschutz der App</a> ·', False)

ziel = WEB / "img" / BILD.name
shutil.copy2(BILD, ziel)
if os.geteuid() == 0:
    shutil.chown(ziel, "www-data", "www-data")
shutil.copy2(IDX, IDX.with_name("index.html.vor-reise"))
IDX.write_text(t, encoding="utf-8")
print(f"Startseite aktualisiert, Link zu GitHub: {'ja' if offen else 'nein, Repo nicht öffentlich'}. "
      "Sicherung: index.html.vor-reise")
