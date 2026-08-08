import SwiftUI
import MapKit
import CoreLocation

@Observable
final class FerienhaeuserModel {
    var alle: [Unterkunft] = []
    var laedt = false
    var fehler: String?

    // Filter wie auf der Website
    var suchtext = ""
    var scoreSchwelle = 0
    var typ: String?             // haus | wohnung | hotel
    var minPersonen = 0
    var nurHaustier = false
    var nurGeeignet = true       // Kern der App: standardmäßig nur rollstuhlgeeignete
    var maxFahrzeitMinuten = 0   // 0 = aus

    func gefiltert(standort: CLLocation?) -> [Unterkunft] {
        alle.filter { u in
            (!nurGeeignet || u.geeignet == true)
            && (scoreSchwelle == 0 || (u.score ?? 0) >= scoreSchwelle)
            && (typ == nil || u.typ == typ)
            // Unbekannte Personenzahl (personen_max = 0) nicht wegfiltern – sonst
            // verschwinden ~84 % der Einträge, sobald man einen Wert wählt.
            && (minPersonen == 0 || (u.personen.map { $0 >= minPersonen } ?? true))
            && (!nurHaustier || u.hundErlaubt == true)
            && (suchtext.isEmpty
                || u.titel.localizedCaseInsensitiveContains(suchtext)
                || (u.region ?? "").localizedCaseInsensitiveContains(suchtext)
                || (u.begruendung ?? "").localizedCaseInsensitiveContains(suchtext)
                || (u.highlights ?? "").localizedCaseInsensitiveContains(suchtext))
            && (maxFahrzeitMinuten == 0
                || (u.fahrzeitMinuten(von: standort) ?? .max) <= maxFahrzeitMinuten)
        }
        .sorted { ($0.score ?? 0) > ($1.score ?? 0) }
    }

    func laden() async {
        laedt = true; fehler = nil
        defer { laedt = false }
        do { alle = try await CuratedDataService.unterkuenfte() }
        catch {
            // Nicht-destruktiv: Fehler nur zeigen, wenn nichts anzuzeigen ist.
            if alle.isEmpty { fehler = "Unterkünfte konnten nicht geladen werden." }
        }
    }
}

struct FerienhaeuserView: View {
    @State private var model = FerienhaeuserModel()
    @State private var zeigtKarte = false
    @State private var kamera: MapCameraPosition = .userLocation(fallback: .region(.init(
        center: .init(latitude: 53.7, longitude: 10.0),
        span: .init(latitudeDelta: 4.5, longitudeDelta: 7.0))))
    @State private var kartenRegion: MKCoordinateRegion?
    @Environment(LocationService.self) private var location

    var body: some View {
        NavigationStack {
            VStack(spacing: 8) {
                standortZeile
                ScoreFilter(schwelle: $model.scoreSchwelle)
                filterZeile
                Picker("Ansicht", selection: $zeigtKarte) {
                    Label("Liste", systemImage: "list.bullet").tag(false)
                    Label("Karte", systemImage: "map").tag(true)
                }
                .pickerStyle(.segmented)

                if model.laedt { ProgressView().frame(maxHeight: .infinity) }
                else if let fehler = model.fehler {
                    ContentUnavailableView(fehler, systemImage: "exclamationmark.triangle")
                }
                else if zeigtKarte { karte } else { liste }
            }
            .padding(.horizontal)
            .searchable(text: $model.suchtext, prompt: "In Ergebnissen suchen (Titel, Region)")
            .navigationTitle("Ferien im Rollstuhl")
            .task {
                location.anfordern()     // falls beim App-Start noch nicht erteilt
                // Nur beim ersten Erscheinen laden – nicht bei jeder Rückkehr
                // aus der Detailansicht (sonst „Liste kurz weg / verschwindet“).
                if model.alle.isEmpty { await model.laden() }
            }
        }
    }

