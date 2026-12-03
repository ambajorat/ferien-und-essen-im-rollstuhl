import Foundation
import CoreLocation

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
    /// Mehrere Server gleichzeitig anfragen, schnellster gewinnt – je mehr, desto
    /// robuster bei einzelnen überlasteten Instanzen.
    static let server = [
        "https://overpass.kumi.systems/api/interpreter",
        "https://overpass-api.de/api/interpreter",
        "https://overpass.private.coffee/api/interpreter",
        // KEIN overpass.osm.ch: nur Schweizer Daten – gewinnt sonst das Server-
        // Rennen mit schnellen, leeren Antworten für deutsche Orte.
        "https://overpass.openstreetmap.fr/api/interpreter",
    ]

    /// Maximale Wartezeit für die gesamte Abfrage (über alle Server).
    /// Großzügig, weil die POI-Abfrage (Toiletten+Parkplätze+Hotels) bei
    /// überlastetem Overpass sonst zu oft ins Zeitlimit läuft.
    static let gesamtZeitlimit: Double = 25
    /// Wie lange ein gecachtes Ergebnis gültig bleibt.
    static let cacheGueltigkeit: TimeInterval = 12 * 3600

    /// `nurBarrierefrei=false` lädt auch Restaurants ohne Rollstuhl-Tag (Zustand
    /// „unbekannt") – für den optionalen „auch ungeprüfte anzeigen"-Schalter.
    static func restaurants(bbox: (s: Double, w: Double, n: Double, o: Double),
                            stadt: String, nurBarrierefrei: Bool = true) async throws -> [Restaurant] {
        let key = cacheKey(bbox) + (nurBarrierefrei ? "" : "-alle")
        if let gecacht = ausCache(key) { return gecacht }   // sofort

        let b = "\(bbox.s),\(bbox.w),\(bbox.n),\(bbox.o)"
        let rollstuhl = nurBarrierefrei ? #"["wheelchair"~"yes|limited"]"# : ""
        let query = """
        [out:json][timeout:25];
        (
          nwr["amenity"~"restaurant|cafe|fast_food|bar|biergarten"]\(rollstuhl)(\(b));
        );
        out center 5000;
        """

        let ergebnis = try await elemente(query: query)
            .compactMap { Restaurant.aus(osmElement: $0, stadt: stadt) }
        inCache(ergebnis, key)
        return ergebnis
    }

    // MARK: - Barrierefreie Orte in der Nähe (Toiletten & Behindertenparkplätze)

    /// Live-Suche nach erreichbaren Toiletten und Behindertenparkplätzen im
    /// Umkreis eines Punktes. Datenbasis: OpenStreetMap/Wheelmap (`wheelchair`-Tags).
    /// Letzter bekannter Stand für diesen Umkreis (auch abgelaufen), sofort & ohne Netz.
    /// Für „stale-while-revalidate": erst anzeigen, dann im Hintergrund aktualisieren.
    static func poiCacheStand(um zentrum: CLLocationCoordinate2D,
                              radiusMeter: Double) -> [BarriereOrt]? {
        poiAusCache(poiCacheKey(zentrum, radiusMeter), ignoriereAlter: true)
    }

    static func barrierefreiePOIs(um zentrum: CLLocationCoordinate2D,
                                  radiusMeter: Double) async throws -> [BarriereOrt] {
        let key = poiCacheKey(zentrum, radiusMeter)
        if let gecacht = poiAusCache(key) { return gecacht }

        let r = Int(radiusMeter.rounded())
        let umkreis = "\(r),\(zentrum.latitude),\(zentrum.longitude)"
        let gastro = "restaurant|cafe|fast_food|bar|biergarten|pub|ice_cream"
        let query = """
        [out:json][timeout:22];
        (
          nwr["amenity"="toilets"]["wheelchair"~"yes|limited"](around:\(umkreis));
          nwr["amenity"~"\(gastro)"]["wheelchair:toilets"~"yes|limited"](around:\(umkreis));
          nwr["amenity"~"\(gastro)"]["toilets:wheelchair"~"yes|limited"](around:\(umkreis));
          nwr["amenity"="parking"]["capacity:disabled"](around:\(umkreis));
          nwr["amenity"="parking"]["wheelchair"~"yes|designated"](around:\(umkreis));
          nwr["amenity"="parking_space"]["parking_space"="disabled"](around:\(umkreis));
          nwr["amenity"="parking_space"]["wheelchair"="designated"](around:\(umkreis));
          nwr["tourism"~"hotel|guest_house|hostel|motel|resort"]["wheelchair"~"yes|limited"](around:\(umkreis));
          nwr["amenity"="charging_station"](around:\(umkreis));
          nwr["leisure"~"^(sports_centre|sports_hall|stadium|swimming_pool|fitness_centre|ice_rink|water_park)$"]["wheelchair"~"^(yes|limited|designated)$"](around:\(umkreis));
        );
        out center 1500;
        """

        do {
            let ergebnis = try await elemente(query: query)
                .compactMap { BarriereOrt.aus(osmElement: $0) }
            poiInCache(ergebnis, key)
            return ergebnis
        } catch {
            // Live-Abfrage fehlgeschlagen (Overpass überlastet) → letzten bekannten
            // Stand zeigen statt Fehler. Nur wenn gar nichts da ist, weiterwerfen.
            if let alt = poiAusCache(key, ignoriereAlter: true) { return alt }
            throw error
        }
    }

    // MARK: - Server gleichzeitig anfragen, erster Erfolg gewinnt (rohe Elemente)

    /// Fragt alle Server gleichzeitig mit hartem Gesamt-Zeitlimit; erster Erfolg gewinnt.
    private static func elemente(query: String) async throws -> [OverpassElement] {
        try await mitZeitlimit(sekunden: gesamtZeitlimit) {
            try await withThrowingTaskGroup(of: [OverpassElement]?.self) { gruppe in
                for url in server {
                    gruppe.addTask { try? await frage(url: url, query: query) }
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
    }

    private static func frage(url: String, query: String) async throws -> [OverpassElement] {
        var req = URLRequest(url: URL(string: url)!)
        req.httpMethod = "POST"
        req.timeoutInterval = 22
        req.setValue(AppConfig.userAgent, forHTTPHeaderField: "User-Agent")
        req.httpBody = "data=\(query.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? query)".data(using: .utf8)
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try JSONDecoder().decode(OverpassAntwort.self, from: data).elements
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

    /// Letzter bekannter Stand für eine Stadt-BBox (auch abgelaufen), sofort & ohne Netz.
    /// Für „stale-while-revalidate": erst anzeigen, dann im Hintergrund aktualisieren.
    static func restaurantsCacheStand(bbox: (s: Double, w: Double, n: Double, o: Double),
                                      nurBarrierefrei: Bool = true) -> [Restaurant]? {
        ausCache(cacheKey(bbox) + (nurBarrierefrei ? "" : "-alle"), ignoriereAlter: true)
    }

    private static func ausCache(_ key: String, ignoriereAlter: Bool = false) -> [Restaurant]? {
        let url = cacheDatei(key)
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let datum = attrs[.modificationDate] as? Date,
              ignoriereAlter || Date().timeIntervalSince(datum) < cacheGueltigkeit,
              let data = try? Data(contentsOf: url),
              let liste = try? JSONDecoder().decode([Restaurant].self, from: data),
              !liste.isEmpty   // leerer Cache = kein Treffer (z. B. von fehlerhaften Servern)
        else { return nil }
        return liste
    }

    private static func inCache(_ liste: [Restaurant], _ key: String) {
        if let data = try? JSONEncoder().encode(liste) {
            try? data.write(to: cacheDatei(key))
        }
    }

    // MARK: - POI-Cache (Toiletten & Parkplätze, gleiche 12-h-Gültigkeit)

    private static func poiCacheKey(_ zentrum: CLLocationCoordinate2D, _ radius: Double) -> String {
        // Bewusst grob (2 Nachkommastellen ≈ 1,1 km): GPS wackelt beim Öffnen leicht;
        // so treffen nahe Positionen denselben Cache → öfter sofort da, weniger Anfragen.
        String(format: "%.2f,%.2f,%.0f", zentrum.latitude, zentrum.longitude, radius)
    }

    private static func poiCacheDatei(_ key: String) -> URL {
        let name = "poi-" + key
            .replacingOccurrences(of: ".", with: "_")
            .replacingOccurrences(of: ",", with: "-")
            .replacingOccurrences(of: "-0", with: "n0") + ".json"
        return FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(name)
    }

    /// `ignoriereAlter` = auch abgelaufenen Cache liefern (Fallback bei Overpass-Ausfall).
    private static func poiAusCache(_ key: String, ignoriereAlter: Bool = false) -> [BarriereOrt]? {
        let url = poiCacheDatei(key)
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let datum = attrs[.modificationDate] as? Date,
              ignoriereAlter || Date().timeIntervalSince(datum) < cacheGueltigkeit,
              let data = try? Data(contentsOf: url),
              let liste = try? JSONDecoder().decode([BarriereOrt].self, from: data),
              !liste.isEmpty   // leerer Cache = kein Treffer (z. B. von fehlerhaften Servern)
        else { return nil }
        return liste
    }

    private static func poiInCache(_ liste: [BarriereOrt], _ key: String) {
        if let data = try? JSONEncoder().encode(liste) {
            try? data.write(to: poiCacheDatei(key))
        }
    }
}
