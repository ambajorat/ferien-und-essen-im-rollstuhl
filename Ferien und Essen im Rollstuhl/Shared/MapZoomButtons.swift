import SwiftUI

/// Zwei gestapelte +/–-Buttons zum Zoomen einer Karte (unabhängig von Pinch).
struct MapZoomButtons: View {
    var zoomIn: () -> Void
    var zoomOut: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            knopf("plus", "Hineinzoomen", aktion: zoomIn)
            Divider().frame(width: 44)
            knopf("minus", "Herauszoomen", aktion: zoomOut)
        }
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(.primary.opacity(0.12), lineWidth: 1)
        }
        .padding(10)
    }

    private func knopf(_ symbol: String, _ label: String, aktion: @escaping () -> Void) -> some View {
        Button(action: aktion) {
            Image(systemName: symbol)
                .font(.headline.weight(.semibold))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.primary)
        .accessibilityLabel(label)
    }
}
