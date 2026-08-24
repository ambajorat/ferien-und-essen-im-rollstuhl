import SwiftUI

/// Merkliste („Favoriten") – lokal in UserDefaults, kein Konto nötig.
/// Restaurants werden komplett gespeichert (damit die Merkliste auch Läden aus
/// anderen Städten zeigt, ohne dort erst zu suchen); Unterkünfte per URL, weil
/// der Ferien-Feed ohnehin komplett geladen ist.
@Observable
final class Merkliste {
    static let shared = Merkliste()
    private static let restaurantsKey = "bu_merk_restaurants_v2"
    private static let unterkuenfteKey = "bu_merk_unterkuenfte"

    private(set) var restaurants: [Restaurant] = {
        guard let d = UserDefaults.standard.data(forKey: Merkliste.restaurantsKey),
              let liste = try? JSONDecoder().decode([Restaurant].self, from: d) else { return [] }
        return liste
    }()
    private(set) var unterkuenfte: Set<String> =
        Set(UserDefaults.standard.stringArray(forKey: Merkliste.unterkuenfteKey) ?? [])

    var istLeer: Bool { restaurants.isEmpty && unterkuenfte.isEmpty }

    func istGemerkt(_ r: Restaurant) -> Bool { restaurants.contains { $0.id == r.id } }
    func istGemerkt(_ u: Unterkunft) -> Bool { unterkuenfte.contains(u.url) }

    func umschalten(_ r: Restaurant) {
        if let i = restaurants.firstIndex(where: { $0.id == r.id }) { restaurants.remove(at: i) }
        else { restaurants.insert(r, at: 0) }
        if let d = try? JSONEncoder().encode(restaurants) {
            UserDefaults.standard.set(d, forKey: Self.restaurantsKey)
        }
        Task { await SpotlightIndex.indexiereMerkliste(unterkuenfte: (try? CuratedDataService.unterkuenfte()) ?? []) }
    }

    func umschalten(_ u: Unterkunft) {
        if unterkuenfte.contains(u.url) { unterkuenfte.remove(u.url) } else { unterkuenfte.insert(u.url) }
        UserDefaults.standard.set(Array(unterkuenfte), forKey: Self.unterkuenfteKey)
        Task { await SpotlightIndex.indexiereMerkliste(unterkuenfte: (try? CuratedDataService.unterkuenfte()) ?? []) }
    }
}

/// Herz-Knopf für Toolbar/Zeilen – gleicher Look überall.
struct MerkenButton: View {
    let gemerkt: Bool
    let aktion: () -> Void

    var body: some View {
        Button(action: aktion) {
            Image(systemName: gemerkt ? "heart.fill" : "heart")
                .foregroundStyle(gemerkt ? Color.red : Theme.akzent)
        }
        .accessibilityLabel(gemerkt ? "Von der Merkliste entfernen" : "Auf die Merkliste setzen")
    }
}
