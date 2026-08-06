import Foundation

struct OverpassAntwort: Codable { let elements: [OverpassElement] }
struct OverpassElement: Codable {
    let type: String
    let id: Int64
    let lat: Double?
    let lon: Double?
    let center: Center?
    let tags: [String: String]?
    struct Center: Codable { let lat: Double; let lon: Double }
}

/// Live-Suche rollstuhlgetaggter Restaurants – wie die Website,
/// mit drei Overpass-Servern als Fallback-Kette.
enum OverpassService {
    // Reihenfolge nach Tempo: kumi.systems ist meist deutlich schneller als
    // der oft überlastete Haupt-Server overpass-api.de.
    static let server = [
        "https://overpass.kumi.systems/api/interpreter",
        "https://overpass-api.de/api/interpreter",
        "https://overpass.private.coffee/api/interpreter",
    ]

    static func restaurants(bbox: (s: Double, w: Double, n: Double, o: Double),
                            stadt: String) async throws -> [Restaurant] {
        let b = "\(bbox.s),\(bbox.w),\(bbox.n),\(bbox.o)"
        let query = """
        [out:json][timeout:12];
        (
          nwr["amenity"~"restaurant|cafe|fast_food|bar|biergarten"]["wheelchair"~"yes|limited"](\(b));
        );
        out center 400;
        """
        var letzterFehler: Error?
        for url in server {
            do {
                var req = URLRequest(url: URL(string: url)!)
                req.httpMethod = "POST"
                req.timeoutInterval = 12   // hängt ein Server, schnell zum nächsten
                req.setValue(AppConfig.userAgent, forHTTPHeaderField: "User-Agent")
                req.httpBody = "data=\(query.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? query)".data(using: .utf8)
                let (data, resp) = try await URLSession.shared.data(for: req)
                guard (resp as? HTTPURLResponse)?.statusCode == 200 else {
                    throw URLError(.badServerResponse)
                }
                let antwort = try JSONDecoder().decode(OverpassAntwort.self, from: data)
                return antwort.elements.compactMap { Restaurant.aus(osmElement: $0, stadt: stadt) }
            } catch {
                letzterFehler = error
                continue // nächster Server
            }
        }
        throw letzterFehler ?? URLError(.cannotConnectToHost)
    }
}
