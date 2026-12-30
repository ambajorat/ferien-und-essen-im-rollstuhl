import SwiftUI
import MapKit
import CoreLocation

// MARK: - Entdecken (3.0): Essen und „In der Nähe" in einem Tab

/// Kategorien im Entdecken-Tab: Essen plus die Arten aus „In der Nähe".
enum EntdeckenKategorie: String, CaseIterable, Identifiable {
    case essen, toilette, parkplatz, hotel, ladestation, sport
    var id: String { rawValue }

    var titel: String {
        switch self {
        case .essen: "Essen"
        case .toilette: "WC"
        case .parkplatz: "Parken"
        case .hotel: "Hotels"
        case .ladestation: "E-Laden"
        case .sport: "Sport"
        }
    }
    var symbol: String {
        switch self {
        case .essen: "fork.knife"
        case .toilette: "toilet.fill"
        case .parkplatz: "parkingsign"
        case .hotel: "bed.double.fill"
        case .ladestation: "bolt.car.fill"
        case .sport: "sportscourt.fill"
        }
    }
    /// Zugehörige Art in „In der Nähe" (Essen hat keine).
    var art: BarriereArt? {
        switch self {
        case .essen: nil
        case .toilette: .toilette
        case .parkplatz: .parkplatz
        case .hotel: .hotel
        case .ladestation: .ladestation
        case .sport: .sport
        }
    }
}

/// Ein Treffer der gemischten Liste.
enum EntdeckenEintrag: Identifiable {
    case restaurant(Restaurant)
    case ort(BarriereOrt)

    var id: String {
        switch self {
        case .restaurant(let r): "r-\(r.id)"
        case .ort(let o): "o-\(o.id)"
        }
    }
    var name: String {
        switch self {
        case .restaurant(let r): r.name
        case .ort(let o): o.name
        }
    }
    var lat: Double {
        switch self {
        case .restaurant(let r): r.lat
        case .ort(let o): o.lat
        }
    }
    var lon: Double {
        switch self {
        case .restaurant(let r): r.lon
        case .ort(let o): o.lon
        }
    }
    var koordinate: CLLocationCoordinate2D { .init(latitude: lat, longitude: lon) }

    /// Restaurants unter 6 Punkten wandern in den unteren Abschnitt.
    var istWenigerGeeignet: Bool {
        if case .restaurant(let r) = self { return !r.geeignet }
        return false
    }
}

/// Ein Suchfeld, Kategorien als Chips, eine gemischte Liste mit Karte.
/// Nutzt die bestehenden Modelle für Restaurants und „In der Nähe" unverändert weiter.
struct EntdeckenView: View {
    @State private var essen = RestaurantsModel()
    @State private var naehe = NaeheModel()
    /// Gewählte Kategorien, kommagetrennt gespeichert.
    @AppStorage("bu_entdecken_kategorien") private var kategorienRoh = "essen,toilette"
    @AppStorage("bu_ansicht_entdecken") private var ansicht = OrtsAnsicht.geteilt
    @State private var eingabe = ""
    @State private var suchtStandort = false
    @State private var zeigtFilter = false
    @State private var zeigtVorschlag = false
    @State private var zeigtScoreInfo = false
    @State private var detailOrt: BarriereOrt?
    @State private var kartenRegion: MKCoordinateRegion?
    @Environment(LocationService.self) private var location

    private var kategorien: Set<EntdeckenKategorie> {
        Set(kategorienRoh.split(separator: ",").compactMap { EntdeckenKategorie(rawValue: String($0)) })
    }
    private var essenBezug: CLLocation? { essen.bezug(standort: location.standort) }
    private var naeheBezug: CLLocation? { naehe.bezug(standort: location.standort) }
    private var bezug: CLLocation? { naeheBezug ?? essenBezug }
    private var sucheAktiv: Bool { !essen.suchtext.trimmingCharacters(in: .whitespaces).isEmpty }
    private var ortsName: String { essen.stadt.isEmpty ? "Mein Standort" : essen.stadt }

