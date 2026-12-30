//
//  ReiseFavoriten.swift
//  Barrierefrei unterwegs
//
//  Häufig genutzte Start- und Zielorte. Bleiben nur auf dem Gerät.
//

import Foundation
import Observation

@Observable
final class ReiseFavoriten {
    static let shared = ReiseFavoriten()
    private static let storeKey = "reise.favoriten"

    private(set) var orte: [ReiseOrt] = []

    private init() {
        guard let daten = UserDefaults.standard.data(forKey: Self.storeKey),
              let liste = try? JSONDecoder().decode([ReiseOrt].self, from: daten) else { return }
        orte = liste
    }

    func istFavorit(_ ort: ReiseOrt) -> Bool { orte.contains { $0.id == ort.id } }

    func umschalten(_ ort: ReiseOrt) {
        if istFavorit(ort) {
            orte.removeAll { $0.id == ort.id }
        } else {
            orte.append(ort)
        }
        if let daten = try? JSONEncoder().encode(orte) {
            UserDefaults.standard.set(daten, forKey: Self.storeKey)
        }
    }
}
