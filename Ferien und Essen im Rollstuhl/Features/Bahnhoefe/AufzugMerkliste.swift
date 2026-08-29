//
//  AufzugMerkliste.swift
//  Barrierefrei unterwegs
//
//  Reine Favoritenliste für Bahnhöfe und einzelne Aufzüge.
//  Rein lokal (UserDefaults), kein Konto, keine Push-Benachrichtigungen.
//

import Foundation
import Observation

@Observable
final class AufzugMerkliste {
    static let shared = AufzugMerkliste()

    struct Eintrag: Codable, Identifiable, Hashable {
        var id: String            // lift_id ODER "station:<nummer>" ODER "name:<bahnhof>"
        var titel: String         // Anzeigename
        var untertitel: String?   // Lage des Aufzugs
        var liftId: String?
        var stationNumber: Int?
    }

    private(set) var eintraege: [Eintrag] = []

    private static let storeKey = "aufzug.merkliste"

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.storeKey),
           let list = try? JSONDecoder().decode([Eintrag].self, from: data) {
            eintraege = list
        }
    }

    private func speichern() {
        if let data = try? JSONEncoder().encode(eintraege) {
            UserDefaults.standard.set(data, forKey: Self.storeKey)
        }
    }

    func istGemerkt(id: String) -> Bool {
        eintraege.contains { $0.id == id }
    }

    func merkeAufzug(_ lift: Aufzug) {
        guard !istGemerkt(id: lift.id) else { return }
        eintraege.append(Eintrag(id: lift.id,
                                 titel: lift.stationName ?? "Bahnhof \(lift.stationNumber.map(String.init) ?? "?")",
                                 untertitel: lift.description,
                                 liftId: lift.id,
                                 stationNumber: nil))
        speichern()
    }

    func merkeBahnhof(_ treffer: BahnhofTreffer) {
        let id = treffer.stationNumber.map { "station:\($0)" } ?? "name:\(treffer.name)"
        guard !istGemerkt(id: id) else { return }
        eintraege.append(Eintrag(id: id, titel: treffer.name, untertitel: nil,
                                 liftId: nil, stationNumber: treffer.stationNumber))
        speichern()
    }

    func entferne(id: String) {
        eintraege.removeAll { $0.id == id }
        speichern()
    }
}
