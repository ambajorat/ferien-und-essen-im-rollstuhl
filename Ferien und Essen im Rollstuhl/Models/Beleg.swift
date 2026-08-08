import Foundation

/// Nutzer-Beleg zu einem bestehenden Restaurant: Detail-Angabe (Kategorie + Text)
/// plus Foto-Nachweise. Erst nach Freigabe öffentlich sichtbar (wie Bewertungen).
struct Beleg: Identifiable, Codable {
    var id: Int?
    var restaurant_key: String
    var kategorie: String        // "zugang" | "wc" | "platz" | "sonstiges"
    var text: String?
    var foto_urls: [String]?
    var einreicher: String?
    var freigegeben: Bool?
    var created_at: String?
}

struct NeuerBeleg: Codable {
    var restaurant_key: String
    var kategorie: String
    var text: String?
    var foto_urls: [String]?
    var einreicher: String?
    var osm_freigabe: Bool = false   // Einwilligung: Angabe darf an OSM (ODbL)
}
