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
    var nurGemerkte = false      // Merkliste (gespeicherte Unterkünfte)
    var nurGeeignet = true       // Kern der App: standardmäßig nur rollstuhlgeeignete
    var maxFahrzeitMinuten = 0   // 0 = aus

    // Zielort: Ort/Adresse eingeben → Fahrzeiten & Sortierung beziehen sich darauf
    // (statt auf den GPS-Standort). Sinnvoll, weil man Urlaub meist an einem Zielort plant.
    var zielOrt = ""
    var zielKoordinate: CLLocation?
    var suchtOrt = false

    /// Bezugspunkt für Fahrzeit & Sortierung: eingegebener Zielort, sonst GPS-Standort.
    func bezug(standort: CLLocation?) -> CLLocation? { zielKoordinate ?? standort }

    /// Geokodiert den Zielort (Apple zuerst, Nominatim Fallback). Leer = zurück auf GPS.
    func sucheZielort() async {
        let text = zielOrt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { zielKoordinate = nil; return }
        suchtOrt = true; defer { suchtOrt = false }
        if let koord = await Geocoder.koordinate(fuer: text) {
            zielKoordinate = CLLocation(latitude: koord.latitude, longitude: koord.longitude)
        } else {
            fehler = "Ort nicht gefunden – versuch es genauer (Ort/PLZ)."
        }
    }

    func zielortZuruecksetzen() {
        zielOrt = ""; zielKoordinate = nil
    }

    func gefiltert(standort: CLLocation?) -> [Unterkunft] {
        let bezugspunkt = bezug(standort: standort)
        // Mit Bezugspunkt nach Nähe (Fahrzeit) sortieren, sonst nach Punkten.
        func sortiere(_ liste: [Unterkunft]) -> [Unterkunft] {
            liste.sorted { a, b in
                if let bezugspunkt {
                    return (a.fahrzeitMinuten(von: bezugspunkt) ?? .max)
                         < (b.fahrzeitMinuten(von: bezugspunkt) ?? .max)
                }
                return (a.score ?? 0) > (b.score ?? 0)
            }
        }

        let q = suchtext.trimmingCharacters(in: .whitespaces)
        // Merkliste: gespeicherte Unterkünfte, ohne weitere Filter (nur Suche).
        if nurGemerkte {
            let m = Merkliste.shared
            return sortiere(alle.filter { u in
                m.istGemerkt(u) && (q.isEmpty || u.titel.localizedCaseInsensitiveContains(q)
                                    || (u.region ?? "").localizedCaseInsensitiveContains(q))
            })
        }
        // Suche geht über den ganzen Bestand – die übrigen Filter (Geeignet, Punkte,
        // Typ, Personen, Fahrzeit …) werden dann ignoriert, damit man immer findet.
        if !q.isEmpty {
            return sortiere(alle.filter { u in
                u.titel.localizedCaseInsensitiveContains(q)
                || (u.region ?? "").localizedCaseInsensitiveContains(q)
                || (u.begruendung ?? "").localizedCaseInsensitiveContains(q)
                || (u.highlights ?? "").localizedCaseInsensitiveContains(q)
            })
        }

        return sortiere(alle.filter { u in
            (!nurGeeignet || u.geeignet == true)
            && (scoreSchwelle == 0 || (u.score ?? 0) >= scoreSchwelle)
            && (typ == nil || u.typ == typ)
            // Unbekannte Personenzahl (personen_max = 0) nicht wegfiltern – sonst
            // verschwinden ~84 % der Einträge, sobald man einen Wert wählt.
            && (minPersonen == 0 || (u.personen.map { $0 >= minPersonen } ?? true))
            && (!nurHaustier || u.hundErlaubt == true)
            && (maxFahrzeitMinuten == 0
                || (u.fahrzeitMinuten(von: bezugspunkt) ?? .max) <= maxFahrzeitMinuten)
        })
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
    @State private var zeigtVorschlag = false
    @State private var kamera: MapCameraPosition = .userLocation(fallback: .region(.init(
        center: .init(latitude: 53.7, longitude: 10.0),
        span: .init(latitudeDelta: 4.5, longitudeDelta: 7.0))))
    @State private var kartenRegion: MKCoordinateRegion?
    @State private var suchtStandort = false
    @Environment(LocationService.self) private var location

    var body: some View {
        NavigationStack {
            VStack(spacing: 8) {
                ortEingabe
                standortZeile
                ScoreFilter(schwelle: $model.scoreSchwelle)
                filterZeile
                Picker("Ansicht", selection: $zeigtKarte) {
                    Label("Liste", systemImage: "list.bullet").tag(false)
                    Label("Karte", systemImage: "map").tag(true)
                }
                .pickerStyle(.segmented)

                if !model.alle.isEmpty {
                    BestandSucheFeld(text: $model.suchtext,
                                     prompt: "In den Ergebnissen suchen")
                }

                if model.laedt { ProgressView().frame(maxHeight: .infinity) }
                else if let fehler = model.fehler {
                    ContentUnavailableView(fehler, systemImage: "exclamationmark.triangle")
                }
                else if zeigtKarte { karte } else { liste }
            }
            .padding(.horizontal)
            .navigationTitle("Ferien im Rollstuhl")
            .toolbar {
                ToolbarItem {
                    Button("Unterkunft vorschlagen", systemImage: "plus") { zeigtVorschlag = true }
                }
            }
            .sheet(isPresented: $zeigtVorschlag) { UnterkunftVorschlagSheet() }
            .task {
                location.anfordern()     // falls beim App-Start noch nicht erteilt
                // Nur beim ersten Erscheinen laden – nicht bei jeder Rückkehr
                // aus der Detailansicht (sonst „Liste kurz weg / verschwindet“).
                if model.alle.isEmpty { await model.laden() }
            }
        }
    }

    /// Zielort eingeben – Fahrzeiten & Sortierung beziehen sich dann darauf.
    private var ortEingabe: some View {
        HStack(spacing: Theme.Abstand.s) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Zielort (z. B. Ostsee, Hamburg)", text: $model.zielOrt)
                    .submitLabel(.search)
                    .autocorrectionDisabled()
                    .onSubmit { sucheOrt() }
                if !model.zielOrt.isEmpty {
                    Button { model.zielortZuruecksetzen() } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .accessibilityLabel("Zielort löschen")
                } else {
                    // Kompass „mein Standort" direkt im Feld (Fahrzeiten ab GPS).
                    Button { standortNutzen() } label: {
                        if suchtStandort {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "location.fill").foregroundStyle(Theme.akzent)
                        }
                    }
                    .disabled(suchtStandort)
                    .accessibilityLabel("Meinen Standort verwenden")
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 9)
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10))

            Button("Suchen") { sucheOrt() }
                .buttonStyle(.borderedProminent)
                .disabled(model.zielOrt.trimmingCharacters(in: .whitespaces).isEmpty || model.suchtOrt)
        }
    }

    private func sucheOrt() {
        tastaturSchliessen()
        kartenRegion = nil          // Karte an den neuen Zielort springen lassen
        Task {
            await model.sucheZielort()
            if let z = model.zielKoordinate {
                kamera = .region(.init(center: z.coordinate,
                                       span: .init(latitudeDelta: 1.2, longitudeDelta: 1.2)))
            }
        }
    }

    /// „Mein Standort" – Zielort zurücksetzen und einen frischen GPS-Fix holen,
    /// damit die Fahrzeiten ab dem aktuellen Standort berechnet werden.
    private func standortNutzen() {
        tastaturSchliessen()
        kartenRegion = nil
        Task {
            suchtStandort = true
            defer { suchtStandort = false }
            model.zielortZuruecksetzen()
            if let s = await location.aktuellePosition(erzwingeNeu: true) {
                kamera = .region(.init(center: s.coordinate,
                                       span: .init(latitudeDelta: 0.6, longitudeDelta: 0.6)))
            }
        }
    }

    /// Zeigt, worauf sich die Fahrzeiten gerade beziehen.
    @ViewBuilder private var standortZeile: some View {
        HStack(spacing: 6) {
            // Sagt klar, WAS die Liste zeigt und WORAUF sich die Reihenfolge bezieht –
            // sonst ist bei leerem Zielort-Feld unklar, ob man schon Ergebnisse sieht.
            if model.zielKoordinate != nil {
                Image(systemName: "mappin.circle.fill").foregroundStyle(Theme.akzent)
                Text("Nächste zu „\(model.zielOrt)“ zuerst")
            } else if location.standort != nil {
                Image(systemName: "location.fill").foregroundStyle(Theme.akzent)
                Text("Alle Unterkünfte – nächste zu deinem Standort zuerst")
            } else if location.status == .denied || location.status == .restricted {
                Image(systemName: "location.slash").foregroundStyle(.secondary)
                Text("Alle Unterkünfte – Zielort eingeben für Fahrzeiten")
                Spacer()
                Button("Einstellungen") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }
            } else {
                Image(systemName: "location.slash").foregroundStyle(.secondary)
                Text("Alle Unterkünfte – Standort wird ermittelt …")
            }
            Spacer(minLength: 0)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    private var filterZeile: some View {
        ChipZeile {
            if !Merkliste.shared.unterkuenfte.isEmpty || model.nurGemerkte {
                FilterToggleChip(symbol: "heart", text: "Gemerkt", an: $model.nurGemerkte)
            }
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
            // Seltener geänderte Schalter in EINEM Menü → Kopf bleibt eine Reihe.
            // „Geeignet" ist Standard (Kern der App); der Chip zeigt, wenn davon abgewichen wird.
            FilterMenuChip(symbol: "slider.horizontal.3",
                           text: mehrText,
                           aktiv: !model.nurGeeignet || model.nurHaustier) {
                Toggle("Nur rollstuhlgeeignete", systemImage: "figure.roll", isOn: $model.nurGeeignet)
                Toggle("Haustier erlaubt", systemImage: "pawprint", isOn: $model.nurHaustier)
            }
            .accessibilityLabel("Weitere Filter")
        }
    }

    /// Text des „Mehr"-Chips: benennt aktive Abweichungen vom Standard.
    private var mehrText: String {
        switch (model.nurGeeignet, model.nurHaustier) {
        case (true, false): "Mehr"
        case (true, true): "Haustier"
        case (false, false): "Alle"
        case (false, true): "Alle · Haustier"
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
            NavigationLink(value: u) {
                UnterkunftZeile(u: u, standort: model.bezug(standort: location.standort))
            }
        }
        .listStyle(.plain)
        .scrollDismissesKeyboard(.immediately)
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
        HStack(spacing: Theme.Abstand.m) {
            ScoreBadge(score: u.score)
            VStack(alignment: .leading, spacing: Theme.Abstand.xs) {
                Text(u.titel).font(.headline).lineLimit(2)
                HStack(spacing: Theme.Abstand.s) {
                    if let region = u.region, !region.isEmpty { Text(region) }
                    if let text = u.fahrzeitText(von: standort) {
                        Label(text, systemImage: "car")
                    }
                    if let p = u.personen { Label("\(p)", systemImage: "person.2") }
                    if u.hundErlaubt == true { Image(systemName: "pawprint") }
                    if Merkliste.shared.istGemerkt(u) {
                        Image(systemName: "heart.fill").foregroundStyle(.red)
                            .accessibilityLabel("Auf der Merkliste")
                    }
                }
                .font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, Theme.Abstand.xs + 2)
    }
}
