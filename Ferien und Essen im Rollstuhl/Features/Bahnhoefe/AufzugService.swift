//
//  AufzugService.swift
//  Barrierefrei unterwegs
//
//  Client für den eigenen Aufzugsstatus-Service (REST-API auf dem VPS).
//  Datenquellen serverseitig: DB FaSta (CC BY 4.0) + brokenlifts.org.
//

import Foundation

// MARK: - Konfiguration

enum AufzugConfig {
    /// Basis-URL der Aufzugsstatus-API (Nginx vor 127.0.0.1:8093).
    /// TODO: Sobald die finale HTTPS-Domain steht
    ///       (z. B. https://aufzuege.ploetzlich-querschnitt.de),
    ///       hier eintragen UND die ATS-Ausnahme in Info.plist
    ///       (NSAppTransportSecurity → NSExceptionDomains → 92.205.191.144)
    ///       wieder entfernen.
    static let baseURL = URL(string: "http://92.205.191.144:8093")!

    /// ntfy-Server für Push-Alerts
    static let ntfyServer = URL(string: "https://ntfy.sh")!
}

// MARK: - Modelle (Felder entsprechen der REST-API)

struct Aufzug: Codable, Identifiable, Hashable {
    let id: String              // "fasta:10499201" | "brokenlifts:…"
    let source: String
    let type: String            // ELEVATOR | ESCALATOR
    let stationNumber: Int?
    let stationName: String?
    let description: String?    // Lage, z.B. "zu Gleis 4/5"
    let lat: Double?
    let lon: Double?
    let operatorName: String?
    let state: String           // ACTIVE | INACTIVE | UNKNOWN
    let stateExplanation: String?
    let stateSince: String?
    var history: [AufzugEvent]?

    enum CodingKeys: String, CodingKey {
        case id, source, type, description, lat, lon, state, history
        case stationNumber = "station_number"
        case stationName = "station_name"
        case operatorName = "operator"
        case stateExplanation = "state_explanation"
        case stateSince = "state_since"
    }

    var istDefekt: Bool { state == "INACTIVE" }
    var statusSymbol: String {
        switch state {
        case "ACTIVE": return "🟢"
        case "INACTIVE": return "🔴"
        default: return "⚪️"
        }
    }
    var statusText: String {
        switch state {
        case "ACTIVE": return "In Betrieb"
        case "INACTIVE": return "Außer Betrieb"
        default: return "Status unbekannt"
        }
    }
    var defektSeit: Date? {
        guard istDefekt, let s = stateSince else { return nil }
        return ISO8601DateFormatter().date(from: s)
    }
}

struct AufzugEvent: Codable, Hashable {
    let event: String           // disrupted | restored | new | changed
    let oldState: String?
    let newState: String?
    let explanation: String?
    let createdAt: String

    enum CodingKeys: String, CodingKey {
        case event, explanation
        case oldState = "old_state"
        case newState = "new_state"
        case createdAt = "created_at"
    }
}

struct BahnhofTreffer: Codable, Identifiable, Hashable {
    let name: String
    let stationNumber: Int?
    let lifts: Int
    let defekt: Int

    var id: String { name }

    enum CodingKeys: String, CodingKey {
        case name, lifts, defekt
        case stationNumber = "station_number"
    }
}

// MARK: - API-Client

struct AufzugAPI {
    static let shared = AufzugAPI()
    private let decoder = JSONDecoder()

    func sucheBahnhoefe(_ query: String) async throws -> [BahnhofTreffer] {
        guard query.count >= 2 else { return [] }
        var comps = URLComponents(url: AufzugConfig.baseURL.appending(path: "stations/search"),
                                  resolvingAgainstBaseURL: false)!
        comps.queryItems = [URLQueryItem(name: "q", value: query)]
        return try await get(comps.url!)
    }

    func aufzuege(bahnhofName: String) async throws -> [Aufzug] {
        var comps = URLComponents(url: AufzugConfig.baseURL.appending(path: "lifts"),
                                  resolvingAgainstBaseURL: false)!
        comps.queryItems = [URLQueryItem(name: "q", value: bahnhofName),
                            URLQueryItem(name: "limit", value: "200")]
        return try await get(comps.url!)
    }

