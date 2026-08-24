import SwiftUI
import CoreSpotlight

struct RootTabView: View {
    @Environment(LocationService.self) private var location

    // Erlaubt beim Entwickeln, direkt auf einem bestimmten Tab zu starten
    // (z.B. `simctl launch --setenv START_TAB 1`). Standard: Essen.
    @State private var auswahl = ProcessInfo.processInfo.environment["START_TAB"].flatMap(Int.init) ?? 0
    /// Punkt 4: fällige WC-Nachfrage nach einem Restaurantbesuch (Route gestartet).
    @State private var nachfrage: BesuchsNachfrage.Besuch?

    var body: some View {
        TabView(selection: $auswahl) {
            RestaurantsView().tag(0)
                .tabItem { Label("Essen", systemImage: "fork.knife") }
            FerienhaeuserView().tag(1)
                .tabItem { Label("Ferien", systemImage: "house.fill") }
            NaeheView().tag(2)
                .tabItem { Label("In der Nähe", systemImage: "figure.roll") }
            InfoView().tag(3)
                .tabItem { Label("Info", systemImage: "info.circle") }
        }
        .task {
            nachfrage = BesuchsNachfrage.shared.faellig()
            location.anfordern()   // Standort direkt beim Start holen
            // Widget „Nächste Toilette" mit frischen Daten versorgen.
            if let standort = await location.aktuellePosition() {
                await WidgetDaten.aktualisieren(standort: standort)
            }
        }
        .bewertungAnfragen()              // dezent um Bewertung bitten (Nutzmomente)
        .onContinueUserActivity(CSSearchableItemActionType) { activity in
            // Spotlight-Treffer: „Bullerei" in der iOS-Suche → direkt ins Detail.
            guard let id = activity.userInfo?[CSSearchableItemActivityIdentifier] as? String else { return }
            let ziel = SpotlightIndex.ziel(aus: id)
            if let r = ziel.restaurantID { SpotlightZiel.shared.restaurantID = r; auswahl = 0 }
            if let u = ziel.unterkunftURL { SpotlightZiel.shared.unterkunftURL = u; auswahl = 1 }
        }
        .alert("Warst du bei „\(nachfrage?.name ?? "")“?",
               isPresented: Binding(get: { nachfrage != nil }, set: { if !$0 { nachfrage = nil } }),
               presenting: nachfrage) { besuch in
            Button("Ja, WC vorhanden") { BesuchsNachfrage.shared.beantworten(besuch, wcVorhanden: true) }
            Button("Nein, kein WC") { BesuchsNachfrage.shared.beantworten(besuch, wcVorhanden: false) }
            Button("Weiß nicht", role: .cancel) { BesuchsNachfrage.shared.verwerfen() }
        } message: { _ in
            Text("Gab es dort ein barrierefreies WC? Deine Antwort hilft allen, die als Nächstes vor der Tür stehen.")
        }
    }
}

/// Impressum, OSM-Attribution (Pflicht!), Datenschutz, Link zum Blog.
struct InfoView: View {
    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("Barrierefrei unterwegs – barrierefreie Restaurants, Unterkünfte, Toiletten und Parkplätze, kuratiert von André M. Bajorat.")
                    Link("ploetzlich-querschnitt.de", destination: URL(string: "https://ploetzlich-querschnitt.de")!)
                    LabeledContent("Version", value: Self.versionsText)
                } header: {
                    Text("Über")
                }
                Section {
                    // Teilen-Sheet mit Text + App-Store-Link (Nachrichten, Mail, WhatsApp …).
                    ShareLink(item: AppConfig.appStoreURL,
                              message: Text(AppConfig.empfehlungsText)) {
                        zeile("App empfehlen", symbol: "square.and.arrow.up")
                    }
                    // Direkt ins Bewertungsformular – requestReview zeigt oft nichts.
                    Link(destination: AppConfig.bewertenURL) {
                        zeile("App bewerten", symbol: "star.fill")
                    }
                } header: {
                    Text("Gefällt dir die App?")
                } footer: {
                    Text("Eine Empfehlung oder Bewertung hilft, dass mehr Menschen im Rollstuhl die App finden. Danke!")
                }
                Section("Datenquellen") {
                    Link("© OpenStreetMap-Mitwirkende", destination: URL(string: "https://www.openstreetmap.org/copyright")!)
                    Text("Restaurants, Toiletten, Parkplätze und Hotels stammen zum großen Teil aus OpenStreetMap/Wheelmap (Community-Daten, nicht persönlich geprüft). Alle Angaben ohne Gewähr – im Zweifel vor dem Besuch telefonisch gegenprüfen.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section("Bewertungen & Vorschläge") {
                    Text("Nutzerinhalte werden vor der Veröffentlichung geprüft. Unangemessene Inhalte kannst du direkt am Eintrag über das •••-Menü melden – sie werden innerhalb von 48 Stunden bearbeitet.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section("Rechtliches") {
                    NavigationLink("Nutzungsbedingungen") { Nutzungsbedingungen() }
                    Link("Kontakt / Missbrauch melden",
                         destination: URL(string: "mailto:\(AppConfig.kontaktEmail)")!)
                }
            }
            .navigationTitle("Info")
        }
    }

    /// „1.5 (8)" aus dem Bundle – für Support-Anfragen („welche Version hast du?").
    static var versionsText: String {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let b = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return "\(v) (\(b))"
    }

    /// Listenzeile mit Symbol und „öffnet extern"-Pfeil (wie in Blase & Darm).
    private func zeile(_ text: String, symbol: String) -> some View {
        HStack {
            Label(text, systemImage: symbol)
            Spacer()
            Image(systemName: "arrow.up.right").font(.caption).foregroundStyle(.tertiary)
        }
    }
}