    /// Restaurants und Orte der gewählten Kategorien, nächste zuerst.
    private func eintraege() -> [EntdeckenEintrag] {
        let lokale: [Restaurant] = kategorien.contains(.essen) ? essen.gefiltert(standort: essenBezug) : []
        var liste: [EntdeckenEintrag] = lokale.map { EntdeckenEintrag.restaurant($0) }
        let arten = Set(kategorien.compactMap(\.art))
        if !arten.isEmpty {
            var orte = naehe.gefiltert(standort: location.standort).filter { arten.contains($0.art) }
            if !lokale.isEmpty {
                // Die Toilette „im Restaurant" nicht zusätzlich zeigen, wenn das Restaurant
                // selbst in der Liste steht (gleicher Name, weniger als 80 m entfernt).
                let nachName = Dictionary(grouping: lokale, by: { $0.name.lowercased() })
                orte = orte.filter { o in
                    guard o.art == .toilette,
                          o.kennzeichnungen.contains(where: { $0.text == "im Restaurant" }),
                          let gleiche = nachName[o.name.lowercased()] else { return true }
                    return !gleiche.contains { schnelleDistanz($0.lat, $0.lon, o.lat, o.lon) < 80 }
                }
            }
            liste += orte.map { EntdeckenEintrag.ort($0) }
        }
        guard let b = bezug else { return liste }
        let la = b.coordinate.latitude, lo = b.coordinate.longitude
        return liste.map { ($0, schnelleDistanz(la, lo, $0.lat, $0.lon)) }
            .sorted { $0.1 < $1.1 }
            .map(\.0)
    }

    var body: some View {
        let alle = eintraege()
        return NavigationStack {
            VStack(spacing: Theme.Abstand.s) {
                EntprelltesSuchFeld(text: $eingabe, prompt: "Ort, Adresse oder Name",
                                    suchtStandort: suchtStandort,
                                    absenden: { eingabeAbsenden() },
                                    standort: { standortSuchen() },
                                    loeschen: { eingabe = ""; setzeSuchtext("") })
                .onChange(of: eingabe) { _, neu in
                    // Namenssuche erst ab 3 Zeichen; Adressen und der geladene Ort lösen keine aus.
                    let kurz = neu.trimmingCharacters(in: .whitespaces).count < 3
                    setzeSuchtext((neu == essen.stadt || Geocoder.siehtAusWieAdresse(neu) || kurz) ? "" : neu)
                }
                .onChange(of: essen.stadt) { _, neu in eingabe = neu }

                ChipZeile {
                    // Umkreis und Filter vorn – hinter sechs Kategorien lagen sie außerhalb des Bildes.
                    if bezug != nil { UmkreisChip(maxMeter: umkreis) }
                    if kategorien.contains(.essen) {
                        FilterKnopfChip(anzahl: essenFilterAnzahl) { zeigtFilter = true }
                    }
                    ForEach(EntdeckenKategorie.allCases) { kategorieChip($0) }
                }

                kontextZeile(anzahl: alle.count)
                inhalt(alle)
            }
            .padding(.horizontal)
            .navigationTitle("Entdecken")
            .navigationDestination(for: Restaurant.self) { RestaurantDetailView(restaurant: $0) }
            .navigationDestination(item: $detailOrt) { ort in
                OrtDetailView(ort: ort, entfernung: ort.entfernungText(von: naeheBezug))
            }
            .toolbar {
                ToolbarItem {
                    Button("Vorschlagen", systemImage: "plus") { zeigtVorschlag = true }
                }
                ToolbarItem {
                    Button("Bewertung erklärt", systemImage: "questionmark.circle") { zeigtScoreInfo = true }
                }
                ToolbarItem {
                    AnsichtKnopf(ansicht: $ansicht)
                }
            }
            .sheet(isPresented: $zeigtFilter) { filterSheet(anzahl: alle.count) }
            .sheet(isPresented: $zeigtVorschlag) { VorschlagSheet() }
            .sheet(isPresented: $zeigtScoreInfo) { ScoreInfoSheet() }
            .onChange(of: essen.osmErgaenzen) { Task { await essen.laden() } }
            .onChange(of: essen.zeigeUngepruefte) { Task { await essen.laden() } }
            .task {
                // Nur beim ersten Erscheinen laden – nicht bei jeder Rückkehr aus dem Detail.
                Task { await essen.bestandLaden() }   // Namenssuche sofort möglich
                guard naehe.orte.isEmpty, essen.restaurants.isEmpty else { return }
                if let standort = await location.aktuellePosition() {
                    await ladenFuer(standort)
                }
            }
        }
    }

