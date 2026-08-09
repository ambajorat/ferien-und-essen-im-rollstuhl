# App Store Connect – Angaben für „Barrierefrei unterwegs" (Version 1.1)

Alles copy-paste-fertig. Zeichenlimits sind eingehalten (in Klammern die Länge).

---

## 1. Basis-Angaben

| Feld | Wert |
|---|---|
| **App-Name** (max 30) | `Barrierefrei unterwegs` (22) |
| **Untertitel** (max 30) | `Barrierefrei essen & reisen` (27) |
| **Bundle-Anzeigename** | Barrierefrei unterwegs (im Build gesetzt) |
| **Primäre Kategorie** | Reisen |
| **Sekundäre Kategorie** | Essen & Trinken |
| **Copyright** | `© 2026 André M. Bajorat` |
| **Support-URL** | `https://ploetzlich-querschnitt.de` |
| **Marketing-URL** (optional) | `https://ploetzlich-querschnitt.de` |
| **Datenschutz-URL** (Pflicht) | `https://ploetzlich-querschnitt.de/datenschutz-app` ⚠️ **noch anlegen** – die bestehende `/datenschutz` ist nur die Website-Erklärung und deckt die App nicht ab (siehe `datenschutz-app.html`) |

## 2. Keywords (max 100 Zeichen, Komma-getrennt, keine Leerzeichen)

```
barrierefrei,rollstuhl,wheelchair,restaurant,ferienhaus,ferienwohnung,hotel,toilette,parkplatz,wc
```
(97 Zeichen. Wörter aus Name/Untertitel indexiert Apple ohnehin – hier bewusst andere Begriffe.)

## 3. Werbetext (Promotional Text, max 170, jederzeit änderbar)

```
Neu: „In der Nähe" zeigt barrierefreie Toiletten, Behindertenparkplätze und Hotels rund um dich – plus Zielort-Suche für Unterkünfte. Kuratiert, ohne Werbung, ohne Tracking.
```
(169)

## 4. Beschreibung (max 4000)

```
Barrierefrei unterwegs hilft dir, rollstuhlgerechte Orte zu finden – zum Essen, für den Urlaub und für unterwegs. Kuratiert und geprüft von André M. Bajorat (ploetzlich-querschnitt.de), ergänzt um Live-Daten aus OpenStreetMap/Wheelmap.

ESSEN
Barrierefreie Restaurants, Cafés und Bars mit einer klaren 1–10-Bewertung für Zugang, Toilette und Platz zum Rangieren. Kuratierte Empfehlungen plus Community-Daten – mit Bewertungen und Foto-Nachweisen.

FERIEN
Rollstuhlgerechte Ferienhäuser, Ferienwohnungen und Hotels. Gib deinen Zielort ein (z. B. „Ostsee" oder „Allgäu") – die App sortiert nach Nähe und zeigt die Fahrzeit dorthin. Filter nach Punktzahl, Personen, Fahrzeit und Haustier.

IN DER NÄHE
Barrierefreie Toiletten, Behindertenparkplätze und Hotels rund um deinen Standort oder eine eingegebene Adresse – mit Kennzeichnung wie „öffentlich", „Euro-Schlüssel", „im Restaurant", „kostenlos/kostenpflichtig" oder „Parkhaus". Direkt mit Fußweg-Route in Apple Karten.

MITMACHEN
Fehlt ein Ort? Schlag Restaurants und Unterkünfte direkt in der App vor. Alle Nutzerinhalte werden vor Veröffentlichung geprüft.

TRANSPARENT
Keine Werbung. Kein Tracking. Kein Konto nötig. Dein Standort wird nur genutzt, um Orte in deiner Nähe zu zeigen – nicht gespeichert.

Datenquellen: eigene Tests, Recherche und OpenStreetMap-Mitwirkende (ODbL). Alle Angaben ohne Gewähr – im Zweifel vor dem Besuch gegenprüfen.
```

## 5. „Neue Funktionen" / What's New (Version 1.1, max 4000)

