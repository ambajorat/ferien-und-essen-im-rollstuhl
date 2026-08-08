import SwiftUI

/// Score-Schwelle wie auf beiden Websites: alle / 5+ / 6+ / 7+ / 8+.
struct ScoreFilter: View {
    @Binding var schwelle: Int
    var body: some View {
        VStack(spacing: 2) {
            Picker("Score", selection: $schwelle) {
                Text("alle").tag(0)
                ForEach([5, 6, 7, 8], id: \.self) { Text("\($0)+").tag($0) }
            }
            .pickerStyle(.segmented)
            Text("Mindestpunkte (von 10) – „6+“ = ab 6 Punkten")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityHint("Blendet Einträge unterhalb der gewählten Punktzahl aus")
        }
    }
}