    // MARK: Kopf

    private func kategorieChip(_ k: EntdeckenKategorie) -> some View {
        let an = kategorien.contains(k)
        return Button {
            umschalten(k)
        } label: {
            FilterChipLabel(symbol: an ? "checkmark" : k.symbol, text: k.titel, aktiv: an)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(k.titel)
        .accessibilityAddTraits(an ? .isSelected : [])
    }

    /// Kategorie an/aus – mindestens eine bleibt gewählt.
    private func umschalten(_ k: EntdeckenKategorie) {
        var wahl = kategorien
        if wahl.contains(k) {
            if wahl.count > 1 { wahl.remove(k) }
        } else {
            wahl.insert(k)
        }
        kategorienRoh = EntdeckenKategorie.allCases.filter { wahl.contains($0) }
            .map(\.rawValue).joined(separator: ",")
    }

    /// Ein Umkreis für beides: Restaurants filtern lokal, „In der Nähe" lädt neu.
    private var umkreis: Binding<Double> {
        Binding(get: { naehe.maxEntfernungMeter }, set: { neu in
            naehe.maxEntfernungMeter = neu
            essen.maxEntfernungMeter = neu
            if naehe.zentrum != nil { Task { await naehe.neuLaden() } }
        })
    }

    /// Feinfilter der Restaurants ohne den Umkreis (der hat seinen eigenen Chip).
    private var essenFilterAnzahl: Int {
        essen.aktiveFilterAnzahl - (essen.maxEntfernungMeter > 0 ? 1 : 0)
    }

    @ViewBuilder private func kontextZeile(anzahl: Int) -> some View {
        if sucheAktiv {
            KontextZeile(symbol: "magnifyingglass", text: "„\(essen.suchtext)“ · \(anzahl) Treffer") {
                Button("Als Ort suchen") { alsOrtSuchen() }
                    .font(.caption.weight(.semibold))
            }
        } else if naehe.zentrum != nil || !essen.stadt.isEmpty {
            KontextZeile(symbol: essen.ortAusStandort ? "location.fill" : "mappin.circle.fill",
                         text: "\(ortsName) · nächste zuerst · \(anzahl) Treffer")
        }
    }

    private func filterSheet(anzahl: Int) -> some View {
        FilterSheetRahmen(titel: "Filter für Restaurants",
                          knopfText: anzahl == 1 ? "1 Treffer anzeigen" : "\(anzahl) Treffer anzeigen",
                          zuruecksetzen: {
                              let bisher = essen.maxEntfernungMeter   // gehört zum Umkreis-Chip
                              essen.filterZuruecksetzen()
                              essen.maxEntfernungMeter = bisher
                          }) {
            Section {
                PunkteAuswahl(schwelle: $essen.scoreSchwelle)
            } header: {
                Text("Mindestpunkte")
            } footer: {
                Text("Bewertung von 10 – „6+“ = ab 6 Punkten")
            }
            Section {
                if essen.istHamburg {
                    Toggle("Mehr Orte aus OpenStreetMap", systemImage: "map", isOn: $essen.osmErgaenzen)
                }
                Toggle("Auch ungeprüfte zeigen", systemImage: "questionmark.circle", isOn: $essen.zeigeUngepruefte)
            } footer: {
                Text("„Ungeprüfte“ sind Restaurants ohne Angabe zur Barrierefreiheit (grau).")
            }
        }
    }

    // MARK: Inhalt

    @ViewBuilder private func inhalt(_ alle: [EntdeckenEintrag]) -> some View {
        if alle.isEmpty {
            if essen.laedt || naehe.laedt {
                ProgressView().frame(maxHeight: .infinity)
            } else if let fehler = naehe.fehler ?? essen.fehler {
                ContentUnavailableView(fehler, systemImage: "exclamationmark.triangle")
            } else if naehe.zentrum == nil && essen.stadt.trimmingCharacters(in: .whitespaces).isEmpty {
                // Startzustand ohne Standort-Freigabe: zur Eingabe einladen.
                ContentUnavailableView {
                    Label("Was suchst du?", systemImage: "map")
                } description: {
                    Text("Ort, Adresse oder Name eingeben – oder tippe auf \(Image(systemName: "location.fill")) im Suchfeld.")
                }
            } else {
                ContentUnavailableView("Keine Treffer", systemImage: "magnifyingglass",
                                       description: Text("Wähle eine andere Kategorie oder vergrößere den Umkreis."))
            }
        } else {
            KarteListeRahmen(ansicht: ansicht, karte: { karte(alle) }, liste: { liste(alle) })
        }
    }

    private func liste(_ alle: [EntdeckenEintrag]) -> some View {
        // Bei der Namenssuche bleibt es eine Liste – sonst stehen schwache Restaurants unten.
        let gruppiert = !sucheAktiv
        let oben: [EntdeckenEintrag] = gruppiert ? alle.filter { !$0.istWenigerGeeignet } : alle
        let unten: [EntdeckenEintrag] = gruppiert ? alle.filter { $0.istWenigerGeeignet } : []
        return List {
            if essen.ergaenzeOSM && kategorien.contains(.essen) {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Ergänze OpenStreetMap-Einträge …")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            ForEach(oben) { zeile($0) }
            if !unten.isEmpty {
                Section {
                    ForEach(unten) { zeile($0) }
                } header: {
                    Text("Weniger geeignete Restaurants · \(unten.count)")
                }
            }
        }
        .listStyle(.plain)
        .scrollDismissesKeyboard(.immediately)
    }

    @ViewBuilder private func zeile(_ eintrag: EntdeckenEintrag) -> some View {
        switch eintrag {
        case .restaurant(let r):
            NavigationLink(value: r) { RestaurantZeile(r: r, bezug: essenBezug) }
        case .ort(let o):
            BarriereOrtZeile(ort: o, entfernung: o.entfernungText(von: naeheBezug),
                             oeffneDetail: { detailOrt = o })
        }
    }

    private func karte(_ alle: [EntdeckenEintrag]) -> some View {
        let punkte = kartenPunkte(alle)
        return Map(position: $naehe.kamera) {
            ForEach(punkte) { punkt in
                Annotation(punkt.titel, coordinate: punkt.koordinate) {
                    kartenMarker(punkt)
                }
            }
            UserAnnotation()
        }
        .onMapCameraChange(frequency: .onEnd) { ctx in
            kartenRegion = ctx.region   // nur merken, nicht ins Binding schreiben (stört sonst Pinch)
        }
        .onAppear {
            if let region = kartenRegion { naehe.kamera = .region(region) }
        }
        .overlay(alignment: .bottomTrailing) {
            MapZoomButtons(zoomIn: { zoom(0.5) }, zoomOut: { zoom(2) })
        }
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    /// Bündelt nahe beieinander liegende Treffer zu einer Zahl, damit sich die Marker nicht
    /// überdecken. Raster über den sichtbaren Ausschnitt; weiter hineingezoomt lösen sich
    /// die Bündel auf. Geteilte Ansicht: ohne schwache Restaurants (außer bei Namenssuche).
    private func kartenPunkte(_ alle: [EntdeckenEintrag]) -> [KartenPunkt] {
        let quelle = (ansicht == .geteilt && !sucheAktiv) ? alle.filter { !$0.istWenigerGeeignet } : alle
        guard let region = kartenRegion else {
            // Ausschnitt noch unbekannt (direkt nach einer Suche): die nächsten 60 einzeln.
            return quelle.prefix(60).map { KartenPunkt.einzel($0) }
        }
        // Nur der sichtbare Ausschnitt plus Rand.
        let minLat = region.center.latitude - region.span.latitudeDelta * 0.75
        let maxLat = region.center.latitude + region.span.latitudeDelta * 0.75
        let minLon = region.center.longitude - region.span.longitudeDelta * 0.75
        let maxLon = region.center.longitude + region.span.longitudeDelta * 0.75
        let sichtbar = quelle.filter { $0.lat >= minLat && $0.lat <= maxLat && $0.lon >= minLon && $0.lon <= maxLon }
        // Ganz nah herangezoomt nicht mehr bündeln – sonst ließen sich zwei Einträge
        // am selben Haus nie einzeln antippen.
        if region.span.latitudeDelta <= 0.004 {
            return sichtbar.prefix(150).map { KartenPunkt.einzel($0) }
        }
        let zeilen = ansicht == .geteilt ? 4.0 : 8.0
        let dLat = region.span.latitudeDelta / zeilen
        let dLon = region.span.longitudeDelta / 5.0
        var zellen: [String: [EntdeckenEintrag]] = [:]
        var reihenfolge: [String] = []
        for eintrag in sichtbar {
            let schluessel = "\(Int((eintrag.lat / dLat).rounded(.down))):\(Int((eintrag.lon / dLon).rounded(.down)))"
            if zellen[schluessel] == nil { reihenfolge.append(schluessel) }
            zellen[schluessel, default: []].append(eintrag)
        }
        var punkte: [KartenPunkt] = []
        for schluessel in reihenfolge {
            guard let inhalt = zellen[schluessel], let erster = inhalt.first else { continue }
            if inhalt.count == 1 {
                punkte.append(.einzel(erster))
            } else {
                let lat = inhalt.map(\.lat).reduce(0, +) / Double(inhalt.count)
                let lon = inhalt.map(\.lon).reduce(0, +) / Double(inhalt.count)
                punkte.append(.gruppe(schluessel: schluessel,
                                      mitte: CLLocationCoordinate2D(latitude: lat, longitude: lon),
                                      anzahl: inhalt.count))
            }
        }
        return punkte
    }

    @ViewBuilder private func kartenMarker(_ punkt: KartenPunkt) -> some View {
        switch punkt {
        case .einzel(let eintrag):
            marker(eintrag)
        case .gruppe(_, let mitte, let anzahl):
            // Weiße Kapsel – bewusst anders als der runde Score-Kreis.
            Button {
                hineinzoomen(auf: mitte)
            } label: {
                Text("\(anzahl)")
                    .font(.system(.subheadline, design: .rounded, weight: .bold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 10)
                    .frame(minWidth: 36, minHeight: 36)
                    .background(Color.white, in: Capsule())
                    .overlay(Capsule().stroke(Color.black.opacity(0.35), lineWidth: 1))
                    .shadow(radius: 2)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(anzahl) Orte")
            .accessibilityHint("Vergrößert die Karte an dieser Stelle")
        }
    }

    /// Bündel angetippt: auf dessen Mitte zoomen, bis es sich auflöst.
    private func hineinzoomen(auf mitte: CLLocationCoordinate2D) {
        guard var region = kartenRegion else { return }
        region.center = mitte
        region.span = MKCoordinateSpan(
            latitudeDelta: max(0.002, region.span.latitudeDelta * 0.4),
            longitudeDelta: max(0.002, region.span.longitudeDelta * 0.4))
        kartenRegion = region
        withAnimation(sanft(.easeInOut(duration: 0.25))) { naehe.kamera = .region(region) }
    }

    @ViewBuilder private func marker(_ eintrag: EntdeckenEintrag) -> some View {
        switch eintrag {
        case .restaurant(let r):
            NavigationLink(value: r) {
                ScoreBadge(score: r.score)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: r.name))
            .accessibilityValue(Text(verbatim: r.score.map {
                "Restaurant, Bewertung \($0.formatted(.number.precision(.fractionLength(0...1)))) von 10"
            } ?? "Restaurant, keine Bewertung"))
            .accessibilityAddTraits(.isButton)
        case .ort(let o):
            BarriereMarker(ort: o, oeffneDetail: { detailOrt = o })
        }
    }

    private func zoom(_ faktor: Double) {
        guard var region = kartenRegion else { return }
        region.span = MKCoordinateSpan(
            latitudeDelta: min(120, max(0.002, region.span.latitudeDelta * faktor)),
            longitudeDelta: min(120, max(0.002, region.span.longitudeDelta * faktor)))
        kartenRegion = region
        withAnimation(sanft(.easeInOut(duration: 0.25))) { naehe.kamera = .region(region) }
    }

    // MARK: Suchen und Laden

    private func setzeSuchtext(_ text: String) {
        essen.suchtext = text
        naehe.suchtext = text
    }

    /// Absenden entscheidet: Gibt es Treffer mit diesem NAMEN (und sieht der Text nicht
    /// wie eine Stadt oder Adresse aus), bleibt die Namenssuche – sonst wird der Ort geladen.
    private func eingabeAbsenden() {
        tastaturSchliessen()
        let q = eingabe.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        if !Geocoder.siehtAusWieAdresse(q), !essen.siehtAusWieOrt(q) {
            let essenTreffer = kategorien.contains(.essen) && essen.namensTreffer(q) > 0
            let ortTreffer = naehe.orte.contains { $0.name.localizedCaseInsensitiveContains(q) }
            if essenTreffer || ortTreffer {
                setzeSuchtext(q)
                return
            }
        }
        alsOrtSuchen()
    }

    /// Eingabe ausdrücklich als Ort oder Adresse laden – für beide Modelle.
    private func alsOrtSuchen() {
        tastaturSchliessen()
        kartenRegion = nil
        setzeSuchtext("")
        let text = eingabe.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        essen.ortAusStandort = false
        essen.stadt = text
        naehe.adresse = text
        Task { await essen.laden() }
        Task { await naehe.ladenFuerAdresse() }
    }

    private func standortSuchen() {
        tastaturSchliessen()
        kartenRegion = nil
        Task {
            suchtStandort = true
            defer { suchtStandort = false }
            if let standort = await location.aktuellePosition(erzwingeNeu: true) {
                await ladenFuer(standort)
            } else {
                naehe.fehler = "Standort nicht verfügbar – bitte in den Einstellungen freigeben."
            }
        }
    }

    /// Beide Modelle um den Standort laden.
    private func ladenFuer(_ standort: CLLocation) async {
        setzeSuchtext("")
        naehe.adresse = ""
        Task { await essen.ladenFuerStandort(standort) }
        await naehe.ladenFuerStandort(standort)
    }
}

/// Ein Marker auf der Entdecken-Karte: ein einzelner Treffer oder ein Bündel.
private enum KartenPunkt: Identifiable {
    case einzel(EntdeckenEintrag)
    case gruppe(schluessel: String, mitte: CLLocationCoordinate2D, anzahl: Int)

    var id: String {
        switch self {
        case .einzel(let eintrag): eintrag.id
        case .gruppe(let schluessel, _, _): "g-\(schluessel)"
        }
    }
    var koordinate: CLLocationCoordinate2D {
        switch self {
        case .einzel(let eintrag): eintrag.koordinate
        case .gruppe(_, let mitte, _): mitte
        }
    }
    var titel: String {
        switch self {
        case .einzel(let eintrag): eintrag.name
        case .gruppe: ""   // die Zahl steht in der Kapsel
        }
    }
}
