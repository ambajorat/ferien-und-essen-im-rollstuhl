import SwiftUI

/// Unterkunft vorschlagen → Supabase-Tabelle "vorschlaege" (Ferien-Projekt), Status "neu".
/// Der Wochen-Agent verarbeitet den Vorschlag automatisch: URL scrapen, mit Claude
/// bewerten, in die kuratierte Liste importieren und im Digest melden.
struct UnterkunftVorschlagSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var url = ""
    @State private var kommentar = ""
    @State private var einreicher = ""
    @State private var sendet = false
    @State private var danke = false
    @State private var fehler: String?

    /// Grobe Plausibilität: sieht es nach einem Link aus?
    private var linkOk: Bool {
        let u = url.trimmingCharacters(in: .whitespaces).lowercased()
        return u.contains(".") && !u.contains(" ") && u.count >= 6
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Link zur Unterkunft (Website)", text: $url)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text("Unterkunft")
                } footer: {
                    Text("Der Link genügt – Titel und Bewertung werden bei der Prüfung automatisch ergänzt.")
                }
                Section("Warum barrierefrei? (optional)") {
                    TextField("z. B. stufenloser Zugang, rollstuhlgerechtes Bad …",
                              text: $kommentar, axis: .vertical).lineLimit(2...5)
                }
                Section {
                    TextField("Dein Name (optional)", text: $einreicher)
                } footer: {
                    AGBHinweis()
                }
            }
            .navigationTitle("Unterkunft vorschlagen")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(sendet ? "Sendet…" : "Absenden") { absenden() }
                        .disabled(!linkOk || sendet)
                }
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
            }
            .alert("Danke!", isPresented: $danke) {
                Button("OK") { dismiss() }
            } message: {
                Text("Dein Vorschlag wurde eingereicht und wird geprüft.")
            }
            .alert("Nicht gesendet", isPresented: .init(
                get: { fehler != nil }, set: { if !$0 { fehler = nil } })) {
                Button("OK") { fehler = nil }
            } message: { Text(fehler ?? "") }
        }
    }

    private func absenden() {
        Task {
            sendet = true
            defer { sendet = false }
            let v = NeuerUnterkunftVorschlag(
                url: url.trimmingCharacters(in: .whitespaces),
                kommentar: kommentar.nilWennLeer,
                name: einreicher.nilWennLeer)
            do {
                try await SupabaseService.ferien.sende(unterkunftVorschlag: v)
                danke = true
            } catch {
                fehler = "Konnte nicht gesendet werden. Bitte später erneut versuchen."
            }
        }
    }
}
