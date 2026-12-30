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
    let stopId: String?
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

    /// U-Bahn, Stadtbahn und Straßenbahn: eigene Bahnsteige mit eigenen Gleisnummern.
    var istStadtbahn: Bool { ["SUBWAY", "METRO", "TRAM"].contains(mode) }
    /// Alles, was an einem Bahnsteig hält, zu dem ein Aufzug führen kann.
    var hatBahnsteig: Bool { Self.bahn.contains(mode) || istStadtbahn }
    var linie: String {
        // „RB61 (75509)" → „RB61"
        let name = displayName ?? routeShortName ?? mode
        let kurz = name.replacingOccurrences(of: #"\s*\(\d+\)$"#, with: "", options: .regularExpression)
        return kurz.allSatisfy(\.isNumber) ? "Linie \(kurz)" : kurz
    }
    /// Nur ACCESSIBLE ist belastbar: Der Dienst meldet NOT_ACCESSIBLE auch dann,
    /// wenn die Angabe im Fahrplan bloß fehlt.
    var mitnahmeBestaetigt: Bool { wheelchairAccessible == "ACCESSIBLE" }
}

struct FahrplanVerbindung: Codable {
    /// Undurchsichtige Kennung, mit der sich genau diese Verbindung auffrischen lässt.
    let id: String?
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
    /// Höhe und Hublift am Bahnsteig, falls bekannt.
    var bahnsteig: String?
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
    let verbindungsId: String?
    /// Abfahrt des ersten Zuges laut Fahrplan, bleibt bei Verspätung gleich.
    let geplanteAbfahrt: Date
    let abfahrt: Date
    let ankunft: Date
    let umstiege: Int
    let linien: [String]
    let halte: [ReiseHalt]
    /// Züge der Eisenbahn, bei denen die Rollstuhl-Mitnahme nicht bestätigt ist.
    let unbestaetigt: [String]
    /// Dasselbe für U-Bahn, Stadtbahn und Straßenbahn.
    let unbestaetigtStadtbahn: [String]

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
    /// Das Netz meldet alle seine Aufzüge, und hier ist keiner dabei.
    case keinAufzug(netz: String)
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
    /// Datenquelle, z. B. „fasta" oder „kvb".
    var netz: String { String(id.prefix { $0 != ":" }).lowercased() }
    /// Anlagennummer der Bahn aus „fasta:10594142".
    var nummer: Int? { netz == "fasta" ? Int(id.dropFirst("fasta:".count)) : nil }
    var laeuftSicher: Bool { state == "ACTIVE" && !datenAlt }
    var sicherDefekt: Bool { istDefekt && !datenAlt }
    var gleise: Set<Int> { ReiseRegeln.gleise(in: lage) }
}

// MARK: - Regeln

enum ReiseRegeln {
    /// Gleise, die ohne Aufzug erreichbar sind. Von Hand gepflegt, nur Geprüftes eintragen.
    static let ebenerdig: [String: Set<Int>] = ["frankfurt main hbf": Set(1...24)]

    /// Quellen, die jeden Aufzug melden. Andere melden nur Störungen: Dort heißt
    /// „alles Gemeldete läuft" noch nicht, dass wirklich alles läuft.
    static let vollstaendigeNetze: Set<String> = ["fasta", "kvb", "hvv", "mvg"]

    /// Mittelpunkte der Netze ohne Koordinaten je Haltestelle (Breite, Länge).
    static let netzMitte: [String: (Double, Double)] = [
        "hvv": (53.55, 10.00), "mvg": (48.14, 11.58), "kvb": (50.94, 6.96),
    ]

    /// „Köln Dom/Hbf" passt zu „Dom/HBf." der KVB, die den Ort weglässt.
    static func passt(_ gesucht: String, zu name: String) -> Bool {
        gesucht == name || name.hasPrefix(gesucht + " ")
            || gesucht.hasPrefix(name + " ") || gesucht.hasSuffix(" " + name)
    }

    /// Wörter, die an vielen Haltestellen vorkommen und deshalb nichts beweisen.
    private static let allgemein: Set<String> = [
        "bf", "hbf", "bahnhof", "platz", "straße", "gürtel", "köln", "arena", "u", "s",
    ]

    /// Zahl der gemeinsamen, aussagekräftigen Wörter: „Köln Bf Deutz/Messe LANXESS arena"
    /// und „Bf. Deutz/Messe" → 2. Nur zusammen mit einer kurzen Entfernung verwenden.
    static func gemeinsameWoerter(_ a: String, _ b: String) -> Int {
        let links = Set(a.split(separator: " ").map(String.init)).subtracting(allgemein)
        let rechts = Set(b.split(separator: " ").map(String.init)).subtracting(allgemein)
        return links.intersection(rechts).count
    }

    /// „str" → „straße", „ebertpl" → „ebertplatz": Die KVB kürzt ab, der Fahrplan nicht.
    private static func ausgeschrieben(_ wort: String) -> String {
        if wort.hasSuffix("strasse") { return String(wort.dropLast(7)) + "straße" }
        if wort.hasSuffix("str") { return String(wort.dropLast(3)) + "straße" }
        if wort.hasSuffix("pl") { return String(wort.dropLast(2)) + "platz" }
        return wort
    }

