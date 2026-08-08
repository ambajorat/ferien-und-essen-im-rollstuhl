import SwiftUI

struct RootTabView: View {
    @Environment(LocationService.self) private var location

    // Erlaubt beim Entwickeln, direkt auf einem bestimmten Tab zu starten
    // (z.B. `simctl launch --setenv START_TAB 1`). Standard: Essen.
    @State private var auswahl = ProcessInfo.processInfo.environment["START_TAB"].flatMap(Int.init) ?? 0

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
        .task { location.anfordern() }   // Standort direkt beim Start holen
    }
}

/// Impressum, OSM-Attribution (Pflicht!), Datenschutz, Link zum Blog.
struct InfoView: View {
    var body: some View {
        NavigationStack {
            List {
                Section("Über") {
                    Text("Ferien und Essen im Rollstuhl – barrierefreie Restaurants und Ferienunterkünfte, kuratiert von André M. Bajorat.")
                    Link("ploetzlich-querschnitt.de", destination: URL(string: "https://ploetzlich-querschnitt.de")!)
                }
                Section("Datenquellen") {
                    Link("© OpenStreetMap-Mitwirkende", destination: URL(string: "https://www.openstreetmap.org/copyright")!)
                    Text("Restaurant-Daten teilweise live aus OpenStreetMap/Wheelmap (Community-Daten, nicht persönlich geprüft). Alle Angaben ohne Gewähr – im Zweifel vor dem Besuch telefonisch gegenprüfen.")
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
}
