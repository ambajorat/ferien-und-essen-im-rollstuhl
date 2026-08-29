//
//  AufzugMerkliste.swift
//  Barrierefrei unterwegs
//
//  Gemerkte Bahnhöfe/Aufzüge + Alert-Abos über ntfy.
//  Anonym: einmalig generiertes Zufalls-Topic in UserDefaults,
//  keine Nutzerdaten auf dem Server – passt zur App-Philosophie
//  (kein Konto, kein Tracking).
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
        var subscriptionId: Int?  // gesetzt = Alerts aktiv
    }

    private(set) var eintraege: [Eintrag] = []

    /// Zufälliges, privates ntfy-Topic (einmalig erzeugt).
    let ntfyTopic: String

    private static let storeKey = "aufzug.merkliste"
    private static let topicKey = "aufzug.ntfyTopic"

    private init() {
        let d = UserDefaults.standard
        if let t = d.string(forKey: Self.topicKey) {
            ntfyTopic = t
        } else {
            // 16 Zeichen Zufall → praktisch unerratbar (ntfy-Topics sind sonst öffentlich)
            let t = "bfu-aufzug-" + UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(16).lowercased()
            d.set(t, forKey: Self.topicKey)
            ntfyTopic = t
        }
        if let data = d.data(forKey: Self.storeKey),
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

    // MARK: Merken / Entfernen

    func merkeAufzug(_ lift: Aufzug) {
        guard !istGemerkt(id: lift.id) else { return }
        eintraege.append(Eintrag(id: lift.id,
                                 titel: lift.stationName ?? "Bahnhof \(lift.stationNumber.map(String.init) ?? "?")",
                                 untertitel: lift.description,
                                 liftId: lift.id,
                                 stationNumber: nil,
                                 subscriptionId: nil))
        speichern()
    }

    func merkeBahnhof(_ treffer: BahnhofTreffer) {
        let id = treffer.stationNumber.map { "station:\($0)" } ?? "name:\(treffer.name)"
        guard !istGemerkt(id: id) else { return }
        eintraege.append(Eintrag(id: id, titel: treffer.name, untertitel: nil,
                                 liftId: nil, stationNumber: treffer.stationNumber,
                                 subscriptionId: nil))
        speichern()
    }

    func entferne(id: String) {
        if let e = eintraege.first(where: { $0.id == id }), let subId = e.subscriptionId {
            Task { try? await AufzugAPI.shared.kuendigeAbo(id: subId) }
        }
        eintraege.removeAll { $0.id == id }
        speichern()
    }

    // MARK: Alerts

    /// Alerts für einen Merklisten-Eintrag ein-/ausschalten.
    func setzeAlert(id: String, aktiv: Bool) async {
        guard let idx = eintraege.firstIndex(where: { $0.id == id }) else { return }
        if aktiv {
            guard eintraege[idx].subscriptionId == nil else { return }
            // Bahnhöfe ohne DB-Nummer (brokenlifts) können nur pro Aufzug abonniert werden
            guard eintraege[idx].liftId != nil || eintraege[idx].stationNumber != nil else { return }
            do {
                let subId = try await AufzugAPI.shared.abonniere(
                    liftId: eintraege[idx].liftId,
                    stationNumber: eintraege[idx].stationNumber,
                    ntfyTopic: ntfyTopic)
                eintraege[idx].subscriptionId = subId
                speichern()
            } catch {
                print("Alert-Abo fehlgeschlagen: \(error)")
            }
        } else {
            if let subId = eintraege[idx].subscriptionId {
                try? await AufzugAPI.shared.kuendigeAbo(id: subId)
            }
            eintraege[idx].subscriptionId = nil
            speichern()
        }
    }

    var hatAktiveAlerts: Bool {
        eintraege.contains { $0.subscriptionId != nil }
    }

    /// Link zum Topic – die ntfy-App übernimmt das Abo daraus.
    var ntfyTopicURL: URL {
        AufzugConfig.ntfyServer.appending(path: ntfyTopic)
    }
}
