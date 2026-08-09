# OSM-Hotels in `unterkuenfte.json` einspeisen (für den Wochen-Agenten)

Die App zeigt barrierefreie Hotels bereits **live** im Tab „In der Nähe" (Overpass,
Umkreis um Standort/Adresse). Damit sie zusätzlich **mit Score in der Ferien-Liste**
auftauchen, kann der wöchentliche `ferienhaus-agent` sie mit dieser Vorlage in
`unterkuenfte.json` (Schema wie `const DATEN = [...]`) einspeisen.

Datenbasis: OpenStreetMap/Wheelmap, Lizenz **ODbL** → Attribution „© OpenStreetMap-
Mitwirkende" ist Pflicht (in der App unter *Info › Datenquellen* bereits vorhanden).

## Fertiges Script: `osm_hotels.py`

Statt die Query von Hand einzubauen, gibt es den lauffähigen Agenten
[osm_hotels.py](osm_hotels.py) (nur Standardbibliothek):

```bash
python3 osm_hotels.py                       # DE + Nachbarn → osm-hotels.json
python3 osm_hotels.py --laender DE          # nur ein Land
python3 osm_hotels.py --merge               # + Vorschau unterkuenfte.with-osm.json
python3 osm_hotels.py --merge --write       # unterkuenfte.json IN PLACE aktualisieren
python3 osm_hotels.py --alle                # ohne Qualitätsfilter (alle OSM-Hotels)
```

Im Wochen-Agenten genügt danach `--merge --write`, dann wird `unterkuenfte.json`
wie gewohnt mit dem Git-Push veröffentlicht.

**Qualitätsfilter (Standard an):** Damit der kuratierte Feed nicht von tausenden
flachen Einträgen (nur `wheelchair=yes`, keine Details) überschwemmt wird, nimmt der
Agent standardmäßig **nur reichhaltige** OSM-Hotels auf: solche mit einer
Barrierefreiheits-Beschreibung (`wheelchair:description`) **oder** ≥ 4 Sternen.
`--alle` hebt den Filter auf. Ohne Filter liefert z.B. allein die Schweiz ~1.200
Hotels; mit Filter bleibt die informative Teilmenge übrig. Für den **Live-Layer im
Tab „In der Nähe"** gilt der Filter nicht – dort fragt die App Overpass direkt ab
und zeigt (wenige) Treffer im Umkreis ohnehin unkuratiert.

## 1. Overpass-Query — warum gekachelt

Eine **landesweite** Abfrage in *einem* Request läuft bei Overpass ins
**504-Timeout** (getestet: alle Server). Das Script zerlegt jedes Land deshalb in
ein **Raster von ~1°-Kacheln** (`COUNTRY_BBOX` + `_tiles`) und fragt jede Kachel
einzeln ab – klein, schnell, robust. Objekte an Kachelgrenzen werden per
OSM-`type/id` dedupliziert. Pro Kachel:

```overpassql
[out:json][timeout:60];
(nwr["tourism"~"hotel|guest_house|hostel|motel|resort"]["wheelchair"~"yes|limited"](S,W,N,O););
out center tags;
```

Server (POST, Body `data=<query>`): overpass-api.de, kumi.systems, private.coffee
(der Reihe nach, erster Erfolg gewinnt).

## 1a. Cache & Ausfallsicherheit

Rohe Overpass-Elemente werden pro Land unter `Backend/.cache/overpass-<ISO>.json`
zwischengespeichert (TTL 7 Tage, `--cache-ttl-hours`, `--no-cache`). Zweck ist vor
allem **Robustheit**: Schlägt bei einem Lauf *jede* Kachel fehl, greift das Script
auf den letzten guten Cache zurück, statt eine leere Liste zu liefern – so
veröffentlicht der Agent nie eine kaputte `unterkuenfte.json`. Ein unvollständiger
Lauf (einzelne Kachel-Fehler) überschreibt den Cache nicht.

## 2. Mapping auf das App-Schema (`Unterkunft`)

```python
import datetime, re

def osm_hotel_zu_unterkunft(el: dict) -> dict | None:
    """Ein Overpass-Element (tourism=hotel + wheelchair) → unterkuenfte.json-Eintrag."""
    tags = el.get("tags", {})
    roll = tags.get("wheelchair")
    if roll not in ("yes", "limited"):
        return None

    lat = el.get("lat") or el.get("center", {}).get("lat")
    lon = el.get("lon") or el.get("center", {}).get("lon")
    if lat is None or lon is None:
        return None

    # Score-Heuristik analog zur App: barrierefrei = 6 (geeignet), eingeschränkt = 4.
    score = 6 if roll == "yes" else 4
    stars = re.match(r"\d+", tags.get("stars", "") or "")
    if stars and int(stars.group()) >= 3:   # ab 3 Sternen leicht aufwerten, gedeckelt bei 8
        score = min(8, score + 1)

    name = tags.get("name") or "Hotel"
    stadt = tags.get("addr:city") or tags.get("addr:suburb") or ""
    beschr = tags.get("wheelchair:description:de") or tags.get("wheelchair:description") or ""

    return {
        "url": f"https://www.openstreetmap.org/{el['type']}/{el['id']}",
        "titel": name,
        "quelle": "OpenStreetMap/Wheelmap (live)",
        "score": score,
        "geeignet": score >= 6,
        "gesehen_am": datetime.date.today().isoformat(),
        "region": stadt,
        "typ": "hotel",
        "lat": lat,
        "lon": lon,
        "begruendung": beschr or ("Als rollstuhlgerecht getaggt (wheelchair="
                                  f"{roll}). Vor Buchung direkt gegenprüfen."),
        "highlights": (f"{stars.group()} Sterne · " if stars else "") + "Quelle: OpenStreetMap",
    }
```

## 3. Zusammenführen & Dubletten

- OSM-Einträge **nach** den kuratierten anhängen und nur übernehmen, wenn nicht schon
  ein kuratierter Eintrag < ~150 m mit ähnlichem Namen existiert (dieselbe Heuristik wie
  `Restaurant.istWahrscheinlichDasselbe`).
- `personen_max`/`schlafzimmer` bleiben leer (OSM kennt sie i.d.R. nicht) – die App
  filtert unbekannte Personenzahl bewusst **nicht** weg.

## 4. Grenzen

OSM-Hotels haben selten tiefe Barrierefreiheits-Infos (meist nur `wheelchair=yes`).
Für geprüfte, detaillierte Daten siehe [reisen-fuer-alle-anfrage.md](reisen-fuer-alle-anfrage.md).
