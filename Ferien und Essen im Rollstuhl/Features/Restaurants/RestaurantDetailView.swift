import SwiftUI
import MapKit

struct RestaurantDetailView: View {
    let restaurant: Restaurant

    var body: some View {
        List {
            Section {
                HStack {
                    ScoreBadge(score: restaurant.score)
                    VStack(alignment: .leading) {
                        Text(restaurant.name).font(Theme.titel())
                        Text(restaurant.quelle.label).font(.caption).foregroundStyle(.secondary)
                    }
                }
                if let district = restaurant.district {
                    Text(district).foregroundStyle(.secondary)
                }
                if let adresse = restaurant.adresse { Text(adresse) }
                if let notiz = restaurant.notiz { Text(notiz).font(.callout) }
            }
            Section("Barrierefreiheit") {
                LabeledContent("WC", value: text(wc: restaurant.wc))
                LabeledContent("Zugang", value: text(zugang: restaurant.zugang))
                LabeledContent("Platz zum Rangieren",
                               value: restaurant.platz == true ? "ja" : restaurant.platz == false ? "nein" : "unbekannt")
            }
            Section {
                Button("In Karten öffnen", systemImage: "arrow.triangle.turn.up.right.diamond") {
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
            }
            BelegeSection(restaurantKey: restaurant.id, restaurantName: restaurant.name)

            BewertungenSection(
                supabase: .restaurants,
                keySpalte: "restaurant_key",
                key: restaurant.id,
                stadt: restaurant.stadt,
                nurFreigegebene: true)   // UGC-Moderation: erst nach Freigabe sichtbar
        }
        .navigationTitle(restaurant.name)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { Nutzmomente.shared.zaehlen() }   // Detail geöffnet = App hat geholfen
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
