import SwiftUI

/// Unterkunft vorschlagen → Supabase-Tabelle "unterkunft_vorschlaege" (Ferien-Projekt),
/// Status "offen". André prüft und übernimmt geeignete in die kuratierte Liste.
struct UnterkunftVorschlagSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var url = ""
    @State private var titel = ""
    @State private var region = ""
    @State private var notiz = ""
    @State private var einreicher = ""
    @State private var sendet = false
    @State private var danke = false
    @State private var fehler: String?

    /// Grobe Plausibilität: sieht es nach einem Link aus?
    private var linkOk: Bool {
        let u = url.trimmingCharacters(in: .whitespaces).lowercased()
        return u.contains(".") && (u.hasPrefix("http") || !u.contains(" "))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Unterkunft") {
                    TextField("Link zur Unterkunft (Website)", text: $url)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("Name/Titel", text: $titel)
                    TextField("Region (z. B. Ostsee, Allgäu)", text: $region)
                }
                Section {
                    TextField("Warum barrierefrei? Hinweise zur Zugänglichkeit",
                              text: $notiz, axis: .vertical).lineLimit(2...5)
                } header: {
                    Text("Barrierefreiheit")
                } footer: {
                    Text("Kurz beschreiben, was die Unterkunft rollstuhlgerecht macht – das hilft bei der Prüfung.")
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
                        .disabled(titel.isEmpty || !linkOk || sendet)
                }
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
            }
            .alert("Danke!", isPresented: $danke) {
                Button("OK") { dismiss() }
            } message: { Text("Dein Vorschlag wurde eingereicht und wird geprüft.") }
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
                titel: titel.trimmingCharacters(in: .whitespaces),
                region: region.nilWennLeer,
                notiz: notiz.nilWennLeer,
                einreicher: einreicher.nilWennLeer)
            do {
                try await SupabaseService.ferien.sende(unterkunftVorschlag: v)
                danke = true
            } catch {
                fehler = "Konnte nicht gesendet werden. Bitte später erneut versuchen."
            }
        }
    }
}
