//
//  Bahnsteige.swift
//  Barrierefrei unterwegs
//
//  Stufenfreiheit, Höhe und Aufzüge je Bahnsteig für alle Bahnhöfe der DB InfraGO.
//  Quelle: OpenStation (CC0), aufbereitet mit openstation_export.py nach bahnsteige.json.
//

import Foundation

struct Bahnsteig: Decodable {
    let g: [Int]        // Gleise
    let s: Int?         // stufenfrei: 1 ja, 0 nein, fehlt = unbekannt
    let h: Int?         // Höhe in cm
    let l: [Int]?       // Aufzüge, Nummer wie in „fasta:<nummer>"
    let m: Int?         // mobile Hublifte

    var gleisText: String { g.map(String.init).joined(separator: "/") }

    /// „Bahnsteig 76 cm hoch, mobiler Hublift vorhanden"
    var info: String? {
        var teile: [String] = []
        if let h { teile.append("\(h) cm hoch") }
        if (m ?? 0) > 0 { teile.append("mobiler Hublift vorhanden") }
        return teile.isEmpty ? nil : "Bahnsteig: " + teile.joined(separator: ", ")
    }
}

struct BahnsteigBahnhof: Decodable {
    let n: String       // Name wie im Aufzugsdienst
    let d: String       // bundesweite Haltestellenkennung, z. B. „de:01056:99951"
    let e: [Int]?       // EVA-Nummern der Bahn, z. B. 8002553
    let b: [Bahnsteig]
}

enum BahnsteigDaten {
    private static let alle: [String: BahnsteigBahnhof] = {
        guard let url = Bundle.main.url(forResource: "bahnsteige", withExtension: "json"),
              let daten = try? Data(contentsOf: url) else { return [:] }
        return (try? JSONDecoder().decode([String: BahnsteigBahnhof].self, from: daten)) ?? [:]
    }()
    private static let nummerNachKennung: [String: String] = Dictionary(
        alle.map { ($0.value.d, $0.key) }, uniquingKeysWith: { erste, _ in erste })

    private static let nummerNachEva: [String: String] = Dictionary(
        alle.flatMap { nummer, bahnhof in (bahnhof.e ?? []).map { (String($0), nummer) } },
        uniquingKeysWith: { erste, _ in erste })

    /// Bahnhof zu einem Halt, gefunden über die Kennung in „de-DELFI_de:01056:99951".
    /// Manche Fahrpläne nennen dort die EVA-Nummer: „de:02000:8002553" ist Altona.
    static func bahnhof(_ halt: FahrplanHalt) -> (nummer: Int, daten: BahnsteigBahnhof)? {
        guard let id = halt.stopId,
              let bereich = id.range(of: #"de:\d+:[^:_]+"#, options: .regularExpression),
              let nummer = nummerNachKennung[String(id[bereich])]
                ?? nummerNachEva[String(id[bereich].split(separator: ":").last ?? "")],
              let zahl = Int(nummer), let daten = alle[nummer] else { return nil }
        return (zahl, daten)
    }

    /// Nur für die Eisenbahn: Die U-Bahn im selben Bahnhof hat eigene Bahnsteige.
    static func steige(_ halt: FahrplanHalt, _ fahrt: FahrplanFahrt) -> [Bahnsteig] {
        fahrt.istStadtbahn ? [] : bahnhof(halt)?.daten.b ?? []
    }
}

// MARK: - Regeln mit Bahnsteigdaten

extension ReiseRegeln {
    /// Bewertet einen Halt anhand der Bahnsteigdaten. nil, wenn das Gleis dort fehlt.
    static func pruefe(gleis: Int?, steige: [Bahnsteig], lage: Aufzugslage) -> WegPruefung? {
        // Gestörte Aufzüge, die zu keinem Bahnsteig gehören, liegen vielleicht auf dem Weg.
        let zugeordnet = Set(steige.flatMap { $0.l ?? [] })
        let zugangDefekt = lage.aufzuege.filter {
            $0.sicherDefekt && $0.gleise.isEmpty && !zugeordnet.contains($0.nummer ?? -1)
        }.map(\.lage)
        let zugangText = "gestört: \(zugangDefekt.joined(separator: "; "))."

        if let gleis {
            let passend = steige.filter { $0.g.contains(gleis) }
            // Bei doppelten Gleisnummern zählt der schlechtere Bahnsteig.
            guard var ergebnis = passend.map({ pruefe($0, lage: lage) }).max(by: { $0.stand < $1.stand })
            else { return nil }
            if ergebnis.stand == .frei && !zugangDefekt.isEmpty {
                ergebnis = WegPruefung(stand: .unklar, titel: "Zugang unklar",
                                       text: "Der Bahnsteig ist erreichbar, aber \(zugangText)", kritisch: true)
            }
            if passend.count == 1 { ergebnis.bahnsteig = passend[0].info }
            return ergebnis
        }

        let ergebnisse = steige.map { (steig: $0, pruefung: pruefe($0, lage: lage)) }
        let schlecht = ergebnisse.filter { $0.pruefung.stand != .frei }
        if !zugangDefekt.isEmpty {
            return WegPruefung(stand: .unklar, titel: "Zugang unklar",
                               text: "Gleis noch offen, \(zugangText)", kritisch: true)
        }
        if schlecht.isEmpty {
            return WegPruefung(stand: .frei, titel: "Alle Gleise erreichbar",
                               text: "Das Gleis steht noch nicht fest, aber jeder Bahnsteig ist stufenfrei erreichbar.")
        }
        if schlecht.count == ergebnisse.count, let bester = schlecht.map({ $0.pruefung }).min(by: { $0.stand < $1.stand }) {
            return bester   // egal welches Gleis: besser wird es nicht
        }
        let namen = schlecht.prefix(4).map { $0.steig.gleisText }.joined(separator: ", ")
        return WegPruefung(stand: .gleisOffen, titel: "Gleis noch offen",
                           text: "Kritisch wäre Gleis \(namen)\(schlecht.count > 4 ? " und weitere" : "").",
                           kritisch: true)
    }

