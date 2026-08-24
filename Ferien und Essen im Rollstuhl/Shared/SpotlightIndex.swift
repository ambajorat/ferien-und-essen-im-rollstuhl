import Foundation
import CoreSpotlight
import UniformTypeIdentifiers

/// Kuratierte Läden und die Merkliste in die iOS-Suche (Spotlight): „Bullerei"
/// tippen → App öffnet direkt das Detail. Bewusst NICHT der ganze OSM-Bestand
/// (84.000 Einträge wären nur Rauschen im Systemindex).
enum SpotlightIndex {
    private static let domainKuratiert = "kuratiert"
    private static let domainMerkliste = "merkliste"

    /// Spotlight-Treffer → Ziel in der App (RootTabView wertet das aus).
    static func ziel(aus activityID: String) -> (restaurantID: String?, unterkunftURL: String?) {
        if activityID.hasPrefix("restaurant:") {
            return (String(activityID.dropFirst("restaurant:".count)), nil)
        }
        if activityID.hasPrefix("unterkunft:") {
            return (nil, String(activityID.dropFirst("unterkunft:".count)))
        }
        return (nil, nil)
    }

    /// Kuratierte Hamburg-Liste indexieren (einmal pro Start, nach dem Laden).
    static func indexiere(kuratierte: [Restaurant]) {
        let items = kuratierte.map { item(restaurant: $0, domain: domainKuratiert) }
        ersetze(domain: domainKuratiert, mit: items)
    }

    /// Merkliste (Restaurants + Unterkünfte) neu indexieren – nach jedem Herz-Tipp.
    static func indexiereMerkliste(unterkuenfte alle: [Unterkunft] = []) {
        let m = Merkliste.shared
        var items = m.restaurants.map { item(restaurant: $0, domain: domainMerkliste) }
        items += alle.filter { m.istGemerkt($0) }.map { u in
            let a = CSSearchableItemAttributeSet(contentType: .item)
            a.title = u.titel
            a.contentDescription = ["Unterkunft", u.region, "auf der Merkliste"]
                .compactMap { $0 }.joined(separator: " · ")
            a.keywords = ["barrierefrei", "Rollstuhl", "Ferien", u.region].compactMap { $0 }
            if let lat = u.lat, let lon = u.lon {
                a.latitude = NSNumber(value: lat); a.longitude = NSNumber(value: lon)
                a.supportsNavigation = true
            }
            return CSSearchableItem(uniqueIdentifier: "unterkunft:\(u.url)",
                                    domainIdentifier: domainMerkliste, attributeSet: a)
        }
        ersetze(domain: domainMerkliste, mit: items)
    }

    private static func item(restaurant r: Restaurant, domain: String) -> CSSearchableItem {
        let a = CSSearchableItemAttributeSet(contentType: .item)
        a.title = r.name
        var teile = ["Restaurant"]
        if let d = r.district { teile.append(d) } else { teile.append(r.stadt) }
        if let s = r.score {
            teile.append(s.truncatingRemainder(dividingBy: 1) == 0
                         ? "\(Int(s)) von 10 Punkten"
                         : String(format: "%.1f von 10 Punkten", locale: Locale(identifier: "de_DE"), s))
        }
        if r.wc == .barrierefrei { teile.append("Rollstuhl-WC") }
        a.contentDescription = teile.joined(separator: " · ")
        a.keywords = ["barrierefrei", "Rollstuhl", "Restaurant", r.stadt]
        a.latitude = NSNumber(value: r.lat); a.longitude = NSNumber(value: r.lon)
        a.supportsNavigation = true
        return CSSearchableItem(uniqueIdentifier: "restaurant:\(r.id)",
                                domainIdentifier: domain, attributeSet: a)
    }

    /// Domain komplett ersetzen (löschen + neu einspielen) – idempotent, kein Drift.
    private static func ersetze(domain: String, mit items: [CSSearchableItem]) {
        let index = CSSearchableIndex.default()
        index.deleteSearchableItems(withDomainIdentifiers: [domain]) { _ in
            guard !items.isEmpty else { return }
            index.indexSearchableItems(items) { fehler in
                if let fehler { print("Spotlight: \(fehler.localizedDescription)") }
            }
        }
    }
}

/// Ziel eines Spotlight-Treffers – RootTabView setzt es, die Tabs lösen es auf.
@Observable
final class SpotlightZiel {
    static let shared = SpotlightZiel()
    var restaurantID: String?
    var unterkunftURL: String?
}
