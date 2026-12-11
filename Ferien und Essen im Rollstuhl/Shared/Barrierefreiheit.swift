import SwiftUI

// MARK: - Barrierefreiheit (2.5)

/// WC-Punkt neben Restaurants: Form UND Farbe (Haken / Kreuz / Fragezeichen),
/// damit die Aussage nicht allein an Rot/Grün hängt (Rot-Grün-Schwäche).
struct WCPunkt: View {
    enum Stand { case gut, schlecht, unbekannt }
    let stand: Stand
    @ScaledMetric(relativeTo: .caption) private var groesse: CGFloat = 12

    init(_ stand: Stand) { self.stand = stand }
    init(score: Double?, istGruen: Bool) {
        self.stand = score == nil ? .unbekannt : (istGruen ? .gut : .schlecht)
    }

    var body: some View {
        Image(systemName: symbol)
            .resizable()
            .scaledToFit()
            .frame(width: groesse, height: groesse)
            .symbolRenderingMode(.palette)
            .foregroundStyle(.white, farbe)
            .accessibilityLabel(text)
    }

    var text: String {
        switch stand {
        case .gut: "Toilette barrierefrei oder eingeschränkt"
        case .schlecht: "Toilette nicht erreichbar oder unbekannt"
        case .unbekannt: "Barrierefreiheit unbekannt"
        }
    }
    private var symbol: String {
        switch stand {
        case .gut: "checkmark.circle.fill"
        case .schlecht: "xmark.circle.fill"
        case .unbekannt: "questionmark.circle.fill"
        }
    }
    private var farbe: Color {
        switch stand {
        case .gut: .green
        case .schlecht: .red
        case .unbekannt: .gray
        }
    }
}

/// Animation nur, wenn „Bewegung reduzieren“ aus ist.
func sanft(_ animation: Animation) -> Animation? {
    UIAccessibility.isReduceMotionEnabled ? nil : animation
}
