import Foundation
import CoreLocation

enum Quelle: String, Codable, CaseIterable, Identifiable {
    case selbstGetestet = "selbst_getestet"
    case recherchiert
    case osm
    case vorschlag
    var id: String { rawValue }

    /// Unbekannte Werte aus künftigen Feeds (z. B. neue Zusatzquellen) nicht den
    /// ganzen Feed kosten – als „recherchiert" behandeln.
    init(from decoder: Decoder) throws {
        let roh = try decoder.singleValueContainer().decode(String.self)
        self = Quelle(rawValue: roh) ?? .recherchiert
    }
    var label: String {
        switch self {
        case .selbstGetestet: "selbst getestet"
        case .recherchiert: "recherchiert"
        case .osm: "OpenStreetMap"
        case .vorschlag: "Nutzervorschlag"
        }
    }
}

enum WCStatus: String, Codable {
    case barrierefrei, eingeschraenkt, nein, unbekannt
    var punkte: Int {
        switch self {
        case .barrierefrei: 4
        case .eingeschraenkt: 2
        case .nein, .unbekannt: 0
        }
    }
}

enum ZugangStatus: String, Codable {
    case stufenlos, eingeschraenkt, nein, unbekannt
    var punkte: Int {
        switch self {
        case .stufenlos: 3
        case .eingeschraenkt: 1
        case .nein, .unbekannt: 0
        }
    }
}

struct Restaurant: Identifiable, Codable, Hashable {
    var id: String            // stabiler Key, z.B. "hh-bullerei" oder "osm-node-123"
    var name: String
    var stadt: String
    var district: String?     // Stadtteil (nur kuratierte Einträge)
    var lat: Double
    var lon: Double
    var quelle: Quelle
    var wc: WCStatus
    var zugang: ZugangStatus
    var platz: Bool?          // Platz zum Sitzen/Rangieren; nil = unbekannt
    /// Kommt bei kuratierten Einträgen fertig aus hamburg.json (Website-Heuristik,
    /// kann halbe Punkte haben). Bei OSM-Einträgen beim Mapping berechnet.
    var score: Double?
    var notiz: String?
    var adresse: String?
    /// Rohe OSM-`opening_hours` (nur Feed-Einträge); lesbar via `Oeffnungszeiten`.
    var oeffnungszeiten: String?

    var koordinate: CLLocationCoordinate2D { .init(latitude: lat, longitude: lon) }

    /// Gerade geöffnet? nil ohne (auswertbare) Öffnungszeit.
    var offenJetzt: Bool? { oeffnungszeiten.flatMap { Oeffnungszeiten.offen($0) } }

    /// Luftlinie zum aktuellen Standort in Metern (nil ohne Standort).
    func entfernungMeter(von standort: CLLocation?) -> CLLocationDistance? {
        guard let standort else { return nil }
        return standort.distance(from: CLLocation(latitude: lat, longitude: lon))
    }

    /// Kompakte Anzeige: "350 m" bzw. "2,4 km" (deutsche Schreibweise).
    func entfernungText(von standort: CLLocation?) -> String? {
        guard let m = entfernungMeter(von: standort) else { return nil }
        if m < 1000 {
            return "\(Int((m / 10).rounded()) * 10) m"
        }
        return String(format: "%.1f km", locale: Locale(identifier: "de_DE"), m / 1000)
    }

    var geeignet: Bool { (score ?? 0) >= 6 }

    /// Marker-Farbe: Toilette entscheidet (wie auf der Website).
    var istGruen: Bool { wc == .barrierefrei || wc == .eingeschraenkt }
}

// MARK: - Overpass → Restaurant

extension Restaurant {
    /// Mapped ein Overpass-Element (wheelchair-Tags) auf das App-Modell.
    static func aus(osmElement e: OverpassElement, stadt: String) -> Restaurant? {
        guard let name = e.tags?["name"] else { return nil }
        let wcTag = e.tags?["wheelchair:toilets"] ?? e.tags?["toilets:wheelchair"] ?? ""
        let wc: WCStatus = switch wcTag {
        case "yes": .barrierefrei
        case "limited": .eingeschraenkt
        case "no": .nein
        default: .unbekannt
        }
        let zugang: ZugangStatus = switch e.tags?["wheelchair"] ?? "" {
        case "yes": .stufenlos
        case "limited": .eingeschraenkt
        case "no": .nein
        default: .unbekannt
        }
        guard let lat = e.lat ?? e.center?.lat, let lon = e.lon ?? e.center?.lon else { return nil }
        // Score wie die Website für OSM-Einträge: WC-Punkte + Zugangs-Punkte,
        // kein Platz-/Getestet-Bonus (unbekannt bzw. Quelle OSM).
        let zgPts: Double = zugang == .stufenlos ? 3 : zugang == .eingeschraenkt ? 1.5 : 0
        let score: Double? = (wc == .unbekannt && zugang == .unbekannt)
            ? nil : Double(wc.punkte) + zgPts
        return Restaurant(
            id: "osm-\(e.type)-\(e.id)", name: name, stadt: stadt, district: nil,
            lat: lat, lon: lon, quelle: .osm, wc: wc, zugang: zugang,
            platz: nil, score: score, notiz: nil,
            adresse: [e.tags?["addr:street"], e.tags?["addr:housenumber"]]
                .compactMap { $0 }.joined(separator: " ").nilWennLeer
        )
    }
}

extension Restaurant {
    /// Dubletten-Heuristik für den Hamburg-Merge: gleicher Laden, wenn die
    /// Punkte < 150 m auseinanderliegen UND die Namen sich ähneln
    /// ("Bullerei" ↔ "Restaurant Bullerei").
    func istWahrscheinlichDasselbe(wie anderes: Restaurant) -> Bool {
        let dLat = (lat - anderes.lat) * 111_000
        let dLon = (lon - anderes.lon) * 67_000   // ~cos(53.5°) · 111 km
        guard (dLat * dLat + dLon * dLon).squareRoot() < 150 else { return false }
        let a = name.vergleichsName, b = anderes.name.vergleichsName
        return a.contains(b) || b.contains(a)
    }
}

extension String {
    var nilWennLeer: String? { isEmpty ? nil : self }

    /// Für den Namensvergleich: Kleinschreibung, ohne Zusätze wie "restaurant"/"café".
    var vergleichsName: String {
        var s = lowercased()
        for wort in ["restaurant ", "café ", "cafe ", "bistro "] {
            s = s.replacingOccurrences(of: wort, with: "")
        }
        return s.trimmingCharacters(in: .whitespaces)
    }
}
