# Ferien und Essen im Rollstuhl (iOS)

SwiftUI-App (iOS 17+) zu restaurants.ploetzlich-querschnitt.de und
ferienhaeuser.ploetzlich-querschnitt.de. Zwei Tabs, gemeinsame Bausteine
(Score-Badge, Bewertungen, Vorschläge, Melden), dunkles Theme mit orangem Akzent.

## Projekt anlegen (5 Minuten)

1. Xcode → New Project → iOS App → Name: **Ferien und Essen im Rollstuhl**,
   Interface SwiftUI, Sprache Swift, Minimum iOS 17.
2. Die von Xcode erzeugte `ContentView.swift` und `…App.swift` löschen.
3. Die Ordner `App`, `Config`, `Models`, `Services`, `Features`, `Shared`
   per Drag & Drop ins Projekt ziehen ("Copy items if needed", Target anhaken).
4. **Info.plist** ergänzen:
   - `NSLocationWhenInUseUsageDescription` = "Dein Standort wird nur genutzt,
     um barrierefreie Orte in deiner Nähe zu zeigen."
   - Optional Cardo-Font: `Cardo-Regular.ttf`/`Cardo-Bold.ttf` (Google Fonts,
     Lizenz SIL OFL) ins Projekt ziehen und in der Info.plist unter
     "Fonts provided by application" eintragen. Solange die Dateien fehlen,
     rendert iOS `.custom("Cardo-Bold", …)` mit der Systemschrift – die App
     läuft also auch ohne, nur eben ohne Serifen-Überschriften.
5. `Config/AppConfig.swift`: die beiden **anon-Keys** und die Ferien-Projekt-URL
   eintragen (Supabase → Project Settings → API). Nur anon, niemals service_role.

## Backend-Vorarbeiten (einmalig)

1. **hamburg.json** – die kuratierten Hamburg-Einträge aus der `index.html`
   in eine eigene Datei im Repo `ambajorat/restaurants` auslagern
   (Format: `Backend/hamburg.beispiel.json`). Die Website kann dieselbe Datei
   per `fetch("hamburg.json")` laden – dann gibt es die Daten nur noch einmal.
   Der wöchentliche Cowork-Task aktualisiert künftig das JSON statt der HTML.
2. **unterkuenfte.json** – `Backend/export_unterkuenfte.py` auf dem VPS in den
   Wochenlauf einbauen (vor dem git push). Spaltennamen ans echte
   SQLite-Schema anpassen.
3. **meldungen-Tabelle** – `Backend/meldungen.sql` in beiden Supabase-Projekten
   ausführen (App-Store-Pflicht für User-Generated Content).
4. Ferien-Supabase: falls die Bewertungs-Tabelle die Unterkunft anders
   referenziert als `unterkunft_key`, den Spaltennamen in
   `Shared/BewertungenSection`-Aufruf und `Models/Bewertung.swift` angleichen.

## Was schon funktioniert

- Restaurants: Hamburg aus hamburg.json, jede andere Stadt live via
  Nominatim (gedrosselt, eigener User-Agent) + Overpass (3 Server-Fallback),
  Score-Logik 1–10 identisch zur Website, Liste + MapKit-Karte,
  Ampel-Punkt = Toilette, Vorschlags-Formular → Tabelle `vorschlaege`.
- Ferienhäuser: kompletter Datensatz aus unterkuenfte.json mit Offline-Cache,
  Filter (Score, Typ, Personen, Haustier, Suche) + **Fahrzeit ab aktuellem
  Standort** (Haversine × 1,3 bei 90 km/h – wie der Wohnort-Filter der Website,
  nur automatisch), Detailseite mit Link zum Angebot.
- Beide: Bewertungen lesen/schreiben via Supabase-REST (anon-Key + RLS),
  Ferien-Seite zeigt nur Freigegebenes, Melden-Menü an jeder Bewertung,
  OSM-Attribution im Info-Tab.

## App-Icon einbauen

`Backend/AppIcon-1024.png` (Quelle: `AppIcon.svg`) ist das fertige Icon:
dunkler Grund, orangenes Rollstuhlrad, darin Gabel (Essen) und Haus (Ferien).
Einbauen: im Projekt-Navigator **Assets** öffnen → **AppIcon** anklicken →
das 1024er-PNG auf den Platzhalter "Any Appearance" ziehen. Fertig –
seit Xcode 14 reicht diese eine Größe, alle anderen erzeugt Xcode selbst.

## Bewusst noch offen (Ausbaustufen)

- "In meiner Nähe" beim Restaurant-Tab: Reverse-Geocoding → Stadt automatisch
  setzen (Button ist angelegt, TODO markiert).
- Widgets ("nächstes getestetes Restaurant"), Screenshots, App-Store-Texte.
- Einfacher Spam-Schutz (z.B. Rate-Limit per Supabase-Policy).
