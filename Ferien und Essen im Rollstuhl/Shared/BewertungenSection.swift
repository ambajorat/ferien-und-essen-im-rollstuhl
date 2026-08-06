import SwiftUI

/// Sterne-Bewertungen + Kommentare aus Supabase, mit Abgabe-Formular
/// und Melden-Funktion. Für beide Tabs wiederverwendbar.
struct BewertungenSection: View {
    let supabase: SupabaseService
    let keySpalte: String        // "restaurant_key" oder "unterkunft_key"
    let key: String
    let stadt: String?
    let nurFreigegebene: Bool    // Ferienhäuser: true (Moderationspflicht)

    @State private var bewertungen: [Bewertung] = []
    @State private var zeigeFormular = false
    @State private var ladefehler = false

    var body: some View {
        Section {
            if bewertungen.isEmpty && !ladefehler {
                Text("Noch keine Bewertungen.").foregroundStyle(.secondary)
            }
            ForEach(bewertungen) { b in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Sterne(anzahl: b.sterne)
                        if let name = b.name, !name.isEmpty {
                            Text(name).font(.footnote).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Menu {
                            Button("Inhalt melden", systemImage: "flag") {
                                Task { if let id = b.id {
                                    try? await supabase.melde(bewertungID: id, grund: "In der App gemeldet")
                                }}
                            }
                        } label: {
                            Image(systemName: "ellipsis").foregroundStyle(.secondary)
                        }
                    }
                    if let k = b.kommentar, !k.isEmpty { Text(k).font(.callout) }
                }
            }
            Button("Bewertung schreiben", systemImage: "star") { zeigeFormular = true }
        } header: {
            HStack {
                Text("Bewertungen")
                if !bewertungen.isEmpty {
                    let schnitt = Double(bewertungen.map(\.sterne).reduce(0, +)) / Double(bewertungen.count)
                    Text(String(format: "Ø %.1f (%d)", schnitt, bewertungen.count))
                        .foregroundStyle(.secondary)
                }
            }
        } footer: {
            if nurFreigegebene {
                Text("Neue Bewertungen erscheinen nach Prüfung.")
            }
        }
        .task { await laden() }
        .sheet(isPresented: $zeigeFormular) {
            BewertungFormular { sterne, name, kommentar in
                let neu = NeueBewertung(
                    restaurant_key: keySpalte == "restaurant_key" ? key : nil,
                    unterkunft_key: keySpalte == "unterkunft_key" ? key : nil,
                    stadt: stadt, name: name, sterne: sterne, kommentar: kommentar)
                try await supabase.sende(bewertung: neu)
                await laden()
            }
            .presentationDetents([.medium])
        }
    }

    private func laden() async {
        do {
            bewertungen = try await supabase.bewertungen(
                keySpalte: keySpalte, key: key, nurFreigegebene: nurFreigegebene)
            ladefehler = false
        } catch { ladefehler = true }
    }
}

struct Sterne: View {
    let anzahl: Int
    var body: some View {
        HStack(spacing: 2) {
            ForEach(1...5, id: \.self) { i in
                Image(systemName: i <= anzahl ? "star.fill" : "star")
                    .font(.caption).foregroundStyle(Theme.akzent)
            }
        }
        .accessibilityLabel("\(anzahl) von 5 Sternen")
    }
}

struct BewertungFormular: View {
    var absenden: (Int, String?, String?) async throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var sterne = 4
    @State private var name = ""
    @State private var kommentar = ""
    @State private var sendet = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Sterne", selection: $sterne) {
                        ForEach(1...5, id: \.self) { Text("\($0)").tag($0) }
                    }
                    .pickerStyle(.segmented)
                    TextField("Name (optional)", text: $name)
                    TextField("Kommentar (optional)", text: $kommentar, axis: .vertical)
                        .lineLimit(3...6)
                } footer: {
                    AGBHinweis()
                }
            }
            .navigationTitle("Bewertung")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(sendet ? "Sendet…" : "Absenden") {
                        Task {
                            sendet = true
                            try? await absenden(sterne, name.nilWennLeer, kommentar.nilWennLeer)
                            dismiss()
                        }
                    }
                    .disabled(sendet)
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                }
            }
        }
    }
}