```
Neuer Name, neuer Look – und viel mehr drin:

• Neuer Tab „In der Nähe": barrierefreie Toiletten, Behindertenparkplätze und Hotels rund um dich oder eine eingegebene Adresse, mit Fußweg-Route.
• Zielort-Suche bei den Unterkünften: Ort eingeben, nach Nähe sortiert – mit Fahrzeit ab dort.
• Über 2.500 zusätzliche rollstuhlgerechte Hotels aus OpenStreetMap/Wheelmap.
• Unterkünfte vorschlagen: fehlende barrierefreie Ferienhäuser & Hotels direkt in der App einreichen.
• Die Bewertung („5+/6+…") wird jetzt direkt erklärt.
• Neues App-Icon und neuer Name „Barrierefrei unterwegs".

Danke fürs Mithelfen – Vorschläge und Bewertungen machen die App besser!
```

---

## 6. App Privacy („Nutrition Label")

„Do you collect data from this app?" → **Yes**. Kein Tracking, keine Werbung, keine Analytics-SDKs (kein ATT-Prompt nötig).

| Datentyp | Zweck | Mit Identität verknüpft? | Für Tracking? |
|---|---|---|---|
| **Genauer Standort** | App-Funktionalität („In meiner Nähe", Entfernungen/Fahrzeit) | Nein | Nein |
| **Fotos/Videos** (Foto-Belege) | App-Funktionalität | Nein | Nein |
| **Andere Nutzerinhalte** (Bewertungen, Vorschläge) | App-Funktionalität | Nein | Nein |
| **Name** (optionaler, freiwilliger Anzeigename) | App-Funktionalität | Nein | Nein |

**NICHT erhoben:** E-Mail/Telefon, Gesundheits-/Finanzdaten, Kennungen/Identifier, Nutzungs-/Diagnosedaten, Käufe, Verlauf, Kontakte, sensible Daten.

**Was das Gerät verlässt:** Standort → Apple MapKit (Reverse-Geocoding) + OSM/Overpass (Umkreissuche, nur Koordinaten/BBox), nicht auf eigenem Server gespeichert. Fotos/Bewertungen/Vorschläge → eigenes Supabase-Backend (EU), erst nach Moderation sichtbar. Optionaler Name → freiwilliges Freitextfeld, kein Konto.

**Drittanbieter:** Apple MapKit · OpenStreetMap/Overpass/Nominatim · Supabase (EU).

## 7. Alterseinstufung
Enthält **nutzergenerierte Inhalte** (Fotos + Bewertungen + Vorschläge) → im Fragebogen „User-Generated Content" mit **Ja**. Ergebnis i. d. R. **17+**. Moderation-vor-Veröffentlichung, Melden-Funktion, EULA und 48-h-Zusage sind vorhanden (Guideline 1.2).

## 8. Hinweise für die Prüfung (App Review Notes)
```
Kein Login nötig; alle Funktionen ohne Konto nutzbar.
„In meiner Nähe" und die Fahrzeiten brauchen den Standort – im Simulator bitte
einen Standort setzen (z. B. Features → Location → Custom, 53.55/9.99 Hamburg),
sonst bleiben die ortsbezogenen Listen leer.
Nutzerinhalte (Bewertungen/Fotos/Vorschläge) werden vor Veröffentlichung geprüft;
jede Bewertung/jedes Foto hat eine Melden-Funktion (••• bzw. Flaggen-Symbol).
Datenquellen: eigene Tests + OpenStreetMap-Mitwirkende (ODbL, Attribution im Info-Tab).
```

## 9. Screenshots
Siehe separates Verzeichnis `Backend/AppStore-Screenshots/` (per Simulator erzeugt).
Pflicht: **iPhone 6.7"** (1290×2796) – Apple skaliert daraus die kleineren Größen.
Empfohlene Auswahl (Reihenfolge = Wirkung):
1. „In der Nähe" – Liste mit Toiletten/Parkplätzen/Hotels + Kennzeichnungen
2. „In der Nähe" – Karte mit Markern
3. Ferien – Zielort-Suche + Fahrzeit-Sortierung
4. Essen – Liste mit Bewertungs-Badges
5. Ein Detail (z. B. Unterkunft) oder das Bewertung-erklärt-Sheet
```
```
