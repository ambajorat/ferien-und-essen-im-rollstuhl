//
//  ReiseModell.swift
//  Barrierefrei unterwegs
//
//  Bahnreise mit Aufzugsprüfung: Daten von Transitous (MOTIS-API) und die Regeln,
//  nach denen jeder Ein-, Um- und Ausstieg bewertet wird. Gleiche Logik wie der
//  Prototyp rolli-reise/reise.py.
//

import Foundation

// MARK: - Antworten von Transitous

/// Treffer der Ortssuche (`/api/v1/geocode`).
struct ReiseOrt: Codable, Identifiable, Hashable {
    struct Gebiet: Codable, Hashable {
        let name: String
        let `default`: Bool?
    }
    let type: String        // STOP | PLACE | ADDRESS
    let name: String
    let id: String
    let lat: Double
    let lon: Double
    let areas: [Gebiet]?
    let modes: [String]?

    var gebiet: String? { areas?.first { $0.default == true }?.name }
    var istBahnhof: Bool {
        type == "STOP" && (modes ?? []).contains { FahrplanFahrt.bahn.contains($0) }
    }
}

/// Womit gesucht wurde. Damit lässt sich eine gemerkte Verbindung neu abfragen.
struct ReiseSuche: Codable, Hashable {
    let von: ReiseOrt
    let nach: ReiseOrt
    let umstieg: Int

    var titel: String { "\(von.name) – \(nach.name)" }
}

struct FahrplanHalt: Codable, Hashable {
    let name: String
    let lat: Double
    let lon: Double
    let track: String?
    let scheduledTrack: String?

    var gleis: String? { track ?? scheduledTrack }
    var gleisNummer: Int? {
        guard let gleis else { return nil }
        return Int(gleis.drop { !$0.isNumber }.prefix { $0.isNumber })
    }
}

struct FahrplanFahrt: Codable, Hashable {
    static let bahn: Set<String> = ["RAIL", "HIGHSPEED_RAIL", "LONG_DISTANCE", "NIGHT_RAIL",
                                    "REGIONAL_FAST_RAIL", "REGIONAL_RAIL", "SUBURBAN",
                                    "SUBWAY", "METRO"]
    let mode: String
    let from: FahrplanHalt
    let to: FahrplanHalt
    let startTime: Date
    let endTime: Date
    let scheduledStartTime: Date
    let displayName: String?
    let routeShortName: String?
    let cancelled: Bool?
    let wheelchairAccessible: String?

    var istBahn: Bool { Self.bahn.contains(mode) }
    var linie: String {
        // „RB61 (75509)" → „RB61"
        let name = displayName ?? routeShortName ?? mode
        return name.replacingOccurrences(of: #"\s*\(\d+\)$"#, with: "", options: .regularExpression)
    }
    /// Nur ACCESSIBLE ist belastbar: Der Dienst meldet NOT_ACCESSIBLE auch dann,
    /// wenn die Angabe im Fahrplan bloß fehlt.
    var mitnahmeBestaetigt: Bool { wheelchairAccessible == "ACCESSIBLE" }
}

struct FahrplanVerbindung: Codable {
    let startTime: Date
    let endTime: Date
    let transfers: Int
    let legs: [FahrplanFahrt]
}

// MARK: - Ergebnis der Prüfung

enum WegStand: Int, Comparable {
    case frei, gleisOffen, unklar, blockiert
    static func < (a: WegStand, b: WegStand) -> Bool { a.rawValue < b.rawValue }

    var titel: String {
        switch self {
        case .frei: "Wege frei"
        case .gleisOffen: "Gleise offen"
        case .unklar: "Zugang unklar"
        case .blockiert: "Blockiert"
        }
    }
    var symbol: String {
        switch self {
        case .frei: "checkmark.circle"
        case .gleisOffen: "clock"
        case .unklar: "questionmark.circle"
        case .blockiert: "exclamationmark.triangle.fill"
        }
    }
}

struct WegPruefung: Hashable {
    let stand: WegStand
    let titel: String
    let text: String
    /// Es gibt ein Gleis ohne sicher laufenden Aufzug.
    var kritisch = false
}

struct ReiseHalt: Identifiable {
    let id: Int
    let zeit: Date
    let rolle: String
    let ort: String
    let gleis: String?
    let pruefung: WegPruefung
    /// Zeile vor dem Halt: Zug oder Umsteigezeit.
    let davor: String?
    let bahnhof: BahnhofTreffer?

