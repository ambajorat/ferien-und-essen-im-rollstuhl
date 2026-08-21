import SwiftUI
import PhotosUI

/// Nutzer schlägt ein Barrierefreiheits-Detail zu einem bestehenden Restaurant vor
/// – optional mit Fotos als Nachweis. Landet in Tabelle "belege" (freigegeben = false).
struct DetailVorschlagSheet: View {
    var art: BelegArt = .restaurant
    let key: String
    let name: String

    @Environment(\.dismiss) private var dismiss
    @State private var kategorie = "zugang"
    @State private var text = ""
    @State private var einreicher = ""
    @State private var auswahl: [PhotosPickerItem] = []
    @State private var bilder: [UIImage] = []
    @State private var osmFreigabe = false
    @State private var sendet = false
    @State private var danke = false
    @State private var fehler: String?

    private var kategorien: [(schluessel: String, label: String, symbol: String)] { art.kategorien }

    var body: some View {
        NavigationStack {
            Form {
                Section("Worum geht's?") {
                    Picker("Detail", selection: $kategorie) {
                        ForEach(kategorien, id: \.schluessel) { Text($0.label).tag($0.schluessel) }
                    }
                    TextField(art == .restaurant
                              ? "Beschreibung (z. B. „Rampe am Seiteneingang, WC im Erdgeschoss“)"
                              : "Beschreibung (z. B. „Dusche befahrbar, Türen 90 cm, Rampe zur Terrasse“)",
                              text: $text, axis: .vertical)
                        .lineLimit(2...5)
                }

                Section {
                    PhotosPicker(selection: $auswahl, maxSelectionCount: 4, matching: .images) {
                        Label(bilder.isEmpty ? "Fotos auswählen" : "Fotos ändern",
                              systemImage: "photo.on.rectangle.angled")
                    }
                    if !bilder.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(bilder.indices, id: \.self) { i in
                                    Image(uiImage: bilder[i])
                                        .resizable().scaledToFill()
                                        .frame(width: 80, height: 80)
                                        .clipShape(RoundedRectangle(cornerRadius: 8))
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    }
                } header: {
                    Text("Fotos als Nachweis")
                } footer: {
                    Text("Bitte nur eigene Fotos ohne erkennbare Personen. Max. 4 Bilder.")
                }

                if art == .restaurant {   // OSM-Rückspielung gibt es nur für Restaurants
                    Section {
                        Toggle("An OpenStreetMap übermitteln", isOn: $osmFreigabe)
                    } footer: {
                        Text("Nur die Barrierefreiheits-Angabe (kein Foto, kein Name) darf – nach Prüfung – anonym zu OpenStreetMap beitragen (ODbL). So hilft dein Hinweis auch anderen Karten-Apps.")
                    }
                }

                Section {
                    TextField("Dein Name (optional)", text: $einreicher)
                } footer: {
                    AGBHinweis()
                }
            }
            .navigationTitle("Detail vorschlagen")
            .navigationBarTitleDisplayMode(.inline)
            .onChange(of: auswahl) { _, neu in Task { await ladeBilder(neu) } }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(sendet ? "Sendet…" : "Absenden") { Task { await absenden() } }
                        .disabled(sendet || (text.trimmingCharacters(in: .whitespaces).isEmpty && bilder.isEmpty))
                }
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
            }
            .alert("Danke!", isPresented: $danke) {
                Button("OK") { dismiss() }
            } message: {
                Text("Dein Beitrag zu „\(name)“ wurde eingereicht und wird geprüft.")
            }
            .alert("Fehler", isPresented: .constant(fehler != nil)) {
                Button("OK") { fehler = nil }
            } message: { Text(fehler ?? "") }
        }
    }

    private func ladeBilder(_ items: [PhotosPickerItem]) async {
        var geladen: [UIImage] = []
        for item in items {
            if let daten = try? await item.loadTransferable(type: Data.self),
               let bild = UIImage(data: daten) {
                geladen.append(bild.verkleinert())
            }
        }
        bilder = geladen
    }

    private func absenden() async {
        sendet = true
        defer { sendet = false }
        do {
            var urls: [String] = []
            for bild in bilder {
                guard let daten = bild.jpegData(compressionQuality: 0.7) else { continue }
                let url = try await SupabaseService.restaurants.ladeBildHoch(
                    daten, dateiname: "\(UUID().uuidString).jpg")
                urls.append(url.absoluteString)
            }
            let neu = NeuerBeleg(
                restaurant_key: key,
                kategorie: kategorie,
                text: text.nilWennLeer,
                foto_urls: urls.isEmpty ? nil : urls,
                einreicher: einreicher.nilWennLeer,
                osm_freigabe: osmFreigabe)
            try await SupabaseService.restaurants.sende(beleg: neu)
            danke = true
        } catch {
            fehler = "Senden fehlgeschlagen. Bitte Internetverbindung prüfen und erneut versuchen."
        }
    }
}

extension UIImage {
    /// Auf eine maximale Kantenlänge verkleinern (spart Upload/Speicher).
    func verkleinert(maxKante: CGFloat = 1600) -> UIImage {
        let maxDim = max(size.width, size.height)
        guard maxDim > maxKante else { return self }
        let faktor = maxKante / maxDim
        let neu = CGSize(width: size.width * faktor, height: size.height * faktor)
        return UIGraphicsImageRenderer(size: neu).image { _ in
            draw(in: CGRect(origin: .zero, size: neu))
        }
    }
}
