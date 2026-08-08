import SwiftUI

/// Entfernungs-Schwelle ab aktuellem Standort: alle / 500 m / 1 / 2 / 5 km.
/// 0 = aus. Nur sinnvoll mit vorhandenem Standort.
struct EntfernungFilter: View {
    @Binding var maxMeter: Double
    var body: some View {
        Picker("Entfernung", selection: $maxMeter) {
            Text("alle").tag(0.0)
            Text("500 m").tag(500.0)
            Text("1 km").tag(1000.0)
            Text("2 km").tag(2000.0)
            Text("5 km").tag(5000.0)
        }
        .pickerStyle(.segmented)
    }
}
