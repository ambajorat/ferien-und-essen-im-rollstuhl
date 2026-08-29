import AppIntents
import CoreLocation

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

/// Macht die Intents als Siri-Sätze verfügbar (ohne dass man erst einen
/// Kurzbefehl anlegen muss).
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
    }
}
