import SwiftUI

/// EULA / Nutzungsbedingungen – Pflicht für Apps mit Nutzerinhalten
/// (App-Store-Richtlinie 1.2). Enthält: keine Toleranz für anstößige Inhalte,
/// Melde-/Blockier-Möglichkeit, 48-Stunden-Bearbeitung, Kontakt.
struct Nutzungsbedingungen: View {
    var body: some View {
        List {
            Section("Nutzerinhalte") {
                Text("""
                In dieser App kannst du Restaurants und Unterkünfte vorschlagen, \
                Details zur Barrierefreiheit melden, Fotos als Nachweis hochladen \
                und Bewertungen schreiben. Für diese Inhalte gelten verbindliche Regeln.
                """)
            }

            Section("Keine Toleranz für anstößige Inhalte") {
                Text("""
                Es gilt eine Null-Toleranz-Politik gegenüber anstößigen, \
                beleidigenden, diskriminierenden, gewaltverherrlichenden, \
                rechtswidrigen oder belästigenden Inhalten. Wer solche Inhalte \
                einstellt oder andere Nutzer missbräuchlich behandelt, wird \
                gesperrt und die Inhalte werden entfernt.
                """)
            }

            Section("Fotos") {
                Text("""
                Lade nur eigene Fotos hoch, an denen du die Rechte hast. \
                Keine erkennbaren Personen ohne deren Einwilligung, keine \
                urheberrechtlich geschützten Bilder Dritter.
                """)
            }

            Section("Prüfung & Melden") {
                Text("""
                Alle Vorschläge, Fotos und Bewertungen werden vor der \
                Veröffentlichung geprüft. Jeden veröffentlichten Beitrag kannst \
                du über das •••-Menü melden. Gemeldete oder beanstandete Inhalte \
                werden gesichtet und – falls sie gegen diese Regeln verstoßen – \
                innerhalb von 48 Stunden entfernt; missbräuchliche Nutzer werden \
                gesperrt.
                """)
            }

            Section("Beitrag an OpenStreetMap") {
                Text("""
                Wenn du im Formular zustimmst, darf ausschließlich deine \
                Barrierefreiheits-Angabe (z. B. „Zugang stufenlos", „WC \
                barrierefrei") – ohne Namen und ohne Fotos – nach Prüfung anonym \
                zu OpenStreetMap beitragen. Diese Daten stehen dann unter der \
                Open Database License (ODbL) und helfen auch anderen Karten-Apps.
                """)
            }

            Section("Haftung") {
                Text("""
                Angaben zur Barrierefreiheit erfolgen ohne Gewähr. Bitte im \
                Zweifel vor dem Besuch direkt beim Anbieter nachfragen. \
                Ein Teil der Daten stammt aus OpenStreetMap/Wheelmap \
                (Community-Daten, nicht persönlich geprüft).
                """)
            }

            Section("Kontakt") {
                Link("E-Mail an den Betreiber", destination: URL(string: "mailto:\(AppConfig.kontaktEmail)")!)
                Link("barrierefrei-unterwegs.info", destination: URL(string: "https://barrierefrei-unterwegs.info")!)
            }
        }
        .navigationTitle("Nutzungsbedingungen")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Kurzer Hinweis unter Absende-Formularen (mit Link zu den vollen Regeln).
struct AGBHinweis: View {
    @State private var zeigeAGB = false
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Mit dem Absenden akzeptierst du die Nutzungsbedingungen: keine anstößigen Inhalte, nur eigene Fotos. Verstöße werden innerhalb von 48 Stunden entfernt.")
            Button("Nutzungsbedingungen lesen") { zeigeAGB = true }
                .font(.footnote)
        }
        .sheet(isPresented: $zeigeAGB) {
            NavigationStack { Nutzungsbedingungen() }
        }
    }
}
