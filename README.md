# Barrierefrei unterwegs

App für Menschen im Rollstuhl: barrierefreie Restaurants, Unterkünfte, Toiletten
und Parkplätze, Aufzugsstatus an Bahnhöfen und Bahnreisen mit Aufzugsprüfung.
Kostenlos, ohne Werbung, ohne Konto. Website: https://barrierefrei-unterwegs.info

## Bahnreisen

Die App sucht Verbindungen über [Transitous](https://transitous.org/sources) und
prüft jeden Ein-, Um- und Ausstieg gegen den Live-Status der Aufzüge und die
Bahnsteigdaten der DB InfraGO. Was nicht belegt ist, zeigt sie als
„nicht bestätigt“, nie als barrierefrei.

## Aufbau

| Ordner | Inhalt |
|---|---|
| `Ferien und Essen im Rollstuhl/` | iOS-App (SwiftUI, ab iOS 17) |
| `Ferien und Essen im Rollstuhl/Backend/` | Skripte für die Datensätze, SQL, Texte |
| `ToilettenWidget/` | Widget für iOS |
| `android/` | Android-App |
| `mcp-server/` | Anbindung für KI-Assistenten |
| `osm-push-tool/` | Rückgabe geprüfter Angaben an OpenStreetMap |

Zum Bauen `Ferien und Essen im Rollstuhl.xcodeproj` in Xcode öffnen und das
eigene Entwicklerteam eintragen.

Wer den Code für eine eigene App nutzt, trägt bitte eigene Server, Schlüssel und
Kontaktdaten ein, vor allem in der Kennung für Transitous.

## Mitmachen und Kontakt

Fehler und Ideen gern als Issue oder an b@jorat.de.

## Lizenz

Code: [MIT](LICENSE). Daten, Bilder und Texte haben eigene Bedingungen, siehe
[DATENQUELLEN.md](DATENQUELLEN.md).
