//
//  AufzugMerkliste.swift
//  Barrierefrei unterwegs
//
//  Merkliste (Favoriten) + optionale Push-Alerts pro Eintrag über APNs.
//  Device-Token kommt aus dem AppDelegate; Server-Abo läuft über POST /push/subscribe.
//

import Foundation
import Observation
import UIKit
import UserNotifications

@Observable
final class AufzugMerkliste {
    static let shared = AufzugMerkliste()

    struct Eintrag: Codable, Identifiable, Hashable {
        var id: String            // lift_id ODER "station:<nummer>" ODER "name:<bahnhof>"
        var titel: String         // Anzeigename
        var untertitel: String?   // Lage des Aufzugs
        var liftId: String?
        var stationNumber: Int?
        var subscriptionId: Int?  // nil = kein Alert, gesetzt = APNs-Push aktiv
    }

    private(set) var eintraege: [Eintrag] = []
    private(set) var deviceToken: String?

    private static let storeKey = "aufzug.merkliste"
    private static let tokenKey = "aufzug.deviceToken"

    private init() {
        let d = UserDefaults.standard
        deviceToken = d.string(forKey: Self.tokenKey)
        if let data = d.data(forKey: Self.storeKey),
           let list = try? JSONDecoder().decode([Eintrag].self, from: data) {
            eintraege = list
        }
    }

    // MARK: - Persistenz

    private func speichern() {
        if let data = try? JSONEncoder().encode(eintraege) {
            UserDefaults.standard.set(data, forKey: Self.storeKey)
        }
    }

    // MARK: - Merken / Entfernen

    func istGemerkt(id: String) -> Bool {
        eintraege.contains { $0.id == id }
    }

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
        if let e = eintraege.first(where: { $0.id == id }), e.subscriptionId != nil {
            // Alert beim Löschen des Eintrags mit abbestellen
            Task { await setzeAlert(id: id, aktiv: false) }
        }
        eintraege.removeAll { $0.id == id }
        speichern()
    }

    // MARK: - Push-Token (vom AppDelegate)

    @MainActor
    func setzeDeviceToken(_ hex: String) {
        deviceToken = hex
        UserDefaults.standard.set(hex, forKey: Self.tokenKey)
    }

    // MARK: - Alerts an/aus

    func hasAlert(id: String) -> Bool {
        eintraege.first(where: { $0.id == id })?.subscriptionId != nil
    }

    /// Aktiviert oder deaktiviert Push-Alerts für einen Eintrag.
    /// Fragt beim ersten Einschalten die iOS-Push-Berechtigung an.
    func setzeAlert(id: String, aktiv: Bool) async {
        guard let idx = eintraege.firstIndex(where: { $0.id == id }) else { return }
        let eintrag = eintraege[idx]

        if aktiv {
            guard eintrag.subscriptionId == nil else { return }
            // Bahnhöfe ohne DB-Nummer und Aufzüge ohne lift-ID können nicht abonniert werden
            guard eintrag.liftId != nil || eintrag.stationNumber != nil else { return }

            // Push-Berechtigung + Token holen
            guard await stelleTokenSicher() else { return }
            guard let token = deviceToken else { return }

            do {
                let subId = try await AufzugAPI.shared.abonniere(
                    deviceToken: token,
                    liftId: eintrag.liftId,
                    stationNumber: eintrag.stationNumber)
                if let updIdx = eintraege.firstIndex(where: { $0.id == id }) {
                    eintraege[updIdx].subscriptionId = subId
                    speichern()
                }
            } catch {
                print("APNs-Abo fehlgeschlagen: \(error)")
            }
        } else {
            guard let token = deviceToken else {
                eintraege[idx].subscriptionId = nil
                speichern()
                return
            }
            try? await AufzugAPI.shared.kuendigeAbo(
                deviceToken: token,
                liftId: eintrag.liftId,
                stationNumber: eintrag.stationNumber)
            if let updIdx = eintraege.firstIndex(where: { $0.id == id }) {
                eintraege[updIdx].subscriptionId = nil
                speichern()
            }
        }
    }

    /// Fragt Push-Permission an (falls noch nicht geklärt) und ruft
    /// registerForRemoteNotifications, sofern erlaubt. Wartet auf das Token.
    @MainActor
    private func stelleTokenSicher() async -> Bool {
        // Wenn wir das Token schon haben, sofort fertig.
        if deviceToken != nil { return true }

        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()

        let granted: Bool
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            granted = true
        case .notDetermined:
            granted = (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        case .denied:
            granted = false
        @unknown default:
            granted = false
        }
        guard granted else { return false }

        UIApplication.shared.registerForRemoteNotifications()

        // Auf das Token warten (AppDelegate ruft setzeDeviceToken bei Erfolg).
        // Wir polling mit kurzem Timeout — reicht in der Praxis.
        for _ in 0..<50 {   // 50 × 100 ms = 5 s
            if deviceToken != nil { return true }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return deviceToken != nil
    }
}
