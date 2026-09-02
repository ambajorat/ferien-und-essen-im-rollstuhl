# App Store 2.2 – „Was ist neu"

## Text (deutsch, App Store Connect + Google Play)

Version 2.2 – Sprache im Auto, Rollstuhl-Zugänglichkeit für die Schweiz

• **CarPlay & Siri**: „Hey Siri, nächster Behindertenparkplatz in Barrierefrei unterwegs" – sechs Sprachbefehle für Toilette, Parkplatz und Bahnhof mit Aufzug. Ansage oder direkt die Route ins Auto-Navi. Läuft in CarPlay per Sprache, ohne Blick aufs Display.

• **Schweiz**: Für alle SBB-Bahnhöfe zeigen wir jetzt die offizielle Rollstuhl-Zugänglichkeit aus der BehiG-Bestandsaufnahme – autonom, nur mit Assistenz (Voranmeldung 60 Min vorher) oder nicht barrierefrei. 26.000 CH-Haltestellen abgedeckt.

• **Ehrliche Ansage zum Aufzugsstatus**: Der Live-Aufzugsstatus für die Schweiz ist bei SBB derzeit nicht mehr öffentlich verfügbar. Wir zeigen deshalb die BehiG-Zugänglichkeit statt geratener Standort-Punkte.

• Kleine Verbesserungen und Fehlerbehebungen.

Datenquellen für Standorte: Stadt Wien Open Data (Wien), SBB BehiG (Schweiz), OpenStreetMap (Österreich übrige, Schweiz-Standorte, Wheelmap-Community).
Live-Störungsmeldungen weiterhin nur für Deutschland (DB FaSta, BVG, HVV, KVB, MVG, VGF, BOGESTRA, brokenlifts.org).

## Kurzfassung (falls Zeichenlimit knapp)

Version 2.2: Siri-Sprachbefehle für Auto/CarPlay („Nächster Behindertenparkplatz", „Route zum nächsten Bahnhof mit Aufzug" u.a.). Neu für die Schweiz: offizielle BehiG-Rollstuhl-Zugänglichkeit pro Bahnhof (autonom / mit Assistenz / nicht barrierefrei), 26.000 Haltestellen. Plus kleine Fixes.

## Metadaten

- MARKETING_VERSION: 2.2
- CURRENT_PROJECT_VERSION (iOS Build): 1 (frisch pro Marketing-Version)
- versionCode (Android): 10
- versionName (Android): 2.2.0

## Screenshots (App Store + Play Store)

Sechs Cards, gebaut mit `Backend/compose_appstore.py` aus Simulator-Rohscreenshots:

1. **Aufzüge in deiner Nähe – live** (Bahnhöfe-Liste)
2. **Sofort sehen, was defekt ist** (Bahnhof-Detail mit defektem Aufzug, z. B. Hamburg)
3. **Karte, Lage, Status auf einen Blick** (Bahnhof-Detail alles OK, z. B. Pinneberg)
4. **Schweiz: rollstuhlzugänglich – offiziell** (Zürich HB mit BehiG-Karte)
5. **In der Nähe** (Toiletten/Parkplätze/Hotels-Layer)
6. **Auch Wien und Österreich** (Wien Hbf/Airport)

## Was NICHT drin ist (bewusst)

- **Live-Aufzugsstatus für CH**: SBB hat den `aufzugzustand`-Datensatz aus data.sbb.ch entfernt; SIRI-SX enthält keine Facility-Ereignisse. Anfrage an SBB läuft (`opendata@sbb.ch`); sobald Klarheit da ist, kommt's in 2.3.
- **Volle CarPlay-App mit eigenen Templates**: braucht das Parking-Entitlement von Apple (Antrag beim Developer Support, dauert Wochen). Der Siri-Weg funktioniert jetzt, deckt den Kernfall ab.
- **APNs-Push aus Production**: Entitlements sind noch `aps-environment=development`; Server-Fallback deckt beides ab. Sauberer Fix in 2.3.
