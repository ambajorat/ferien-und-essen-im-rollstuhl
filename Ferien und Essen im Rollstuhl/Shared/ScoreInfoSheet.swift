import SwiftUI

/// Erklärt die 1–10-Bewertung – identisch zur Logik der Website.
struct ScoreInfoSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("Jedes Restaurant bekommt 1–10 Punkte. Ab **6 Punkten** gilt es als geeignet. Ein **–** bedeutet: zu wenig Informationen für eine Bewertung.")
                }
                Section("Der Filter „5+ / 6+ / 7+ / 8+“ über der Liste") {
                    Text("Damit blendest du schwächere Einträge aus: **6+** zeigt nur Orte ab 6 von 10 Punkten, **8+** nur ab 8 und so weiter. **alle** zeigt alles – auch noch unbewertete (**–**).")
                }
                Section("So setzen sich die Punkte zusammen") {
                    punkteZeile("Barrierefreies WC", "bis 4", "voll barrierefrei 4 · eingeschränkt 2")
                    punkteZeile("Stufenloser Zugang", "bis 3", "stufenlos 3 · eingeschränkt 1,5")
                    punkteZeile("Platz zum Sitzen & Rangieren", "bis 2", nil)
                    punkteZeile("Selbst getestet", "bis 1", "von André im Rollstuhl getestet 1 · recherchiert 0,5")
                }
                Section("Farben") {
                    HStack(spacing: 12) { ScoreBadge(score: 8.0); Text("6–10: geeignet") }
                    HStack(spacing: 12) { ScoreBadge(score: 5.0); Text("4–5,5: mit Einschränkungen") }
                    HStack(spacing: 12) { ScoreBadge(score: 2.0); Text("unter 4: schwierig") }
                    HStack(spacing: 12) {
                        ScoreBadge(score: nil as Double?)
                        Text("keine Bewertung – zu wenig Infos")
                    }
                }
                Section("Das kleine Zeichen an den Kartenmarkierungen") {
                    HStack(spacing: 12) {
                        WCPunkt(.gut).accessibilityHidden(true)
                        Text("Toilette barrierefrei oder eingeschränkt nutzbar")
                    }
                    HStack(spacing: 12) {
                        WCPunkt(.schlecht).accessibilityHidden(true)
                        Text("Toilette nicht erreichbar oder unbekannt")
                    }
                }
                Section("Woher die Angaben kommen") {
                    Text("**Selbst getestet:** eigene Erfahrungen von André im Rollstuhl – geprüft auf Zugang, Sitzen und eine erreichbare Toilette.\n\n**Recherchiert:** öffentliche Quellen, nicht persönlich geprüft.\n\n**OpenStreetMap/Wheelmap:** Community-Daten, live geladen – im Zweifel vor dem Besuch telefonisch gegenprüfen.")
                        .font(.callout)
                }
            }
            .navigationTitle("Bewertung erklärt")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } }
            }
        }
    }

    private func punkteZeile(_ titel: String, _ punkte: String, _ detail: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(titel)
                Spacer()
                Text(punkte).bold().foregroundStyle(.secondary)
            }
            if let detail { Text(detail).font(.caption).foregroundStyle(.secondary) }
        }
    }
}
