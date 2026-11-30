import Foundation

struct NominatimTreffer: Codable {
    let lat: String
    let lon: String
    let display_name: String
    let boundingbox: [String]
}

/// Geocoding wie auf der Website – mit Pflicht-User-Agent und 1-Anfrage/s-Drossel.
actor NominatimService {
    static let shared = NominatimService()
    private var letzteAnfrage: Date = .distantPast

    func suche(stadt: String) async throws -> NominatimTreffer? {
        // Drossel: Nominatim-Policy verlangt max. ~1 Anfrage pro Sekunde
        let seit = Date().timeIntervalSince(letzteAnfrage)
        if seit < 1.1 { try await Task.sleep(for: .seconds(1.1 - seit)) }
        letzteAnfrage = Date()

        var comps = URLComponents(string: "https://nominatim.openstreetmap.org/search")!
        comps.queryItems = [
            .init(name: "q", value: stadt),
            .init(name: "format", value: "json"),
            .init(name: "limit", value: "1"),
            .init(name: "accept-language", value: "de"),
            .init(name: "countrycodes", value: "de,at,ch,li"),
        ]
        var req = URLRequest(url: comps.url!)
        req.setValue(AppConfig.userAgent, forHTTPHeaderField: "User-Agent")
        let (data, _) = try await URLSession.shared.data(for: req)
        return try JSONDecoder().decode([NominatimTreffer].self, from: data).first
    }
}
