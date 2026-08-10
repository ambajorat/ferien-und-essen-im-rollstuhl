import SwiftUI

/// Umkreis-Auswahl als Menü-Chip (statt 5-Segment-Zeile) – appweit einheitlich.
/// Nutzt dieselben Chip-Bausteine wie die übrigen Filter.
struct UmkreisChip: View {
    @Binding var maxMeter: Double

    var body: some View {
        FilterMenuChip(symbol: "scope", text: text, aktiv: maxMeter > 0) {
            Picker("Umkreis", selection: $maxMeter) {
                Text("alle").tag(0.0)
                Text("500 m").tag(500.0)
                Text("1 km").tag(1000.0)
                Text("2 km").tag(2000.0)
                Text("5 km").tag(5000.0)
            }
        }
        .accessibilityLabel("Umkreis wählen")
    }

    private var text: String {
        switch maxMeter {
        case 0: "Umkreis"
        case ..<1000: "\(Int(maxMeter)) m"
        default: "\(Int(maxMeter / 1000)) km"
        }
    }
}
