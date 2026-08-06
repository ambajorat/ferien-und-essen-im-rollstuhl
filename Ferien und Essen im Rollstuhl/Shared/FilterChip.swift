import SwiftUI

/// Einheitliches Filter-Chip-Aussehen für die ganze App.
/// Aktiv = gefülltes Orange mit dunkler Schrift (hoher Kontrast),
/// inaktiv = dezent gefüllt mit feiner Kontur. Optional mit Chevron (Menü).
struct FilterChipLabel: View {
    let symbol: String
    let text: String
    var aktiv: Bool
    var istMenu: Bool = false

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.footnote.weight(.semibold))
            Text(text)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
            if istMenu {
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.bold))
                    .opacity(0.6)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .foregroundStyle(aktiv ? Color.black : Color.primary)
        .background {
            Capsule(style: .continuous)
                .fill(aktiv ? AnyShapeStyle(Theme.akzent) : AnyShapeStyle(.thinMaterial))
        }
        .overlay {
            Capsule(style: .continuous)
                .strokeBorder(aktiv ? Color.clear : Color.primary.opacity(0.12), lineWidth: 1)
        }
        .contentShape(Capsule(style: .continuous))
    }
}

/// Menü-Chip: tippbares Chip, das ein Auswahlmenü öffnet.
struct FilterMenuChip<Inhalt: View>: View {
    let symbol: String
    let text: String
    var aktiv: Bool
    @ViewBuilder var menu: () -> Inhalt

    var body: some View {
        Menu {
            menu()
        } label: {
            FilterChipLabel(symbol: symbol, text: text, aktiv: aktiv, istMenu: true)
        }
        .buttonStyle(.plain)
    }
}

/// Umschalt-Chip: an/aus.
struct FilterToggleChip: View {
    let symbol: String
    let text: String
    @Binding var an: Bool

    var body: some View {
        Button {
            an.toggle()
        } label: {
            FilterChipLabel(symbol: an ? "checkmark" : symbol, text: text, aktiv: an)
        }
        .buttonStyle(.plain)
    }
}
