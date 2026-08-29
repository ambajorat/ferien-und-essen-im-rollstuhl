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
