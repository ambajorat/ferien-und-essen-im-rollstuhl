import Foundation
import CoreLocation

/// Entspricht 1:1 dem Datenformat des Ferienhaus-Agenten (DATEN-Array der Webseite).
/// Der Agent muss die Liste nur zusätzlich als unterkuenfte.json ausliefern.
struct Unterkunft: Identifiable, Codable, Hashable {
    var url: String
    var titel: String
    var quelle: String?
    var score: Int?
    var geeignet: Bool?
    var gesehen_am: String?
    var region: String?
    var fahrzeit: String?        // Text, z.B. "ca. 2,5 h ab Pinneberg"
    var typ: String?             // ferienhaus | ferienwohnung | hotel | sonstiges
    var personen_max: Int?
    var schlafzimmer: Int?
    var haustier: String?        // "ja" | "" | "unklar"
    var bild: String?
    var lat: Double?
    var lon: Double?
    var begruendung: String?
    var highlights: String?

    var id: String { url }

    /// Koordinate nur, wenn sie in Europa liegt. Falsch geocodierte Einträge (z. B. „SPO"
    /// → Tibet) gelten als „ohne Koordinate": keine Karte, keine Route, keine 100-Stunden-Fahrt.
    var koordinate: CLLocationCoordinate2D? {
        guard let lat, let lon, (34...72).contains(lat), (-25...45).contains(lon) else { return nil }
        return .init(latitude: lat, longitude: lon)
    }

    var personen: Int? { (personen_max ?? 0) > 0 ? personen_max : nil }
    var schlafzimmerAnzahl: Int? { (schlafzimmer ?? 0) > 0 ? schlafzimmer : nil }
    var hundErlaubt: Bool? {
        switch haustier?.lowercased() {
        case "ja": true
        case "nein": false
        default: nil            // "" oder "unklar"
        }
    }
    var bildURL: URL? {
        guard let bild, !bild.isEmpty else { return nil }
        return URL(string: bild)
    }

    /// Fahrzeit ab Pinneberg aus dem Text geparst ("ca. 2,5 h", "3,5–4 h") → Minuten.
    var fahrzeitMinutenAbPinneberg: Int? {
        guard let fahrzeit else { return nil }
        let norm = fahrzeit.replacingOccurrences(of: ",", with: ".")
            .replacingOccurrences(of: "–", with: "-")
        let erlaubt: Set<Character> = ["0","1","2","3","4","5","6","7","8","9",".","-"]
        let tokens: [Substring] = norm.split(whereSeparator: { !erlaubt.contains($0) })
        var zahlen: [Double] = []
        for token in tokens {
            for teil in token.split(separator: "-") {
                if let wert = Double(teil), wert > 0, wert < 24 {
                    zahlen.append(wert)
                }
            }
        }
        guard !zahlen.isEmpty else { return nil }
        let summe = zahlen.reduce(0, +)
        return Int(summe / Double(zahlen.count) * 60)
    }

    /// Fahrzeit vom aktuellen Standort: Haversine × 1,3 bei 90 km/h (wie die Website).
    /// Ohne Koordinaten: Fallback auf die Pinneberg-Angabe aus der Pipeline.
    func fahrzeitMinuten(von standort: CLLocation?) -> Int? {
        guard let standort, let koordinate else { return fahrzeitMinutenAbPinneberg }
        let ziel = CLLocation(latitude: koordinate.latitude, longitude: koordinate.longitude)
        let km = standort.distance(from: ziel) / 1000 * AppConfig.umwegfaktor
        return Int((km / AppConfig.durchschnittKmh) * 60)
    }

    /// Lesbare Fahrzeit: „vor Ort" (< 5 Min), „35 Min", „1:20 h", „ca. 4 h" (ab 3 h).
    /// nil, wenn keine Fahrzeit bestimmbar ist – dann zeigt die Zeile nichts an,
    /// statt eines irritierenden „0:00 h".
    func fahrzeitText(von standort: CLLocation?) -> String? {
        guard let min = fahrzeitMinuten(von: standort) else { return nil }
        switch min {
        case ..<5: return "vor Ort"
        case ..<60: return "\(min) Min"
        case ..<180: return "\(min / 60):\(String(format: "%02d", min % 60)) h"
        default: return "ca. \(Int((Double(min) / 60).rounded())) h"
        }
    }
}
