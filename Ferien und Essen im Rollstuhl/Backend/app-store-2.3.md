# App Store 2.3 – Release-Notes

## What's New (iOS + Play Store)

Ausführliche Version für App Store Connect (bis ~4000 Zeichen):

> **Live-Aufzugsstörungen für Schweizer Bahnhöfe**
>
> Ab Version 2.3 zeigt „Barrierefrei unterwegs" nicht nur die statische
> BehiG-Rollstuhl-Zugänglichkeit, sondern auch **aktuelle Aufzugsstörungen**
> für Schweizer Bahnhöfe – direkt in der Detailansicht und auf der
> Karte. Quelle ist der offizielle SBB-Feed SIRI-SX-„unplanned" über
> opentransportdata.swiss, alle 5 Minuten frisch.
>
> Jede Störung enthält den konkret betroffenen Aufzug, mehrsprachigen
> Fahrgast-Text mit Empfehlung (Contact Center Handicap, 0800 007 102)
> und das geplante Ende. Der Aufzug wird auf der Karte rot markiert,
> die Bahnhofsliste zeigt den echten „defekt"-Zähler.
>
> Damit ist der Live-Layer der App vollständig für DACH: Deutschland
> bundesweit (DB, BVG, HVV, KVB, MVG, VGF, BOGESTRA, brokenlifts),
> Schweiz neu über SBB. Österreich weiterhin Standorte ohne Live-Status.
>
> Danke an SKI / opentransportdata.swiss für die Freigabe des
> SIRI-SX-Feeds.

## Kurzfassung (Play-Store-Was-ist-neu, ≤ 500 Zeichen)

> Neu: Live-Aufzugsstörungen für Schweizer Bahnhöfe (SBB SIRI-SX,
> alle 5 Minuten). Betroffener Aufzug, Fahrgast-Text, geplantes Ende
> und die SBB-Empfehlung direkt in der Bahnhof-Ansicht. Karten-Marker
> wird rot, defekt-Zähler stimmt. Damit vollständiger Live-Layer für
> DACH: Deutschland bundesweit, Schweiz neu über SBB, Österreich
> weiterhin Standorte.

## Was NICHT in 2.3 ist (bewusst)

- **APNs** entitlement bleibt `development`. Server-Fallback deckt beides
  ab. Sauberer Fix in 2.3.1 oder 2.4.
- **CarPlay-Native-UI** braucht das Parking-Entitlement von Apple.
  Antrag läuft parallel, kommt frühestens in 2.4.
- **Play Store**: Android wird weiterhin ausschließlich als
  Direkt-Download von
  `https://barrierefrei-unterwegs.info/downloads/barrierefrei-unterwegs.apk`
  vertrieben.

## Bekannte Baustellen

- **Fribourg/Freiburg**: SBB liefert für diese Station im Feed keine
  Koordinaten (Bahnhof-Fallback greift). Kein App-Fehler, Feed-Lücke.
- **`osm-ch:` Präfix**: Der Karten-Match für die roten Marker läuft
  über die OSM-Node-ID. Falls das Backend jemals ein anderes
  ID-Format verwendet, muss `Aufzug.osmNodeId` (iOS/Android) angepasst
  werden – Parser akzeptiert aktuell alle `osm*`-Präfixe.
- **Aufzugs-Zeilenanzeige (iOS)**: der Commit 3b201d8 zeigt pro
  Zeile den SBB-Status (rot + „Außer Betrieb (SBB) · Dauer …"). Ging
  in dieser Nacht rein, muss beim Xcode-Bau mit hoch.

## Screenshots (unverändert zu 2.2)

Alle sechs Cards aus `compose_appstore.py` (1290×2796) bleiben gültig,
weil der SBB-Layer erst nach dem Öffnen einer CH-Bahnhof-Detailansicht
sichtbar wird. Falls ein Screenshot dazu gewünscht wird: „Kilchberg ZH"
oder „Zürich Altstetten" liefern regelmäßig echte Störungen.

## Versionsangaben

- iOS: `MARKETING_VERSION = 2.3`, `CURRENT_PROJECT_VERSION = 1` (frisch)
- Android: `versionCode = 11`, `versionName = "2.3.0"`
- APK live: <https://barrierefrei-unterwegs.info/downloads/barrierefrei-unterwegs.apk>
