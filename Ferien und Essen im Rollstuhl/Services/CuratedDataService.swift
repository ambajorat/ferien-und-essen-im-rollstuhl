import Foundation

/// Lädt die kuratierten Datensätze von GitHub Pages und cached sie lokal,
/// damit die App auch offline die eigenen/geprüften Einträge zeigt.
enum CuratedDataService {
    static func hamburgRestaurants() async throws -> [Restaurant] {
        try await lade(AppConfig.hamburgJSON, cacheName: "hamburg.json")
    }

    static func unterkuenfte() async throws -> [Unterkunft] {
        try await lade(AppConfig.unterkuenfteJSON, cacheName: "unterkuenfte.json")
    }

    /// Vorgebackene „In der Nähe"-POIs (Toiletten/Parkplätze/Hotels).
    static func barrierefreieOrte() async throws -> [BarriereOrt] {
        let liste: TolerantListe<BarriereOrt> = try await lade(AppConfig.orteJSON, cacheName: "barrierefreie-orte.json")
        return liste.werte
    }

    /// Sportstätten mit Rollstuhl-Angabe (eigener Feed, fehlertolerant).
    static func barrierefreieSport() async throws -> [BarriereOrt] {
        let liste: TolerantListe<BarriereOrt> = try await lade(AppConfig.sportJSON, cacheName: "barrierefreie-sport.json")
        return liste.werte
    }

    /// Vorgebackene „Essen"-Restaurants (bundesweit, barrierefrei getaggt).
    static func barrierefreieRestaurants() async throws -> [Restaurant] {
        try await lade(AppConfig.restaurantsJSON, cacheName: "barrierefreie-restaurants.json")
    }

    private static func lade<T: Decodable>(_ url: URL, cacheName: String) async throws -> T {
        let cacheURL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(cacheName)
        do {
            var req = URLRequest(url: url)
            req.cachePolicy = .reloadRevalidatingCacheData
            let (data, _) = try await URLSession.shared.data(for: req)
            let dekodiert = try JSONDecoder().decode(T.self, from: data)
            try? data.write(to: cacheURL) // Offline-Kopie aktualisieren
            return dekodiert
        } catch {
            // Offline-Fallback 1: letzte heruntergeladene Version
            if let data = try? Data(contentsOf: cacheURL),
               let dekodiert = try? JSONDecoder().decode(T.self, from: data) {
                return dekodiert
            }
            // Offline-Fallback 2: mitgelieferter Startdatensatz (Stand vom App-Build) –
            // damit die App auch beim allerersten Start ohne Netz funktioniert.
            if let seed = Bundle.main.url(forResource: cacheName, withExtension: nil),
               let data = try? Data(contentsOf: seed) {
                return try JSONDecoder().decode(T.self, from: data)
            }
            throw error
        }
    }
}

/// Dekodiert ein JSON-Array fehlertolerant: Einträge, die nicht passen (z. B. eine neue
/// `art` aus einem neueren Feed), werden übersprungen – statt den ganzen Feed zu verwerfen.
struct TolerantListe<T: Decodable>: Decodable {
    let werte: [T]

    init(from decoder: Decoder) throws {
        var c = try decoder.unkeyedContainer()
        var w: [T] = []
        while !c.isAtEnd {
            if let x = try? c.decode(T.self) {
                w.append(x)
            } else {
                _ = try? c.decode(Ueberspringen.self)   // Index weiterschieben
            }
        }
        werte = w
    }

    private struct Ueberspringen: Decodable {}
}
