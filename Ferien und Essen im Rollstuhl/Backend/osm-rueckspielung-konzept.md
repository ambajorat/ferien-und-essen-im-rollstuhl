# Konzept: Barrierefreiheits-Daten zurück an OpenStreetMap

**Stand: August 2026 · Entwurf zur Entscheidung, noch nicht umgesetzt**

Ziel: Geprüfte Barrierefreiheits-Angaben aus unserer App (Belege/Vorschläge)
als `wheelchair`-Tags zurück an OpenStreetMap spielen – sauber, community-konform,
ohne die Karte mit ungeprüften Daten zu verschmutzen.

Grundsatzentscheidung aus der Recherche: **Wheelmap-Schreib-API ist deprecated.**
Der stabile Weg ist die **OSM-Edit-API v0.6 + OAuth 2.0** (genau das, was Wheelmap
intern auch tut).

---

## 1. Was überhaupt zurückgespielt wird

**Nur schmale, faktische OSM-Tags** – abgeleitet aus unseren Feldern:

| Unser Feld | OSM-Tag |
|---|---|
| Zugang stufenlos / eingeschränkt / nein | `wheelchair = yes` / `limited` / `no` |
| WC barrierefrei / eingeschränkt / nein | `toilets:wheelchair = yes` / `limited` / `no` |
| Kurzhinweis (optional) | `wheelchair:description = <Text>` |

**Niemals nach OSM:** Sterne-Bewertungen, Kommentar-Freitext, Fotos, unser
vorberechneter Score. Das bleibt ausschließlich in Supabase.

---

## 2. Welche Einträge qualifizieren sich

- **Nur Einträge mit OSM-Bezug** (unsere IDs `osm-<node|way|relation>-<id>`).
  Daraus lässt sich der OSM-Knoten eindeutig adressieren.
- **Zunächst nur `node`** (Punkte). `way`/`relation` später – deren Bearbeitung
  ist heikler.
- **Kuratierte Einträge (`hh-<slug>`) sind ausgeschlossen** – sie haben keinen
  OSM-Bezug. Ein Namens-/Koordinaten-Matching ist fehleranfällig (Dubletten-Gefahr)
  und bleibt manueller Sonderfall.
- **Nur nach Moderation/Freigabe.** Ungeprüfte Nutzerangaben werden nie automatisch
  hochgeladen.

---

## 3. Datenfluss (Ende zu Ende)

```
Nutzer reicht Beleg ein  ──►  Supabase (freigegeben = false)
        │  (mit Einwilligung „darf an OSM“)
        ▼
André moderiert  ──►  freigegeben = true  UND  osm_push = true
        ▼
Push-Schritt (Moderations-Tool, NICHT in der iOS-App):
   1. OSM-Knoten laden (aktuelle Version + Tags)
   2. wheelchair-Tag(s) ergänzen/aktualisieren, alle anderen Tags unverändert lassen
   3. Changeset öffnen → Node PUT → Changeset schließen
   4. Ergebnis (OSM-Version, Zeitpunkt) zurück in Supabase schreiben
```

**Wichtig:** Der schreibende Teil läuft **außerhalb der ausgelieferten App** (Tool
für André), damit nichts Ungeprüftes rausgeht und wir keine OAuth-Schreibrechte in
die Store-App legen müssen.

---

## 4. Identität: unter welchem Konto wird editiert?

| Option | Vorteil | Nachteil | Empfehlung |
|---|---|---|---|
| **Ein dediziertes App-OSM-Konto** (menschlich moderiert) | einfach, ein Login, André ist der „human in the loop“ | braucht transparentes Profil + ggf. Ankündigung in der OSM-Community | **Start hiermit** |
| **Pro Nutzer via OAuth** | community-konform ohne Bot-Diskussion | unsere Nutzer haben i. d. R. **kein** OSM-Konto → kaum genutzt | später optional |

Da unsere Endnutzer fast nie ein OSM-Konto haben, ist Pro-Nutzer-OAuth in der Praxis
totes Kapital. **Empfehlung: dediziertes, offen dokumentiertes Konto**, jede
Bearbeitung von André freigegeben (also *kein* automatischer Bot). Genau dieses
Muster nutzt auch Wheelmap (`wheelmap_visitor`).

