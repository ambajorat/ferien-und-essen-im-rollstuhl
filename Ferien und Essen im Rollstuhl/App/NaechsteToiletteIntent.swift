import AppIntents
import CoreLocation
import MapKit

/// „Wo ist die nächste barrierefreie Toilette?" – per Siri, Spotlight oder als
/// Kurzbefehl (auch auf dem Sperrbildschirm/Action Button). Läuft ohne App-Start
/// im Hintergrund: Standort → vorgebackener Orte-Feed → nächste Toilette ansagen.
struct NaechsteToiletteIntent: AppIntent {
    static let title: LocalizedStringResource = "Nächste barrierefreie Toilette"
    static let description = IntentDescription(
        "Sagt dir die nächste barrierefreie Toilette in deiner Nähe – mit Entfernung und Details.")

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let dienst = await MainActor.run { LocationService() }   // CLLocation-Callbacks brauchen den Main-Runloop
        guard let standort = await dienst.aktuellePosition() else {
            return .result(dialog: "Ich habe keinen Standort. Öffne bitte einmal „Barrierefrei unterwegs“ und erlaube den Standortzugriff.")
        }
        // Erst enger Umkreis (schnell), dann weiter fassen – Feed ist lokal gecacht.
        var toiletten: [BarriereOrt] = []
        for radius in [2000.0, 10_000.0] {
            toiletten = (await OrteFeed.shared.imUmkreis(um: standort.coordinate, radiusMeter: radius) ?? [])
                .filter { $0.art == .toilette }
            if !toiletten.isEmpty { break }
        }
        guard let nah = toiletten.min(by: {
            ($0.entfernungMeter(von: standort) ?? .greatestFiniteMagnitude)
                < ($1.entfernungMeter(von: standort) ?? .greatestFiniteMagnitude)
        }) else {
            return .result(dialog: "Im Umkreis von 10 Kilometern kenne ich leider keine barrierefreie Toilette.")
        }
        var teile = [nah.name]
        if let e = nah.entfernungText(von: standort) { teile.append("\(e) entfernt") }
        teile += nah.kennzeichnungen.map(\.text)
        // Öffnungszeit lesbar ansagen, falls vorhanden.
        if let zeit = nah.details.first(where: Oeffnungszeiten.istZeitangabe) {
            teile.append(Oeffnungszeiten.lesbar(zeit))
            if let offen = Oeffnungszeiten.offen(zeit) {
                teile.append(offen ? "jetzt geöffnet" : "Achtung: gerade geschlossen")
            }
        }
        return .result(dialog: IntentDialog(stringLiteral:
            "Nächste barrierefreie Toilette: \(teile.joined(separator: ", "))."))
    }
}

/// Route zur nächsten barrierefreien Toilette – öffnet direkt die Karten-App.
struct ToiletteRouteIntent: AppIntent {
    static let title: LocalizedStringResource = "Route zur nächsten Toilette"
    static let description = IntentDescription(
        "Startet die Fußweg-Route zur nächsten barrierefreien Toilette in der Karten-App.")
    static let openAppWhenRun = false

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let dienst = await MainActor.run { LocationService() }   // CLLocation-Callbacks brauchen den Main-Runloop
        guard let standort = await dienst.aktuellePosition() else {
            return .result(dialog: "Ich habe keinen Standort. Öffne bitte einmal „Barrierefrei unterwegs“ und erlaube den Standortzugriff.")
        }
        let toiletten = (await OrteFeed.shared.imUmkreis(um: standort.coordinate, radiusMeter: 10_000) ?? [])
            .filter { $0.art == .toilette }
        guard let nah = toiletten.min(by: {
            ($0.entfernungMeter(von: standort) ?? .greatestFiniteMagnitude)
                < ($1.entfernungMeter(von: standort) ?? .greatestFiniteMagnitude)
        }) else {
            return .result(dialog: "Im Umkreis von 10 Kilometern kenne ich leider keine barrierefreie Toilette.")
        }
        await MainActor.run { AppleKarten.oeffnen(nah) }
        let e = nah.entfernungText(von: standort).map { " (\($0))" } ?? ""
        return .result(dialog: IntentDialog(stringLiteral: "Route zu \(nah.name)\(e) gestartet."))
    }
}