    func aufzug(id: String) async throws -> Aufzug {
        try await get(AufzugConfig.baseURL.appending(path: "lifts/\(id)"))
    }

    func stoerungen() async throws -> [Aufzug] {
        try await get(AufzugConfig.baseURL.appending(path: "disruptions"))
    }

    /// Bahnhöfe mit aktuellen Störungen im Umkreis (clientseitig aus `/disruptions`
    /// gruppiert und nach Distanz sortiert). Solange das Backend keinen echten
    /// „nearest stations"-Endpunkt hat, ist das die praktikable Näherung – und
    /// deckt genau den wichtigsten Fall ab (wo klemmt gerade was).
    /// TODO: sobald `/stations/near?lat=&lon=&radius_km=` verfügbar ist, umstellen.
    func bahnhoefeInDerNaehe(lat: Double, lon: Double, radiusKm: Double = 25, limit: Int = 12) async throws -> [BahnhofTreffer] {
        let alle = try await stoerungen()
        struct Gruppe { var name: String; var stationNumber: Int?; var lifts = 0; var minDistKm: Double = .infinity }
        var gruppen: [String: Gruppe] = [:]
        for a in alle {
            guard let la = a.lat, let lo = a.lon else { continue }
            let dist = Self.distanzKm(lat, lon, la, lo)
            guard dist <= radiusKm else { continue }
            let schluessel = a.stationNumber.map { "n:\($0)" } ?? "s:\(a.stationName ?? a.id)"
            var g = gruppen[schluessel] ?? Gruppe(name: a.stationName ?? "Bahnhof \(a.stationNumber.map(String.init) ?? "?")",
                                                  stationNumber: a.stationNumber)
            g.lifts += 1
            g.minDistKm = min(g.minDistKm, dist)
            gruppen[schluessel] = g
        }
        return gruppen.values
            .sorted { $0.minDistKm < $1.minDistKm }
            .prefix(limit)
            .map { BahnhofTreffer(name: $0.name, stationNumber: $0.stationNumber, lifts: $0.lifts, defekt: $0.lifts) }
    }

    /// Haversine in km – bewusst inline, um sich nicht an CoreLocation zu binden.
    private static func distanzKm(_ lat1: Double, _ lon1: Double, _ lat2: Double, _ lon2: Double) -> Double {
        let r = 6371.0
        let p1 = lat1 * .pi / 180, p2 = lat2 * .pi / 180
        let dp = (lat2 - lat1) * .pi / 180, dl = (lon2 - lon1) * .pi / 180
        let a = sin(dp / 2) * sin(dp / 2) + cos(p1) * cos(p2) * sin(dl / 2) * sin(dl / 2)
        return 2 * r * asin(min(1, sqrt(a)))
    }

    /// Alert-Abo anlegen; gibt die Subscription-ID zurück.
    func abonniere(liftId: String?, stationNumber: Int?, ntfyTopic: String) async throws -> Int {
        var req = URLRequest(url: AufzugConfig.baseURL.appending(path: "subscriptions"))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        var body: [String: Any] = ["channel": "ntfy", "target": ntfyTopic]
        if let liftId { body["lift_id"] = liftId }
        if let stationNumber { body["station_number"] = stationNumber }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await URLSession.shared.data(for: req)
        try Self.check(resp)
        let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        return obj?["id"] as? Int ?? -1
    }

    func kuendigeAbo(id: Int) async throws {
        var req = URLRequest(url: AufzugConfig.baseURL.appending(path: "subscriptions/\(id)"))
        req.httpMethod = "DELETE"
        let (_, resp) = try await URLSession.shared.data(for: req)
        try Self.check(resp)
    }

    private func get<T: Decodable>(_ url: URL) async throws -> T {
        let (data, resp) = try await URLSession.shared.data(from: url)
        try Self.check(resp)
        return try decoder.decode(T.self, from: data)
    }

    private static func check(_ resp: URLResponse) throws {
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
    }
}
