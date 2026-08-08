import SwiftUI

/// Restaurant vorschlagen → Supabase-Tabelle "vorschlaege", Status "offen".
/// André prüft wie gewohnt (täglicher Vorschlags-Check) und gibt frei.
struct VorschlagSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var stadt = ""
    @State private var adresse = ""
    @State private var wc = "unbekannt"
    @State private var zugang = "unbekannt"
    @State private var notiz = ""
    @State private var einreicher = ""
    @State private var osmFreigabe = false
    @State private var sendet = false
    @State private var danke = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Restaurant") {
                    TextField("Name", text: $name)
                    TextField("Stadt", text: $stadt)
                    TextField("Adresse", text: $adresse)
                }
                Section("Barrierefreiheit") {
                    Picker("WC", selection: $wc) {
                        ForEach(["barrierefrei", "eingeschraenkt", "nein", "unbekannt"], id: \.self) { Text($0) }
                    }
                    Picker("Zugang", selection: $zugang) {
                        ForEach(["stufenlos", "eingeschraenkt", "nein", "unbekannt"], id: \.self) { Text($0) }
                    }
                    TextField("Notiz", text: $notiz, axis: .vertical).lineLimit(2...5)
                }
                Section {
                    Toggle("An OpenStreetMap übermitteln", isOn: $osmFreigabe)
                } footer: {
                    Text("Nur die Barrierefreiheits-Angabe (kein Name) darf – nach Prüfung – anonym zu OpenStreetMap beitragen (ODbL). So hilft dein Hinweis auch anderen Karten-Apps.")
                }
                Section {
                    TextField("Dein Name (optional)", text: $einreicher)
                } footer: {
                    AGBHinweis()
                }
            }
            .navigationTitle("Vorschlagen")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(sendet ? "Sendet…" : "Absenden") {
                        Task {
                            sendet = true
                            let v = NeuerVorschlag(
                                name: name, stadt: stadt.nilWennLeer, adresse: adresse.nilWennLeer,
                                lat: nil, lon: nil, zugang: zugang, wc: wc,
                                notiz: notiz.nilWennLeer, einreicher: einreicher.nilWennLeer,
                                osm_freigabe: osmFreigabe)
                            try? await SupabaseService.restaurants.sende(vorschlag: v)
                            danke = true
                        }
                    }
                    .disabled(name.isEmpty || sendet)
                }
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
            }
            .alert("Danke!", isPresented: $danke) {
                Button("OK") { dismiss() }
            } message: { Text("Dein Vorschlag wurde eingereicht und wird geprüft.") }
        }
    }
}