    var ortText: String { gleis.map { "\(ort), Gleis \($0)" } ?? ort }
}

struct Reise: Identifiable {
    let id = UUID()
    let suche: ReiseSuche
    /// Abfahrt des ersten Zuges laut Fahrplan, bleibt bei Verspätung gleich.
    let geplanteAbfahrt: Date
    let abfahrt: Date
    let ankunft: Date
    let umstiege: Int
    let linien: [String]
    let halte: [ReiseHalt]
    /// Züge, bei denen die Rollstuhl-Mitnahme nicht bestätigt ist.
    let unbestaetigt: [String]

    var stand: WegStand { halte.map(\.pruefung.stand).max() ?? .unklar }

    /// Der wichtigste Grund für die Einstufung.
    var hinweis: String? {
        guard stand != .frei else { return nil }
        let betroffen = halte.filter { $0.pruefung.stand == stand }
        guard let h = betroffen.first(where: \.pruefung.kritisch) ?? betroffen.first else { return nil }
        return "\(h.ortText): \(h.pruefung.text)"
    }

    var dauerText: String {
        let minuten = Int(ankunft.timeIntervalSince(abfahrt) / 60)
        return "\(minuten / 60):" + String(format: "%02d", minuten % 60) + " Std."
    }
    var umstiegsText: String {
        switch umstiege {
        case 0: "ohne Umstieg"
        case 1: "1 Umstieg"
        default: "\(umstiege) Umstiege"
        }
    }

    /// Alle Bahnhöfe der Reise, für die es Aufzugsmeldungen gibt.
    var bahnhoefe: [BahnhofTreffer] {
        var gesehen = Set<String>()
        return halte.compactMap(\.bahnhof).filter { gesehen.insert($0.name).inserted }
    }
}

// MARK: - Aufzüge eines Bahnhofs

enum Aufzugslage {
    case gefunden(BahnhofTreffer, [Aufzug])
    case keineDaten
    case nichtErreichbar

    var bahnhof: BahnhofTreffer? {
        if case .gefunden(let b, _) = self { return b }
        return nil
    }
    var aufzuege: [Aufzug] {
        if case .gefunden(_, let a) = self { return a }
        return []
    }
}

extension Aufzug {
    var lage: String {
        let text = (description ?? "").trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? "Aufzug ohne Bezeichnung" : text
    }
    /// Lastenaufzüge, Lounges und Ähnliches helfen auf dem Weg zum Zug nicht.
    var nuetztReisenden: Bool {
        type.uppercased() != "ESCALATOR" && lage.range(
            of: "lastenaufzug|mieter|lounge|nicht reisendenrelevant|gepäck|personal",
            options: [.regularExpression, .caseInsensitive]) == nil
    }
    var laeuftSicher: Bool { state == "ACTIVE" && !datenAlt }
    var sicherDefekt: Bool { istDefekt && !datenAlt }
    var gleise: Set<Int> { ReiseRegeln.gleise(in: lage) }
}

// MARK: - Regeln

enum ReiseRegeln {
    /// Gleise, die ohne Aufzug erreichbar sind. Von Hand gepflegt, nur Geprüftes eintragen.
    static let ebenerdig: [String: Set<Int>] = ["frankfurt main hbf": Set(1...24)]

    /// „Frankfurt am Main Hauptbahnhof" und „Frankfurt(Main)Hbf" → „frankfurt main hbf"
    static func normal(_ name: String) -> String {
        name.lowercased()
            .replacingOccurrences(of: "hauptbahnhof", with: "hbf")
            .replacingOccurrences(of: #"\bam\b|\ba\."#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"(?<=[a-zäöüß)])hbf\b"#, with: " hbf", options: .regularExpression)
            .split { !$0.isLetter && !$0.isNumber }
            .joined(separator: " ")
    }

    /// „zu Gleis 13/14 Abschnitt E" → [13, 14]
    static func gleise(in text: String) -> Set<Int> {
        let muster = #"\b(?:gleise?n?|gl\.?)\s*(\d+(?:\s*(?:/|,|\+|&|und|u\.|-|–)\s*\d+)*)"#
        guard let regex = try? NSRegularExpression(pattern: muster, options: .caseInsensitive) else { return [] }
        var ergebnis = Set<Int>()
        for treffer in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let bereich = Range(treffer.range(at: 1), in: text) else { continue }
            ergebnis.formUnion(text[bereich].split { !$0.isNumber }.compactMap { Int($0) })
        }
        return ergebnis
    }

