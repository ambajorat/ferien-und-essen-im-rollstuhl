#!/usr/bin/env python3
"""Startseite: eigener Inhalt für Sportstätten (idempotent, legt Sicherung an).

- „Neu"-Kasten (2.3, Schweizer Aufzüge) → „Neu: Barrierefreie Sportstätten"
- „Vier Dinge, die die App kann" → „Fünf Dinge", neuer Bereich „Sport"
- einzelne Sport-Zeile aus „In der Nähe" entfernt (steht jetzt im eigenen Bereich)

Aufruf auf dem VPS:  sudo python3 startseite_sport2.py
"""
import collections, json, re, shutil, sys
from pathlib import Path

WEB = Path("/var/www/barrierefrei-unterwegs")
IDX = WEB / "index.html"
FEED = Path("/home/ambajorat/ferienhaus-agent/barrierefreie-sport.json")

t = IDX.read_text(encoding="utf-8")
if 'id="bereich-sport"' in t:
    sys.exit("Sport-Bereich ist schon drin – nichts zu tun.")

orte = json.loads(FEED.read_text(encoding="utf-8"))
n = len(orte)
e = collections.Counter(o.get("eignung") for o in orte)
de = lambda x: f"{x:,}".replace(",", ".")
N, VOLL, TEIL = de(n), de(e.get("barrierefrei", 0)), de(e.get("eingeschraenkt", 0))

staedte = [("hamburg", "Hamburg"), ("berlin", "Berlin"), ("muenchen", "München"), ("koeln", "Köln"),
           ("dresden", "Dresden"), ("wien", "Wien"), ("zuerich", "Zürich")]
links = [f'<a href="/sport/{s}/">{name}</a>' for s, name in staedte
         if (WEB / "sport" / s / "index.html").exists()][:6]
links.append('<a href="/sport/">alle Städte →</a>')
LINKS = " · ".join(links)

NEU = f'''<section id="neu" class="neu">
      <h2>Neu: Barrierefreie Sportstätten</h2>
      <p class="unter">Schwimmbad, Sporthalle, Fitnessstudio – und vorher wissen, ob man reinkommt.</p>
      <p>{N} Sportstätten in Deutschland, Österreich und der Schweiz, für die eine Angabe zur Rollstuhl-Zugänglichkeit vorliegt: Schwimmbäder, Sporthallen, Sportzentren, Fitnessstudios, Stadien und Eisbahnen. {VOLL} davon sind als rollstuhlgerecht eingetragen, {TEIL} als eingeschränkt zugänglich. Wo bekannt, steht dabei, ob es ein Rolli-WC gibt, welche Sportarten angeboten werden und ob Eintritt fällig ist.</p>
      <p>Die Daten kommen aus OpenStreetMap und aus geprüften Quellen wie <strong>Ginto</strong> (Schweiz) und dem <strong>Infoportal Barrierefrei</strong> der Stadt Dresden. Aufgenommen ist nur, was eine Rollstuhl-Angabe hat – lieber wenige tausend Orte mit Aussage als zehnmal so viele ohne.</p>
      <p class="stadtseiten">Sportstätten: {LINKS}</p>
      <p class="klein">Im Browser schon jetzt auf den Stadtseiten, in der App ab Version 2.4.2 unter „In der Nähe“ → „Sport“. „Eingeschränkt“ heißt: teilweise zugänglich – im Zweifel vorher nach Lifter im Becken, Umkleide oder Duschen fragen.</p>
    </section>'''

BEREICH = f'''<li id="bereich-sport">
          <h3>Sport</h3>
          <div>
            <p>Schwimmbäder, Sporthallen, Fitnessstudios und Stadien mit Angaben zur Rollstuhl-Zugänglichkeit – eingeordnet als rollstuhlgerecht oder eingeschränkt, dazu Rolli-WC, Sportarten und Eintritt, soweit bekannt. In der App unter „In der Nähe“, im Browser auf den Stadtseiten.</p>
            <p class="zahl">{N} Sportstätten in DACH, {VOLL} davon rollstuhlgerecht.</p>
            <a href="/sport/">Sportstätten nach Städten</a>
            <p class="stadtseiten">Stadtseiten: {LINKS}</p>
          </div>
        </li>
        <li>
          <h3>Aufzüge</h3>'''

# 1) Neu-Kasten ersetzen
m = re.search(r'<section id="neu" class="neu">.*?</section>', t, re.S)
if not m:
    sys.exit("Abbruch: Neu-Kasten nicht gefunden.")
t = t[:m.start()] + NEU + t[m.end():]

# 2) Überschrift Bereiche
if t.count("<h2>Vier Dinge, die die App kann</h2>") != 1:
    sys.exit("Abbruch: Überschrift „Vier Dinge…“ nicht gefunden.")
t = t.replace("<h2>Vier Dinge, die die App kann</h2>", "<h2>Fünf Dinge, die die App kann</h2>")

# 3) Einzelzeile aus „In der Nähe" entfernen
t = re.sub(r'\n\s*<p class="stadtseiten" id="sport">.*?</p>', "", t, flags=re.S)

# 4) Bereich Sport vor „Aufzüge" einfügen
a = '''<li>
          <h3>Aufzüge</h3>'''
if t.count(a) != 1:
    sys.exit("Abbruch: Bereich „Aufzüge“ nicht eindeutig gefunden.")
t = t.replace(a, BEREICH)

shutil.copy2(IDX, IDX.with_name("index.html.vor-sport2"))
IDX.write_text(t, encoding="utf-8")
print(f"Startseite aktualisiert: Neu-Kasten + Bereich Sport ({N} / {VOLL} rollstuhlgerecht / {TEIL} eingeschränkt), "
      f"{len(links) - 1} Stadtlinks. Sicherung: index.html.vor-sport2")
