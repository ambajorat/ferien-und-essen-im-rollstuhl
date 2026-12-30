import SwiftUI
import MapKit

/// Detailseite für einen Ort aus „In der Nähe" (seit 2.6 alle Arten, nicht nur Sportstätten).
/// Die Route startet bewusst erst hier – nicht direkt aus der Liste.
struct OrtDetailView: View {
    let ort: BarriereOrt
    let entfernung: String?

    var body: some View {
        List {
            Section {
                HStack(spacing: Theme.Abstand.m) {
                    Image(systemName: ort.art.symbol)
                        .font(.title2)
                        .foregroundStyle(farbe)
                        .frame(width: 48, height: 48)
                        .background(farbe.opacity(0.15), in: Circle())
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(ort.name).font(Theme.titel())
                        Text(typ).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                if let adresse {
                    Label(adresse, systemImage: "mappin.and.ellipse")
                }
                if let entfernung {
                    Label("\(entfernung) entfernt", systemImage: "location.fill")
                        .foregroundStyle(.secondary)
                }
            }

            // Route steht direkt unter dem Kopf – bei Toiletten und Parkplätzen die Hauptaktion.
            Section {
                Button {
                    AppleKarten.oeffnen(ort)
                } label: {
                    Label("Route zu Fuß / mit dem Rollstuhl", systemImage: "figure.roll")
                }
                Button {
                    AppleKarten.oeffnenAuto(ort)
                } label: {
                    Label("Route mit dem Auto", systemImage: "car.fill")
                }
            }

            Section("Barrierefreiheit") {
                Label(eignungText, systemImage: eignungSymbol)
                    .foregroundStyle(farbe)
                if hatRolliWC {
                    Label("Rollstuhlgerechtes WC vorhanden", systemImage: "toilet.fill")
                }
                ForEach(hinweise, id: \.self) { Text($0).font(.callout) }
                if ort.eignung == .eingeschraenkt {
                    Text(ort.art == .sport
                         ? "Teilweise zugänglich – im Zweifel vorher nach Lifter im Becken, Umkleide oder Duschen fragen."
                         : "Teilweise zugänglich – im Zweifel vorher nachfragen.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }

            if !sportarten.isEmpty || gebuehr != nil {
                Section(ort.art == .sport ? "Angebot" : "Ausstattung") {
                    if !sportarten.isEmpty { LabeledContent(ort.art == .sport ? "Sportarten" : "Merkmale", value: sportarten) }
                    if let gebuehr { LabeledContent(ort.art == .sport ? "Eintritt" : "Kosten", value: gebuehr) }
                    if let betreiber { LabeledContent("Betreiber", value: betreiber) }
                }
            }

            if let zeit {
                Section("Öffnungszeiten") {
                    if let offen = Oeffnungszeiten.offen(zeit) {
                        Label(offen ? "Jetzt geöffnet" : "Jetzt geschlossen",
                              systemImage: offen ? "checkmark.circle.fill" : "xmark.circle.fill")
                            .foregroundStyle(offen ? Color.green : Color.secondary)
                    }
                    Text(Oeffnungszeiten.lesbar(zeit))
                }
            }

            Section {
                Map(initialPosition: .region(MKCoordinateRegion(
                    center: ort.koordinate, latitudinalMeters: 700, longitudinalMeters: 700))) {
                    Marker(ort.name, systemImage: ort.art.symbol, coordinate: ort.koordinate)
                        .tint(farbe)
                }
                .frame(height: 190)
                .listRowInsets(EdgeInsets())
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }

            Section {
                if let osmURL {
                    Link(destination: osmURL) {
                        Label("In OpenStreetMap ansehen", systemImage: "map")
                    }
                }
            } footer: {
                Text(quelle ?? "Daten: © OpenStreetMap-Mitwirkende. Angabe falsch oder fehlt etwas? In OpenStreetMap kann jede:r sie korrigieren – die App übernimmt Änderungen beim nächsten wöchentlichen Update.")
            }
        }
        .navigationTitle(ort.name)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { Nutzmomente.shared.zaehlen() }   // Detail geöffnet = App hat geholfen
    }

    // MARK: Felder aus Kennzeichnungen/Details (Format siehe Backend/sport_export.py)

    private var marken: [String] { ort.kennzeichnungen.map(\.text) }

    private var typ: String {
        marken.first { BarriereOrt.sportTypen.values.contains($0) } ?? ort.art.label
    }
    private var hatRolliWC: Bool { marken.contains("Rolli-WC") }
    private var gebuehr: String? { marken.first { $0 == "kostenlos" || $0 == "kostenpflichtig" } }
    private var sportarten: String {
        marken.filter { $0 != typ && $0 != "Rolli-WC" && $0 != "kostenlos" && $0 != "kostenpflichtig" }
            .joined(separator: ", ")
    }

    private var zeit: String? { ort.details.first(where: Oeffnungszeiten.istZeitangabe) }
    private var quelle: String? {
        ort.details.first { $0.hasPrefix("Quelle:") }.map { "\($0). Angabe falsch? Bitte beim Anbieter der Quelle melden." }
    }
    /// Adresse: enthält eine Postleitzahl (4–5 Ziffern).
    private var adresse: String? {
        ort.details.first { $0.range(of: #"\b\d{4,5}\b"#, options: .regularExpression) != nil
            && !Oeffnungszeiten.istZeitangabe($0) && !$0.hasPrefix("Quelle:") }
    }
    /// Reihenfolge im Feed: [Beschreibung?, Adresse?, Öffnungszeit?, Betreiber?, Quelle?].
    /// Nach Abzug von Adresse/Zeit/Quelle ist bei ≥ 2 Resten der letzte der Betreiber;
    /// ein einzelner kurzer Rest ohne Punkt ebenfalls.
    private var betreiber: String? {
        // Nur Sportstätten tragen einen Betreiber im Feed – sonst würde z. B. „Wickeltisch" dafür gehalten.
        guard ort.art == .sport else { return nil }
        let rest = uebrige
        guard let letzter = rest.last else { return nil }
        if rest.count >= 2 { return letzter }
        return letzter.count <= 40 && !letzter.contains(".") ? letzter : nil
    }
    /// Rollstuhl-Beschreibung und sonstige Hinweise.
    private var hinweise: [String] {
        betreiber == nil ? uebrige : Array(uebrige.dropLast())
    }
    private var uebrige: [String] {
        ort.details.filter { $0 != adresse && $0 != zeit && !$0.hasPrefix("Quelle:") }
    }

    private var osmURL: URL? {
        // IDs: osm-node-123 / osm-way-123 / osm-relation-123
        let teile = ort.id.split(separator: "-")
        guard teile.count == 3, teile[0] == "osm" else { return nil }
        return URL(string: "https://www.openstreetmap.org/\(teile[1])/\(teile[2])")
    }

    private var farbe: Color {
        switch ort.eignung {
        case .barrierefrei: Theme.Eignung.gut
        case .eingeschraenkt: Theme.Eignung.mittel
        case .unbekannt: Color.gray
        }
    }
    private var eignungText: String {
        switch ort.eignung {
        case .barrierefrei: "Rollstuhlgerecht"
        case .eingeschraenkt: "Eingeschränkt zugänglich"
        case .unbekannt: "Eignung unbekannt"
        }
    }
    private var eignungSymbol: String {
        switch ort.eignung {
        case .barrierefrei: "checkmark.circle.fill"
        case .eingeschraenkt: "exclamationmark.circle.fill"
        case .unbekannt: "questionmark.circle.fill"
        }
    }
}
