import Foundation

/// Gemeinsames Modell für beide Supabase-Projekte.
/// Restaurants: sofort öffentlich. Ferienhäuser: erst nach Freigabe (freigegeben-Flag).
struct Bewertung: Identifiable, Codable {
    var id: Int?
    var restaurant_key: String?   // Restaurants-Projekt
    var unterkunft_key: String?   // Ferien-Projekt (Spaltenname ggf. anpassen)
    var stadt: String?
    var name: String?
    var sterne: Int
    var kommentar: String?
    var freigegeben: Bool?
    var created_at: String?
}

struct NeueBewertung: Codable {
    var restaurant_key: String?
    var unterkunft_key: String?
    var stadt: String?
    var name: String?
    var sterne: Int
    var kommentar: String?
}

/// Restaurant-Vorschlag (Tabelle vorschlaege, Status "offen").
struct NeuerVorschlag: Codable {
    var name: String
    var stadt: String?
    var adresse: String?
    var lat: Double?
    var lon: Double?
    var zugang: String?
    var wc: String?
    var notiz: String?
    var einreicher: String?
    var osm_freigabe: Bool = false   // Einwilligung: Angabe darf an OSM (ODbL)
}

/// Unterkunfts-Vorschlag → Ferien-Projekt, Tabelle "vorschlaege", Status "neu".
/// Der Wochen-Agent verarbeitet status=neu automatisch: URL scrapen, mit Claude
/// bewerten, importieren und im Digest melden. Unterkünfte sind URL-basiert.
struct NeuerUnterkunftVorschlag: Codable {
    var url: String
    var kommentar: String?      // warum barrierefrei / Hinweise
    var name: String?           // wer vorschlägt (optional)
    var status: String = "neu"
}

/// Meldung unangemessener Inhalte (App-Store-Pflicht bei User-Generated Content).
/// Tabelle "meldungen" in beiden Supabase-Projekten anlegen – siehe README.
/// Referenziert entweder eine Bewertung oder einen Beleg.
struct NeueMeldung: Codable {
    var bewertung_id: Int?
    var beleg_id: Int?
    var grund: String
}
