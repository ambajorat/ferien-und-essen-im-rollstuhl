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

    // MARK: Ein Suchfeld für Zielort UND Unterkunftsname (1.6)

    /// Gibt es Unterkünfte, deren Titel den Text enthält?
    func namensTreffer(_ q: String) -> Int {
        alle.lazy.filter { $0.titel.localizedCaseInsensitiveContains(q) }.prefix(50).count
    }

    /// Anzahl aktiver Feinfilter (für „Filter · n"). „Nur geeignete" ist Standard
    /// und zählt nicht – die Abweichung davon schon.
    var aktiveFilterAnzahl: Int {
        var n = 0
        if scoreSchwelle > 0 { n += 1 }
        if typ != nil { n += 1 }
        if minPersonen > 0 { n += 1 }
        if maxFahrzeitMinuten > 0 { n += 1 }
        if nurHaustier { n += 1 }
        if !nurGeeignet { n += 1 }
        return n
    }

    func filterZuruecksetzen() {
        scoreSchwelle = 0; typ = nil; minPersonen = 0
        maxFahrzeitMinuten = 0; nurHaustier = false; nurGeeignet = true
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
        // Suche geht über den ganzen Bestand – Punkte, Typ, Personen, Fahrzeit werden dann
        // ignoriert, damit man immer findet. „Nur geeignete" gilt weiter: der Chip steht
        // sichtbar über der Liste (3.0); wer alles sehen will, tippt ihn weg.
        if !q.isEmpty {
            return sortiere(alle.filter { u in
                guard !nurGeeignet || u.geeignet == true else { return false }
                return u.titel.localizedCaseInsensitiveContains(q)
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
    @State private var zeigtFilter = false
    /// EIN Feld für Zielort UND Unterkunftsname: solange die Eingabe nicht dem
    /// gesetzten Zielort entspricht, läuft live die Namenssuche; Absenden entscheidet.
    @State private var eingabe = ""
    @Environment(LocationService.self) private var location

    var body: some View {
        NavigationStack {
            VStack(spacing: 8) {
                EntprelltesSuchFeld(text: $eingabe, prompt: "Zielort oder Unterkunft",
                                 suchtStandort: suchtStandort,
                                 absenden: { eingabeAbsenden() },
                                 standort: { standortNutzen() },
                                 loeschen: { eingabe = ""; model.suchtext = ""; model.zielortZuruecksetzen() })
                .onChange(of: eingabe) { _, neu in
                    // `eingabe` kommt schon entprellt aus dem EntprelltesSuchFeld.
                    // Adressen lösen keine Live-Namenssuche aus – Enter sucht den Ort.
                    model.suchtext = (neu == model.zielOrt || Geocoder.siehtAusWieAdresse(neu)) ? "" : neu
                }
                .onChange(of: model.zielOrt) { _, neu in eingabe = neu }

                filterZeile
                kontextZeile

                if model.laedt { ProgressView().frame(maxHeight: .infinity) }
                else if let fehler = model.fehler {
                    ContentUnavailableView(fehler, systemImage: "exclamationmark.triangle")
                }
                else if zeigtKarte { karte } else { liste }
            }
            .padding(.horizontal)
            .navigationTitle("Ferien")
            .toolbar {
                ToolbarItem {
                    Button("Unterkunft vorschlagen", systemImage: "plus") { zeigtVorschlag = true }
                }
                ToolbarItem {
                    Button(zeigtKarte ? "Liste zeigen" : "Karte zeigen",
                           systemImage: zeigtKarte ? "list.bullet" : "map") { zeigtKarte.toggle() }
                }
            }
            .sheet(isPresented: $zeigtVorschlag) { UnterkunftVorschlagSheet() }
            .sheet(isPresented: $zeigtFilter) { filterSheet }
            .task {
                location.anfordern()     // falls beim App-Start noch nicht erteilt
                // Nur beim ersten Erscheinen laden – nicht bei jeder Rückkehr
                // aus der Detailansicht (sonst „Liste kurz weg / verschwindet“).
                if model.alle.isEmpty { await model.laden() }
            }
        }
    }

    /// Absenden: Unterkünfte mit diesem Namen → Namenssuche bleibt; sonst Zielort.
    private func eingabeAbsenden() {
        tastaturSchliessen()
        let q = eingabe.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        if !Geocoder.siehtAusWieAdresse(q), model.namensTreffer(q) > 0 {
            model.suchtext = q
            return
        }
        sucheOrt()
    }

    /// Eingabe ausdrücklich als Zielort behandeln (Fahrzeiten & Sortierung ab dort).
    private func sucheOrt() {
        tastaturSchliessen()
        kartenRegion = nil          // Karte an den neuen Zielort springen lassen
        model.suchtext = ""
        model.zielOrt = eingabe.trimmingCharacters(in: .whitespaces)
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

    /// Worauf sich Fahrzeiten & Reihenfolge beziehen + Trefferzahl. Bei Namenssuche
    /// der Ausweg „Als Ort suchen".
    @ViewBuilder private var kontextZeile: some View {
        let anzahl = model.gefiltert(standort: location.standort).count
        let treffer = anzahl == 1 ? "1 Unterkunft" : "\(anzahl) Unterkünfte"
        if model.nurGemerkte {
            KontextZeile(symbol: "heart.fill", text: "Merkliste · \(anzahl) gemerkt")
        } else if !model.suchtext.trimmingCharacters(in: .whitespaces).isEmpty {
            KontextZeile(symbol: "magnifyingglass", text: "Name „\(model.suchtext)“ · \(anzahl) Treffer") {
                Button("Als Ort suchen") { sucheOrt() }
                    .font(.caption.weight(.semibold))
            }
        } else if model.zielKoordinate != nil {
            KontextZeile(symbol: "mappin.circle.fill", text: "Nächste zu „\(model.zielOrt)“ zuerst · \(treffer)")
        } else if location.standort != nil {
            KontextZeile(symbol: "location.fill", text: "Nächste zu deinem Standort zuerst · \(treffer)")
        } else if location.status == .denied || location.status == .restricted {
            KontextZeile(symbol: "location.slash", text: "Zielort eingeben für Fahrzeiten · \(treffer)") {
                Button("Einstellungen") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }
                .font(.caption.weight(.semibold))
            }
        } else {
            KontextZeile(symbol: "location.slash", text: "Standort wird ermittelt … · \(treffer)")
        }
    }

    /// Filter-Knopf, Gemerkt, dahinter die aktiven Filter als entfernbare Chips.
    private var filterZeile: some View {
        ChipZeile {
            // Merkliste ignoriert die Feinfilter → Knopf und aktive Chips dort ausblenden.
            if !model.nurGemerkte {
                FilterKnopfChip(anzahl: model.aktiveFilterAnzahl) { zeigtFilter = true }
            }
            if !Merkliste.shared.unterkuenfte.isEmpty || model.nurGemerkte {
                FilterToggleChip(symbol: "heart", text: "Gemerkt", an: $model.nurGemerkte)
            }
            // „Nur geeignete" ist Standard – als Chip sichtbar, damit klar ist, warum
            // nicht alle 4.000+ erscheinen; Entfernen zeigt alle.
            if model.nurGemerkte {
                // nichts weiter
            } else if model.nurGeeignet {
                AktivFilterChip(text: "nur geeignete") { model.nurGeeignet = false }
            } else {
                AktivFilterChip(text: "auch ungeeignete") { model.nurGeeignet = true }
            }
            if model.scoreSchwelle > 0 {
                AktivFilterChip(text: "ab \(model.scoreSchwelle) Punkten") { model.scoreSchwelle = 0 }
            }
            if let typ = model.typ {
                AktivFilterChip(text: typLabel(typ)) { model.typ = nil }
            }
            if model.minPersonen > 0 {
                AktivFilterChip(text: "\(model.minPersonen)+ Personen") { model.minPersonen = 0 }
            }
            if model.maxFahrzeitMinuten > 0 {
                AktivFilterChip(text: "≤ \(model.maxFahrzeitMinuten / 60) h Fahrt") { model.maxFahrzeitMinuten = 0 }
            }
            if model.nurHaustier {
                AktivFilterChip(text: "Haustier erlaubt") { model.nurHaustier = false }
            }
        }
    }

    private var filterSheet: some View {
        let anzahl = model.gefiltert(standort: location.standort).count
        return FilterSheetRahmen(knopfText: anzahl == 1 ? "1 Unterkunft anzeigen" : "\(anzahl) Unterkünfte anzeigen",
                                 zuruecksetzen: { model.filterZuruecksetzen() }) {
            Section {
                Toggle("Nur rollstuhlgeeignete", systemImage: "figure.roll", isOn: $model.nurGeeignet)
                Toggle("Haustier erlaubt", systemImage: "pawprint", isOn: $model.nurHaustier)
            }
            Section {
                PunkteAuswahl(schwelle: $model.scoreSchwelle)
            } header: {
                Text("Mindestpunkte")
            } footer: {
                Text("Bewertung von 10 – „6+“ = ab 6 Punkten")
            }
            Section("Unterkunft") {
                Picker("Typ", selection: $model.typ) {
                    Text("Alle Typen").tag(String?.none)
                    Text("Ferienhäuser").tag(String?.some("ferienhaus"))
                    Text("Ferienwohnungen").tag(String?.some("ferienwohnung"))
                    Text("Hotels").tag(String?.some("hotel"))
                    Text("Sonstiges").tag(String?.some("sonstiges"))
                }
                Picker("Personen", selection: $model.minPersonen) {
                    Text("egal").tag(0)
                    ForEach([2, 4, 6, 8], id: \.self) { Text("\($0)+ Personen").tag($0) }
                }
            }
            if model.bezug(standort: location.standort) != nil {
                Section {
                    Picker("Höchstens", selection: $model.maxFahrzeitMinuten) {
                        Text("egal").tag(0)
                        ForEach([2, 3, 4, 6], id: \.self) { Text("≤ \($0) h").tag($0 * 60) }
                    }
                    .pickerStyle(.segmented)
                } header: {
                    Text("Fahrzeit")
                } footer: {
                    Text(model.zielKoordinate != nil ? "Ab „\(model.zielOrt)“" : "Ab deinem Standort")
                }
            }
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
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(Text(verbatim: u.titel))
                            .accessibilityValue(Text(verbatim: u.score.map { "Bewertung \($0) von 10" } ?? "keine Bewertung"))
                            .accessibilityAddTraits(.isButton)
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
        withAnimation(sanft(.easeInOut(duration: 0.25))) { kamera = .region(region) }
    }
}

struct UnterkunftZeile: View {
    let u: Unterkunft
    let standort: CLLocation?
    /// Eine Zeile; bei Barrierefreiheits-Schriftgrößen untereinander.
    @Environment(\.dynamicTypeSize) private var typGroesse
    private var untertitelLayout: AnyLayout {
        typGroesse.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.Abstand.xs))
            : AnyLayout(HStackLayout(spacing: Theme.Abstand.s))
    }
    var body: some View {
        HStack(spacing: Theme.Abstand.m) {
            ScoreBadge(score: u.score)
            VStack(alignment: .leading, spacing: Theme.Abstand.xs) {
                Text(u.titel).font(.headline).lineLimit(2)
                untertitelLayout {
                    if let region = u.region, !region.isEmpty { Text(region).lineLimit(1) }
                    if let text = u.fahrzeitText(von: standort) {
                        // Symbol und Text als festes Paar: ein Label verlor hier mit fixedSize() seinen Text.
                        HStack(spacing: 3) {
                            Image(systemName: "car").accessibilityHidden(true)
                            Text(text).lineLimit(1)
                        }
                        .fixedSize()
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
