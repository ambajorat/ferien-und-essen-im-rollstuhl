# OSM-Hotels in `unterkuenfte.json` einspeisen (für den Wochen-Agenten)

Die App zeigt barrierefreie Hotels bereits **live** im Tab „In der Nähe" (Overpass,
Umkreis um Standort/Adresse). Damit sie zusätzlich **mit Score in der Ferien-Liste**
auftauchen, kann der wöchentliche `ferienhaus-agent` sie mit dieser Vorlage in
`unterkuenfte.json` (Schema wie `const DATEN = [...]`) einspeisen.

Datenbasis: OpenStreetMap/Wheelmap, Lizenz **ODbL** → Attribution „© OpenStreetMap-
Mitwirkende" ist Pflicht (in der App unter *Info › Datenquellen* bereits vorhanden).

## 1. Overpass-Query (Deutschland; bbox bei Bedarf anpassen)

```overpassql
[out:json][timeout:180];
area["ISO3166-1"="DE"][admin_level=2]->.de;
(
  nwr["tourism"~"hotel|guest_house|hostel|motel|resort"]["wheelchair"~"yes|limited"](area.de);
);
out center tags;
```

Server: `https://overpass-api.de/api/interpreter` (POST, Body `data=<query>`).
Für andere Länder die `area`-Zeile tauschen (z.B. `"AT"`, `"CH"`, `"DK"`).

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
