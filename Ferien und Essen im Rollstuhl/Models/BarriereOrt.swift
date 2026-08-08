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

/// Farbige Kennzeichnung („markieren") eines Ortes, z.B. „Euro-Schlüssel", „kostenlos", „Parkhaus".
struct Kennzeichnung: Codable, Hashable, Identifiable {
    enum Stil: String, Codable { case gut, neutral, warnung }
    let text: String
    let stil: Stil
    var id: String { text }
}

/// Ein barrierefreier Ort (Toilette oder Behindertenparkplatz), live aus OpenStreetMap/Wheelmap.
struct BarriereOrt: Identifiable, Codable, Hashable {
    let id: String
    let art: BarriereArt
    let name: String
    let lat: Double
    let lon: Double
    let eignung: RollstuhlEignung
    /// Sichtbare Markierungen (Zugangsart bei Toiletten, Kosten/Parkhaus bei Parkplätzen).
    let kennzeichnungen: [Kennzeichnung]
    /// Kurze Zusatzinfos, z.B. "3 Plätze", "6–22 Uhr", "Wickeltisch".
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
    /// Gastronomie, deren (rollstuhlgerechte) Toilette wir mitzeigen.
    static let gastroAmenities: Set<String> =
        ["restaurant", "cafe", "fast_food", "bar", "biergarten", "pub", "ice_cream"]

    /// Mapped ein Overpass-Element auf einen barrierefreien Ort.
    /// Liefert nil, wenn das Element weder eine erreichbare Toilette
    /// noch ein Behindertenparkplatz ist.
    static func aus(osmElement e: OverpassElement) -> BarriereOrt? {
        guard let lat = e.lat ?? e.center?.lat,
              let lon = e.lon ?? e.center?.lon,
              let tags = e.tags else { return nil }
        let id = "osm-\(e.type)-\(e.id)"
        let amenity = tags["amenity"] ?? ""

        if amenity == "toilets" {
            return toilette(id: id, lat: lat, lon: lon, tags: tags)
        }
        if gastroAmenities.contains(amenity) {
            return restaurantToilette(id: id, lat: lat, lon: lon, tags: tags)
        }
        if amenity == "parking" || amenity == "parking_space" {
            return parkplatz(id: id, lat: lat, lon: lon, tags: tags)
        }
        return nil
    }

    private static func eignung(aus tag: String?) -> RollstuhlEignung {
        switch tag {
        case "yes", "designated": .barrierefrei
        case "limited": .eingeschraenkt
        default: .unbekannt
        }
    }

    /// Gebühren-Kennzeichnung aus dem `fee`-Tag (nil, wenn unbekannt).
    private static func gebuehr(aus tags: [String: String]) -> Kennzeichnung? {
        switch tags["fee"] {
        case "yes", "some": Kennzeichnung(text: "kostenpflichtig", stil: .warnung)
        case "no": Kennzeichnung(text: "kostenlos", stil: .gut)
        default: nil
        }
    }

    // MARK: Toiletten

    private static func toilette(id: String, lat: Double, lon: Double, tags: [String: String]) -> BarriereOrt? {
        // Nur Toiletten mit Rollstuhl-Hinweis zeigen (yes/limited).
        let roll = tags["wheelchair"]
        guard roll == "yes" || roll == "limited" else { return nil }

        // Euro-Schlüssel: bundesweites Schließsystem für abgeschlossene Behinderten-WCs.
        let euroSchluessel = tags["centralkey"] == "eurokey"
            || tags["access"] == "key"
            || tags["toilets:access"] == "key"
        var marken = [euroSchluessel
            ? Kennzeichnung(text: "Euro-Schlüssel", stil: .warnung)
            : Kennzeichnung(text: "öffentlich", stil: .gut)]
        if let g = gebuehr(aus: tags), !euroSchluessel { marken.append(g) }

        return BarriereOrt(
            id: id, art: .toilette,
            name: tags["name"]?.nilWennLeer ?? "Öffentliche Toilette",
            lat: lat, lon: lon, eignung: eignung(aus: roll),
            kennzeichnungen: marken, details: zusatz(aus: tags))
    }

    /// Toilette in einem Restaurant/Café – aus `wheelchair:toilets`/`toilets:wheelchair`.
    private static func restaurantToilette(id: String, lat: Double, lon: Double, tags: [String: String]) -> BarriereOrt? {
        let wc = tags["wheelchair:toilets"] ?? tags["toilets:wheelchair"]
        guard wc == "yes" || wc == "limited" else { return nil }

        return BarriereOrt(
            id: id, art: .toilette,
            name: tags["name"]?.nilWennLeer ?? "Restaurant",
            lat: lat, lon: lon, eignung: eignung(aus: wc),
            kennzeichnungen: [Kennzeichnung(text: "im Restaurant", stil: .neutral)],
            details: zusatz(aus: tags))
    }

    /// Gemeinsame Zusatzinfos für Toiletten (Wickeltisch, Öffnungszeiten).
    private static func zusatz(aus tags: [String: String]) -> [String] {
        var details: [String] = []
        if tags["changing_table"] == "yes" { details.append("Wickeltisch") }
        if let zeit = tags["opening_hours"]?.nilWennLeer { details.append(zeit) }
        return details
    }

    // MARK: Parkplätze

    private static func parkplatz(id: String, lat: Double, lon: Double, tags: [String: String]) -> BarriereOrt? {
        let anzahl = tags["capacity:disabled"]
        let istBehinderten = tags["parking_space"] == "disabled"
            || tags["wheelchair"] == "designated"
            || tags["wheelchair"] == "yes"
            || (anzahl != nil && anzahl != "0" && anzahl != "no")
        // Nur ausgewiesene Behindertenparkplätze zeigen.
        guard istBehinderten else { return nil }

        // Parkhaus/Tiefgarage vs. ebenerdiger Parkplatz.
        let parkhaus = tags["parking"] == "multi-storey" || tags["parking"] == "underground"
        var marken: [Kennzeichnung] = []
        if parkhaus { marken.append(Kennzeichnung(text: "Parkhaus", stil: .neutral)) }
        if let g = gebuehr(aus: tags) { marken.append(g) }

        var details: [String] = []
        if let n = anzahl, n != "yes" {
            details.append(n == "1" ? "1 Behindertenplatz" : "\(n) Behindertenplätze")
        }
        if let zeit = tags["opening_hours"]?.nilWennLeer { details.append(zeit) }

        return BarriereOrt(
            id: id, art: .parkplatz,
            name: tags["name"]?.nilWennLeer ?? (parkhaus ? "Parkhaus" : "Behindertenparkplatz"),
            lat: lat, lon: lon, eignung: .barrierefrei,
            kennzeichnungen: marken, details: details)
    }
}
