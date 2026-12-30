import SwiftUI

struct RootTabView: View {
    @Environment(LocationService.self) private var location

    // Erlaubt beim Entwickeln, direkt auf einem bestimmten Tab zu starten
    // (z.B. `simctl launch --setenv START_TAB 1`). Standard: Entdecken.
    @State private var auswahl = ProcessInfo.processInfo.environment["START_TAB"].flatMap(Int.init) ?? 0

    var body: some View {
        TabView(selection: $auswahl) {
            // 3.0: „Entdecken" ersetzt die Tabs Essen und In der Nähe, „Gemerkt" ist neu.
            EntdeckenView().tag(0)
                .tabItem { Label("Entdecken", systemImage: "map.fill") }
            FerienhaeuserView().tag(1)
                .tabItem { Label("Ferien", systemImage: "house.fill") }
            BahnhoefeTab().tag(2)
                .tabItem { Label("Bahnhöfe", systemImage: "tram.fill") }
            GemerktView().tag(3)
                .tabItem { Label("Gemerkt", systemImage: "heart.fill") }
            InfoView().tag(4)
                .tabItem { Label("Info", systemImage: "info.circle") }
        }
        .task {
            location.anfordern()   // Standort direkt beim Start holen
            // Widget „Nächste Toilette" mit frischen Daten versorgen.
            if let standort = await location.aktuellePosition() {
                await WidgetDaten.aktualisieren(standort: standort)
            }
        }
        .bewertungAnfragen()              // dezent um Bewertung bitten (Nutzmomente)
    }
}

/// Impressum, OSM-Attribution (Pflicht!), Datenschutz, Link zum Blog.
struct InfoView: View {
    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("Barrierefrei unterwegs – barrierefreie Restaurants, Unterkünfte, Toiletten und Parkplätze, kuratiert von André M. Bajorat.")
                    Link("barrierefrei-unterwegs.info", destination: URL(string: "https://barrierefrei-unterwegs.info")!)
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
                    Text("Live-Aufzugsstatus: Deutsche Bahn (FaSta, CC BY 4.0), BVG Berlin, HVV Hamburg, "
                         + "KVB Köln, MVG München, VGF Frankfurt, BOGESTRA Bochum, brokenlifts.org. "
                         + "Wien: Aufzugsstandorte aus Stadt Wien OGD (ohne Live-Status). "
                         + "Österreich (übrige): Aufzugsstandorte aus OpenStreetMap (ohne Live-Status). "
                         + "Schweiz: Rollstuhl-Zugänglichkeit pro Bahnhof aus der offiziellen "
                         + "BehiG-Bestandsaufnahme der SBB (autonom / mit Assistenz / nicht "
                         + "barrierefrei); Aufzugsstandorte aus OpenStreetMap – Live-"
                         + "Aufzugsstatus für die Schweiz aktuell nicht öffentlich verfügbar.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section("Bahnreisen") {
                    Link("Fahrplandaten: Transitous und Quellen", destination: ReiseAPI.quellen)
                    Text("Verbindungen kommen von Transitous, einem gemeinschaftlich betriebenen Dienst. Start und Ziel deiner Suche werden dafür dorthin übertragen.")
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
