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

    /// Frischt eine bekannte Verbindung auf. Für Transitous viel günstiger als eine neue Suche.
    func auffrischen(_ id: String) async throws -> FahrplanVerbindung {
        try await get("v6/refresh-itinerary", ["itineraryId": id])
    }

    private func parameter(_ ort: ReiseOrt) -> String {
        ort.type == "STOP" ? ort.id : "\(ort.lat),\(ort.lon)"
    }

    private func get<T: Decodable>(_ pfad: String, _ werte: [String: String]) async throws -> T {
        var teile = URLComponents(url: Self.basis.appending(path: pfad), resolvingAgainstBaseURL: false)!
        teile.queryItems = werte.map { URLQueryItem(name: $0.key, value: $0.value) }
        // URLComponents lässt „+" stehen, der Server liest es als Leerzeichen.
        teile.percentEncodedQuery = teile.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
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
    /// Kilometer, bis zu denen ein Aufzug sicher zur selben Haltestelle gehören kann.
    private static let nebenan = 0.3

    func suche(_ suche: ReiseSuche, ab: Date) async throws -> [Reise] {
        let gefunden = try await ReiseAPI.shared.verbindungen(
            von: suche.von, nach: suche.nach, ab: ab, umstieg: suche.umstieg)
        var reisen: [Reise] = []
        for v in gefunden { reisen.append(await bewerte(v, suche: suche)) }
        return reisen
    }

    /// Gemerkte Reise mit aktuellem Stand. nil, wenn es die Verbindung nicht mehr gibt.
    func aktuell(_ gemerkt: GemerkteReise) async throws -> Reise? {
        // Nach einem Fahrplanwechsel kann die Kennung ungültig sein, dann neu suchen.
        if let id = gemerkt.verbindungsId, let v = try? await ReiseAPI.shared.auffrischen(id) {
            let reise = await bewerte(v, suche: gemerkt.suche)
            if gemerkt.passt(zu: reise) { return reise }
        }
        try Task.checkCancellation()
        // Etwas früher suchen, damit die gemerkte Fahrt sicher dabei ist.
        return try await suche(gemerkt.suche, ab: gemerkt.abfahrt.addingTimeInterval(-5 * 60))
            .first { gemerkt.passt(zu: $0) }
    }

    // MARK: Aufzüge

    private func lage(_ halt: FahrplanHalt, _ fahrt: FahrplanFahrt) async -> Aufzugslage {
        let name = ReiseRegeln.normal(halt.name)
        let schluessel = "\(name)|\(fahrt.istStadtbahn)"
        if let bekannt = lagen[schluessel] { return bekannt }
        let neu = await ladeLage(halt, gesucht: name, stadtbahn: fahrt.istStadtbahn)
        lagen[schluessel] = neu
        return neu
    }

    private func ladeLage(_ halt: FahrplanHalt, gesucht: String, stadtbahn: Bool) async -> Aufzugslage {
        do {
            // Bahnhöfe der Bahn über ihre Nummer, das ist eindeutig.
            if !stadtbahn, let (nummer, daten) = BahnsteigDaten.bahnhof(halt) {
                let aufzuege = try await AufzugAPI.shared.aufzuege(bahnhofName: daten.n)
                    .filter { $0.stationNumber == nummer && $0.netz == "fasta" && $0.nuetztReisenden }
                if !aufzuege.isEmpty {
                    return .gefunden(BahnhofTreffer(name: daten.n, stationNumber: nummer, lifts: aufzuege.count,
                                                    defekt: aufzuege.filter(\.istDefekt).count), aufzuege)
                }
                if daten.b.allSatisfy({ ($0.l ?? []).isEmpty }) { return .keineDaten }
            }

            // Exakter Name zuerst, dann ähnliche. Alles im Umkreis von einem Kilometer.
            let umgebung = try await AufzugAPI.shared.bahnhoefeInDerNaehe(
                lat: halt.lat, lon: halt.lon, radiusKm: 1)
            let nahe = umgebung.filter { ReiseRegeln.passt(gesucht, zu: ReiseRegeln.normal($0.name)) }
            var sortiert = (nahe.filter { ReiseRegeln.normal($0.name) == gesucht }
                + nahe.filter { ReiseRegeln.normal($0.name) != gesucht }).map(\.alsTreffer)
            if stadtbahn {
                // Stadtbahnen heißen in jeder Quelle etwas anders. Direkt nebenan genügt
                // ein gemeinsames aussagekräftiges Wort, die meisten Treffer zuerst.
                let aehnlich = umgebung
                    .filter { $0.distanceKm <= Self.nebenan }
                    .map { (bahnhof: $0, woerter: ReiseRegeln.gemeinsameWoerter(gesucht, ReiseRegeln.normal($0.name))) }
                    .filter { $0.woerter > 0 }
                    .sorted { ($1.woerter, $0.bahnhof.distanceKm) < ($0.woerter, $1.bahnhof.distanceKm) }
                sortiert += aehnlich.map { $0.bahnhof.alsTreffer }
            } else {
                // Verbünde lassen den Ort weg: „Hauptbahnhof (U, Tram)" ist „München Hbf".
                let kurz = ReiseRegeln.normal(Self.ohneZusatz(halt.name))
                sortiert += umgebung.filter {
                    let n = ReiseRegeln.normal($0.name)
                    return $0.stationNumber != nil && $0.distanceKm <= Self.nebenan
                        && (n == kurz || n.hasSuffix(" " + kurz))
                }.map(\.alsTreffer)
            }
            for bahnhof in sortiert {
                let aufzuege = try await passende(bahnhof, stadtbahn: stadtbahn)
                if !aufzuege.isEmpty { return .gefunden(bahnhof, aufzuege) }
            }
            guard stadtbahn else { return .keineDaten }

            // Die KVB veröffentlicht alle ihre Aufzüge mit Standort. Gibt es an einer Kölner
            // Haltestelle nebenan keinen, hat sie keinen.
            if halt.stopId?.contains("de:05315:") == true,
               !umgebung.contains(where: { $0.stationNumber == nil && $0.distanceKm <= Self.nebenan }) {
                return .keinAufzug(netz: "Die KVB")
            }

            // Hamburg und München haben keine Koordinaten je Haltestelle: Suche nach dem
            // Namen, aber nur im Netz der Stadt, sonst droht eine gleichnamige Haltestelle.
            let kurz = Self.ohneZusatz(halt.name)
            let gesuchtKurz = ReiseRegeln.normal(kurz)
            var namen = [halt.name]
            if kurz != halt.name { namen.append(kurz) }
            if let luecke = halt.name.firstIndex(of: " ") {
                namen.append(String(halt.name[halt.name.index(after: luecke)...]))
            }
            for name in namen {
                let treffer = try await AufzugAPI.shared.sucheBahnhoefe(name)
                    .filter {
                        let n = ReiseRegeln.normal($0.name)
                        return n == gesucht || n == gesuchtKurz || gesucht.hasSuffix(" " + n)
                    }
                for bahnhof in treffer {
                    let aufzuege = try await passende(bahnhof, stadtbahn: true)
                        .filter { imNetz($0.netz, halt) }
                    if !aufzuege.isEmpty { return .gefunden(bahnhof, aufzuege) }
                }
            }
            return .keineDaten
        } catch {
            return .nichtErreichbar
        }
    }

    /// Aufzüge des Bahnhofs, getrennt nach Eisenbahn und Stadtbahn: „Gleis 1" der
    /// S-Bahn ist ein anderes als „Gleis 1" der U-Bahn.
    private func passende(_ bahnhof: BahnhofTreffer, stadtbahn: Bool) async throws -> [Aufzug] {
        try await AufzugAPI.shared.aufzuege(bahnhofName: bahnhof.name).filter {
            $0.stationName == bahnhof.name && $0.nuetztReisenden && ($0.netz == "fasta") != stadtbahn
        }
    }

    /// „Hauptbahnhof (U, Tram)" → „Hauptbahnhof"
    private static func ohneZusatz(_ name: String) -> String {
        guard let klammer = name.range(of: " (") else { return name }
        return String(name[..<klammer.lowerBound])
    }

    private func imNetz(_ netz: String, _ halt: FahrplanHalt) -> Bool {
        guard let mitte = ReiseRegeln.netzMitte[netz] else { return false }
        return schnelleDistanz(mitte.0, mitte.1, halt.lat, halt.lon) < 40_000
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
            if let vorher, vorher.hatBahnsteig, fahrt.hatBahnsteig,
               vorher.istStadtbahn == fahrt.istStadtbahn, fahrt.cancelled != true {
                let l = await lage(fahrt.from, fahrt)
                if ReiseRegeln.gleicherBahnsteig(vorher.to, fahrt.from,
                                                 steige: BahnsteigDaten.steige(fahrt.from, fahrt),
                                                 aufzuege: l.aufzuege) {
                    merke(fahrt.startTime, "Umstieg", fahrt.from,
                          WegPruefung(stand: .frei, titel: "Am selben Bahnsteig",
                                      text: umstiegsZeit.map { $0 + "." } ?? ""),
                          davor: zugText(vorher), bahnhof: l.bahnhof)
                    continue
                }
            }
            if let vorher, vorher.hatBahnsteig {
                let l = await lage(vorher.to, vorher)
                merke(vorher.endTime, "Ausstieg", vorher.to,
                      ReiseRegeln.pruefe(vorher.to, vorher, lage: l), davor: zugText(vorher), bahnhof: l.bahnhof)
            }

            if fahrt.cancelled == true {
                merke(fahrt.startTime, "Einstieg", fahrt.from,
                      WegPruefung(stand: .blockiert, titel: "Fahrt fällt aus",
                                  text: "\(fahrt.linie) fährt nicht.", kritisch: true),
                      davor: umstiegsZeit, bahnhof: nil)
            } else if fahrt.hatBahnsteig {
                let l = await lage(fahrt.from, fahrt)
                merke(fahrt.startTime, "Einstieg", fahrt.from,
                      ReiseRegeln.pruefe(fahrt.from, fahrt, lage: l), davor: umstiegsZeit, bahnhof: l.bahnhof)
            } else {
                merke(fahrt.startTime, "Einstieg", fahrt.from,
                      fahrt.mitnahmeBestaetigt
                      ? WegPruefung(stand: .frei, titel: "Rollstuhl-Mitnahme möglich", text: fahrt.linie)
                      : WegPruefung(stand: .unklar, titel: "Mitnahme unklar",
                                    text: "\(fahrt.linie): Rollstuhl-Mitnahme nicht bestätigt."),
                      davor: umstiegsZeit, bahnhof: nil)
            }
        }
        if let letzte = fahrten.last, letzte.hatBahnsteig {
            let l = await lage(letzte.to, letzte)
            merke(letzte.endTime, "Ausstieg", letzte.to,
                  ReiseRegeln.pruefe(letzte.to, letzte, lage: l), davor: zugText(letzte), bahnhof: l.bahnhof)
        }

        let offen = fahrten.filter { $0.hatBahnsteig && !$0.mitnahmeBestaetigt }
        return Reise(suche: suche, verbindungsId: v.id,
                     geplanteAbfahrt: fahrten.first?.scheduledStartTime ?? v.startTime,
                     abfahrt: v.startTime, ankunft: v.endTime, umstiege: v.transfers,
                     linien: fahrten.map(\.linie), halte: halte,
                     unbestaetigt: offen.filter { !$0.istStadtbahn }.map(\.linie),
                     unbestaetigtStadtbahn: offen.filter(\.istStadtbahn).map(\.linie))
    }
}
