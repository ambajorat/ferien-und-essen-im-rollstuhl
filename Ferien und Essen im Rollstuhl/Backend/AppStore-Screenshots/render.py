#!/usr/bin/env python3
"""Rendert App-Store-Screens im Marketing-Look (Titel + Untertitel + Phone-Frame
   um einen Simulator-Screenshot). Läuft auf dem Mac mit SF Pro als System-Font.

   Voraussetzung:  pip3 install Pillow

   Aufruf:
     python3 render.py <input.png> <output.png> "Titel" "Untertitel"

   Beispiel:
     python3 render.py ~/Desktop/pinneberg.png ~/Desktop/store-01.png \
       "Push bei Störung" "Merken plus Bell – Alarm, wenn ein Aufzug ausfällt"

   Input:  Simulator-Screenshot (beliebige Größe, wird passend skaliert)
   Output: 1320 × 2868 PNG, ready für App Store Connect
"""

from __future__ import annotations
import sys
from pathlib import Path
from PIL import Image, ImageDraw, ImageFont

# --- App-Store 6.9"-Zielformat ---------------------------------------------
W, H = 1320, 2868

# --- Layout-Konstanten (kalibriert an den bestehenden Store-Frames) --------
PAD_TOP = 155        # Marketing-Bereich Beginn
TITLE_SIZE = 155     # Titel weiß extra-bold – sehr groß
SUB_SIZE = 62        # Untertitel grau, ca. 40 % vom Titel
TITLE_SUB_GAP = 60   # Abstand Titel → Untertitel

# Phone-Frame – dickerer Bezel, viel rundere Ecken
PHONE_LEFT = 110
PHONE_TOP = 620
PHONE_RIGHT = W - 110
PHONE_BOTTOM = H + 300         # ragt aus dem Bild raus (App-Store-Standard)
PHONE_RADIUS = 108
BEZEL_WIDTH = 34
BEZEL_COLOR = (18, 18, 22, 255)
SCREEN_RADIUS = 84

BG = (14, 14, 16, 255)         # Rahmen-Hintergrund (fast schwarz)
WHITE = (255, 255, 255, 255)
GREY = (150, 150, 155, 255)    # etwas heller als iOS-Standard – wirkt in dark besser

# --- SF Pro Pfade (macOS System) -------------------------------------------
SF_PRO_HEAVY = "/System/Library/Fonts/SFCompact.ttf"     # Compact hat Weights 400-900
SF_PRO_MEDIUM = "/System/Library/Fonts/SFCompact.ttf"
FALLBACK_HEAVY = "/System/Library/Fonts/Supplemental/Arial Bold.ttf"
FALLBACK_MEDIUM = "/System/Library/Fonts/Supplemental/Arial.ttf"


def load_font(candidates: list[str], size: int) -> ImageFont.FreeTypeFont:
    for p in candidates:
        if Path(p).exists():
            try:
                return ImageFont.truetype(p, size)
            except Exception:
                continue
    return ImageFont.load_default()


def rounded_rect(draw: ImageDraw.ImageDraw, box, radius, fill):
    """PIL hat rounded_rectangle – aber nur für die aktuellsten Versionen."""
    draw.rounded_rectangle(box, radius=radius, fill=fill)


def paste_screenshot(canvas: Image.Image, screenshot_path: Path) -> None:
    """Screenshot in den Phone-Frame einpassen (Innenbereich hinter Bezel)."""
    src = Image.open(screenshot_path).convert("RGB")

    # Zielbereich: Innenfläche des Phones
    inner_left = PHONE_LEFT + BEZEL_WIDTH
    inner_top = PHONE_TOP + BEZEL_WIDTH
    inner_right = PHONE_RIGHT - BEZEL_WIDTH
    inner_bottom = min(H, PHONE_BOTTOM) - BEZEL_WIDTH
    inner_w = inner_right - inner_left
    inner_h = inner_bottom - inner_top

    # Skalieren nach Breite (Screenshots sind meist 1320×2868 aus dem Simulator)
    scale = inner_w / src.width
    new_w = inner_w
    new_h = int(src.height * scale)
    src = src.resize((new_w, new_h), Image.LANCZOS)

    # In den Innenbereich cropen (falls größer)
    if new_h > inner_h:
        src = src.crop((0, 0, new_w, inner_h))

    # Runde Ecken oben – der Screen-Innenbereich soll leicht abgerundet sein
    mask = Image.new("L", (new_w, src.height), 0)
    mdraw = ImageDraw.Draw(mask)
    mdraw.rounded_rectangle((0, 0, new_w, src.height),
                            radius=SCREEN_RADIUS, fill=255)
    canvas.paste(src, (inner_left, inner_top), mask)


