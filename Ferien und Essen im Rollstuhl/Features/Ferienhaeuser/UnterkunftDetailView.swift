import SwiftUI
import MapKit
import CoreLocation

/// Detailseite (3.0), gleicher Aufbau wie beim Restaurant: Karte oben, Aktionen als
/// Knöpfe, dann Bewertung mit Begründung, Highlights und Eckdaten.
struct UnterkunftDetailView: View {
    let unterkunft: Unterkunft
    @Environment(LocationService.self) private var location

    private var gemerkt: Bool { Merkliste.shared.istGemerkt(unterkunft) }

    var body: some View {
        List {
            if let koordinate = unterkunft.koordinate {
                Section {
                    Map(initialPosition: .region(MKCoordinateRegion(
                        center: koordinate, latitudinalMeters: 6000, longitudinalMeters: 6000))) {
                        Marker(unterkunft.titel, systemImage: "house.fill", coordinate: koordinate)
                            .tint(Theme.akzent)
                    }
                    .frame(height: 170)
                    .listRowInsets(EdgeInsets())
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }

            Section {
                VStack(alignment: .leading, spacing: Theme.Abstand.xs) {
                    Text(unterkunft.titel).font(Theme.titel(24))
                    if !unterZeile.isEmpty {
                        Text(unterZeile).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                .listRowSeparator(.hidden)
                if let url = URL(string: unterkunft.url) {
                    Link(destination: url) {
                        Label("Zum Angebot", systemImage: "arrow.up.right.square")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.akzent)
                    .foregroundStyle(.black)
                    .listRowSeparator(.hidden)
                }
                HStack(spacing: Theme.Abstand.s) {
                    if let koordinate = unterkunft.koordinate {
                        Button {
                            AppleKarten.oeffnenAuto(name: unterkunft.titel,
                                                    lat: koordinate.latitude, lon: koordinate.longitude)
                        } label: {
                            Label("Route", systemImage: "car.fill")
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(.bordered)
                    }
                    Button {
                        Merkliste.shared.umschalten(unterkunft)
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
                    ScoreBadge(score: unterkunft.score)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(urteil).font(.headline)
                        if let quelle = unterkunft.quelle, !quelle.isEmpty {
                            Text(quelle).font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                }
                .accessibilityElement(children: .combine)
                if let begruendung = unterkunft.begruendung, !begruendung.isEmpty {
                    Text(begruendung).font(.callout)
                }
            } header: {
                Text("Barrierefreiheit")
            } footer: {
                Text(herkunftsHinweis)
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
            }

            if let url = unterkunft.bildURL {
                Section {
                    AsyncImage(url: url) { img in
                        img.resizable().scaledToFill()
                    } placeholder: { Color.gray.opacity(0.2) }
                    .frame(height: 180)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .listRowInsets(EdgeInsets())
                    .accessibilityHidden(true)
                }
            }

            // Foto-/Detail-Belege wie bei Restaurants (gleiche Tabelle, Schlüssel mit
            // „unterkunft:"-Präfix – so bleibt der OSM-Push auf Restaurants beschränkt).
            BelegeSection(art: .unterkunft, key: "unterkunft:\(unterkunft.url)", name: unterkunft.titel)

            BewertungenSection(
                supabase: .ferien,
                keySpalte: "unterkunft_key",
                key: unterkunft.id,
                stadt: nil,
                nurFreigegebene: true)   // Ferienhäuser: Moderationspflicht
        }
        .navigationTitle(unterkunft.titel)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { Nutzmomente.shared.zaehlen() }   // Detail geöffnet = App hat geholfen
    }

    /// „Nordsee / Schleswig-Holstein · Hotel · 1:32 h Fahrt" – was davon bekannt ist.
    private var unterZeile: String {
        var teile: [String] = []
        if let region = unterkunft.region, !region.isEmpty { teile.append(region) }
        if let typ = unterkunft.typ, !typ.isEmpty { teile.append(typ.capitalized) }
        if let fahrt = unterkunft.fahrzeitText(von: location.standort) {
            teile.append(fahrt == "vor Ort" ? fahrt : "\(fahrt) Fahrt")
        }
        return teile.joined(separator: " · ")
    }

    /// Woher die Einschätzung stammt – je nach Quelle des Eintrags.
    private var herkunftsHinweis: String {
        let quelle = unterkunft.quelle ?? ""
        if quelle.localizedCaseInsensitiveContains("Eigene Tests") {
            return "Selbst vor Ort im Rollstuhl getestet. Zimmer und Ausstattung können sich unterscheiden – beim Buchen das getestete Zimmer nennen."
        }
        if quelle.localizedCaseInsensitiveContains("OpenStreetMap") {
            return "Angaben aus OpenStreetMap/Wheelmap (Community-Daten), nicht vor Ort geprüft – wichtige Punkte vor dem Buchen beim Anbieter bestätigen lassen."
        }
        return "Einschätzung aus dem Inserat, nicht vor Ort geprüft – wichtige Punkte vor dem Buchen beim Anbieter bestätigen lassen."
    }

    /// „Geeignet · 8 von 10" – das Urteil in Worten, nicht nur als Farbe.
    private var urteil: String {
        guard let score = unterkunft.score else { return "Noch keine Bewertung" }
        let wort = score >= 6 ? "Geeignet" : (score >= 4 ? "Mit Einschränkungen" : "Schwierig")
        return "\(wort) · \(score) von 10"
    }
}
