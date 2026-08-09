import SwiftUI

extension View {
    /// Blendet die Tastatur aus (resignt den aktuellen First Responder).
    /// Nützlich nach „Suchen"/Absenden, damit sie nicht die Ergebnisse verdeckt.
    func tastaturSchliessen() {
        UIApplication.shared.sendAction(
            #selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
}