// MARK: - Behindertenparkplatz

/// „Wo ist der nächste Behindertenparkplatz?" – im Auto per Siri/CarPlay
/// besonders nützlich (Sprachauslösung, keine Ablenkung).
struct NaechsterParkplatzIntent: AppIntent {
    static let title: LocalizedStringResource = "Nächster Behindertenparkplatz"
    static let description = IntentDescription(
        "Sagt dir den nächsten Behindertenparkplatz in deiner Nähe – mit Entfernung und Details.")

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let dienst = await MainActor.run { LocationService() }
        guard let standort = await dienst.aktuellePosition() else {
            return .result(dialog: "Ich habe keinen Standort. Öffne bitte einmal „Barrierefrei unterwegs“ und erlaube den Standortzugriff.")
        }
        // Autofahrer suchen typischerweise nah am Ziel; erst 1 km, dann 5 km.
        var plaetze: [BarriereOrt] = []
        for radius in [1000.0, 5000.0] {
            plaetze = (await OrteFeed.shared.imUmkreis(um: standort.coordinate, radiusMeter: radius) ?? [])
                .filter { $0.art == .parkplatz }
            if !plaetze.isEmpty { break }
        }
        guard let nah = plaetze.min(by: {
            ($0.entfernungMeter(von: standort) ?? .greatestFiniteMagnitude)
                < ($1.entfernungMeter(von: standort) ?? .greatestFiniteMagnitude)
        }) else {
            return .result(dialog: "Im Umkreis von 5 Kilometern kenne ich leider keinen Behindertenparkplatz.")
        }
        var teile = [nah.name]
        if let e = nah.entfernungText(von: standort) { teile.append("\(e) entfernt") }
        teile += nah.kennzeichnungen.map(\.text)
        teile += nah.details
        return .result(dialog: IntentDialog(stringLiteral:
            "Nächster Behindertenparkplatz: \(teile.joined(separator: ", "))."))
    }
}

/// Route zum nächsten Behindertenparkplatz – öffnet die Karten-App im Fahrmodus
/// (übernimmt CarPlay-Display).
struct ParkplatzRouteIntent: AppIntent {
    static let title: LocalizedStringResource = "Route zum nächsten Behindertenparkplatz"
    static let description = IntentDescription(
        "Startet die Auto-Route zum nächsten Behindertenparkplatz in der Karten-App.")
    static let openAppWhenRun = false

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let dienst = await MainActor.run { LocationService() }
        guard let standort = await dienst.aktuellePosition() else {
            return .result(dialog: "Ich habe keinen Standort. Öffne bitte einmal „Barrierefrei unterwegs“ und erlaube den Standortzugriff.")
        }
        let plaetze = (await OrteFeed.shared.imUmkreis(um: standort.coordinate, radiusMeter: 5000) ?? [])
            .filter { $0.art == .parkplatz }
        guard let nah = plaetze.min(by: {
            ($0.entfernungMeter(von: standort) ?? .greatestFiniteMagnitude)
                < ($1.entfernungMeter(von: standort) ?? .greatestFiniteMagnitude)
        }) else {
            return .result(dialog: "Im Umkreis von 5 Kilometern kenne ich leider keinen Behindertenparkplatz.")
        }
        await MainActor.run { AppleKarten.oeffnenAuto(nah) }
        let e = nah.entfernungText(von: standort).map { " (\($0))" } ?? ""
        return .result(dialog: IntentDialog(stringLiteral: "Route zu \(nah.name)\(e) gestartet."))
    }
}

