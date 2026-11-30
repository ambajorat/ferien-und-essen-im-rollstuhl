import CoreLocation

/// Adresse/Ort → Koordinaten. Apples Geocoder zuerst (zuverlässig, ohne strenge
/// Rate-Limits), Nominatim nur als Fallback. Behebt die wackelige Adresssuche.
enum Geocoder {
    static func koordinate(fuer text: String) async -> CLLocationCoordinate2D? {
        let q = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return nil }
        // DACH bevorzugen: Apple liefert sonst gern „Hauptstraße 5" in Luxemburg o. Ä.
        if let treffer = try? await CLGeocoder().geocodeAddressString(
               q, in: nil, preferredLocale: Locale(identifier: "de_DE")),
           let loc = (treffer.first(where: { dach.contains($0.isoCountryCode ?? "") }) ?? treffer.first)?.location {
            return loc.coordinate
        }
        if let t = try? await NominatimService.shared.suche(stadt: q),
           let lat = Double(t.lat), let lon = Double(t.lon) {
            return .init(latitude: lat, longitude: lon)
        }
        return nil
    }

    private static let dach: Set<String> = ["DE", "AT", "CH", "LI"]

    /// Sieht die Eingabe nach Adresse aus (Hausnummer/PLZ, Komma oder Straßen-Endung)?
    /// Dann gewinnt beim Absenden IMMER die Ortssuche – auch wenn ein Name oder eine
    /// Detailangabe zufällig denselben Text enthält.
    static func siehtAusWieAdresse(_ text: String) -> Bool {
        let q = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if q.contains(",") || q.rangeOfCharacter(from: .decimalDigits) != nil { return true }
        let muster = #"(straße|strasse|str\.|weg|allee|platz|damm|chaussee|gasse|ring|ufer|stieg|kamp|twiete|markt)\b"#
        return q.range(of: muster, options: [.regularExpression, .caseInsensitive]) != nil
    }
}
