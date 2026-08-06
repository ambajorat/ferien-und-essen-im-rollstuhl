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

/// Live-Suche rollstuhlgetaggter Restaurants – wie die Website.
/// Optimiert: Ergebnis-Cache (12 h), gleichzeitige Server-Abfrage (schnellster
/// gewinnt) und ein hartes Gesamt-Zeitlimit, damit die Suche nie hängt.
enum OverpassService {
    static let server = [
        "https://overpass.kumi.systems/api/interpreter",
        "https://overpass-api.de/api/interpreter",
        "https://overpass.private.coffee/api/interpreter",
    ]

    /// Maximale Wartezeit für die gesamte Abfrage (über alle Server).
    static let gesamtZeitlimit: Double = 15
    /// Wie lange ein gecachtes Ergebnis gültig bleibt.
    static let cacheGueltigkeit: TimeInterval = 12 * 3600

    static func restaurants(bbox: (s: Double, w: Double, n: Double, o: Double),
                            stadt: String) async throws -> [Restaurant] {
        let key = cacheKey(bbox)
        if let gecacht = ausCache(key) { return gecacht }   // sofort

        let b = "\(bbox.s),\(bbox.w),\(bbox.n),\(bbox.o)"
        let query = """
        [out:json][timeout:12];
        (
          nwr["amenity"~"restaurant|cafe|fast_food|bar|biergarten"]["wheelchair"~"yes|limited"](\(b));
        );
        out center 400;
        """

        let ergebnis = try await mitZeitlimit(sekunden: gesamtZeitlimit) {
            try await ersterErfolg(query: query, stadt: stadt)
        }
        inCache(ergebnis, key)
        return ergebnis
    }

    // MARK: - Server gleichzeitig anfragen, erster Erfolg gewinnt

    private static func ersterErfolg(query: String, stadt: String) async throws -> [Restaurant] {
        try await withThrowingTaskGroup(of: [Restaurant]?.self) { gruppe in
            for url in server {
                gruppe.addTask { try? await frage(url: url, query: query, stadt: stadt) }
            }
            for try await antwort in gruppe {
                if let antwort {           // erste erfolgreiche Antwort
                    gruppe.cancelAll()
                    return antwort
                }
            }
            throw URLError(.cannotConnectToHost)   // alle Server fehlgeschlagen
        }
    }

    private static func frage(url: String, query: String, stadt: String) async throws -> [Restaurant] {
        var req = URLRequest(url: URL(string: url)!)
        req.httpMethod = "POST"
        req.timeoutInterval = 12
        req.setValue(AppConfig.userAgent, forHTTPHeaderField: "User-Agent")
        req.httpBody = "data=\(query.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? query)".data(using: .utf8)
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        let antwort = try JSONDecoder().decode(OverpassAntwort.self, from: data)
        return antwort.elements.compactMap { Restaurant.aus(osmElement: $0, stadt: stadt) }
    }

    // MARK: - Hartes Gesamt-Zeitlimit

    private static func mitZeitlimit<T: Sendable>(
        sekunden: Double, _ aktion: @escaping @Sendable () async throws -> T) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { gruppe in
            gruppe.addTask { try await aktion() }
            gruppe.addTask {
                try await Task.sleep(for: .seconds(sekunden))
                throw URLError(.timedOut)
            }
            defer { gruppe.cancelAll() }
            return try await gruppe.next()!
        }
    }

    // MARK: - Ergebnis-Cache (Caches-Verzeichnis, 12 h gültig)

    private static func cacheKey(_ bbox: (s: Double, w: Double, n: Double, o: Double)) -> String {
        // Auf 3 Nachkommastellen normalisieren → stabile, wiederverwendbare Keys.
        [bbox.s, bbox.w, bbox.n, bbox.o]
            .map { String(format: "%.3f", $0) }
            .joined(separator: ",")
    }

    private static func cacheDatei(_ key: String) -> URL {
        let name = "overpass-" + key
            .replacingOccurrences(of: ".", with: "_")
            .replacingOccurrences(of: ",", with: "-")
            .replacingOccurrences(of: "-0", with: "n0") + ".json"
        return FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(name)
    }

    private static func ausCache(_ key: String) -> [Restaurant]? {
        let url = cacheDatei(key)
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let datum = attrs[.modificationDate] as? Date,
              Date().timeIntervalSince(datum) < cacheGueltigkeit,
              let data = try? Data(contentsOf: url),
              let liste = try? JSONDecoder().decode([Restaurant].self, from: data)
        else { return nil }
        return liste
    }

    private static func inCache(_ liste: [Restaurant], _ key: String) {
        if let data = try? JSONEncoder().encode(liste) {
            try? data.write(to: cacheDatei(key))
        }
    }
}