// MARK: - Bahnhof mit Aufzug

/// „Wo ist der nächste Bahnhof mit funktionierendem Aufzug?" – filtert
/// Bahnhöfe, an denen mindestens ein Aufzug nicht als defekt gemeldet ist.
/// In AT/CH ist der Live-Status unbekannt – dann melden wir „Status unbekannt".
struct NaechsterBahnhofIntent: AppIntent {
    static let title: LocalizedStringResource = "Nächster Bahnhof mit Aufzug"
    static let description = IntentDescription(
        "Nennt den nächsten Bahnhof mit funktionierendem Aufzug im Umkreis.")

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let dienst = await MainActor.run { LocationService() }
        guard let standort = await dienst.aktuellePosition() else {
            return .result(dialog: "Ich habe keinen Standort. Öffne bitte einmal „Barrierefrei unterwegs“ und erlaube den Standortzugriff.")
        }
        let bahnhoefe: [BahnhofNaehe]
        do {
            bahnhoefe = try await AufzugAPI.shared.bahnhoefeInDerNaehe(
                lat: standort.coordinate.latitude, lon: standort.coordinate.longitude,
                radiusKm: 25, limit: 20)
        } catch {
            return .result(dialog: "Ich konnte die Aufzugsdaten gerade nicht laden. Bitte später erneut versuchen.")
        }
        // Erst Bahnhöfe mit mind. einem intakten Aufzug (defekt < lifts),
        // sonst wenigstens irgendein Bahnhof mit Aufzug.
        let intakt = bahnhoefe.first { $0.lifts > 0 && $0.defekt < $0.lifts }
        guard let treffer = intakt ?? bahnhoefe.first(where: { $0.lifts > 0 }) else {
            return .result(dialog: "Im Umkreis von 25 Kilometern kenne ich keinen Bahnhof mit Aufzug.")
        }
        let distanz = String(format: "%.1f km",
                             locale: Locale(identifier: "de_DE"), treffer.distanceKm)
        let statusTeil: String
        if treffer.defekt == 0 {
            statusTeil = treffer.lifts == 1 ? "ein Aufzug" : "\(treffer.lifts) Aufzüge"
        } else {
            statusTeil = "\(treffer.lifts - treffer.defekt) von \(treffer.lifts) Aufzügen in Betrieb"
        }
        return .result(dialog: IntentDialog(stringLiteral:
            "Nächster Bahnhof: \(treffer.name), \(distanz) entfernt, \(statusTeil)."))
    }
}

/// Route zum nächsten Bahnhof mit funktionierendem Aufzug – Auto-Modus.
struct BahnhofRouteIntent: AppIntent {
    static let title: LocalizedStringResource = "Route zum nächsten Bahnhof mit Aufzug"
    static let description = IntentDescription(
        "Startet die Auto-Route zum nächsten Bahnhof mit funktionierendem Aufzug.")
    static let openAppWhenRun = false

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let dienst = await MainActor.run { LocationService() }
        guard let standort = await dienst.aktuellePosition() else {
            return .result(dialog: "Ich habe keinen Standort. Öffne bitte einmal „Barrierefrei unterwegs“ und erlaube den Standortzugriff.")
        }
        let bahnhoefe: [BahnhofNaehe]
        do {
            bahnhoefe = try await AufzugAPI.shared.bahnhoefeInDerNaehe(
                lat: standort.coordinate.latitude, lon: standort.coordinate.longitude,
                radiusKm: 25, limit: 20)
        } catch {
            return .result(dialog: "Ich konnte die Aufzugsdaten gerade nicht laden. Bitte später erneut versuchen.")
        }
        let intakt = bahnhoefe.first { $0.lifts > 0 && $0.defekt < $0.lifts }
        guard let treffer = intakt ?? bahnhoefe.first(where: { $0.lifts > 0 }) else {
            return .result(dialog: "Im Umkreis von 25 Kilometern kenne ich keinen Bahnhof mit Aufzug.")
        }
        await MainActor.run {
            AppleKarten.oeffnenAuto(name: treffer.name, lat: treffer.lat, lon: treffer.lon)
        }
        let distanz = String(format: "%.1f km",
                             locale: Locale(identifier: "de_DE"), treffer.distanceKm)
        return .result(dialog: IntentDialog(stringLiteral:
            "Route zu \(treffer.name) (\(distanz)) gestartet."))
    }
}

