//
//  ReiseService.swift
//  Barrierefrei unterwegs
//
//  Verbindungssuche über Transitous und Abgleich mit dem eigenen Aufzugsdienst.
//  Transitous: nur für offene, nicht kommerzielle Projekte. Quellenlink ist Pflicht,
//  ab etwa 720 Verbindungsabfragen am Tag vorher Kontakt aufnehmen.
//

import Foundation
import Observation

struct ReiseAPI {
    static let shared = ReiseAPI()
    static let quellen = URL(string: "https://transitous.org/sources")!
    private static let basis = URL(string: "https://api.transitous.org/api")!

    private let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    /// Transitous verlangt Name, Version und Kontakt der App.
    private var userAgent: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        return "BarrierefreiUnterwegs/\(version) (https://barrierefrei-unterwegs.info; \(AppConfig.kontaktEmail))"
    }

    /// Bahnhöfe zuerst, danach andere Haltestellen und Orte.
    func orte(_ text: String) async throws -> [ReiseOrt] {
        let treffer: [ReiseOrt] = try await get("v1/geocode", ["text": text, "language": "de"])
        let bahnhoefe = treffer.filter(\.istBahnhof)
        return bahnhoefe + treffer.filter { !$0.istBahnhof }
    }

    func verbindungen(von: ReiseOrt, nach: ReiseOrt, ab: Date, umstieg: Int) async throws -> [FahrplanVerbindung] {
        struct Antwort: Decodable { let itineraries: [FahrplanVerbindung] }
        // Kein pedestrianProfile=WHEELCHAIR: Das Profil streicht jede Fahrt, bei der die
        // Angabe zur Rollstuhl-Mitnahme fehlt, also fast alle Züge. Wir prüfen selbst.
        let antwort: Antwort = try await get("v6/plan", [
            "fromPlace": parameter(von), "toPlace": parameter(nach),
            "time": ab.formatted(.iso8601),
            "minTransferTime": String(umstieg), "numItineraries": "4",
        ])
        return antwort.itineraries
    }

    private func parameter(_ ort: ReiseOrt) -> String {
        ort.type == "STOP" ? ort.id : "\(ort.lat),\(ort.lon)"
    }

    private func get<T: Decodable>(_ pfad: String, _ werte: [String: String]) async throws -> T {
        var teile = URLComponents(url: Self.basis.appending(path: pfad), resolvingAgainstBaseURL: false)!
        teile.queryItems = werte.map { URLQueryItem(name: $0.key, value: $0.value) }
        var anfrage = URLRequest(url: teile.url!, timeoutInterval: 30)
        anfrage.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        let (daten, antwort) = try await URLSession.shared.data(for: anfrage)
        guard let http = antwort as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        return try decoder.decode(T.self, from: daten)
    }
}

// MARK: - Zustand des Reise-Bildschirms

@Observable
final class ReiseModel {
    var von: ReiseOrt?
    var nach: ReiseOrt?
    var abfahrt = Date()

    private(set) var reisen: [Reise] = []
    private(set) var laedt = false
    private(set) var gesucht = false
    private(set) var fehler: String?
    private(set) var stand: Date?

    func tauschen() { (von, nach) = (nach, von) }

    func suchen(umstieg: Int) async {
        guard let von, let nach else { return }
        laedt = true
        defer { laedt = false }
        do {
            let neu = try await ReisePruefer().suche(
                ReiseSuche(von: von, nach: nach, umstieg: umstieg), ab: max(abfahrt, Date()))
            guard !Task.isCancelled else { return }
            reisen = neu
            stand = Date()
            gesucht = true
            fehler = nil
        } catch {
            guard !Task.isCancelled else { return }
            reisen = []
            gesucht = false
            fehler = "Verbindungen gerade nicht erreichbar. Bitte später noch einmal versuchen."
        }
    }
}

// MARK: - Suche mit Aufzugsprüfung

/// Für jede Suche neu anlegen: So sind die Aufzugsdaten immer frisch.
final class ReisePruefer {
    private var lagen: [String: Aufzugslage] = [:]

    func suche(_ suche: ReiseSuche, ab: Date) async throws -> [Reise] {
        let gefunden = try await ReiseAPI.shared.verbindungen(
            von: suche.von, nach: suche.nach, ab: ab, umstieg: suche.umstieg)
        var reisen: [Reise] = []
        for v in gefunden { reisen.append(await bewerte(v, suche: suche)) }
        return reisen
    }

    // MARK: Aufzüge

    private func lage(_ halt: FahrplanHalt) async -> Aufzugslage {
        let schluessel = ReiseRegeln.normal(halt.name)
        if let bekannt = lagen[schluessel] { return bekannt }
        let neu = await ladeLage(halt, gesucht: schluessel)
        lagen[schluessel] = neu
        return neu
    }

