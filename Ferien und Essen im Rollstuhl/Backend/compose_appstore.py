#!/usr/bin/env python3
"""
Baut aus rohen iPhone-Screenshots die fertigen 1290×2796 App-Store-Cards
im Style der 2.1-Karten (schwarzer Grund, dickfetter weißer Titel oben,
graue Subline, Screenshot mittig im dezenten Rahmen).

Aufruf (lokal auf dem Mac):
    cd ~/Downloads/Screens\ Appstore
    python3 compose_appstore.py            # nutzt aktuellen Ordner
    python3 compose_appstore.py --in <ordner>  --out <zielordner>

Voraussetzung: Pillow (`pip3 install --user Pillow`, ist auf den meisten
Macs schon durch andere Tools da).

Zuordnung Bild → Text erfolgt per Dateinamen-Substring, siehe MAPPING unten.
Fehlt ein Match, wird der Dateiname als Titel gesetzt (Fallback) und ein
Warnhinweis geloggt – dann kannst du das MAPPING ergänzen oder umbenennen.
"""
from __future__ import annotations
import argparse, sys
from pathlib import Path
from PIL import Image, ImageDraw, ImageFont

# ---- Zielformat & Style --------------------------------------------------
W, H = 1290, 2796                                # iPhone 16 Pro Max Screenshots
BG = (0, 0, 0)                                   # reines Schwarz (Original)
TITLE_COLOR = (245, 245, 247)                    # weiß, minimaler Bias ins Warme
SUB_COLOR = (161, 161, 166)                      # secondary grey
FRAME_COLOR = (28, 28, 30)                       # dezenter Rahmen unterm Screen
BORDER_COLOR = (44, 44, 46)                      # noch dezenterer Rand

# Vertikale Anordnung
PAD_TOP = 110                                    # Luft ganz oben
TITLE_SIZE = 92                                  # Extrabold
TITLE_LINE_H = 100
SUB_SIZE = 40                                    # Medium
SUB_LINE_H = 50
GAP_TITLE_SUB = 18
GAP_TEXT_SCREEN = 60
SCREEN_MAX_W = 1050                              # so ist links/rechts noch Ruhe
SCREEN_RADIUS = 42

# ---- Titel-Mapping -------------------------------------------------------
# Der jeweils erste treffende Substring gewinnt (Groß/Klein egal).
MAPPING: list[tuple[str, tuple[str, str]]] = [
    ("essen", (
        "Essen im Rollstuhl",
        "84.000 barrierefreie Restaurants in DE, AT und CH – nächster zuerst")),
    ("ferien", (
        "Ferien im Rollstuhl",
        "Geprüfte Unterkünfte, sortiert nach Fahrzeit")),
    ("naeh", (
        "In der Nähe",
        "Toiletten, Parkplätze, Hotels – mit Öffnungszeiten und Route")),
    ("bahnhoef", (
        "Aufzüge in deiner Nähe – live",
        "Bahnhöfe sortiert nach Distanz. Ein Blick genügt.")),
    ("hamburg", (
        "Sofort sehen, was defekt ist",
        "Roter Pin, Zeitstempel, Erklärung – nichts überraschendes vor Ort.")),
    ("zuerich", (
        "Schweiz: rollstuhlzugänglich – offiziell",
        "SBB BehiG-Daten pro Bahnhof: autonom, mit Assistenz oder gar nicht.")),
    ("zürich", (
        "Schweiz: rollstuhlzugänglich – offiziell",
        "SBB BehiG-Daten pro Bahnhof: autonom, mit Assistenz oder gar nicht.")),
    ("wien", (
        "Auch Wien und Österreich",
        "Aufzugsstandorte aus Stadt Wien Open Data und OpenStreetMap.")),
    ("info", (
        "Offen und kuratiert",
        "OpenStreetMap-Daten plus selbst geprüfte Orte.")),
]

# ---- Fonts finden --------------------------------------------------------
# macOS: SF Pro liegt in /System/Library/Fonts/. Nicht überall lesbar (SIP);
# als saubere Alternative Inter/Helvetica-Fallbacks.
FONT_CANDIDATES_TITLE = [
    "/System/Library/Fonts/SFCompact.ttf",
    "/System/Library/Fonts/SFNS.ttf",
    "/Library/Fonts/Arial Bold.ttf",
    "/System/Library/Fonts/Helvetica.ttc",
    "/System/Library/Fonts/Supplemental/Arial Bold.ttf",
]
FONT_CANDIDATES_BODY = [
    "/System/Library/Fonts/SFNS.ttf",
    "/System/Library/Fonts/Helvetica.ttc",
    "/System/Library/Fonts/Supplemental/Arial.ttf",
    "/Library/Fonts/Arial.ttf",
]

def lade_font(kandidaten: list[str], size: int, weight: str = "regular") -> ImageFont.ImageFont:
    """Erster lesbarer TTF/TTC-Kandidat. Fallback: PIL-Default."""
    for pfad in kandidaten:
        p = Path(pfad)
        if not p.exists():
            continue
        try:
            # TTC (Font-Collection) unterstützt Index; Bold = Index 1 grob.
            if p.suffix.lower() == ".ttc":
                idx = 1 if weight == "bold" else 0
                return ImageFont.truetype(str(p), size, index=idx)
            return ImageFont.truetype(str(p), size)
        except OSError:
            continue
    print("WARN: kein Systemfont gefunden – nutze PIL-Default (unscharf).")
    return ImageFont.load_default()

# ---- Text-Utils ----------------------------------------------------------

