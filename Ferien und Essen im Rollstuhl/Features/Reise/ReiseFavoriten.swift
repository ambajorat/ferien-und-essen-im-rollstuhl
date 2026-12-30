//
//  ReiseFavoriten.swift
//  Barrierefrei unterwegs
//
//  Häufig genutzte Orte und Strecken. Bleiben nur auf dem Gerät.
//

import Foundation
import Observation

/// Start und Ziel ohne Datum. Hin und zurück sind zwei Strecken.
struct Strecke: Codable, Identifiable, Hashable {
    let von: ReiseOrt
    let nach: ReiseOrt

    var id: String { "\(von.id)|\(nach.id)" }
}

@Observable
final class ReiseFavoriten {
    static let shared = ReiseFavoriten()
    private static let ortKey = "reise.favoriten"
    private static let streckenKey = "reise.strecken"

    private(set) var orte: [ReiseOrt] = []
    private(set) var strecken: [Strecke] = []

    private init() {
        orte = Self.lade(Self.ortKey)
        strecken = Self.lade(Self.streckenKey)
    }

    func istFavorit(_ ort: ReiseOrt) -> Bool { orte.contains { $0.id == ort.id } }

    func umschalten(_ ort: ReiseOrt) {
        if istFavorit(ort) {
            orte.removeAll { $0.id == ort.id }
        } else {
            orte.append(ort)
        }
        Self.speichere(orte, Self.ortKey)
    }

    func istGemerkt(_ strecke: Strecke) -> Bool { strecken.contains { $0.id == strecke.id } }

    func umschalten(_ strecke: Strecke) {
        if istGemerkt(strecke) {
            strecken.removeAll { $0.id == strecke.id }
        } else {
            strecken.append(strecke)
        }
        Self.speichere(strecken, Self.streckenKey)
    }

    private static func lade<T: Decodable>(_ schluessel: String) -> [T] {
        guard let daten = UserDefaults.standard.data(forKey: schluessel) else { return [] }
        return (try? JSONDecoder().decode([T].self, from: daten)) ?? []
    }

    private static func speichere<T: Encodable>(_ liste: [T], _ schluessel: String) {
        if let daten = try? JSONEncoder().encode(liste) {
            UserDefaults.standard.set(daten, forKey: schluessel)
        }
    }
}
