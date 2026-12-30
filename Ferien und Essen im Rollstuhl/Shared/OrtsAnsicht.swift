import SwiftUI

// MARK: - Karte und Liste zusammen (2.7)

/// Wie Karte und Liste gezeigt werden: zusammen (Standard), nur Liste oder nur Karte.
enum OrtsAnsicht: String, CaseIterable {
    case geteilt, liste, karte

    var naechste: OrtsAnsicht {
        switch self {
        case .geteilt: .liste
        case .liste: .karte
        case .karte: .geteilt
        }
    }
    /// Beschriftung des Knopfs, der AUF diese Ansicht wechselt.
    var knopfText: String {
        switch self {
        case .geteilt: "Karte und Liste zeigen"
        case .liste: "Nur Liste zeigen"
        case .karte: "Nur Karte zeigen"
        }
    }
    var symbol: String {
        switch self {
        case .geteilt: "rectangle.split.1x2"
        case .liste: "list.bullet"
        case .karte: "map"
        }
    }
}

/// Toolbar-Knopf: schaltet reihum Karte + Liste → nur Liste → nur Karte.
struct AnsichtKnopf: View {
    @Binding var ansicht: OrtsAnsicht

    var body: some View {
        Button(ansicht.naechste.knopfText, systemImage: ansicht.naechste.symbol) {
            ansicht = ansicht.naechste
        }
    }
}

/// Karte oben, Liste darunter – oder nur eines von beiden.
struct KarteListeRahmen<Karte: View, Liste: View>: View {
    let ansicht: OrtsAnsicht
    @ViewBuilder var karte: () -> Karte
    @ViewBuilder var liste: () -> Liste

    var body: some View {
        switch ansicht {
        case .liste:
            liste()
        case .karte:
            karte()
        case .geteilt:
            GeometryReader { geo in
                VStack(spacing: Theme.Abstand.s) {
                    karte().frame(height: max(170, geo.size.height * 0.4))
                    liste()
                }
            }
        }
    }
}
