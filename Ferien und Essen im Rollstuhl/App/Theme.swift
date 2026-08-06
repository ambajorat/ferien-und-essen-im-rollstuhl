import SwiftUI

/// Dunkles Theme mit orangem Akzent – passend zu den Websites.
/// Cardo (SIL Open Font License) als gebundelte Schrift für Überschriften:
/// Cardo-Regular.ttf + Cardo-Bold.ttf ins Projekt ziehen und in Info.plist
/// unter "Fonts provided by application" eintragen.
enum Theme {
    static let akzent = Color.orange
    static let hintergrund = Color(red: 0.07, green: 0.07, blue: 0.08)
    static let karte = Color(red: 0.11, green: 0.11, blue: 0.13)

    static func titel(_ groesse: CGFloat = 22) -> Font {
        .custom("Cardo-Bold", size: groesse)
    }
}
