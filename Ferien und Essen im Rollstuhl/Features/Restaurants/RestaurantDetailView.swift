import SwiftUI
import MapKit

/// Detailseite (2.6): Karte oben, Route und Merken als Knöpfe, Bewertung aufgeschlüsselt.
struct RestaurantDetailView: View {
    let restaurant: Restaurant
    @State private var zeigtScoreInfo = false

    private var gemerkt: Bool { Merkliste.shared.istGemerkt(restaurant) }

    var body: some View {
        List {
            Section {
                Map(initialPosition: .region(MKCoordinateRegion(
                    center: restaurant.koordinate, latitudinalMeters: 600, longitudinalMeters: 600))) {
                    Marker(restaurant.name, systemImage: "fork.knife", coordinate: restaurant.koordinate)
                        .tint(Theme.akzent)
                }
                .frame(height: 170)
                .listRowInsets(EdgeInsets())
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }

            Section {
                VStack(alignment: .leading, spacing: Theme.Abstand.xs) {
                    Text(restaurant.name).font(Theme.titel(26))
                    Text(ortsZeile).font(.subheadline).foregroundStyle(.secondary)
                    if let offen = restaurant.offenJetzt {
                        Text(offen ? "Jetzt geöffnet" : "Jetzt geschlossen")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(offen ? Color.green : Color.secondary)
                    }
                }
                .listRowSeparator(.hidden)
                if let notiz = restaurant.notiz { Text(notiz).font(.callout) }
                HStack(spacing: Theme.Abstand.s) {
                    Button(action: routeOeffnen) {
                        Label("Route", systemImage: "arrow.triangle.turn.up.right.diamond.fill")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.akzent)
                    .foregroundStyle(.black)

                    Button {
                        Merkliste.shared.umschalten(restaurant)
                    } label: {
                        Label(gemerkt ? "Gemerkt" : "Merken", systemImage: gemerkt ? "heart.fill" : "heart")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityLabel(gemerkt ? "Von der Merkliste entfernen" : "Auf die Merkliste setzen")
                }
            }

            Section {
                HStack(spacing: Theme.Abstand.m) {
                    ScoreBadge(score: restaurant.score)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(urteil).font(.headline)
                        Text(restaurant.quelle.label).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                .accessibilityElement(children: .combine)
                PunkteBalken(titel: "Rolli-WC", wert: text(wc: restaurant.wc),
                             anteil: anteil(wc: restaurant.wc), maximum: 4)
                PunkteBalken(titel: "Zugang", wert: text(zugang: restaurant.zugang),
                             anteil: anteil(zugang: restaurant.zugang), maximum: 3)
                PunkteBalken(titel: "Platz",
                             wert: restaurant.platz == true ? "genug zum Rangieren"
                                 : restaurant.platz == false ? "eng" : "unbekannt",
                             anteil: restaurant.platz == true ? 1 : 0, maximum: 2)
                PunkteBalken(titel: "Selbst getestet",
                             wert: restaurant.quelle == .selbstGetestet ? "ja"
                                 : restaurant.quelle == .recherchiert ? "recherchiert" : "nein",
                             anteil: restaurant.quelle == .selbstGetestet ? 1
                                 : restaurant.quelle == .recherchiert ? 0.5 : 0, maximum: 1)
                Button("So entsteht die Bewertung", systemImage: "questionmark.circle") {
                    zeigtScoreInfo = true
                }
            } header: {
                Text("Barrierefreiheit")
            }

            if let oz = restaurant.oeffnungszeiten {
                Section("Öffnungszeiten") {
                    Text(Oeffnungszeiten.lesbar(oz))
                }
            }

            BelegeSection(key: restaurant.id, name: restaurant.name)

            BewertungenSection(
                supabase: .restaurants,
                keySpalte: "restaurant_key",
                key: restaurant.id,
                stadt: restaurant.stadt,
                nurFreigegebene: true)   // UGC-Moderation: erst nach Freigabe sichtbar
        }
        .navigationTitle(restaurant.name)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $zeigtScoreInfo) { ScoreInfoSheet() }
        .onAppear { Nutzmomente.shared.zaehlen() }   // Detail geöffnet = App hat geholfen
    }

    /// „Straße 1 · Stadtteil" – was davon bekannt ist, sonst die Stadt.
    private var ortsZeile: String {
        let teile = [restaurant.adresse, restaurant.district].compactMap { $0 }.filter { !$0.isEmpty }
        return teile.isEmpty ? restaurant.stadt : teile.joined(separator: " · ")
    }

    /// „Geeignet · 7,5 von 10" – das Urteil in Worten, nicht nur als Farbe.
    private var urteil: String {
        guard let score = restaurant.score else { return "Noch keine Bewertung" }
        let zahl = score.formatted(.number.precision(.fractionLength(0...1)))
        let wort = score >= 6 ? "Geeignet" : (score >= 4 ? "Mit Einschränkungen" : "Schwierig")
        return "\(wort) · \(zahl) von 10"
    }

    private func routeOeffnen() {
        let item: MKMapItem
        if #available(iOS 26, *) {
            item = MKMapItem(
                location: CLLocation(latitude: restaurant.lat, longitude: restaurant.lon),
                address: nil)
        } else {
            item = MKMapItem(placemark: MKPlacemark(coordinate: restaurant.koordinate))
        }
        item.name = restaurant.name
        item.openInMaps()
    }

    private func anteil(wc: WCStatus) -> Double {
        switch wc {
        case .barrierefrei: 1
        case .eingeschraenkt: 0.5
        case .nein, .unbekannt: 0
        }
    }
    private func anteil(zugang: ZugangStatus) -> Double {
        switch zugang {
        case .stufenlos: 1
        case .eingeschraenkt: 0.5
        case .nein, .unbekannt: 0
        }
    }

    private func text(wc: WCStatus) -> String {
        switch wc {
        case .barrierefrei: "barrierefrei"
        case .eingeschraenkt: "eingeschränkt"
        case .nein: "nicht erreichbar"
        case .unbekannt: "unbekannt"
        }
    }
    private func text(zugang: ZugangStatus) -> String {
        switch zugang {
        case .stufenlos: "stufenlos"
        case .eingeschraenkt: "eingeschränkt"
        case .nein: "nicht möglich"
        case .unbekannt: "unbekannt"
        }
    }
}

/// Ein Baustein der Bewertung: Name, Stand in Worten, Höchstpunkte und ein Balken
/// (voll / halb / leer). Die Einzelpunkte stehen nicht im Datensatz – deshalb keine Zahl.
private struct PunkteBalken: View {
    let titel: String
    let wert: String
    let anteil: Double
    let maximum: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: Theme.Abstand.s) {
                Text(titel).fontWeight(.semibold)
                Text(wert).foregroundStyle(.secondary)
                Spacer(minLength: Theme.Abstand.s)
                Text("bis \(maximum)").font(.footnote).foregroundStyle(.secondary)
            }
            .font(.subheadline)
            ProgressView(value: anteil)
                .tint(anteil >= 1 ? Theme.Eignung.gut : Theme.Eignung.mittel)
                .accessibilityHidden(true)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(titel): \(wert), bis \(maximum) von 10 Punkten")
    }
}
