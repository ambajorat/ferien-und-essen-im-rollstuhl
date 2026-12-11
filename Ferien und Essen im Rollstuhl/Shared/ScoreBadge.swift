import SwiftUI

struct ScoreBadge: View {
    let score: Double?
    @ScaledMetric(relativeTo: .subheadline) private var groesse: CGFloat = 36

    init(score: Double?) { self.score = score }
    init(score: Int?) { self.score = score.map(Double.init) }

    var body: some View {
        Text(text)
            .font(.system(.subheadline, design: .rounded, weight: .bold))
            .frame(width: min(groesse, 56), height: min(groesse, 56))
            .background(farbe, in: Circle())
            .foregroundStyle(.black)
            .minimumScaleFactor(0.7)
            .accessibilityLabel(score.map { _ in "Bewertung \(text) von 10" } ?? "Keine Bewertung – zu wenig Informationen")
    }
    private var text: String {
        guard let score else { return "–" }
        return score.truncatingRemainder(dividingBy: 1) == 0
            ? String(Int(score))
            : String(format: "%.1f", locale: Locale(identifier: "de_DE"), score)
    }
    private var farbe: Color {
        guard let score else { return .gray.opacity(0.5) }
        return score >= 6 ? .green : (score >= 4 ? .yellow : .orange)
    }
}
