import Foundation
import CoreLocation

/// Vorgebackene „In der Nähe"-POIs: einmal laden (mit Offline-Cache), dann den
/// Umkreis lokal filtern. Ersetzt die langsame Live-Overpass-Abfrage; Overpass
/// bleibt nur Fallback (siehe NaeheModel), falls der Feed (noch) nicht erreichbar ist.
actor OrteFeed {
    static let shared = OrteFeed()
    private var geladen: [BarriereOrt]?

    /// Alle POIs (Session-Cache). nil, wenn der Feed nicht geladen werden konnte.
    func alle() async -> [BarriereOrt]? {
        if let geladen { return geladen }
        if let orte = try? await CuratedDataService.barrierefreieOrte() {
            geladen = orte
            return orte
        }
        return nil
    }

    /// POIs im Umkreis um einen Punkt – oder nil, wenn der Feed nicht verfügbar ist.
    func imUmkreis(um zentrum: CLLocationCoordinate2D, radiusMeter: Double) async -> [BarriereOrt]? {
        guard let alle = await alle() else { return nil }
        let z = CLLocation(latitude: zentrum.latitude, longitude: zentrum.longitude)
        return alle.filter {
            (($0.entfernungMeter(von: z)) ?? .greatestFiniteMagnitude) <= radiusMeter
        }
    }
}