    /// Zeigt, worauf sich die Fahrzeiten gerade beziehen.
    @ViewBuilder private var standortZeile: some View {
        HStack(spacing: 6) {
            Image(systemName: location.standort != nil ? "location.fill" : "location.slash")
                .foregroundStyle(location.standort != nil ? Theme.akzent : .secondary)
            if location.standort != nil {
                Text("Fahrzeiten ab deinem aktuellen Standort")
            } else if location.status == .denied || location.status == .restricted {
                Text("Fahrzeiten ab Pinneberg – Standort in den Einstellungen freigeben")
                Spacer()
                Button("Einstellungen") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }
            } else {
                Text("Standort wird ermittelt … (bis dahin: Fahrzeiten ab Pinneberg)")
            }
            Spacer(minLength: 0)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    private var filterZeile: some View {
        FlowLayout(spacing: 8) {
            FilterMenuChip(symbol: "house",
                           text: model.typ.map { typLabel($0) } ?? "Typ",
                           aktiv: model.typ != nil) {
                Button("Alle Typen") { model.typ = nil }
                Button("Ferienhäuser") { model.typ = "ferienhaus" }
                Button("Ferienwohnungen") { model.typ = "ferienwohnung" }
                Button("Hotels") { model.typ = "hotel" }
                Button("Sonstiges") { model.typ = "sonstiges" }
            }
            FilterMenuChip(symbol: "person.2",
                           text: model.minPersonen == 0 ? "Personen" : "\(model.minPersonen)+ Pers.",
                           aktiv: model.minPersonen != 0) {
                Button("egal") { model.minPersonen = 0 }
                ForEach([2, 4, 6, 8], id: \.self) { n in
                    Button("\(n)+ Personen") { model.minPersonen = n }
                }
            }
            FilterMenuChip(symbol: "car",
                           text: model.maxFahrzeitMinuten == 0 ? "Fahrzeit" : "≤ \(model.maxFahrzeitMinuten / 60) h",
                           aktiv: model.maxFahrzeitMinuten != 0) {
                Button("egal") { model.maxFahrzeitMinuten = 0 }
                ForEach([2, 3, 4, 6], id: \.self) { h in
                    Button("≤ \(h) h") { model.maxFahrzeitMinuten = h * 60 }
                }
            }
            FilterToggleChip(symbol: "figure.roll", text: "Geeignet", an: $model.nurGeeignet)
            FilterToggleChip(symbol: "pawprint", text: "Haustier", an: $model.nurHaustier)
        }
    }

    private func typLabel(_ typ: String) -> String {
        switch typ {
        case "ferienhaus": "Ferienhäuser"
        case "ferienwohnung": "Ferienwohnungen"
        case "hotel": "Hotels"
        case "sonstiges": "Sonstiges"
        default: typ.capitalized
        }
    }

    private var liste: some View {
        List(model.gefiltert(standort: location.standort)) { u in
            NavigationLink(value: u) { UnterkunftZeile(u: u, standort: location.standort) }
        }
        .listStyle(.plain)
        .navigationDestination(for: Unterkunft.self) { UnterkunftDetailView(unterkunft: $0) }
    }

    private var karte: some View {
        let treffer = model.gefiltert(standort: location.standort)
        let ohneKoordinate = treffer.filter { $0.koordinate == nil }.count
        return Map(position: $kamera) {
            ForEach(treffer) { u in
                if let koord = u.koordinate {
                    Annotation(u.titel, coordinate: koord) {
                        NavigationLink(value: u) { ScoreBadge(score: u.score) }
                    }
                }
            }
            UserAnnotation()
        }
        .onMapCameraChange(frequency: .onEnd) { ctx in
            kartenRegion = ctx.region   // nur merken, NICHT ins Binding schreiben (stört sonst Pinch)
        }
        .onAppear {
            // Beim Zurückkommen aus der Detailansicht letzten Ausschnitt wiederherstellen.
            if let region = kartenRegion { kamera = .region(region) }
        }
        .navigationDestination(for: Unterkunft.self) { UnterkunftDetailView(unterkunft: $0) }
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(alignment: .bottomTrailing) {
            MapZoomButtons(zoomIn: { zoom(0.5) }, zoomOut: { zoom(2) })
        }
        .overlay(alignment: .top) {
            if ohneKoordinate > 0 {
                Text("\(ohneKoordinate) Treffer ohne Koordinate – nur in der Liste sichtbar")
                    .font(.caption)
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(.thinMaterial, in: Capsule())
                    .padding(.top, 8)
            }
        }
    }

    /// Zoomt durch Skalieren der aktuellen Kartenregion (Faktor < 1 = rein).
    private func zoom(_ faktor: Double) {
        guard var region = kartenRegion else { return }
        region.span = MKCoordinateSpan(
            latitudeDelta: min(120, max(0.002, region.span.latitudeDelta * faktor)),
            longitudeDelta: min(120, max(0.002, region.span.longitudeDelta * faktor)))
        kartenRegion = region
        withAnimation(.easeInOut(duration: 0.25)) { kamera = .region(region) }
    }
}

struct UnterkunftZeile: View {
    let u: Unterkunft
    let standort: CLLocation?
    var body: some View {
        HStack(spacing: 12) {
            ScoreBadge(score: u.score)
            VStack(alignment: .leading, spacing: 2) {
                Text(u.titel).font(.headline).lineLimit(2)
                HStack(spacing: 8) {
                    if let region = u.region, !region.isEmpty { Text(region) }
                    if let min = u.fahrzeitMinuten(von: standort) {
                        Label("\(min / 60):\(String(format: "%02d", min % 60)) h", systemImage: "car")
                    }
                    if let p = u.personen { Label("\(p)", systemImage: "person.2") }
                    if u.hundErlaubt == true { Image(systemName: "pawprint") }
                }
                .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
