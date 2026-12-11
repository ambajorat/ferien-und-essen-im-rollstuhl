#!/usr/bin/env python3
"""Startseite barrierefrei-unterwegs.info um Sportstätten ergänzen (idempotent).

Erst NACH Sport-Export + Generator-Lauf ausführen (braucht /sport/ und die Stadtseiten):
    sudo python3 startseite_sport.py
Legt vorher index.html.vor-sport an.
"""
import json, shutil, sys
from pathlib import Path

WEB = Path("/var/www/barrierefrei-unterwegs")
IDX = WEB / "index.html"
FEED = Path("/home/ambajorat/ferienhaus-agent/barrierefreie-sport.json")

if not (WEB / "sport" / "index.html").exists():
    sys.exit("Abbruch: /sport/ gibt es noch nicht – erst Export + generate.py laufen lassen.")

anzahl = 0
try:
    anzahl = len(json.loads(FEED.read_text(encoding="utf-8")))
except Exception as e:
    print(f"Hinweis: Feed nicht lesbar ({e}) – Text ohne Zahl.")
zahl_txt = f"{anzahl:,}".replace(",", ".") + " " if anzahl >= 1000 else ""

# Stadtlinks nur für Städte, deren Sportseite wirklich existiert
staedte = [("hamburg", "Hamburg"), ("berlin", "Berlin"), ("muenchen", "München"),
           ("koeln", "Köln"), ("dresden", "Dresden"), ("zuerich", "Zürich"), ("wien", "Wien")]
links = [f'<a href="/sport/{s}/">{n}</a>' for s, n in staedte if (WEB / "sport" / s / "index.html").exists()][:3]
links.append('<a href="/sport/">alle Städte →</a>')

t = IDX.read_text(encoding="utf-8")
if 'id="sport"' in t:
    sys.exit("Startseite enthält Sport schon – nichts zu tun.")

ERS = [
    ("214.000 Toiletten, Parkplätze und E-Ladestationen,",
     "214.000 Toiletten, Parkplätze und E-Ladestationen, rollstuhlgerechte Sportstätten,"),
    ("Essen, Ferien, Orte und E-Ladestationen in der Nähe,",
     "Essen, Ferien, Orte, E-Ladestationen und Sportstätten in der Nähe,"),
    ("Essen, Ferien, Orte und über 68.000 E-Ladestationen in Deutschland, Österreich und der Schweiz.",
     "Essen, Ferien, Orte, über 68.000 E-Ladestationen und barrierefreie Sportstätten in Deutschland, Österreich und der Schweiz."),
    ("Barrierefreie Toiletten, Behindertenparkplätze, Hotels und E-Ladestationen rund um den eigenen Standort.",
     "Barrierefreie Toiletten, Behindertenparkplätze, Hotels, E-Ladestationen und Sportstätten rund um den eigenen Standort."),
    ("darfst du in Deutschland auch dort parken.</p>",
     "darfst du in Deutschland auch dort parken.</p>\n"
     f'            <p class="stadtseiten" id="sport">Sportstätten: {zahl_txt}Schwimmbäder, Hallen, Fitnessstudios '
     f'und Stadien mit Rollstuhl-Angabe – {" · ".join(links)}</p>'),
]
fehlt = [a[:60] for a, _ in ERS if t.count(a) != 1]
if fehlt:
    sys.exit("Abbruch, Stellen nicht eindeutig gefunden:\n  " + "\n  ".join(fehlt))

shutil.copy2(IDX, IDX.with_name("index.html.vor-sport"))
for a, n in ERS:
    t = t.replace(a, n)
if 'href="/sport/"' not in t.split("</nav>")[0]:
    t = t.replace('<a href="/ladestationen/">E-Laden</a>',
                  '<a href="/ladestationen/">E-Laden</a>\n      <a href="/sport/">Sport</a>', 1)
IDX.write_text(t, encoding="utf-8")
print(f"Startseite aktualisiert ({anzahl} Sportstätten im Feed, Stadtlinks: {len(links) - 1}). "
      f"Sicherung: index.html.vor-sport")
