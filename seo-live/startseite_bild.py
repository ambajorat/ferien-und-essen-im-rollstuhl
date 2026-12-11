#!/usr/bin/env python3
"""Screenshot „Sport" in die Bildleiste der Startseite (5 Spalten statt 4). Idempotent.

Erwartet screen-sport-1.webp im selben Ordner wie dieses Skript.
Aufruf auf dem VPS:  sudo python3 startseite_bild.py
"""
import shutil, sys
from pathlib import Path

WEB = Path("/var/www/barrierefrei-unterwegs")
IDX = WEB / "index.html"
BILD = Path(__file__).resolve().parent / "screen-sport-1.webp"

t = IDX.read_text(encoding="utf-8")
if "screen-sport-1.webp" in t:
    sys.exit("Bild ist schon drin – nichts zu tun.")
if not BILD.exists():
    sys.exit(f"Bild fehlt: {BILD}")

ziel = WEB / "img" / BILD.name
shutil.copy2(BILD, ziel)
shutil.chown(ziel, "www-data", "www-data")

FIG = ('<figure><a href="/img/screen-sport-1.webp"><img src="/img/screen-sport-1.webp" width="600" height="1090" '
       'alt="App-Ansicht In der Nähe mit Filter Sport: Sportzentrum, Fitnessstudio, Schützenverein und Sporthalle '
       'rund um Pinneberg, jeweils mit Rollstuhl-Eignung und Entfernung" loading="lazy"></a>'
       '<figcaption>Sport</figcaption></figure>')
anker = '<figcaption>In der Nähe</figcaption></figure>'
if t.count(anker) != 1:
    sys.exit("Abbruch: Bild „In der Nähe“ nicht eindeutig gefunden.")
t = t.replace(anker, anker + "\n        " + FIG)

# Bildleiste: 5 Spalten auf großen Bildschirmen, 3 auf mittleren, 2 auf dem Handy
CSS = ('<style>.screens{grid-template-columns:repeat(5,1fr)}'
       '@media (max-width:48rem){.screens{grid-template-columns:repeat(3,1fr)}}'
       '@media (max-width:30rem){.screens{grid-template-columns:repeat(2,1fr)}}</style>\n</head>')
if t.count("</head>") != 1:
    sys.exit("Abbruch: </head> nicht eindeutig.")
t = t.replace("</head>", CSS)

shutil.copy2(IDX, IDX.with_name("index.html.vor-bild"))
IDX.write_text(t, encoding="utf-8")
print("Screenshot Sport eingebaut (5. Bild nach „In der Nähe“). Sicherung: index.html.vor-bild")
