import Foundation
import CoreLocation
import WidgetKit

/// Schreibt die Toiletten im Umkreis in die App-Group, damit das Homescreen-
/// Widget „Nächste Toilette" ohne eigene Standort-/Netzabfrage auskommt.
/// Gerufen beim App-Start und wenn „In der Nähe" um den Standort lädt.
enum WidgetDaten {
    static let gruppe = "group.blase-und-darm.Ferien-und-Essen-im-Rollstuhl"

    private struct Cache: Codable {
        struct Ort: Codable {
            let name: String
            let lat: Double
            let lon: Double
            let kennzeichnungen: [String]
            let zeit: String?
        }
        let standortLat: Double
        let standortLon: Double
        let stand: Date
        let toiletten: [Ort]
    }

    static func aktualisieren(standort: CLLocation) async {
        let toiletten = (await OrteFeed.shared.imUmkreis(um: standort.coordinate, radiusMeter: 10_000) ?? [])
            .filter { $0.art == .toilette }
            .sorted { ($0.entfernungMeter(von: standort) ?? .infinity) < ($1.entfernungMeter(von: standort) ?? .infinity) }
            .prefix(8)
        guard !toiletten.isEmpty,
              let url = FileManager.default
                .containerURL(forSecurityApplicationGroupIdentifier: gruppe)?
                .appendingPathComponent("naechste-toiletten.json") else { return }
        let cache = Cache(
            standortLat: standort.coordinate.latitude,
            standortLon: standort.coordinate.longitude,
            stand: .now,
            toiletten: toiletten.map { o in
                .init(name: o.name, lat: o.lat, lon: o.lon,
                      kennzeichnungen: o.kennzeichnungen.map(\.text),
                      zeit: o.details.first(where: Oeffnungszeiten.istZeitangabe))
            })
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let daten = try? encoder.encode(cache) {
            try? daten.write(to: url, options: .atomic)
            WidgetCenter.shared.reloadTimelines(ofKind: "ToilettenWidget")
        }
    }
}