    private func ladeLage(_ halt: FahrplanHalt, gesucht: String) async -> Aufzugslage {
        do {
            let nahe = try await AufzugAPI.shared.bahnhoefeInDerNaehe(
                lat: halt.lat, lon: halt.lon, radiusKm: 1)
            // Nur bei Namensgleichheit am Wortanfang, sonst droht ein Nachbarbahnhof.
            let bahnhof = nahe.first { ReiseRegeln.normal($0.name) == gesucht }
                ?? nahe.first {
                    let name = ReiseRegeln.normal($0.name)
                    return name.hasPrefix(gesucht + " ") || gesucht.hasPrefix(name + " ")
                }
            guard let bahnhof else { return .keineDaten }
            let aufzuege = try await AufzugAPI.shared.aufzuege(bahnhofName: bahnhof.name)
                .filter { $0.stationName == bahnhof.name && $0.nuetztReisenden }
            return aufzuege.isEmpty ? .keineDaten : .gefunden(bahnhof.alsTreffer, aufzuege)
        } catch {
            return .nichtErreichbar
        }
    }

    // MARK: Bewertung

    private func bewerte(_ v: FahrplanVerbindung, suche: ReiseSuche) async -> Reise {
        let fahrten = v.legs.filter { $0.mode != "WALK" }
        var halte: [ReiseHalt] = []

        func merke(_ zeit: Date, _ rolle: String, _ halt: FahrplanHalt,
                   _ pruefung: WegPruefung, davor: String?, bahnhof: BahnhofTreffer?) {
            halte.append(ReiseHalt(id: halte.count, zeit: zeit, rolle: rolle, ort: halt.name,
                                   gleis: halt.gleis, pruefung: pruefung, davor: davor, bahnhof: bahnhof))
        }
        func zugText(_ f: FahrplanFahrt) -> String {
            f.mitnahmeBestaetigt ? "\(f.linie), Rollstuhl-Mitnahme möglich" : f.linie
        }

        for (i, fahrt) in fahrten.enumerated() {
            let vorher = i > 0 ? fahrten[i - 1] : nil
            var umstiegsZeit: String?
            if let vorher {
                let minuten = Int(fahrt.startTime.timeIntervalSince(vorher.endTime) / 60)
                umstiegsZeit = "\(minuten) Minuten zum Umsteigen"
            }

            // Umstieg am selben Bahnsteig: kein Aufzug nötig, ein Eintrag genügt.
            if let vorher, vorher.istBahn, fahrt.istBahn, fahrt.cancelled != true {
                let l = await lage(fahrt.from)
                if ReiseRegeln.gleicherBahnsteig(vorher.to, fahrt.from, aufzuege: l.aufzuege) {
                    merke(fahrt.startTime, "Umstieg", fahrt.from,
                          WegPruefung(stand: .frei, titel: "Am selben Bahnsteig",
                                      text: umstiegsZeit.map { $0 + "." } ?? ""),
                          davor: zugText(vorher), bahnhof: l.bahnhof)
                    continue
                }
            }
            if let vorher, vorher.istBahn {
                let l = await lage(vorher.to)
                merke(vorher.endTime, "Ausstieg", vorher.to,
                      ReiseRegeln.pruefe(vorher.to, lage: l), davor: zugText(vorher), bahnhof: l.bahnhof)
            }

            if fahrt.cancelled == true {
                merke(fahrt.startTime, "Einstieg", fahrt.from,
                      WegPruefung(stand: .blockiert, titel: "Fahrt fällt aus",
                                  text: "\(fahrt.linie) fährt nicht.", kritisch: true),
                      davor: umstiegsZeit, bahnhof: nil)
            } else if fahrt.istBahn {
                let l = await lage(fahrt.from)
                merke(fahrt.startTime, "Einstieg", fahrt.from,
                      ReiseRegeln.pruefe(fahrt.from, lage: l), davor: umstiegsZeit, bahnhof: l.bahnhof)
            } else {
                merke(fahrt.startTime, "Einstieg", fahrt.from,
                      fahrt.mitnahmeBestaetigt
                      ? WegPruefung(stand: .frei, titel: "Rollstuhl-Mitnahme möglich", text: fahrt.linie)
                      : WegPruefung(stand: .unklar, titel: "Mitnahme unklar",
                                    text: "\(fahrt.linie): Rollstuhl-Mitnahme nicht bestätigt."),
                      davor: umstiegsZeit, bahnhof: nil)
            }
        }
        if let letzte = fahrten.last, letzte.istBahn {
            let l = await lage(letzte.to)
            merke(letzte.endTime, "Ausstieg", letzte.to,
                  ReiseRegeln.pruefe(letzte.to, lage: l), davor: zugText(letzte), bahnhof: l.bahnhof)
        }

        return Reise(suche: suche,
                     geplanteAbfahrt: fahrten.first?.scheduledStartTime ?? v.startTime,
                     abfahrt: v.startTime, ankunft: v.endTime, umstiege: v.transfers,
                     linien: fahrten.map(\.linie), halte: halte,
                     unbestaetigt: fahrten.filter { $0.istBahn && !$0.mitnahmeBestaetigt }.map(\.linie))
    }
}
