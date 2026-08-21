import SwiftUI

/// Wofür ein Beleg eingereicht wird – bestimmt Kategorien und Texte.
enum BelegArt {
    case restaurant, unterkunft

    var kategorien: [(schluessel: String, label: String, symbol: String)] {
        switch self {
        case .restaurant: [
            ("zugang", "Zugang / Eingang", "figure.roll"),
            ("wc", "Barrierefreies WC", "toilet"),
            ("platz", "Platz / Rangieren", "arrow.up.left.and.arrow.down.right"),
            ("sonstiges", "Sonstiges", "text.bubble")]
        case .unterkunft: [
            ("zugang", "Zugang / Wege", "figure.roll"),
            ("bad", "Bad & Dusche", "shower"),
            ("innen", "Innenräume / Türbreiten", "door.left.hand.open"),
            ("sonstiges", "Sonstiges", "text.bubble")]
        }
    }
    func label(_ k: String) -> String { kategorien.first { $0.schluessel == k }?.label ?? "Hinweis" }
    func symbol(_ k: String) -> String { kategorien.first { $0.schluessel == k }?.symbol ?? "text.bubble" }
}

/// Zeigt freigegebene Nutzer-Belege (Detail-Angaben + Fotos) zu einem Restaurant
/// oder einer Unterkunft und bietet den Button zum Einreichen eines neuen Belegs.
/// Beide nutzen dieselbe Supabase-Tabelle `belege` (Unterkünfte mit Schlüssel-Präfix).
struct BelegeSection: View {
    var art: BelegArt = .restaurant
    let key: String
    let name: String

    @State private var belege: [Beleg] = []
    @State private var zeigeSheet = false
    @State private var grossesBild: URL?

    var body: some View {
        Section {
            ForEach(belege) { b in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Label(art.label(b.kategorie), systemImage: art.symbol(b.kategorie))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.akzent)
                        Spacer()
                        if let name = b.einreicher, !name.isEmpty {
                            Text(name).font(.caption).foregroundStyle(.secondary)
                        }
                        Menu {
                            Button("Inhalt melden", systemImage: "flag") {
                                Task { if let id = b.id {
                                    try? await SupabaseService.restaurants.melde(
                                        belegID: id, grund: "In der App gemeldet")
                                }}
                            }
                        } label: {
                            Image(systemName: "ellipsis").foregroundStyle(.secondary)
                        }
                    }
                    if let t = b.text, !t.isEmpty { Text(t).font(.callout) }
                    if let urls = b.foto_urls, !urls.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(urls, id: \.self) { s in
                                    if let u = URL(string: s) {
                                        Button { grossesBild = u } label: { miniatur(u) }
                                            .buttonStyle(.plain)
                                    }
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }
                .padding(.vertical, 2)
            }
            Button("Detail vorschlagen / Foto senden", systemImage: "camera") { zeigeSheet = true }
        } header: {
            Text("Nutzer-Belege")
        } footer: {
            Text("Fotos und Angaben von Nutzern als Nachweis der Barrierefreiheit – geprüft vor Veröffentlichung.")
        }
        .task { await laden() }
        .sheet(isPresented: $zeigeSheet, onDismiss: { Task { await laden() } }) {
            DetailVorschlagSheet(art: art, key: key, name: name)
        }
        .sheet(item: $grossesBild) { u in
            NavigationStack {
                AsyncImage(url: u) { img in
                    img.resizable().scaledToFit()
                } placeholder: { ProgressView() }
                .navigationTitle("Foto-Nachweis")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") { grossesBild = nil }
                } }
            }
        }
    }

    private func miniatur(_ u: URL) -> some View {
        AsyncImage(url: u) { img in
            img.resizable().scaledToFill()
        } placeholder: {
            Color.primary.opacity(0.08)
        }
        .frame(width: 120, height: 120)
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private func laden() async {
        belege = (try? await SupabaseService.restaurants.belege(restaurantKey: key)) ?? []
    }
}

// Erlaubt `.sheet(item:)` mit einer URL.
extension URL: @retroactive Identifiable {
    public var id: String { absoluteString }
}
