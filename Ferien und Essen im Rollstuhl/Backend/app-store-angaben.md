# App Store Connect – Angaben für „Ferien und Essen im Rollstuhl“

## App Privacy (Datenschutz-„Nutrition Label“)

Frage „Do you collect data from this app?“ → **Yes**.
Kein Tracking, keine Werbung, keine Analytics-SDKs. Nichts wird zum **Tracking** genutzt (kein ATT-Prompt nötig).

| Datentyp | Zweck | Mit Identität verknüpft? | Für Tracking? |
|---|---|---|---|
| **Standort – Genauer Standort** (Precise Location) | App-Funktionalität („In meiner Nähe“, Entfernungen) | **Nein** | **Nein** |
| **Nutzerinhalte – Fotos/Videos** (Foto-Belege) | App-Funktionalität | **Nein** | **Nein** |
| **Nutzerinhalte – Andere Inhalte** (Bewertungstexte, Vorschläge) | App-Funktionalität | **Nein** | **Nein** |
| **Kontaktdaten – Name** (optionaler, freiwilliger Anzeigename) | App-Funktionalität | **Nein** | **Nein** |

**NICHT erhoben:** E-Mail/Telefon, Gesundheits-/Finanzdaten, Kennungen/Identifiers,
Nutzungsdaten, Diagnosedaten, Käufe, Browser-/Suchverlauf, Kontakte, sensible Daten.

### Begründung / was das Gerät verlässt
- **Genauer Standort:** wird für Entfernungen lokal genutzt; für „In meiner Nähe“
  gehen Koordinaten an **Apple MapKit** (Reverse-Geocoding) und der ermittelte
  **Ortsname** an OpenStreetMap-Server (Overpass). Der Standort wird **nicht** auf
  unserem Server gespeichert.
- **Fotos & Bewertungen/Vorschläge:** werden an das eigene **Supabase**-Backend
  gesendet und dort gespeichert (nach Moderation sichtbar).
- **Optionaler Name:** freiwilliges Freitextfeld bei Bewertung/Vorschlag; kein Konto,
  keine Anmeldung → nicht mit einer Identität verknüpft.

### Drittanbieter, an die Daten gehen
- **Apple MapKit** (Karten, Reverse-Geocoding)
- **OpenStreetMap / Overpass / Nominatim** (Live-Restaurantsuche; nur Ort/BBox)
- **Supabase** (Speicherung der Nutzerinhalte; EU-Region)

### Datenschutzerklärung (Pflicht)
URL erforderlich, z. B. `https://ploetzlich-querschnitt.de/datenschutz`
(muss Standort, Fotos, Bewertungen, Supabase, OSM, Apple Maps abdecken).

---

## Alterseinstufung
Enthält **nutzergenerierte Inhalte** (Fotos + Bewertungen) → im Fragebogen
„User-Generated Content“ mit **Ja** beantworten. Das führt i. d. R. zu **17+**.
Moderation-vor-Veröffentlichung + Melden + EULA sind vorhanden (Richtlinie 1.2).

## Guideline 1.2 (UGC) – Checkliste (erfüllt)
- [x] Inhalte werden **vor** Veröffentlichung geprüft (freigegeben-Flag)
- [x] **Melden**-Funktion an jeder Bewertung **und** jedem Foto-Beleg
- [x] **EULA / Nutzungsbedingungen** mit Null-Toleranz (im Info-Tab)
- [x] **Kontakt** zum Betreiber (Info-Tab, mailto)
- [x] Zusage: Bearbeitung/Entfernung **innerhalb von 48 Stunden**

## Kategorie (Vorschlag)
Primär **Reisen**, sekundär **Essen & Trinken** (oder **Referenz**).

## Kurzbeschreibung (Entwurf)
> Barrierefreie Restaurants und Ferienunterkünfte im Rollstuhl finden – kuratiert
> geprüft, mit Bewertungen, Foto-Nachweisen und „In meiner Nähe“.

## Keywords (Entwurf)
`rollstuhl, barrierefrei, restaurant, ferienwohnung, ferienhaus, hotel, wheelchair, accessible, inklusion, reisen`