def draw_marketing(draw: ImageDraw.ImageDraw, title: str, subtitle: str) -> None:
    """Titel (extra bold, weiß) + Untertitel (medium, grau) zentriert oben."""
    title_font = load_font([SF_PRO_HEAVY, FALLBACK_HEAVY], TITLE_SIZE)
    sub_font = load_font([SF_PRO_MEDIUM, FALLBACK_MEDIUM], SUB_SIZE)

    # Titel – ggf. auf 2 Zeilen umbrechen wenn zu breit
    max_width = W - 120
    title_lines = wrap_to_width(title, title_font, max_width, draw)
    sub_lines = wrap_to_width(subtitle, sub_font, max_width, draw)

    y = PAD_TOP
    for line in title_lines:
        bbox = draw.textbbox((0, 0), line, font=title_font)
        w = bbox[2] - bbox[0]
        draw.text(((W - w) / 2, y), line, font=title_font, fill=WHITE)
        y += int(TITLE_SIZE * 1.05)

    y += TITLE_SUB_GAP - int(TITLE_SIZE * 0.10)
    for line in sub_lines:
        bbox = draw.textbbox((0, 0), line, font=sub_font)
        w = bbox[2] - bbox[0]
        draw.text(((W - w) / 2, y), line, font=sub_font, fill=GREY)
        y += int(SUB_SIZE * 1.25)


def wrap_to_width(text: str, font, max_width: int, draw) -> list[str]:
    """Wörter zeilenweise aufteilen, bis jede Zeile in max_width passt."""
    words = text.split()
    lines: list[str] = []
    current: list[str] = []
    for word in words:
        trial = " ".join(current + [word])
        bbox = draw.textbbox((0, 0), trial, font=font)
        if bbox[2] - bbox[0] <= max_width:
            current.append(word)
        else:
            if current:
                lines.append(" ".join(current))
            current = [word]
    if current:
        lines.append(" ".join(current))
    return lines


def build_screen(screenshot_path: Path, title: str, subtitle: str,
                 out_path: Path) -> None:
    canvas = Image.new("RGBA", (W, H), (14, 14, 16, 255))
    draw = ImageDraw.Draw(canvas)

    # 1) Marketing-Text oben
    draw_marketing(draw, title, subtitle)

    # 2) Phone-Bezel (nur oberer Bereich sichtbar, unten ragt raus)
    rounded_rect(draw,
                 (PHONE_LEFT, PHONE_TOP, PHONE_RIGHT, PHONE_BOTTOM),
                 radius=PHONE_RADIUS, fill=BEZEL_COLOR)

    # 3) Screenshot rein
    paste_screenshot(canvas, screenshot_path)

    canvas.convert("RGB").save(out_path, "PNG", optimize=True)
    print(f"→ {out_path}  ({out_path.stat().st_size // 1024} KB)")


def main() -> None:
    if len(sys.argv) != 5:
        print(__doc__)
        sys.exit(1)
    inp = Path(sys.argv[1]).expanduser()
    out = Path(sys.argv[2]).expanduser()
    title = sys.argv[3]
    subtitle = sys.argv[4]
    if not inp.exists():
        print(f"ERR: Input nicht gefunden: {inp}")
        sys.exit(2)
    out.parent.mkdir(parents=True, exist_ok=True)
    build_screen(inp, title, subtitle, out)


if __name__ == "__main__":
    main()
