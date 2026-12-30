# Datenschutzerklärung – App „Barrierefrei unterwegs“

**Stand: Dezember 2026**

> ⚠️ Vorlage, keine Rechtsberatung. Bitte vor Veröffentlichung anwaltlich prüfen
> lassen und die Platzhalter (⟨…⟩) ausfüllen. Als **eigene Seite** hosten (die
> bestehende Website-Datenschutzerklärung deckt die App nicht ab!), z. B. unter
> `https://ploetzlich-querschnitt.de/datenschutz-app` – **diese** URL dann in
> App Store Connect als Datenschutz-URL eintragen.

## 1. Verantwortlicher

⟨Name / Firma⟩
⟨Straße, Hausnr.⟩
⟨PLZ Ort, Land⟩
E-Mail: b@jorat.de

## 2. Überblick

Diese Erklärung gilt für die iOS-App „Barrierefrei unterwegs“. Die App zeigt
kuratierte und Community-basierte Informationen zu barrierefreien Restaurants,
Ferienunterkünften sowie Orten in der Nähe (barrierefreie Toiletten,
Behindertenparkplätze, Hotels). Es gibt **keine Benutzerkonten** und **keine
Registrierung**. Es findet **kein Tracking**, keine Werbung und keine
Analyse-/Statistik-Auswertung statt.

## 3. Verarbeitete Daten, Zwecke und Rechtsgrundlagen

### a) Standortdaten
Wenn du „In meiner Nähe“ nutzt oder Entfernungen anzeigen lässt, verarbeitet die
App deinen **genauen Standort**. Er wird genutzt, um nahegelegene Orte zu finden
und Entfernungen zu berechnen. Für die Umkreissuche werden Koordinaten an Apples
Karten-Dienst (Reverse-Geocoding) und der daraus ermittelte **Ortsname** an
OpenStreetMap-Server übermittelt. Dein Standort wird **nicht auf unseren Servern
gespeichert**.
- Zweck: Umkreissuche, Entfernungsanzeige
- Rechtsgrundlage: Einwilligung (Art. 6 Abs. 1 lit. a DSGVO) über den
  iOS-Standortdialog; jederzeit in den iOS-Einstellungen widerrufbar.

### b) Nutzerinhalte (Bewertungen, Vorschläge, Fotos, Meldungen)
Du kannst freiwillig Restaurants/Unterkünfte vorschlagen, Barrierefreiheits-Details
mit **Fotos** belegen, **Bewertungen** schreiben und Inhalte **melden**. Optional
kannst du einen **Anzeigenamen** angeben. Diese Inhalte werden an unser Backend
(Supabase, s. u.) übermittelt, dort gespeichert und vor Veröffentlichung geprüft
(Moderation). Beanstandete Inhalte werden innerhalb von 48 Stunden bearbeitet.
- Zweck: Bereitstellung der Community-Funktionen, Qualitätssicherung, Moderation
- Rechtsgrundlage: Einwilligung / Vertrag (Art. 6 Abs. 1 lit. a, b DSGVO) sowie
  berechtigtes Interesse an Missbrauchsvermeidung (lit. f).
- Bitte lade nur eigene Fotos ohne erkennbare Personen hoch.

### c) Bahnreisen
Wenn du eine Verbindung suchst, überträgt die App den eingegebenen Suchtext,
Start, Ziel und Zeitpunkt an **Transitous** und fragt den Aufzugsstatus der
Bahnhöfe bei unserem Aufzugsdienst ab. Gemerkte Reisen und deine Angaben zur
angemeldeten Einstiegshilfe bleiben **nur auf deinem Gerät**.
- Zweck: Verbindungssuche und Aufzugsprüfung
- Rechtsgrundlage: Bereitstellung der angefragten Funktion (Art. 6 Abs. 1 lit. b DSGVO)

### d) Aufzugsstatus und Mitteilungen
Für die Suche nach Bahnhöfen in deiner Nähe erhält unser Aufzugsdienst deine
Koordinaten. Abonnierst du einen Aufzug oder Bahnhof, speichert er die von Apple
vergebene **Gerätekennung für Mitteilungen** und den gewählten Aufzug oder
Bahnhof. Die Mitteilung wird über Apple zugestellt.
- Zweck: Aufzugsstatus, Benachrichtigung bei Störungen
- Rechtsgrundlage: Einwilligung (Art. 6 Abs. 1 lit. a DSGVO). Du widerrufst sie,
  indem du das Abo in der App beendest; dann wird der Eintrag gelöscht.

## 4. Empfänger / Auftragsverarbeiter und Drittdienste

- **Supabase** (Speicherung der Nutzerinhalte, EU-Region Frankfurt).
  Auftragsverarbeitung; Server in der EU.
- **Apple / MapKit** (Kartendarstellung, Reverse-Geocoding). Verarbeitung von
  Standort-/Kartendaten durch Apple.
- **OpenStreetMap Foundation / Overpass / Nominatim** (Kartendaten und
  Live-Restaurantsuche). Übermittelt werden Ort bzw. Kartenausschnitt.
- **Transitous** (Verbindungssuche, gemeinschaftlich betrieben,
  https://transitous.org). Übermittelt werden Suchtext, Start, Ziel, Zeitpunkt
  und IP-Adresse.
- **Eigener Aufzugsdienst** (aufzuege.ploetzlich-querschnitt.de, Server bei
  HostEurope). Übermittelt werden Bahnhof oder Koordinaten sowie bei Abos die
  Gerätekennung für Mitteilungen.
- **Apple Push Notification service** (Zustellung der Mitteilungen).
- **GitHub Pages** (Auslieferung kuratierter Datensätze als JSON). Beim Abruf
  wird technisch bedingt deine IP-Adresse verarbeitet.

Bei einzelnen Diensten (z. B. Apple, GitHub) kann eine Übermittlung in die USA
erfolgen; Grundlage sind die EU-Standardvertragsklauseln bzw. das
Datenschutz-Framework der Anbieter.

## 5. Server-Logs
Beim Abruf von Daten (Backend, Kartendaten, JSON) werden durch die jeweiligen
Anbieter technisch notwendige Verbindungsdaten (u. a. IP-Adresse, Zeitpunkt)
verarbeitet, um die Auslieferung zu ermöglichen und Missbrauch zu verhindern
(Art. 6 Abs. 1 lit. f DSGVO).

## 6. Speicherdauer
Nutzerinhalte werden gespeichert, bis sie durch Moderation entfernt werden oder
du ihre Löschung verlangst. Standortdaten werden nur zur Laufzeit verarbeitet und
nicht dauerhaft gespeichert. Abos für Mitteilungen bleiben gespeichert, bis du sie
beendest oder Apple die Gerätekennung als ungültig meldet.

## 7. Deine Rechte
Du hast das Recht auf Auskunft, Berichtigung, Löschung, Einschränkung,
Datenübertragbarkeit und Widerspruch sowie das Recht, eine erteilte Einwilligung
zu widerrufen. Wende dich dafür an b@jorat.de. Außerdem hast du ein
Beschwerderecht bei einer Datenschutz-Aufsichtsbehörde.

## 8. Kinder
Die App richtet sich nicht an Kinder. Es werden nicht wissentlich Daten von
Kindern verarbeitet.

## 9. Änderungen
Wir passen diese Erklärung an, wenn sich die App oder die Rechtslage ändert. Es
gilt die jeweils in der App bzw. auf der Website veröffentlichte Fassung.
