import SwiftUI

// MARK: - Eignung in Worten (2.6)

/// Kleine Pille, die EIN Merkmal in Worten nennt („Zugang stufenlos", „kein Rolli-WC").
/// Farbe ist nur Zusatz – die Aussage steht im Text.
struct EignungsPille: View {
    enum Stand { case gut, mittel, schlecht, unbekannt }
    let text: String
    let stand: Stand

    var body: some View {
        Text(text)
            .font(.caption.weight(.medium))
            .lineLimit(1)
            .padding(.horizontal, Theme.Abstand.s).padding(.vertical, 3)
            .foregroundStyle(vordergrund)
            .background(hintergrund, in: Capsule())
            .overlay {
                if stand == .unbekannt {
                    Capsule().strokeBorder(Color.primary.opacity(0.25), lineWidth: 1)
                }
            }
    }

    private var vordergrund: Color {
        switch stand {
        case .gut: Theme.Eignung.gut
        case .mittel: Theme.Eignung.mittel
        case .schlecht, .unbekannt: Color.secondary
        }
    }
    private var hintergrund: Color {
        switch stand {
        case .gut: Theme.Eignung.gut.opacity(0.18)
        case .mittel: Theme.Eignung.mittel.opacity(0.18)
        case .schlecht: Color.primary.opacity(0.10)
        case .unbekannt: Color.clear
        }
    }
}

/// Die Merkmale eines Restaurants als Pillen: Zugang, WC, Platz.
/// Nebeneinander, wenn es passt – sonst untereinander (schmale Geräte, große Schrift).
struct EignungsPillenZeile: View {
    let restaurant: Restaurant

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Theme.Abstand.xs + 2) { pillen }
            VStack(alignment: .leading, spacing: Theme.Abstand.xs) { pillen }
        }
    }

    @ViewBuilder private var pillen: some View {
        ForEach(restaurant.eignungsMerkmale) { EignungsPille(text: $0.text, stand: $0.stand) }
    }
}

struct EignungsMerkmal: Identifiable {
    let text: String
    let stand: EignungsPille.Stand
    var id: String { text }
}

extension Restaurant {
    /// Zugang und WC immer, Platz nur wenn bekannt.
    var eignungsMerkmale: [EignungsMerkmal] {
        var liste: [EignungsMerkmal] = []
        switch zugang {
        case .stufenlos: liste.append(.init(text: "Zugang stufenlos", stand: .gut))
        case .eingeschraenkt: liste.append(.init(text: "Zugang eingeschränkt", stand: .mittel))
        case .nein: liste.append(.init(text: "nicht stufenlos", stand: .schlecht))
        case .unbekannt: liste.append(.init(text: "Zugang unklar", stand: .unbekannt))
        }
        switch wc {
        case .barrierefrei: liste.append(.init(text: "Rolli-WC", stand: .gut))
        case .eingeschraenkt: liste.append(.init(text: "WC eingeschränkt", stand: .mittel))
        case .nein: liste.append(.init(text: "kein Rolli-WC", stand: .schlecht))
        case .unbekannt: liste.append(.init(text: "WC unklar", stand: .unbekannt))
        }
        if let platz {
            liste.append(.init(text: platz ? "viel Platz" : "wenig Platz", stand: platz ? .gut : .schlecht))
        }
        return liste
    }
}
