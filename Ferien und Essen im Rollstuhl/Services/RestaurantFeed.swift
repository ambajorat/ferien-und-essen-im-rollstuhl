import Foundation

/// Vorgebackene „Essen"-Restaurants (bundesweit, barrierefrei getaggt): einmal
/// laden (mit Offline-Cache), dann die Stadt-/Adress-BBox lokal filtern. Ersetzt
/// die langsame Live-Overpass-Abfrage für den Standardfall; Overpass bleibt
/// Fallback (Feed nicht erreichbar) bzw. Pflicht für „auch ungeprüfte"
/// (ungetaggte Orte fehlen im Feed).
actor RestaurantFeed {
    static let shared = RestaurantFeed()
    private var geladen: [Restaurant]?

    /// Alle Restaurants (Session-Cache). nil, wenn der Feed nicht geladen werden konnte.
    func alle() async -> [Restaurant]? {
        if let geladen { return geladen }
        if let liste = try? await CuratedDataService.barrierefreieRestaurants() {
            geladen = liste
            return liste
        }
        return nil
    }

    /// Restaurants innerhalb einer BBox – oder nil, wenn der Feed nicht verfügbar ist.
    func imBBox(_ b: (s: Double, w: Double, n: Double, o: Double)) async -> [Restaurant]? {
        guard let alle = await alle() else { return nil }
        return alle.filter { $0.lat >= b.s && $0.lat <= b.n && $0.lon >= b.w && $0.lon <= b.o }
    }
}
