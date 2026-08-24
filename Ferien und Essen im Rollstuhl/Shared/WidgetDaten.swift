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

            static func aus(_ o: BarriereOrt) -> Ort {
                .init(name: o.name, lat: o.lat, lon: o.lon,
                      kennzeichnungen: o.kennzeichnungen.map(\.text),
                      zeit: o.details.first(where: Oeffnungszeiten.istZeitangabe))
            }
        }
        let standortLat: Double
        let standortLon: Double
        let stand: Date
        let toiletten: [Ort]
        let parkplaetze: [Ort]
    }

    static func aktualisieren(standort: CLLocation) async {
        let orte = await OrteFeed.shared.imUmkreis(um: standort.coordinate, radiusMeter: 10_000) ?? []
        func naechste(_ art: BarriereArt) -> [BarriereOrt] {
            Array(orte.filter { $0.art == art }
                .sorted { ($0.entfernungMeter(von: standort) ?? .infinity) < ($1.entfernungMeter(von: standort) ?? .infinity) }
                .prefix(8))
        }
        let toiletten = naechste(.toilette)
        let parkplaetze = naechste(.parkplatz)
        guard !toiletten.isEmpty || !parkplaetze.isEmpty,
              let url = FileManager.default
                .containerURL(forSecurityApplicationGroupIdentifier: gruppe)?
                .appendingPathComponent("naechste-toiletten.json") else { return }
        let cache = Cache(
            standortLat: standort.coordinate.latitude,
            standortLon: standort.coordinate.longitude,
            stand: .now,
            toiletten: toiletten.map(Cache.Ort.aus),
            parkplaetze: parkplaetze.map(Cache.Ort.aus))
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let daten = try? encoder.encode(cache) {
            try? daten.write(to: url, options: .atomic)
            WidgetCenter.shared.reloadTimelines(ofKind: "ToilettenWidget")
        }
    }
}