def zerlege_zeilen(text: str, font: ImageFont.ImageFont, max_breite: int) -> list[str]:
    """Word-Wrap auf Pixel-Breite (nur Whitespace-Trennung, keine Silbentrennung)."""
    zeilen: list[str] = []
    aktuell = ""
    for wort in text.split():
        probe = wort if not aktuell else aktuell + " " + wort
        breite = font.getlength(probe)
        if breite <= max_breite or not aktuell:
            aktuell = probe
        else:
            zeilen.append(aktuell)
            aktuell = wort
    if aktuell:
        zeilen.append(aktuell)
    return zeilen

def zentriert_zeichnen(draw: ImageDraw.ImageDraw, text: str, font: ImageFont.ImageFont,
                        y: int, farbe: tuple[int, int, int]) -> None:
    breite = font.getlength(text)
    draw.text(((W - breite) / 2, y), text, font=font, fill=farbe)

# ---- Zuordnung Datei → Text ---------------------------------------------

def titel_fuer(dateiname: str) -> tuple[str, str] | None:
    n = dateiname.lower()
    for schluessel, texte in MAPPING:
        if schluessel in n:
            return texte
    return None

# ---- Screen-Bild einpassen ----------------------------------------------

def screen_rendern(pfad: Path, ziel_breite: int) -> Image.Image:
    """Screenshot laden, auf ziel_breite skalieren, abgerundete Ecken + Rahmen."""
    bild = Image.open(pfad).convert("RGB")
    # Auf ziel_breite runter, Höhe proportional.
    faktor = ziel_breite / bild.width
    neu_h = int(round(bild.height * faktor))
    bild = bild.resize((ziel_breite, neu_h), Image.LANCZOS)
    # Abgerundete Maske.
    maske = Image.new("L", bild.size, 0)
    ImageDraw.Draw(maske).rounded_rectangle(
        (0, 0, bild.width - 1, bild.height - 1),
        radius=SCREEN_RADIUS, fill=255)
    ergebnis = Image.new("RGBA", bild.size, (0, 0, 0, 0))
    ergebnis.paste(bild, (0, 0), maske)
    return ergebnis

# ---- Karte bauen ---------------------------------------------------------

def karte_bauen(screen_pfad: Path, titel: str, untertitel: str,
                font_title: ImageFont.ImageFont,
                font_sub: ImageFont.ImageFont) -> Image.Image:
    canvas = Image.new("RGB", (W, H), BG)
    draw = ImageDraw.Draw(canvas)

    # Titel & Untertitel oben.
    y = PAD_TOP
    titel_zeilen = zerlege_zeilen(titel, font_title, W - 160)
    for zeile in titel_zeilen:
        zentriert_zeichnen(draw, zeile, font_title, y, TITLE_COLOR)
        y += TITLE_LINE_H
    y += GAP_TITLE_SUB
    sub_zeilen = zerlege_zeilen(untertitel, font_sub, W - 180)
    for zeile in sub_zeilen:
        zentriert_zeichnen(draw, zeile, font_sub, y, SUB_COLOR)
        y += SUB_LINE_H
    y += GAP_TEXT_SCREEN

    # Screenshot mittig.
    screen = screen_rendern(screen_pfad, SCREEN_MAX_W)
    x = (W - screen.width) // 2
    # Dezenter Rahmen (Karten-Look).
    rahmen = Image.new("RGBA", (screen.width + 16, screen.height + 16), (0, 0, 0, 0))
    ImageDraw.Draw(rahmen).rounded_rectangle(
        (0, 0, rahmen.width - 1, rahmen.height - 1),
        radius=SCREEN_RADIUS + 8, fill=FRAME_COLOR + (255,))
    canvas.paste(rahmen, (x - 8, y - 8), rahmen)
    canvas.paste(screen, (x, y), screen)

    return canvas

# ---- Main ---------------------------------------------------------------

def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--in", dest="quelle", default=".",
                    help="Ordner mit den rohen Screenshots (Default: aktuelles Verzeichnis).")
    ap.add_argument("--out", dest="ziel", default="./cards",
                    help="Ordner für die fertigen Cards (Default: ./cards).")
    args = ap.parse_args()

    quelle = Path(args.quelle).expanduser().resolve()
    ziel = Path(args.ziel).expanduser().resolve()
    ziel.mkdir(parents=True, exist_ok=True)

    dateien = sorted([p for p in quelle.iterdir()
                      if p.suffix.lower() in (".png", ".jpg", ".jpeg")])
    if not dateien:
        print(f"Keine Bilder in {quelle} gefunden.", file=sys.stderr)
        return 1

    font_title = lade_font(FONT_CANDIDATES_TITLE, TITLE_SIZE, "bold")
    font_sub = lade_font(FONT_CANDIDATES_BODY, SUB_SIZE, "regular")

    for src in dateien:
        texte = titel_fuer(src.name)
        if texte is None:
            titel = src.stem.replace("_", " ").strip()
            untertitel = "(Untertitel fehlt – ergänze MAPPING in compose_appstore.py)"
            print(f"WARN: kein MAPPING für {src.name} – nutze Dateinamen als Titel.")
        else:
            titel, untertitel = texte
        karte = karte_bauen(src, titel, untertitel, font_title, font_sub)
        ausgabe = ziel / (src.stem + "_1290x2796.png")
        karte.save(ausgabe, "PNG", optimize=True)
        print(f"→ {ausgabe.relative_to(ziel.parent) if ziel.parent in ausgabe.parents else ausgabe}")

    print(f"\nFertig: {len(dateien)} Cards in {ziel}")
    return 0

if __name__ == "__main__":
    sys.exit(main())