    /// „Frankfurt am Main Hauptbahnhof" und „Frankfurt(Main)Hbf" → „frankfurt main hbf"
    static func normal(_ name: String) -> String {
        name.lowercased()
            .replacingOccurrences(of: "hauptbahnhof", with: "hbf")
            .replacingOccurrences(of: #"\bam\b|\ba\."#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"(?<=[a-zäöüß)])hbf\b"#, with: " hbf", options: .regularExpression)
            .split { !$0.isLetter && !$0.isNumber }
            .map { ausgeschrieben(String($0)) }
            .joined(separator: " ")
    }

    /// „zu Gleis 13/14 Abschnitt E" → [13, 14], „zu Gleis 5-12" → [5, 6, … 12]
    static func gleise(in text: String) -> Set<Int> {
        let muster = #"\b(?:gleise?n?|gl\.?)\s*(\d+(?:\s*(?:/|,|\+|&|und|u\.|-|–)\s*\d+)*)"#
        guard let regex = try? NSRegularExpression(pattern: muster, options: .caseInsensitive) else { return [] }
        var ergebnis = Set<Int>()
        for treffer in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let bereich = Range(treffer.range(at: 1), in: text) else { continue }
            let zahlen = text[bereich].split { !$0.isNumber }.compactMap { Int($0) }
            ergebnis.formUnion(zahlen)
            let trenner = text[bereich].filter { !$0.isNumber && !$0.isWhitespace }
            if zahlen.count == 2, trenner == "-" || trenner == "–",
               zahlen[0] < zahlen[1], zahlen[1] - zahlen[0] <= 30 {
                ergebnis.formUnion(zahlen[0]...zahlen[1])
            }
        }
        return ergebnis
    }

    static func pruefe(_ halt: FahrplanHalt, _ fahrt: FahrplanFahrt, lage: Aufzugslage) -> WegPruefung {
        let gleis = halt.gleisNummer
        // Gilt nur für die Eisenbahn: Die U-Bahn im selben Bahnhof hat eigene Gleise.
        let steige = BahnsteigDaten.steige(halt, fahrt)
        if let gleis, !fahrt.istStadtbahn, ebenerdig[normal(halt.name)]?.contains(gleis) == true {
            return WegPruefung(stand: .frei, titel: "Ebenerdig", text: "Kein Aufzug nötig.",
                               bahnsteig: steige.first { $0.g.contains(gleis) }?.info)
        }
        if let ergebnis = pruefe(gleis: gleis, steige: steige, lage: lage), !steige.isEmpty {
            return ergebnis
        }
        switch lage {
        case .nichtErreichbar:
            return WegPruefung(stand: .unklar, titel: "Zugang unklar",
                               text: "Aufzugsdaten gerade nicht erreichbar.")
        case .keineDaten:
            return WegPruefung(stand: .unklar, titel: "Zugang unklar",
                               text: "Keine Aufzugsdaten für diesen Bahnhof.")
        case .keinAufzug(let netz):
            return WegPruefung(stand: .unklar, titel: "Kein Aufzug gemeldet",
                               text: "\(netz) meldet hier keinen Aufzug. "
                                   + "Ob der Bahnsteig ohne Stufen erreichbar ist, ist nicht bestätigt.")
        case .gefunden(_, let aufzuege):
            return pruefe(gleis: gleis, aufzuege: aufzuege)
        }
    }

    private static func pruefe(gleis: Int?, aufzuege: [Aufzug]) -> WegPruefung {
        // Manche Netze (z. B. KVB) nennen kein Gleis. Dann zählt der ganze Bahnhof.
        if !aufzuege.isEmpty && aufzuege.allSatisfy({ $0.gleise.isEmpty }) {
            return pruefeOhneZuordnung(aufzuege)
        }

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

    private static func pruefeOhneZuordnung(_ aufzuege: [Aufzug]) -> WegPruefung {
        let anzahl = aufzuege.count
        let defekt = aufzuege.filter(\.sicherDefekt).map(\.lage)
        if defekt.count == anzahl {
            return WegPruefung(stand: .blockiert, titel: anzahl == 1 ? "Aufzug gestört" : "Alle Aufzüge gestört",
                               text: "Außer Betrieb: \(liste(defekt)).", kritisch: true)
        }
        if !defekt.isEmpty {
            return WegPruefung(stand: .unklar, titel: "Zugang unklar",
                               text: "\(defekt.count) von \(anzahl) Aufzügen gestört: \(liste(defekt)). "
                                   + "Welcher zu deinem Bahnsteig führt, ist nicht gemeldet.", kritisch: true)
        }
        guard aufzuege.allSatisfy({ $0.laeuftSicher && vollstaendigeNetze.contains($0.netz) }) else {
            return WegPruefung(stand: .unklar, titel: "Zugang unklar",
                               text: "Der Status der Aufzüge ist nicht vollständig gemeldet.")
        }
        return WegPruefung(stand: .frei, titel: "Aufzüge in Betrieb",
                           text: anzahl == 1 ? "Der Aufzug hier läuft." : "Alle \(anzahl) Aufzüge hier laufen.")
    }

    static func gleicherBahnsteig(_ an: FahrplanHalt, _ ab: FahrplanHalt,
                                  steige: [Bahnsteig], aufzuege: [Aufzug]) -> Bool {
        guard normal(an.name) == normal(ab.name),
              let g1 = an.gleisNummer, let g2 = ab.gleisNummer else { return false }
        if !steige.isEmpty { return g1 == g2 || steige.contains { $0.g.contains(g1) && $0.g.contains(g2) } }
        // Nur Paare wie „Gleis 13/14" sind sicher ein Bahnsteig. „Gleis 5-12" ist ein
        // Aufzug für mehrere Bahnsteige.
        return g1 == g2 || (abs(g1 - g2) == 1 && aufzuege.contains { $0.gleise == [g1, g2] })
    }

    private static func liste(_ texte: [String]) -> String { texte.joined(separator: "; ") }
}
