import CoreLocation

/// Adresse/Ort → Koordinaten. Apples Geocoder zuerst (zuverlässig, ohne strenge
/// Rate-Limits), Nominatim nur als Fallback. Behebt die wackelige Adresssuche.
enum Geocoder {
    static func koordinate(fuer text: String) async -> CLLocationCoordinate2D? {
        let q = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return nil }
        if let treffer = try? await CLGeocoder().geocodeAddressString(q),
           let loc = treffer.first?.location {
            return loc.coordinate
        }
        if let t = try? await NominatimService.shared.suche(stadt: q),
           let lat = Double(t.lat), let lon = Double(t.lon) {
            return .init(latitude: lat, longitude: lon)
        }
        return nil
    }
}
