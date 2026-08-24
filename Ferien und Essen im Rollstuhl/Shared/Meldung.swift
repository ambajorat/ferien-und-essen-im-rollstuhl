import SwiftUI

/// „Problem melden" in den Detailansichten: „Gibt es nicht mehr" / „Angaben
/// stimmen nicht" – landet als offener Vorschlag in Supabase und damit im
/// Review-Tool (Übernehmen/Ablehnen wie Nutzer- und Agent-Vorschläge).
struct MeldenKnopf: View {
    let name: String
    let key: String
    var stadt: String?
    var lat: Double?
    var lon: Double?

    @State private var zeigtDialog = false
    @State private var gesendet = false
    @State private var fehler = false

    var body: some View {
        Button {
            zeigtDialog = true
        } label: {
            if gesendet {
                Label("Danke – wird geprüft", systemImage: "checkmark.circle")
                    .foregroundStyle(.secondary)
            } else {
                Label("Problem melden", systemImage: "exclamationmark.bubble")
            }
        }
        .disabled(gesendet)
        .confirmationDialog("Was stimmt nicht?", isPresented: $zeigtDialog, titleVisibility: .visible) {
            Button("Gibt es nicht mehr") { senden("Gibt es nicht mehr") }
            Button("Barrierefreiheits-Angaben stimmen nicht") { senden("Angaben stimmen nicht") }
            Button("Falsche Adresse/Position") { senden("Falsche Adresse oder Position") }
            Button("Abbrechen", role: .cancel) {}
        }
        .alert("Senden fehlgeschlagen – bitte später erneut versuchen.", isPresented: $fehler) {
            Button("OK") {}
        }
    }

    private func senden(_ grund: String) {
        Task {
            do {
                try await SupabaseService.restaurants.sende(vorschlag: NeuerVorschlag(
                    name: "Meldung: \(name)",
                    stadt: stadt, adresse: nil, lat: lat, lon: lon,
                    zugang: nil, wc: nil,
                    notiz: "MELDUNG aus der App – \(grund). Eintrag: \(key)",
                    einreicher: "App-Meldung"))
                gesendet = true
            } catch { fehler = true }
        }
    }
}

/// Punkt 4: Nach einer gestarteten Route („In Karten öffnen") beim nächsten
/// App-Start kurz nachfragen, ob es ein barrierefreies WC gab – nur bei
/// Einträgen, deren WC-Status unbekannt ist. Ein Tipp → Beleg in Supabase.
@Observable
final class BesuchsNachfrage {
    static let shared = BesuchsNachfrage()
    private static let udKey = "bu_besuch_nachfrage"

    struct Besuch: Codable {
        let key: String
        let name: String
        let zeit: Date
    }

    /// Route gestartet → Besuch vormerken (nur wenn das WC unbekannt ist).
    func merken(restaurant r: Restaurant) {
        guard r.wc == .unbekannt else { return }
        let besuch = Besuch(key: r.id, name: r.name, zeit: .now)
        if let daten = try? JSONEncoder().encode(besuch) {
            UserDefaults.standard.set(daten, forKey: Self.udKey)
        }
    }

    /// Steht eine Nachfrage an? (frühestens 1 h, höchstens 7 Tage nach der Route)
    func faellig() -> Besuch? {
        guard let daten = UserDefaults.standard.data(forKey: Self.udKey),
              let besuch = try? JSONDecoder().decode(Besuch.self, from: daten) else { return nil }
        let alter = Date.now.timeIntervalSince(besuch.zeit)
        if alter > 7 * 86400 { verwerfen(); return nil }
        return alter >= 3600 ? besuch : nil
    }

    func verwerfen() {
        UserDefaults.standard.removeObject(forKey: Self.udKey)
    }

    /// Antwort als Beleg speichern (Kategorie „wc", landet im Review-Tool).
    func beantworten(_ besuch: Besuch, wcVorhanden: Bool) {
        verwerfen()
        Task {
            try? await SupabaseService.restaurants.sende(beleg: NeuerBeleg(
                restaurant_key: besuch.key,
                kategorie: "wc",
                text: "Kurzabfrage nach Besuch: barrierefreies WC \(wcVorhanden ? "vorhanden" : "NICHT vorhanden").",
                foto_urls: nil,
                einreicher: "App-Nachfrage"))
        }
    }
}
