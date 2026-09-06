import Foundation
import CoreLocation

/// Art eines barrierefreien Ortes in der Nähe.
enum BarriereArt: String, Codable, CaseIterable, Identifiable {
    case toilette, parkplatz, hotel, ladestation
    var id: String { rawValue }
    var label: String {
        switch self {
        case .toilette: "Toilette"
        case .parkplatz: "Parkplatz"
        case .hotel: "Hotel"
        case .ladestation: "E-Ladestation"
        }
    }
    var mehrzahl: String {
        switch self {
        case .toilette: "Toiletten"
        case .parkplatz: "Parkplätze"
        case .hotel: "Hotels"
        case .ladestation: "E-Ladestationen"
        }
    }
    /// SF Symbol für Marker & Liste.
    var symbol: String {
        switch self {
        case .toilette: "toilet.fill"
        case .parkplatz: "parkingsign"
        case .hotel: "bed.double.fill"
        case .ladestation: "bolt.car.fill"
        }
    }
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

    /// Beherbergung, die wir als „Hotel"-Layer zeigen (`tourism`-Tag).
    static let hotelTourism: Set<String> =
        ["hotel", "guest_house", "hostel", "motel", "resort"]

    /// Deutsche Bezeichnung des Beherbergungstyps.
    private static func beherbergungLabel(_ tourism: String) -> String {
        switch tourism {
        case "guest_house": "Pension"
        case "hostel": "Hostel"
        case "motel": "Motel"
        case "resort": "Resort"
        default: "Hotel"
        }
    }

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
        if let tourism = tags["tourism"], hotelTourism.contains(tourism) {
            return hotel(id: id, lat: lat, lon: lon, tags: tags, tourism: tourism)
        }
        if amenity == "charging_station" {
            return ladestation(id: id, lat: lat, lon: lon, tags: tags)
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

    // MARK: Hotels

    private static func hotel(id: String, lat: Double, lon: Double,
                              tags: [String: String], tourism: String) -> BarriereOrt? {
        // Nur rollstuhlgerechte Beherbergung zeigen (yes/limited).
        let roll = tags["wheelchair"]
        guard roll == "yes" || roll == "limited" else { return nil }

        let typ = beherbergungLabel(tourism)
        var marken = [Kennzeichnung(text: typ, stil: .neutral)]
        // Sterne (z.B. stars=4 oder "4S") als eigene Marke.
        if let sterne = tags["stars"]?.prefix(while: \.isNumber), let n = Int(sterne), n > 0 {
            marken.append(Kennzeichnung(text: String(repeating: "★", count: min(n, 5)), stil: .gut))
        }

        var details: [String] = []
        if let z = tags["rooms"], let n = Int(z), n > 0 { details.append("\(n) Zimmer") }
        if let beschr = tags["wheelchair:description"]?.nilWennLeer
            ?? tags["wheelchair:description:de"]?.nilWennLeer { details.append(beschr) }

        return BarriereOrt(
            id: id, art: .hotel,
            name: tags["name"]?.nilWennLeer ?? typ,
            lat: lat, lon: lon, eignung: eignung(aus: roll),
            kennzeichnungen: marken, details: details)
    }

    // MARK: E-Ladestationen

    private static func ladestation(id: String, lat: Double, lon: Double, tags: [String: String]) -> BarriereOrt {
        let name = tags["name"]?.nilWennLeer
            ?? tags["operator"]?.nilWennLeer
            ?? tags["brand"]?.nilWennLeer
            ?? tags["network"]?.nilWennLeer
            ?? "E-Ladestation"

        var marken: [Kennzeichnung] = []
        // Gebühr
        if let g = gebuehr(aus: tags) { marken.append(g) }
        // 24/7
        if tags["opening_hours"] == "24/7" {
            marken.append(Kennzeichnung(text: "24/7", stil: .gut))
        }
        // Kapazität
        if let cap = tags["capacity"]?.nilWennLeer {
            marken.append(Kennzeichnung(text: "\(cap) Ladepunkte", stil: .neutral))
        }
        // Steckertypen
        let stecker = tags.keys.filter { $0.hasPrefix("socket:") }.sorted().compactMap { key -> String? in
            let typ = String(key.dropFirst("socket:".count)).replacingOccurrences(of: "_", with: " ")
            if let n = tags[key]?.nilWennLeer { return "\(typ) (\(n))" }
            return typ
        }
        if !stecker.isEmpty {
            marken.append(Kennzeichnung(text: stecker.joined(separator: ", "), stil: .neutral))
        }

        var details: [String] = []
        // Adresse
        let strasse = tags["addr:street"] ?? ""
        let hn = tags["addr:housenumber"] ?? ""
        let plz = tags["addr:postcode"] ?? ""
        let ort = tags["addr:city"] ?? ""
        var adressTeile: [String] = []
        if !strasse.isEmpty { adressTeile.append("\(strasse) \(hn)".trimmingCharacters(in: .whitespaces)) }
        if !plz.isEmpty || !ort.isEmpty { adressTeile.append("\(plz) \(ort)".trimmingCharacters(in: .whitespaces)) }
        if !adressTeile.isEmpty { details.append(adressTeile.joined(separator: ", ")) }
        // Öffnungszeiten (nicht 24/7, das steht schon als Chip)
        if let zeit = tags["opening_hours"]?.nilWennLeer, zeit != "24/7" { details.append(zeit) }
        // Betreiber (wenn nicht schon der Name)
        if let op = tags["operator"]?.nilWennLeer, op != name { details.append(op) }

        return BarriereOrt(
            id: id, art: .ladestation,
            name: name,
            lat: lat, lon: lon,
            eignung: eignung(aus: tags["wheelchair"]),
            kennzeichnungen: marken, details: details)
    }
}
