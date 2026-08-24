import SwiftUI

struct UnterkunftDetailView: View {
    let unterkunft: Unterkunft

    var body: some View {
        List {
            Section {
                HStack {
                    ScoreBadge(score: unterkunft.score)
                    Text(unterkunft.titel).font(Theme.titel(20))
                }
                if let url = unterkunft.bildURL {
                    AsyncImage(url: url) { img in
                        img.resizable().scaledToFill()
                    } placeholder: { Color.gray.opacity(0.2) }
                    .frame(height: 180)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .listRowInsets(EdgeInsets())
                }
                if let begruendung = unterkunft.begruendung, !begruendung.isEmpty {
                    Text(begruendung).font(.callout)
                }
            }
            if let highlights = unterkunft.highlights, !highlights.isEmpty {
                Section("Highlights") {
                    Text(highlights).font(.callout)
                }
            }
            Section("Eckdaten") {
                if let region = unterkunft.region, !region.isEmpty {
                    LabeledContent("Region", value: region)
                }
                if let typ = unterkunft.typ { LabeledContent("Typ", value: typ.capitalized) }
                if let fahrzeit = unterkunft.fahrzeit, !fahrzeit.isEmpty {
                    LabeledContent("Fahrzeit", value: fahrzeit)
                }
                if let p = unterkunft.personen { LabeledContent("Personen", value: "bis \(p)") }
                if let sz = unterkunft.schlafzimmerAnzahl { LabeledContent("Schlafzimmer", value: "\(sz)") }
                LabeledContent("Hund", value: unterkunft.hundErlaubt == true ? "erlaubt" :
                               unterkunft.hundErlaubt == false ? "nicht erlaubt" : "unklar – bitte anfragen")
                if let quelle = unterkunft.quelle, !quelle.isEmpty {
                    LabeledContent("Quelle", value: quelle)
                }
            }
            Section {
                if let url = URL(string: unterkunft.url) {
                    Link("Zum Angebot", destination: url)
                }
            }
            // Foto-/Detail-Belege wie bei Restaurants (gleiche Tabelle, Schlüssel mit
            // „unterkunft:"-Präfix – so bleibt der OSM-Push auf Restaurants beschränkt).
            BelegeSection(art: .unterkunft, key: "unterkunft:\(unterkunft.url)", name: unterkunft.titel)

            Section {
                MeldenKnopf(name: "Unterkunft: \(unterkunft.titel)", key: unterkunft.url,
                            stadt: unterkunft.region, lat: unterkunft.lat, lon: unterkunft.lon)
            }

            BewertungenSection(
                supabase: .ferien,
                keySpalte: "unterkunft_key",
                key: unterkunft.id,
                stadt: nil,
                nurFreigegebene: true)   // Ferienhäuser: Moderationspflicht
        }
        .navigationTitle(unterkunft.titel)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                MerkenButton(gemerkt: Merkliste.shared.istGemerkt(unterkunft)) {
                    Merkliste.shared.umschalten(unterkunft)
                }
            }
        }
        .onAppear { Nutzmomente.shared.zaehlen() }   // Detail geöffnet = App hat geholfen
    }
}
