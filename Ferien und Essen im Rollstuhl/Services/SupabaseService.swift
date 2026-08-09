import Foundation

/// Leichter Supabase-REST-Client (kein SDK nötig) – ein Client pro Projekt.
/// Nutzt nur den öffentlichen anon-Key; die RLS-Regeln der Projekte begrenzen den Zugriff.
struct SupabaseService {
    let baseURL: URL
    let anonKey: String

    static let restaurants = SupabaseService(
        baseURL: AppConfig.restaurantsSupabaseURL, anonKey: AppConfig.restaurantsAnonKey)
    static let ferien = SupabaseService(
        baseURL: AppConfig.ferienSupabaseURL, anonKey: AppConfig.ferienAnonKey)

    private func request<B: Encodable>(_ pfad: String, query: [URLQueryItem] = [],
                                       methode: String = "GET", body: B?) async throws -> Data {
        var comps = URLComponents(url: baseURL.appendingPathComponent("rest/v1/\(pfad)"),
                                  resolvingAgainstBaseURL: false)!
        if !query.isEmpty { comps.queryItems = query }
        var req = URLRequest(url: comps.url!)
        req.httpMethod = methode
        req.setValue(anonKey, forHTTPHeaderField: "apikey")
        req.setValue("Bearer \(anonKey)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let body {
            req.httpBody = try JSONEncoder().encode(body)
            req.setValue("return=minimal", forHTTPHeaderField: "Prefer")
        }
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let code = (resp as? HTTPURLResponse)?.statusCode, (200..<300).contains(code) else {
            throw URLError(.badServerResponse)
        }
        return data
    }

    // MARK: Bewertungen

    /// Restaurants: alle Bewertungen zum Key. Ferienhäuser: nur freigegebene
    /// (RLS erzwingt das serverseitig ohnehin – der Filter spart nur Daten).
    func bewertungen(keySpalte: String, key: String, nurFreigegebene: Bool) async throws -> [Bewertung] {
        var q: [URLQueryItem] = [
            .init(name: keySpalte, value: "eq.\(key)"),
            .init(name: "order", value: "created_at.desc"),
        ]
        if nurFreigegebene { q.append(.init(name: "freigegeben", value: "eq.true")) }
        let data = try await request("bewertungen", query: q, body: Optional<NeueBewertung>.none)
        return try JSONDecoder().decode([Bewertung].self, from: data)
    }

    func sende(bewertung: NeueBewertung) async throws {
        _ = try await request("bewertungen", methode: "POST", body: bewertung)
    }

    // MARK: Vorschläge (landen mit Status "offen" bzw. in der Agenten-Warteschlange)

    func sende(vorschlag: NeuerVorschlag) async throws {
        _ = try await request("vorschlaege", methode: "POST", body: vorschlag)
    }

    /// Unterkunfts-Vorschlag → bestehende Pipeline (Ferien-Projekt, Tabelle "vorschlaege").
    func sende(unterkunftVorschlag: NeuerUnterkunftVorschlag) async throws {
        _ = try await request("vorschlaege", methode: "POST", body: unterkunftVorschlag)
    }

    // MARK: Belege (Detail-Vorschläge + Fotos zu bestehenden Restaurants)

    /// Nur freigegebene Belege zu einem Restaurant laden.
    func belege(restaurantKey: String) async throws -> [Beleg] {
        let q: [URLQueryItem] = [
            .init(name: "restaurant_key", value: "eq.\(restaurantKey)"),
            .init(name: "freigegeben", value: "eq.true"),
            .init(name: "order", value: "created_at.desc"),
        ]
        let data = try await request("belege", query: q, body: Optional<NeuerBeleg>.none)
        return try JSONDecoder().decode([Beleg].self, from: data)
    }

    func sende(beleg: NeuerBeleg) async throws {
        _ = try await request("belege", methode: "POST", body: beleg)
    }

    /// Lädt ein Bild in einen öffentlichen Storage-Bucket und liefert die öffentliche URL.
    func ladeBildHoch(_ daten: Data, dateiname: String,
                      bucket: String = "belege", contentType: String = "image/jpeg") async throws -> URL {
        let ziel = baseURL.appendingPathComponent("storage/v1/object/\(bucket)/\(dateiname)")
        var req = URLRequest(url: ziel)
        req.httpMethod = "POST"
        req.setValue(anonKey, forHTTPHeaderField: "apikey")
        req.setValue("Bearer \(anonKey)", forHTTPHeaderField: "Authorization")
        req.setValue(contentType, forHTTPHeaderField: "Content-Type")
        req.setValue("public, max-age=3600", forHTTPHeaderField: "Cache-Control")
        let (_, resp) = try await URLSession.shared.upload(for: req, from: daten)
        guard let code = (resp as? HTTPURLResponse)?.statusCode, (200..<300).contains(code) else {
            throw URLError(.badServerResponse)
        }
        return baseURL.appendingPathComponent("storage/v1/object/public/\(bucket)/\(dateiname)")
    }

    // MARK: Meldungen (App-Store-Pflicht; Tabelle "meldungen" siehe README)

    func melde(bewertungID: Int, grund: String) async throws {
        _ = try await request("meldungen", methode: "POST",
                              body: NeueMeldung(bewertung_id: bewertungID, beleg_id: nil, grund: grund))
    }

    func melde(belegID: Int, grund: String) async throws {
        _ = try await request("meldungen", methode: "POST",
                              body: NeueMeldung(bewertung_id: nil, beleg_id: belegID, grund: grund))
    }
}
