import Foundation
import CoreLocation

/// Art eines barrierefreien Ortes in der Nähe.
enum BarriereArt: String, Codable, CaseIterable, Identifiable {
    case toilette, parkplatz
    var id: String { rawValue }
    var label: String { self == .toilette ? "Toilette" : "Parkplatz" }
    var mehrzahl: String { self == .toilette ? "Toiletten" : "Parkplätze" }
    /// SF Symbol für Marker & Liste.
    var symbol: String { self == .toilette ? "toilet.fill" : "parkingsign" }
}

/// Rollstuhl-Eignung eines Ortes (aus dem OSM-`wheelchair`-Tag).
enum RollstuhlEignung: String, Codable {
    case barrierefrei, eingeschraenkt, unbekannt
    var label: String {
        switch self {
        case .barrierefrei: "barrierefrei"
        case .eingeschraenkt: "eingeschränkt"
        case .unbekannt: "Eignung unbekannt"
        }
    }
}

/// Ein barrierefreier Ort (Toilette oder Behindertenparkplatz), live aus OpenStreetMap/Wheelmap.
struct BarriereOrt: Identifiable, Codable, Hashable {
    let id: String
    let art: BarriereArt
    let name: String
    let lat: Double
    let lon: Double
    let eignung: RollstuhlEignung
    /// Kurze Zusatzinfos, z.B. "kostenlos", "3 Plätze", "6–22 Uhr".
    let details: [String]

    var koordinate: CLLocationCoordinate2D { .init(latitude: lat, longitude: lon) }

    /// Luftlinie zu einem Bezugspunkt in Metern (nil ohne Bezug).
    func entfernungMeter(von bezug: CLLocation?) -> CLLocationDistance? {
        guard let bezug else { return nil }
        return bezug.distance(from: CLLocation(latitude: lat, longitude: lon))
    }

    /// Kompakte Anzeige: "350 m" bzw. "2,4 km" (deutsche Schreibweise).
    func entfernungText(von bezug: CLLocation?) -> String? {
        guard let m = entfernungMeter(von: bezug) else { return nil }
        if m < 1000 { return "\(Int((m / 10).rounded()) * 10) m" }
        return String(format: "%.1f km", locale: Locale(identifier: "de_DE"), m / 1000)
    }
}

// MARK: - Overpass → BarriereOrt

extension BarriereOrt {
    /// Mapped ein Overpass-Element auf einen barrierefreien Ort.
    /// Liefert nil, wenn das Element weder eine erreichbare Toilette
    /// noch ein Behindertenparkplatz ist.
    static func aus(osmElement e: OverpassElement) -> BarriereOrt? {
        guard let lat = e.lat ?? e.center?.lat,
              let lon = e.lon ?? e.center?.lon,
              let tags = e.tags else { return nil }
        let id = "osm-\(e.type)-\(e.id)"

        switch tags["amenity"] {
        case "toilets":
            return toilette(id: id, lat: lat, lon: lon, tags: tags)
        case "parking", "parking_space":
            return parkplatz(id: id, lat: lat, lon: lon, tags: tags)
        default:
            return nil
        }
    }

    private static func eignung(aus tag: String?) -> RollstuhlEignung {
        switch tag {
        case "yes", "designated": .barrierefrei
        case "limited": .eingeschraenkt
        default: .unbekannt
        }
    }

    private static func toilette(id: String, lat: Double, lon: Double, tags: [String: String]) -> BarriereOrt? {
        // Nur Toiletten mit Rollstuhl-Hinweis zeigen (yes/limited).
        let roll = tags["wheelchair"]
        guard roll == "yes" || roll == "limited" else { return nil }

        var details: [String] = []
        switch tags["fee"] {
        case "yes": details.append("gebührenpflichtig")
        case "no": details.append("kostenlos")
        default: break
        }
        if tags["changing_table"] == "yes" { details.append("Wickeltisch") }
        if let zeit = tags["opening_hours"]?.nilWennLeer { details.append(zeit) }

        return BarriereOrt(
            id: id, art: .toilette,
            name: tags["name"]?.nilWennLeer ?? "Öffentliche Toilette",
            lat: lat, lon: lon, eignung: eignung(aus: roll), details: details)
    }

    private static func parkplatz(id: String, lat: Double, lon: Double, tags: [String: String]) -> BarriereOrt? {
        let anzahl = tags["capacity:disabled"]
        let istBehinderten = tags["parking_space"] == "disabled"
            || tags["wheelchair"] == "designated"
            || tags["wheelchair"] == "yes"
            || (anzahl != nil && anzahl != "0" && anzahl != "no")
        // Nur ausgewiesene Behindertenparkplätze zeigen.
        guard istBehinderten else { return nil }

        var details: [String] = []
        if let n = anzahl, n != "yes" {
            details.append(n == "1" ? "1 Behindertenplatz" : "\(n) Behindertenplätze")
        }
        switch tags["fee"] {
        case "yes": details.append("gebührenpflichtig")
        case "no": details.append("kostenlos")
        default: break
        }
        if let zeit = tags["opening_hours"]?.nilWennLeer { details.append(zeit) }

        return BarriereOrt(
            id: id, art: .parkplatz,
            name: tags["name"]?.nilWennLeer ?? "Behindertenparkplatz",
            lat: lat, lon: lon,
            eignung: .barrierefrei, details: details)
    }
}