---

## 5. OSM-Edit-Mechanik (technisch)

1. **OAuth-2.0-App** auf openstreetmap.org registrieren, Scope `write_api`
   (+ `read_prefs`). Für ein serverseitiges Tool: Authorization-Code-Flow einmalig,
   Token sicher ablegen.
2. **Changeset öffnen:** `PUT /api/0.6/changeset/create` mit Tags
   `created_by = FerienUndEssenImRollstuhl/<version>`,
   `comment = "Rollstuhl-Zugänglichkeit ergänzt (geprüfte Nutzerangabe)"`,
   `source = "Ferien und Essen im Rollstuhl App; vor-Ort-Angabe"`.
3. **Knoten laden:** `GET /api/0.6/node/<id>` → aktuelle `version` + alle Tags.
4. **Tags mischen:** vorhandene Tags **unverändert** übernehmen, nur die
   `wheelchair*`-Tags setzen/überschreiben.
5. **Knoten schreiben:** `PUT /api/0.6/node/<id>` mit `changeset`, unveränderter
   `version`, `lat/lon` und dem gemischten Tag-Satz.
6. **Changeset schließen:** `PUT /api/0.6/changeset/<id>/close`.

**Konflikte:** Ändert jemand den Knoten zwischendurch, gibt der Server `409`
(Version-Mismatch). Dann Schritt 3–5 mit frischer Version wiederholen.
**Etikette:** kleine Changesets, aussagekräftiger Kommentar, keine Massen-Pushes
in Sekundentakt.

---

## 6. Einwilligung & Lizenz (ODbL)

- OSM-Beiträge stehen unter **ODbL**. Der Einreicher muss zustimmen, dass seine
  **Barrierefreiheits-Angabe** (nicht Bewertung/Foto) dorthin fließen darf.
- **App-Änderung nötig:** im Beleg-/Vorschlag-Formular ein optionaler Schalter
  „Diese Barrierefreiheits-Angabe darf anonym an OpenStreetMap übermittelt werden
  (ODbL)". Nur bei Zustimmung wird `osm_push` gesetzt.
- **Datenschutz/EULA** um einen Satz zu OSM-Weitergabe ergänzen.
- Keine personenbezogenen Daten ins Changeset (kein Name des Einreichers).

---

## 7. Supabase-Erweiterung (Skizze)

Spalten an `belege` (und ggf. `vorschlaege`):
- `osm_freigabe boolean default false` – Einwilligung des Nutzers
- `osm_push boolean default false` – von André zum Push markiert
- `osm_status text` – z. B. `offen | gepusht | fehler | uebersprungen`
- `osm_changeset bigint`, `osm_version int`, `osm_zeit timestamptz` – Nachweis

---

## 8. Umsetzung in Stufen

- **Stufe 0 (klein, in der App):** Einwilligungs-Schalter + `osm_freigabe` erfassen.
  Sammelt Zustimmung, ohne dass schon etwas hochgeladen wird.
- **Stufe 1 (MVP, außerhalb der App):** kleines Moderations-/Push-Tool (CLI oder
  Mini-Webseite) mit dem dedizierten OSM-Konto. André prüft → Klick → Node-Edit.
  Nur `node` + `wheelchair*`, mit Konflikt-Retry.
- **Stufe 2 (optional):** in-App Pro-Nutzer-OAuth für „Power-Mapper".
- **Stufe 3 (optional):** `way`/`relation`, Rück-Sync von OSM-Änderungen.

---

## 9. Offene Entscheidungen (für dich)

1. Dediziertes OSM-Konto anlegen? (Name-Vorschlag: transparent, z. B.
   `ferien-essen-rollstuhl`). In der lokalen OSM-Community kurz ankündigen?
2. Push-Tool als **CLI-Skript** (schnell, für dich) oder **kleine Weboberfläche**?
3. Auch **Vorschläge neuer Orte** nach OSM (neue Nodes anlegen) – oder vorerst
   **nur bestehende Knoten anreichern**? (Empfehlung: erst nur anreichern.)
```