    static func pruefe(_ halt: FahrplanHalt, lage: Aufzugslage) -> WegPruefung {
        let gleis = halt.gleisNummer
        if let gleis, ebenerdig[normal(halt.name)]?.contains(gleis) == true {
            return WegPruefung(stand: .frei, titel: "Ebenerdig", text: "Kein Aufzug nötig.")
        }
        switch lage {
        case .nichtErreichbar:
            return WegPruefung(stand: .unklar, titel: "Zugang unklar",
                               text: "Aufzugsdaten gerade nicht erreichbar.")
        case .keineDaten:
            return WegPruefung(stand: .unklar, titel: "Zugang unklar",
                               text: "Keine Aufzugsdaten für diesen Bahnhof.")
        case .gefunden(_, let aufzuege):
            return pruefe(gleis: gleis, aufzuege: aufzuege)
        }
    }

    private static func pruefe(gleis: Int?, aufzuege: [Aufzug]) -> WegPruefung {
        // Ein gestörter Aufzug ohne Gleisangabe kann trotzdem auf dem Weg liegen.
        let zugangDefekt = aufzuege.filter { $0.gleise.isEmpty && $0.sicherDefekt }.map(\.lage)

        guard let gleis else {
            if !zugangDefekt.isEmpty {
                return WegPruefung(stand: .unklar, titel: "Zugang unklar",
                                   text: "Gestört: \(liste(zugangDefekt)). Gleis noch offen.", kritisch: true)
            }
            let gruppen = Set(aufzuege.map(\.gleise)).filter { !$0.isEmpty }
            let kritisch = gruppen
                .filter { g in !aufzuege.contains { $0.laeuftSicher && g.isSubset(of: $0.gleise) } }
                .map { $0.sorted() }
                .sorted { $0[0] < $1[0] }
                .map { $0.map(String.init).joined(separator: "/") }
            guard !kritisch.isEmpty else {
                return WegPruefung(stand: .gleisOffen, titel: "Gleis noch offen",
                                   text: "Das Gleis steht noch nicht fest.")
            }
            return WegPruefung(stand: .gleisOffen, titel: "Gleis noch offen",
                               text: "Kritisch wäre Gleis \(kritisch.joined(separator: " oder ")).",
                               kritisch: true)
        }

        let passend = aufzuege.filter { $0.gleise.contains(gleis) }
        guard !passend.isEmpty else {
            return WegPruefung(stand: .unklar, titel: "Zugang unklar",
                               text: "Für dieses Gleis ist kein Aufzug gemeldet.")
        }
        let laufend = passend.filter(\.laeuftSicher).map(\.lage)
        let defekt = passend.filter(\.sicherDefekt).map(\.lage)
        if defekt.count == passend.count {
            return WegPruefung(stand: .blockiert, titel: "Aufzug gestört",
                               text: "Außer Betrieb: \(liste(defekt)).", kritisch: true)
        }
        if laufend.isEmpty {
            return WegPruefung(stand: .unklar, titel: "Zugang unklar",
                               text: "Kein Aufzug zu diesem Gleis ist sicher in Betrieb.", kritisch: true)
        }
        if !zugangDefekt.isEmpty {
            return WegPruefung(stand: .unklar, titel: "Zugang unklar",
                               text: "Aufzug zum Gleis läuft, aber gestört: \(liste(zugangDefekt)).",
                               kritisch: true)
        }
        let zusatz = defekt.isEmpty ? "" : " Gestört: \(liste(defekt))."
        return WegPruefung(stand: .frei, titel: "Aufzug in Betrieb", text: "\(liste(laufend)).\(zusatz)")
    }

    static func gleicherBahnsteig(_ an: FahrplanHalt, _ ab: FahrplanHalt, aufzuege: [Aufzug]) -> Bool {
        guard normal(an.name) == normal(ab.name),
              let g1 = an.gleisNummer, let g2 = ab.gleisNummer else { return false }
        return g1 == g2 || aufzuege.contains { $0.gleise.isSuperset(of: [g1, g2]) }
    }

    private static func liste(_ texte: [String]) -> String { texte.joined(separator: "; ") }
}