// MARK: - Karten-Helper für Auto-Modus (CarPlay übernimmt die Anzeige)

extension AppleKarten {
    /// Auto-Route zu einem BarriereOrt – identisch zu `oeffnen`, aber Driving.
    static func oeffnenAuto(_ ort: BarriereOrt) {
        oeffnenAuto(name: ort.name, lat: ort.lat, lon: ort.lon)
    }

    /// Auto-Route zu beliebiger Koordinate (für Bahnhöfe, die kein BarriereOrt sind).
    static func oeffnenAuto(name: String, lat: Double, lon: Double) {
        let item = MKMapItem(placemark: .init(coordinate: .init(latitude: lat, longitude: lon)))
        item.name = name
        Nutzmomente.shared.zaehlen()
        item.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeDriving])
    }
}

/// Macht die Intents als Siri-Sätze verfügbar (ohne dass man erst einen
/// Kurzbefehl anlegen muss). In CarPlay stehen die per Sprachbefehl bereit.
struct BarrierefreiShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: NaechsteToiletteIntent(),
            phrases: [
                "Wo ist die nächste Toilette in \(.applicationName)",
                "Nächste Toilette in \(.applicationName)",
                "Nächste barrierefreie Toilette in \(.applicationName)",
                "Finde eine Toilette mit \(.applicationName)",
            ],
            shortTitle: "Nächste Toilette",
            systemImageName: "toilet.fill")
        AppShortcut(
            intent: ToiletteRouteIntent(),
            phrases: [
                "Route zur nächsten Toilette in \(.applicationName)",
                "Bring mich zur Toilette mit \(.applicationName)",
            ],
            shortTitle: "Route zur Toilette",
            systemImageName: "arrow.triangle.turn.up.right.circle.fill")
        AppShortcut(
            intent: NaechsterParkplatzIntent(),
            phrases: [
                "Wo ist der nächste Behindertenparkplatz in \(.applicationName)",
                "Nächster Behindertenparkplatz in \(.applicationName)",
                "Nächster Parkplatz in \(.applicationName)",
                "Finde einen Behindertenparkplatz mit \(.applicationName)",
            ],
            shortTitle: "Nächster Parkplatz",
            systemImageName: "parkingsign")
        AppShortcut(
            intent: ParkplatzRouteIntent(),
            phrases: [
                "Route zum nächsten Behindertenparkplatz in \(.applicationName)",
                "Bring mich zum Parkplatz mit \(.applicationName)",
            ],
            shortTitle: "Route zum Parkplatz",
            systemImageName: "car.fill")
        AppShortcut(
            intent: NaechsterBahnhofIntent(),
            phrases: [
                "Wo ist der nächste Bahnhof mit Aufzug in \(.applicationName)",
                "Nächster Bahnhof mit Aufzug in \(.applicationName)",
                "Nächster barrierefreier Bahnhof in \(.applicationName)",
            ],
            shortTitle: "Nächster Bahnhof",
            systemImageName: "tram.fill")
        AppShortcut(
            intent: BahnhofRouteIntent(),
            phrases: [
                "Route zum nächsten Bahnhof mit Aufzug in \(.applicationName)",
                "Bring mich zum Bahnhof mit \(.applicationName)",
            ],
            shortTitle: "Route zum Bahnhof",
            systemImageName: "arrow.triangle.turn.up.right.circle.fill")
    }
}
