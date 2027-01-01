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
    /// Basis-URL der Aufzugsstatus-API (Nginx auf dem VPS vor 127.0.0.1:8093,
    /// mit gültigem TLS-Zertifikat – deshalb keine ATS-Ausnahme mehr nötig).
    /// Interaktive API-Doku im Browser: /docs
    static let baseURL = URL(string: "https://aufzuege.ploetzlich-querschnitt.de")!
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
    let lastSeen: String?       // Zeitpunkt der letzten erfolgreichen Abfrage
    var history: [AufzugEvent]?

    enum CodingKeys: String, CodingKey {
        case id, source, type, description, lat, lon, state, history
        case stationNumber = "station_number"
        case stationName = "station_name"
        case operatorName = "operator"
        case stateExplanation = "state_explanation"
        case stateSince = "state_since"
        case lastSeen = "last_seen"
    }

    var istDefekt: Bool { state == "INACTIVE" }
    var istUnbekannt: Bool { state == "UNKNOWN" }
    var statusSymbol: String {
        // Alte Daten trotz "ACTIVE" grau statt grün – wir haben's nicht bestätigt.
        if datenAlt && state == "ACTIVE" { return "⚪️" }
        switch state {
        case "ACTIVE": return "🟢"
        case "INACTIVE": return "🔴"
        default: return "⚪️"
        }
    }
    var statusText: String {
        if datenAlt && state == "ACTIVE" { return "Status unklar" }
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

    /// Zeitpunkt der letzten erfolgreichen Abfrage.
    var lastSeenDate: Date? {
        guard let s = lastSeen else { return nil }
        return ISO8601DateFormatter().date(from: s)
    }

    /// „In Betrieb" ohne Alters-Kontext ist gefährlich: was wenn wir seit 40 min
    /// nichts gehört haben? true, wenn der letzte Poll mehr als 15 min her ist.
    var datenAlt: Bool {
        guard let last = lastSeenDate else { return true }
        return Date().timeIntervalSince(last) > 15 * 60
    }

    /// „vor 3 Min." – für die Anzeige neben dem Status.
    var lastSeenText: String? {
        guard let last = lastSeenDate else { return nil }
        return last.formatted(.relative(presentation: .named))
    }

    /// CH-OSM-Aufzug: hat keinen positiven Live-Status (state bleibt UNKNOWN),
    /// wird aber vom SBB-SIRI-SX-Feed abgedeckt – Abwesenheit einer Störung
    /// ist deshalb aussagekräftiger als "unbekannt".
    var istOsmSchweiz: Bool { source == "osm-ch" }

    /// OSM-Node-ID des Aufzugs, sofern die ID einem der bekannten OSM-Formate
    /// entspricht. Wird für den Match auf SBB-Störungen (`AufzugStoerung.osmNodeId`)
    /// gebraucht. Bekannte Präfixe: `osm-ch:<id>`, `osm-de:<id>`, `osm-at:<id>`,
    /// `osm:<id>`, `osm:node/<id>`, `osm:node:<id>` – jeweils gefolgt von der
    /// numerischen OSM-Node-ID.
    var osmNodeId: Int64? {
        guard id.lowercased().hasPrefix("osm") else { return nil }
        // Letztes Element nach dem letzten `:` oder `/` als Zahl interpretieren.
        let rest = id.split(whereSeparator: { $0 == ":" || $0 == "/" }).last ?? ""
        return Int64(rest)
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
    /// Aufzüge ohne aktuellen Status. nil, wenn der Server es nicht mitliefert.
    var unklar: Int? = nil

    var id: String { name }

    enum CodingKeys: String, CodingKey {
        case name, lifts, defekt, unklar
        case stationNumber = "station_number"
    }
}

/// Antwort von `GET /stations/near` – Bahnhöfe mit Distanz und Koordinaten.
struct BahnhofNaehe: Codable, Identifiable, Hashable {
    let name: String
    let stationNumber: Int?
    let lifts: Int
    let defekt: Int
    /// Aufzüge ohne aktuellen Status. nil, wenn der Server es nicht mitliefert.
    var unklar: Int? = nil
    let distanceKm: Double
    let lat: Double
    let lon: Double

    var id: String { stationNumber.map { "n:\($0)" } ?? "s:\(name)" }

    enum CodingKeys: String, CodingKey {
        case name, lifts, defekt, unklar, lat, lon
        case stationNumber = "station_number"
        case distanceKm = "distance_km"
    }

    /// Für die Nutzung in Views, die noch mit `BahnhofTreffer` arbeiten.
    var alsTreffer: BahnhofTreffer {
        BahnhofTreffer(name: name, stationNumber: stationNumber, lifts: lifts, defekt: defekt,
                       unklar: unklar)
    }

    /// Aufzüge, die weder defekt noch unklar sind.
    var laufend: Int { max(0, lifts - defekt - (unklar ?? 0)) }

    /// Für Siri. Behauptet nie „in Betrieb", sondern nennt Defekte und Lücken.
    var ansage: String {
        var text = lifts == 1 ? "ein Aufzug" : "\(lifts) Aufzüge"
        if defekt > 0 { text += lifts == 1 ? ", der ist defekt" : ", davon \(defekt) defekt" }
        if let unklar, unklar > 0 {
            text += lifts == 1 ? ", Status unklar" : ", bei \(unklar) ist der Status unklar"
        }
        return text
    }

    /// Nächster Bahnhof mit laufendem Aufzug, sonst einer mit unklarem Status,
    /// sonst irgendeiner mit Aufzug. Erwartet die Liste nach Distanz sortiert.
    static func naechster(in liste: [BahnhofNaehe]) -> BahnhofNaehe? {
        liste.first { $0.laufend > 0 }
            ?? liste.first { $0.defekt < $0.lifts }
            ?? liste.first { $0.lifts > 0 }
    }
}

/// Antwort von `GET /stations/access` – Rollstuhl-Zugänglichkeit eines
/// CH-Bahnhofs aus der offiziellen BehiG-Bestandsaufnahme (SBB BfR).
struct RollstuhlZugang: Codable, Hashable {
    /// `autonom` – selbstständig zugänglich (mind. eine Kante ohne Hilfe befahrbar)
    /// `mit_assistenz` – nur mit Voranmeldung / Ersatztransport
    /// `nicht_barrierefrei` – aktuell nicht rollstuhlgeeignet
    let level: String
    let kantenGesamt: Int
    let kantenAutonom: Int
    let kantenAssistenz: Int
    let validFrom: String?
    let validTo: String?

    enum CodingKeys: String, CodingKey {
        case level
        case kantenGesamt = "kanten_gesamt"
        case kantenAutonom = "kanten_autonom"
        case kantenAssistenz = "kanten_assistenz"
        case validFrom = "valid_from"
        case validTo = "valid_to"
    }

    /// Sprech-Text für die App.
    var text: String {
        switch level {
        case "autonom":
            return kantenGesamt == 1
                ? "Selbstständig rollstuhlzugänglich"
                : "\(kantenAutonom) von \(kantenGesamt) Bahnsteig-Kanten selbstständig zugänglich"
        case "mit_assistenz":
            return "Nur mit Voranmeldung – Assistenz oder Ersatztransport nötig"
        case "nicht_barrierefrei":
            return "Nicht rollstuhlzugänglich"
        default:
            return "Zugänglichkeit unbekannt"
        }
    }

    /// SF-Symbol passend zum Level.
    var symbol: String {
        switch level {
        case "autonom": return "figure.roll"
        case "mit_assistenz": return "person.fill.questionmark"
        case "nicht_barrierefrei": return "xmark.circle"
        default: return "questionmark.circle"
        }
    }
}

/// Antwort von `GET /stations/liftstatus` und `GET /lifts/failures` –
/// eine aktuell aktive Aufzugsstörung aus dem SBB-SIRI-SX-Feed.
/// Alle Felder ausser `situationNumber` können nil sein – der Feed ist
/// nicht immer vollständig (z. B. lieferte Fribourg keine Koordinaten).
struct AufzugStoerung: Codable, Hashable, Identifiable {
    let situationNumber: String
    let stationName: String?
    let facilityName: String?     // "Gleis 1, Zugang Bahnhofstrasse - Überführung"
    let osmNodeId: Int64?         // OSM-Aufzug-Node → Karten-Match
    let lat: Double?
    let lon: Double?
    let summary: String?          // Fahrgast-Summary (DE bevorzugt)
    let recommendation: String?
    let duration: String?         // "Die Einschränkung dauert bis …"
    let since: String?
    let validTo: String?

    var id: String { situationNumber }

    enum CodingKeys: String, CodingKey {
        case summary, recommendation, duration, since, lat, lon
        case situationNumber = "situation_number"
        case stationName = "station_name"
        case facilityName = "facility_name"
        case osmNodeId = "osm_node_id"
        case validTo = "valid_to"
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

    /// Bahnhöfe im Umkreis, sortiert nach Distanz.
    /// Server-Endpunkt `GET /stations/near` aggregiert `lifts` mit Koordinaten und
    /// liefert alle Bahnhöfe zurück – nicht nur die mit Störungen (dafür bräuchten
    /// die Feeds ohne Geodaten wie HVV/VGF/MVG/brokenlifts noch serverseitiges
    /// Geocoding; heute deckt der Endpunkt DB (FaSta) + KVB ab).
    func bahnhoefeInDerNaehe(lat: Double, lon: Double, radiusKm: Double = 25, limit: Int = 20) async throws -> [BahnhofNaehe] {
        var comps = URLComponents(url: AufzugConfig.baseURL.appending(path: "stations/near"),
                                  resolvingAgainstBaseURL: false)!
        comps.queryItems = [
            URLQueryItem(name: "lat", value: String(lat)),
            URLQueryItem(name: "lon", value: String(lon)),
            URLQueryItem(name: "radius_km", value: String(radiusKm)),
            URLQueryItem(name: "limit", value: String(limit)),
        ]
        return try await get(comps.url!)
    }

    /// Aktive Aufzugsstörungen an einem Schweizer Bahnhof (SBB SIRI-SX).
    /// Liefert leer für DE/AT-Bahnhöfe oder wenn nichts defekt ist. Wirft bei
    /// Fehlern, damit „keine Störung" nicht mit „keine Antwort" verwechselt wird.
    func liftStoerungen(bahnhofName: String) async throws -> [AufzugStoerung] {
        var comps = URLComponents(url: AufzugConfig.baseURL.appending(path: "stations/liftstatus"),
                                  resolvingAgainstBaseURL: false)!
        comps.queryItems = [URLQueryItem(name: "name", value: bahnhofName)]
        return try await get(comps.url!)
    }

    /// Alle aktuellen CH-Aufzugsstörungen (für Karten-Layer-Overlay).
    /// Kleine Response (typisch < 30). App cached 5 Minuten.
    func alleLiftStoerungen() async throws -> [AufzugStoerung] {
        try await get(AufzugConfig.baseURL.appending(path: "lifts/failures"))
    }

    /// BehiG-Rollstuhl-Zugänglichkeit eines Bahnhofs. Antwortet nil, wenn
    /// der Bahnhof nicht im Datensatz vorkommt (v.a. Nicht-CH-Bahnhöfe).
    func rollstuhlZugang(bahnhofName: String, didok: Int? = nil) async throws -> RollstuhlZugang? {
        var comps = URLComponents(url: AufzugConfig.baseURL.appending(path: "stations/access"),
                                  resolvingAgainstBaseURL: false)!
        var items = [URLQueryItem(name: "name", value: bahnhofName)]
        if let didok { items.append(URLQueryItem(name: "didok", value: String(didok))) }
        comps.queryItems = items
        let (data, resp) = try await URLSession.shared.data(from: comps.url!)
        guard let http = resp as? HTTPURLResponse else { return nil }
        if http.statusCode == 404 { return nil }
        try Self.check(resp)
        return try? decoder.decode(RollstuhlZugang.self, from: data)
    }

    // MARK: - Push-Abo (APNs)

    /// Legt ein Push-Abo für einen Aufzug (`liftId`) oder Bahnhof (`stationNumber`) an.
    /// Idempotent auf Serverseite — mehrfaches Aufrufen erzeugt kein Duplikat.
    func abonniere(deviceToken: String,
                   liftId: String?,
                   stationNumber: Int?) async throws -> Int {
        var req = URLRequest(url: AufzugConfig.baseURL.appending(path: "push/subscribe"))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        var body: [String: Any] = ["device_token": deviceToken]
        if let liftId { body["lift_id"] = liftId }
        if let stationNumber { body["station_number"] = stationNumber }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await URLSession.shared.data(for: req)
        try Self.check(resp)
        let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        return obj?["id"] as? Int ?? -1
    }

    func kuendigeAbo(deviceToken: String,
                     liftId: String?,
                     stationNumber: Int?) async throws {
        var comps = URLComponents(url: AufzugConfig.baseURL.appending(path: "push/subscribe"),
                                  resolvingAgainstBaseURL: false)!
        var items = [URLQueryItem(name: "device_token", value: deviceToken)]
        if let liftId { items.append(URLQueryItem(name: "lift_id", value: liftId)) }
        if let stationNumber {
            items.append(URLQueryItem(name: "station_number", value: String(stationNumber)))
        }
        comps.queryItems = items
        var req = URLRequest(url: comps.url!)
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