    private static func pruefe(_ steig: Bahnsteig, lage: Aufzugslage) -> WegPruefung {
        let nummern = Set(steig.l ?? [])
        let aufzuege = lage.aufzuege.filter {
            nummern.contains($0.nummer ?? -1) || !$0.gleise.isDisjoint(with: steig.g)
        }
        let laufend = aufzuege.filter(\.laeuftSicher).map(\.lage)
        let defekt = aufzuege.filter(\.sicherDefekt).map(\.lage)

        if steig.s == 0 {
            return laufend.isEmpty
                ? WegPruefung(stand: .blockiert, titel: "Nicht stufenfrei",
                              text: "Laut Bahn führt kein stufenfreier Weg zu Gleis \(steig.gleisText).", kritisch: true)
                : WegPruefung(stand: .unklar, titel: "Zugang unklar",
                              text: "Ein Aufzug läuft, laut Bahn ist der Bahnsteig aber nicht stufenfrei.", kritisch: true)
        }
        if aufzuege.isEmpty {
            if steig.s == 1 && nummern.isEmpty {
                return WegPruefung(stand: .frei, titel: "Stufenfrei", text: "Laut Bahn ohne Aufzug erreichbar.")
            }
            if case .nichtErreichbar = lage {
                return WegPruefung(stand: .unklar, titel: "Zugang unklar",
                                   text: "Aufzugsdaten gerade nicht erreichbar.")
            }
            return WegPruefung(stand: .unklar, titel: "Zugang unklar",
                               text: nummern.isEmpty ? "Keine Angabe zur Stufenfreiheit."
                                                     : "Der Aufzug zum Bahnsteig meldet keinen Status.")
        }
        if defekt.count == aufzuege.count {
            return WegPruefung(stand: .blockiert, titel: "Aufzug gestört",
                               text: "Außer Betrieb: \(defekt.joined(separator: "; ")).", kritisch: true)
        }
        if laufend.isEmpty {
            return WegPruefung(stand: .unklar, titel: "Zugang unklar",
                               text: "Kein Aufzug zu diesem Bahnsteig ist sicher in Betrieb.", kritisch: true)
        }
        let zusatz = defekt.isEmpty ? "" : " Gestört: \(defekt.joined(separator: "; "))."
        return WegPruefung(stand: .frei, titel: "Aufzug in Betrieb",
                           text: "\(laufend.joined(separator: "; ")).\(zusatz)")
    }
}
