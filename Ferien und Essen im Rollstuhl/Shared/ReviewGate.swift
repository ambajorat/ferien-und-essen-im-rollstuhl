import SwiftUI
import StoreKit

/// Zählt „Nutzmomente" – Augenblicke, in denen die App gerade geholfen hat
/// (Detail geöffnet, Route gestartet). Nach ausgewählten Schwellen fragen wir
/// einmalig das System-Bewertungsfenster an. Gleiche Mechanik wie in
/// Blase & Darm: Apple deckelt zusätzlich auf 3 Anzeigen/Jahr, in Debug/TestFlight
/// erscheint der Dialog nie.
@Observable
final class Nutzmomente {
    static let shared = Nutzmomente()
    private static let key = "bu_nutzmomente"

    private(set) var anzahl: Int = UserDefaults.standard.integer(forKey: Nutzmomente.key)

    /// Ein Nutzmoment – z. B. aus `.onAppear` einer Detailansicht.
    func zaehlen() {
        anzahl += 1
        UserDefaults.standard.set(anzahl, forKey: Self.key)
    }
}

/// Entscheidet, WANN wir fragen dürfen. Anzeigen übernimmt Apples requestReview.
enum ReviewGate {
    /// Nach so vielen Nutzmomenten fragen wir (je einmal).
    private static let schwellen = [8, 25, 60]
    private static let minTageDazwischen = 60
    private static let maxProJahr = 3
    private static let erledigtKey = "bu_review_done"
    private static let datenKey = "bu_review_dates"

    static func darfFragen(bei anzahl: Int) -> Bool {
        let d = UserDefaults.standard
        let erledigt = d.array(forKey: erledigtKey) as? [Int] ?? []
        guard schwellen.contains(where: { anzahl >= $0 && !erledigt.contains($0) }) else { return false }
        let daten = d.array(forKey: datenKey) as? [Date] ?? []
        let vorEinemJahr = Calendar.current.date(byAdding: .day, value: -365, to: Date()) ?? .distantPast
        let juengste = daten.filter { $0 > vorEinemJahr }
        guard juengste.count < maxProJahr else { return false }
        if let letzte = juengste.max() {
            let grenze = Calendar.current.date(byAdding: .day, value: -minTageDazwischen, to: Date()) ?? .distantPast
            guard letzte < grenze else { return false }
        }
        return true
    }

    /// Markiert ALLE erreichten Schwellen als erledigt (kein Doppelfeuer).
    static func merken(bei anzahl: Int) {
        let d = UserDefaults.standard
        var erledigt = d.array(forKey: erledigtKey) as? [Int] ?? []
        for s in schwellen where anzahl >= s && !erledigt.contains(s) { erledigt.append(s) }
        d.set(erledigt, forKey: erledigtKey)
        var daten = d.array(forKey: datenKey) as? [Date] ?? []
        daten.append(Date())
        d.set(daten, forKey: datenKey)
    }
}

/// Hängt an der RootTabView. Fragt mit kurzer Verzögerung, damit der Dialog
/// nicht mitten in eine Navigation platzt.
struct ReviewRequester: ViewModifier {
    @Environment(\.requestReview) private var requestReview
    private let momente = Nutzmomente.shared

    func body(content: Content) -> some View {
        content.onChange(of: momente.anzahl) { _, neu in
            guard ReviewGate.darfFragen(bei: neu) else { return }
            ReviewGate.merken(bei: neu)
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(2))
                requestReview()
            }
        }
    }
}

extension View {
    /// Bittet in Nutzmomenten dezent um eine App-Store-Bewertung.
    func bewertungAnfragen() -> some View { modifier(ReviewRequester()) }
}
