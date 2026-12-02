import Foundation

// `nonisolated`, damit die Konstanten aus jeder Isolation gelesen werden können
// (u.a. aus dem `NominatimService`-Actor) – sonst Fehler im Swift-6-Modus.
enum AppConfig {
    // MARK: Kuratierte Daten (GitHub Pages)
    /// Voraussetzung: Hamburg-Daten aus index.html in hamburg.json auslagern (siehe README).
    nonisolated static let hamburgJSON = URL(string: "https://restaurants.ploetzlich-querschnitt.de/hamburg.json")!
    /// Voraussetzung: Agent exportiert unterkuenfte.json (siehe Backend/export_unterkuenfte.py).
    nonisolated static let unterkuenfteJSON = URL(string: "https://ferienhaeuser.ploetzlich-querschnitt.de/unterkuenfte.json")!
    /// „In der Nähe"-POIs (Toiletten/Parkplätze/Hotels), wöchentlich vorgebacken
    /// (Backend/poi_export.py). App lädt einmal + filtert Umkreis lokal; Overpass nur Fallback.
    nonisolated static let orteJSON = URL(string: "https://ferienhaeuser.ploetzlich-querschnitt.de/barrierefreie-orte.json")!
    /// Sportstätten mit Rollstuhl-Angabe – EIGENE Datei (Backend/sport_export.py), damit
    /// ältere App-Versionen mit strikt dekodierter Orte-Datei nicht an `art: sport` scheitern.
    nonisolated static let sportJSON = URL(string: "https://ferienhaeuser.ploetzlich-querschnitt.de/barrierefreie-sport.json")!
    /// „Essen"-Restaurants (bundesweit, barrierefrei getaggt), wöchentlich vorgebacken
    /// (Backend/restaurant_export.py). App lädt einmal + filtert Umkreis lokal; Overpass
    /// nur Fallback bzw. für „auch ungeprüfte" (ungetaggte Orte fehlen im Feed).
    nonisolated static let restaurantsJSON = URL(string: "https://restaurants.ploetzlich-querschnitt.de/barrierefreie-restaurants.json")!

    // MARK: Supabase – Restaurants
    nonisolated static let restaurantsSupabaseURL = URL(string: "https://kkbkwsqbvjlhigperygi.supabase.co")!
    nonisolated static let restaurantsAnonKey = "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6ImtrYmt3c3FidmpsaGlncGVyeWdpIiwicm9sZSI6ImFub24iLCJpYXQiOjE3ODQxMjk0NDgsImV4cCI6MjA5OTcwNTQ0OH0.WDRom8mUmjvUyOZLRUOlnwz2rsk57aq4Baojtwf_Q2U";

    // MARK: Supabase – Ferienhäuser (EU/Frankfurt, eigenes Projekt)
    nonisolated static let ferienSupabaseURL = URL(string: "https://rtioudsicbzlhmwdxdtz.supabase.co")!
    nonisolated static let ferienAnonKey = "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InJ0aW91ZHNpY2J6bGhtd2R4ZHR6Iiwicm9sZSI6ImFub24iLCJpYXQiOjE3ODQxMTM2MTIsImV4cCI6MjA5OTY4OTYxMn0.6nc3vZ7qkYiaUBjumUPW1b9gmkTyLMCx2JICvrbedgc"

    // MARK: Nominatim-Policy: eigener User-Agent, max ~1 Anfrage/s
    nonisolated static let userAgent = "FerienUndEssenImRollstuhl/1.0 (ploetzlich-querschnitt.de)"

    // MARK: Kontakt für Nutzerinhalte-Meldungen (App-Store-Pflicht bei UGC)
    /// TODO: ggf. auf eine dedizierte Support-Adresse ändern.
    nonisolated static let kontaktEmail = "b@jorat.de"

    // MARK: App Store (Empfehlen & Bewerten)
    nonisolated static let appStoreID = "6799751232"
    nonisolated static let appStoreURL = URL(string: "https://apps.apple.com/de/app/barrierefrei-unterwegs/id6799751232")!
    /// Springt direkt ins Bewertungsformular (requestReview ist von Apple gedrosselt).
    nonisolated static let bewertenURL = URL(string: "https://apps.apple.com/app/id6799751232?action=write-review")!
    nonisolated static let empfehlungsText = "Barrierefrei unterwegs – die App für barrierefreie Restaurants, Unterkünfte, Toiletten und Parkplätze. Kostenlos für iPhone & iPad:"

    /// Umwegfaktor & Tempo für Fahrzeit-Schätzung (wie auf der Website)
    nonisolated static let umwegfaktor = 1.3
    nonisolated static let durchschnittKmh = 90.0
}
