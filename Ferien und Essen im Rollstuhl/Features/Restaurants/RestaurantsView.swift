import SwiftUI
import MapKit
import CoreLocation

@Observable
final class RestaurantsModel {
    /// Startet leer: beim ersten Öffnen wird der Standort versucht (siehe .task),
    /// sonst wartet das Feld auf eine Eingabe – kein fest verdrahtetes „Hamburg" mehr.
    var stadt = ""
    var restaurants: [Restaurant] = []
    var laedt = false
    var ergaenzeOSM = false      // Kuratierte sind da, OSM lädt noch nach
    var fehler: String?
    var scoreSchwelle = 0
    var quellenFilter: Quelle?
    var suchtext = ""
    var maxEntfernungMeter: Double = 0   // 0 = aus (nur mit Standort wirksam)
    var kamera: MapCameraPosition = .region(.init(
        center: .init(latitude: 53.55, longitude: 9.99),
        span: .init(latitudeDelta: 0.15, longitudeDelta: 0.25)))

    /// Filtert nach Punkten, Quelle, Volltext und Entfernung; sortiert nach Nähe
    /// (falls Standort vorhanden), sonst nach Punkten.
    func gefiltert(standort: CLLocation?) -> [Restaurant] {
        // Mit Standort nach Nähe sortieren, sonst nach Punkten.
        func sortiere(_ liste: [Restaurant]) -> [Restaurant] {
            liste.sorted { a, b in
                if let s = standort {
                    return (a.entfernungMeter(von: s) ?? .greatestFiniteMagnitude)
                         < (b.entfernungMeter(von: s) ?? .greatestFiniteMagnitude)
                }
                return (a.score ?? 0) > (b.score ?? 0)
            }
        }

        // Merkliste: gespeicherte Einträge (auch aus anderen Städten), unabhängig
        // vom geladenen Umkreis – nur die Volltextsuche greift zusätzlich.
        let q = suchtext.trimmingCharacters(in: .whitespaces)
        if nurGemerkte {
            return sortiere(Merkliste.shared.restaurants.filter { r in
                q.isEmpty || r.name.localizedCaseInsensitiveContains(q)
                    || (r.district ?? "").localizedCaseInsensitiveContains(q)
            })
        }
        // Namenssuche über den GESAMTEN Bestand (bundesweit), nicht nur den Umkreis –
        // Punkte-/Entfernungsfilter werden ignoriert, damit man einen Eintrag immer findet.
        // Nächste zuerst; ohne Standort nach Punkten. Auf 200 Treffer begrenzt.
        if !q.isEmpty {
            let basis = bestandKomplett.isEmpty ? restaurants : bestandKomplett
            let treffer = basis.filter { r in
                r.name.localizedCaseInsensitiveContains(q)
                || (q.count >= 4 && ((r.district ?? "").localizedCaseInsensitiveContains(q)
                    || (r.adresse ?? "").localizedCaseInsensitiveContains(q)
                    || r.stadt.localizedCaseInsensitiveContains(q)))
            }
            return Array(sortiere(treffer).prefix(200))
        }

        return sortiere(restaurants
            .filter { scoreSchwelle == 0 || ($0.score ?? 0) >= Double(scoreSchwelle) }
            .filter { quellenFilter == nil || $0.quelle == quellenFilter }
            .filter { r in
                guard maxEntfernungMeter > 0, let s = standort else { return true }
                return (r.entfernungMeter(von: s) ?? .greatestFiniteMagnitude) <= maxEntfernungMeter
            })
    }

    /// OSM-Einträge in Hamburg zusätzlich zur Kern-Liste laden (wie der Schalter auf der Website).
    var osmErgaenzen = true
    /// Optional auch Restaurants ohne Rollstuhl-Tag (Zustand „unbekannt") zeigen.
    var zeigeUngepruefte = false
    /// Nur die Merkliste zeigen (gespeicherte Restaurants, ortsunabhängig).
    var nurGemerkte = false
    /// Kompletter Bestand (Hamburg-Liste + bundesweiter Feed) für die Namenssuche –
    /// damit man „Bullerei" findet, ohne erst Hamburg zu laden.
    var bestandKomplett: [Restaurant] = []

    func bestandLaden() async {
        guard bestandKomplett.isEmpty else { return }
        async let kuratiert = (try? CuratedDataService.hamburgRestaurants()) ?? []
        async let feed = RestaurantFeed.shared.alle() ?? []
        let (k, f) = await (kuratiert, feed)
        // OSM-Dubletten der kuratierten Einträge (ähnlicher Name, < 150 m) raus –
        // sonst erscheint „Bullerei" zweimal. Nur Hamburg-Umkreis prüfen (schnell).
        let hh = Self.hamburgBBox
        bestandKomplett = k + f.filter { o in
            guard o.lat >= hh.s, o.lat <= hh.n, o.lon >= hh.w, o.lon <= hh.o else { return true }
            return !k.contains { $0.istWahrscheinlichDasselbe(wie: o) }
        }
    }
    var istHamburg: Bool { stadt.lowercased().contains("hamburg") }

    /// Hamburg-Kartenausschnitt (fest, spart die Nominatim-Anfrage).
    static let hamburgBBox = (s: 53.39, w: 9.73, n: 53.74, o: 10.33)

    /// „In meiner Nähe“: Standort → Ortsname (Reverse-Geocoding) → laden.
    func ladenFuerStandort(_ standort: CLLocation) async {
        if let ort = await Self.stadtName(fuer: standort) { stadt = ort }
        // Karte direkt auf den aktuellen Standort zentrieren.
        kamera = .region(.init(center: standort.coordinate,
                               span: .init(latitudeDelta: 0.08, longitudeDelta: 0.08)))
        await laden()
    }

    /// Ortsname zu einem Standort. iOS 26+: neue MapKit-API; darunter: CLGeocoder.
    private static func stadtName(fuer standort: CLLocation) async -> String? {
        if #available(iOS 26, *) {
            guard let anfrage = MKReverseGeocodingRequest(location: standort),
                  let treffer = try? await anfrage.mapItems.first else { return nil }
            return treffer.addressRepresentations?.cityName ?? treffer.name
        } else {
            let treffer = try? await CLGeocoder().reverseGeocodeLocation(standort)
            return treffer?.first?.locality ?? treffer?.first?.name
        }
    }

    /// Hamburg: kuratiertes JSON, optional um OSM/Wheelmap ergänzt.
    /// Andere Stadt: Nominatim → Overpass, wie die Website.
    /// Zählt Ladevorgänge; ein langsamer, veralteter Lauf darf den neueren
    /// nicht überschreiben (sonst „Ergebnisse verschwinden wieder“).
    private var ladeGeneration = 0

    func laden() async {
        // Ohne Ort nichts laden (Startzustand) – die View zeigt dann den Hinweis.
        guard !stadt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        Task { await bestandLaden() }
        ladeGeneration += 1
        let generation = ladeGeneration
        func aktuell() -> Bool { generation == ladeGeneration }

        laedt = true; fehler = nil
        defer { if aktuell() { laedt = false; ergaenzeOSM = false } }
        do {
            if istHamburg {
                let kuratiert = try await CuratedDataService.hamburgRestaurants()
                guard aktuell() else { return }
                restaurants = kuratiert
                if osmErgaenzen {
                    // Kuratierte Liste ist da → sofort anzeigen, Spinner weg.
                    laedt = false
                    ergaenzeOSM = true
                    // Vorgebackenen Feed auf Hamburg zuschneiden → sofort, ohne Overpass.
                    var osm = await RestaurantFeed.shared.imBBox(Self.hamburgBBox) ?? []
                    if osm.isEmpty || zeigeUngepruefte {
                        // Feed leer oder „auch ungeprüfte" → Live-Overpass (letzten Stand sofort zeigen).
                        if let cache = OverpassService.restaurantsCacheStand(bbox: Self.hamburgBBox, nurBarrierefrei: !zeigeUngepruefte) {
                            restaurants = kuratiert + cache.filter { k in
                                !kuratiert.contains { $0.istWahrscheinlichDasselbe(wie: k) }
                            }
                        }
                        osm = (try? await OverpassService.restaurants(
                            bbox: Self.hamburgBBox, stadt: "Hamburg", nurBarrierefrei: !zeigeUngepruefte)) ?? []
                    }
                    guard aktuell() else { return }
                    // Dubletten (nah beieinander + ähnlicher Name) fliegen raus.
                    let neu = osm.filter { kandidat in
                        !kuratiert.contains { $0.istWahrscheinlichDasselbe(wie: kandidat) }
                    }
                    restaurants = kuratiert + neu
                }
            } else {
                // Eingabe kann eine Stadt ODER eine Adresse sein → robust geocodieren
                // (Apple zuerst) und einen Umkreis darum laden. Schneller als die
                // ganze Stadt und erlaubt konkrete Adressen.
                guard let p = await Geocoder.koordinate(fuer: stadt) else {
                    if restaurants.isEmpty { fehler = "Ort oder Adresse nicht gefunden." }
                    return
                }
                guard aktuell() else { return }
                // ~6 km Halbkante; Längengrad wegen der Breite (~51°N) weiter fassen.
                let dLat = 0.055, dLon = 0.085
                let box = (s: p.latitude - dLat, w: p.longitude - dLon,
                           n: p.latitude + dLat, o: p.longitude + dLon)
                kamera = .region(.init(center: p,
                                       span: .init(latitudeDelta: dLat * 2.4, longitudeDelta: dLon * 2.4)))
                // Vorgebackener Feed (bundesweit, barrierefrei) → sofort & zuverlässig, ohne
                // Overpass. Genügt für den Standardfall; „auch ungeprüfte" braucht Overpass
                // (ungetaggte Orte fehlen im Feed).
                if let feed = await RestaurantFeed.shared.imBBox(box), !feed.isEmpty {
                    guard aktuell() else { return }
                    restaurants = feed
                    laedt = false
                    if !zeigeUngepruefte { return }
                }
                // Feed leer ODER „auch ungeprüfte" aktiv → Live-Overpass, letzten Stand sofort zeigen.
                if let cache = OverpassService.restaurantsCacheStand(bbox: box, nurBarrierefrei: !zeigeUngepruefte) {
                    restaurants = cache
                    laedt = false
                }
                let gefunden = try await OverpassService.restaurants(bbox: box, stadt: stadt, nurBarrierefrei: !zeigeUngepruefte)
                guard aktuell() else { return }
                restaurants = gefunden
            }
        } catch {
            guard aktuell() else { return }
            // Nicht-destruktiv: Fehler nur zeigen, wenn wir nichts anzuzeigen haben.
            if restaurants.isEmpty { fehler = "Daten konnten nicht geladen werden." }
        }
    }
}

struct RestaurantsView: View {
    @State private var model = RestaurantsModel()
    @State private var zeigtKarte = false
    @State private var zeigtVorschlag = false
    @State private var zeigtScoreInfo = false
    @State private var kartenRegion: MKCoordinateRegion?
    @State private var suchtStandort = false
    @Environment(LocationService.self) private var location

    var body: some View {
        NavigationStack {
            VStack(spacing: Theme.Abstand.s) {
                HStack(spacing: Theme.Abstand.s) {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField("Stadt oder Adresse", text: $model.stadt)
                            .submitLabel(.search)
                            .autocorrectionDisabled()
                            .onSubmit { stadtLaden() }
                        // Kompass „In meiner Nähe" direkt im Feld (Stadt aus Standort).
                        Button { standortSuchen() } label: {
                            if suchtStandort {
                                ProgressView().controlSize(.small)
                            } else {
                                Image(systemName: "location.fill").foregroundStyle(Theme.akzent)
                            }
                        }
                        .disabled(suchtStandort)
                        .accessibilityLabel("Stadt aus meinem Standort")
                    }
                    .padding(.horizontal, 10).padding(.vertical, 9)
                    .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10))

                    Button("Anzeigen") { stadtLaden() }
                        .buttonStyle(.borderedProminent)
                }
                ScoreFilter(schwelle: $model.scoreSchwelle)
                ChipZeile {
                    if !Merkliste.shared.restaurants.isEmpty || model.nurGemerkte {
                        FilterToggleChip(symbol: "heart", text: "Gemerkt", an: $model.nurGemerkte)
                    }
                    if location.standort != nil {
                        UmkreisChip(maxMeter: $model.maxEntfernungMeter)
                    }
                    if model.istHamburg {
                        FilterToggleChip(symbol: "map", text: "Mehr Orte", an: $model.osmErgaenzen)
                            .onChange(of: model.osmErgaenzen) { Task { await model.laden() } }
                    }
                    FilterToggleChip(symbol: "questionmark.circle", text: "auch ungeprüfte",
                                     an: $model.zeigeUngepruefte)
                        .onChange(of: model.zeigeUngepruefte) { Task { await model.laden() } }
                }
                Picker("Ansicht", selection: $zeigtKarte) {
                    Label("Liste", systemImage: "list.bullet").tag(false)
                    Label("Karte", systemImage: "map").tag(true)
                }
                .pickerStyle(.segmented)

                BestandSucheFeld(text: $model.suchtext,
                                 prompt: "Restaurant suchen – Name, bundesweit")

                if model.laedt { ProgressView().frame(maxHeight: .infinity) }
                else if let fehler = model.fehler {
                    ContentUnavailableView(fehler, systemImage: "exclamationmark.triangle")
                }
                else if model.restaurants.isEmpty, !model.nurGemerkte,
                        model.suchtext.trimmingCharacters(in: .whitespaces).isEmpty,
                        model.stadt.trimmingCharacters(in: .whitespaces).isEmpty {
                    // Startzustand ohne Standort-Freigabe: freundlich zur Eingabe einladen.
                    ContentUnavailableView {
                        Label("Wo möchtest du essen?", systemImage: "fork.knife")
                    } description: {
                        Text("Stadt oder Adresse eingeben – oder tippe auf \(Image(systemName: "location.fill")) im Suchfeld.")
                    }
                }
                else if zeigtKarte { karte } else { liste }
            }
            .padding(.horizontal)
            .navigationTitle("Essen im Rollstuhl")
            .toolbar {
                ToolbarItem {
                    Button("Vorschlagen", systemImage: "plus") { zeigtVorschlag = true }
                }
                ToolbarItem {
                    // Fragezeichen statt „i“ – das i-Symbol gehört dem Info-Tab
                    // unten und führte sonst scheinbar auf zwei verschiedene Seiten.
                    Button("Bewertung erklärt", systemImage: "questionmark.circle") { zeigtScoreInfo = true }
                }
            }
            .task {
                // Nur beim ersten Erscheinen laden – nicht bei jeder Rückkehr
                // aus der Detailansicht (sonst „Liste kurz weg / verschwindet“).
                Task { await model.bestandLaden() }   // Namenssuche sofort möglich
                guard model.restaurants.isEmpty else { return }
                if model.stadt.isEmpty {
                    // Erststart: Standort versuchen; ohne Freigabe bleibt das
                    // Feld leer und die View zeigt den Eingabe-Hinweis.
                    if let standort = await location.aktuellePosition() {
                        await model.ladenFuerStandort(standort)
                    }
                } else {
                    await model.laden()
                }
            }
            .sheet(isPresented: $zeigtVorschlag) { VorschlagSheet() }
            .sheet(isPresented: $zeigtScoreInfo) { ScoreInfoSheet() }
        }
    }

    /// Stadt laden und die Karte anschließend dorthin springen lassen.
    private func stadtLaden() {
        tastaturSchliessen()
        kartenRegion = nil
        Task { await model.laden() }
    }

    /// „In meiner Nähe" – Stadt aus dem aktuellen Standort, robust (frischer Fix, Spinner).
    private func standortSuchen() {
        tastaturSchliessen()
        kartenRegion = nil
        Task {
            suchtStandort = true
            defer { suchtStandort = false }
            if let standort = await location.aktuellePosition(erzwingeNeu: true) {
                await model.ladenFuerStandort(standort)
            } else {
                model.fehler = "Standort nicht verfügbar – bitte in den Einstellungen freigeben."
            }
        }
    }

    private var liste: some View {
        List {
            if model.ergaenzeOSM {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Ergänze OpenStreetMap-Einträge …")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            ForEach(model.gefiltert(standort: location.standort)) { r in
            NavigationLink(value: r) {
                HStack(spacing: Theme.Abstand.m) {
                    ScoreBadge(score: r.score)
                    VStack(alignment: .leading, spacing: Theme.Abstand.xs) {
                        Text(r.name).font(.headline)
                        HStack(spacing: Theme.Abstand.s) {
                            Text(r.quelle.label)
                            if let dist = r.entfernungText(von: location.standort) {
                                Label(dist, systemImage: "location.fill")
                                    .foregroundStyle(Theme.akzent)
                            }
                            // „jetzt geöffnet/geschlossen" – nur wenn Öffnungszeiten auswertbar sind.
                            if let offen = r.offenJetzt {
                                Text(offen ? "geöffnet" : "geschlossen")
                                    .foregroundStyle(offen ? .green : .orange)
                            }
                        }
                        .font(.subheadline).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: Theme.Abstand.s)
                    if Merkliste.shared.istGemerkt(r) {
                        Image(systemName: "heart.fill").foregroundStyle(.red).font(.caption)
                            .accessibilityLabel("Auf der Merkliste")
                    }
                    Circle().fill(r.score == nil ? .gray : (r.istGruen ? .green : .red)).frame(width: 10)
                        .accessibilityLabel(r.score == nil ? "Barrierefreiheit unbekannt"
                            : (r.istGruen ? "Toilette barrierefrei oder eingeschränkt" : "Toilette nicht erreichbar oder unbekannt"))
                }
                .padding(.vertical, Theme.Abstand.xs + 2)
            }
            }
        }
        .listStyle(.plain)
        .scrollDismissesKeyboard(.immediately)
        .navigationDestination(for: Restaurant.self) { RestaurantDetailView(restaurant: $0) }
    }

    private var karte: some View {
        Map(position: $model.kamera) {
            ForEach(model.gefiltert(standort: location.standort)) { r in
                Annotation(r.name, coordinate: r.koordinate) {
                    NavigationLink(value: r) {
                        ScoreBadge(score: r.score)
                            .overlay(alignment: .bottomTrailing) {
                                Circle().fill(r.istGruen ? .green : .red).frame(width: 10)
                            }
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
            if let region = kartenRegion { model.kamera = .region(region) }
        }
        .overlay(alignment: .bottomTrailing) {
            MapZoomButtons(zoomIn: { zoom(0.5) }, zoomOut: { zoom(2) })
        }
        .navigationDestination(for: Restaurant.self) { RestaurantDetailView(restaurant: $0) }
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    /// Zoomt durch Skalieren der aktuellen Kartenregion (Faktor < 1 = rein).
    private func zoom(_ faktor: Double) {
        guard var region = kartenRegion else { return }
        region.span = MKCoordinateSpan(
            latitudeDelta: min(120, max(0.002, region.span.latitudeDelta * faktor)),
            longitudeDelta: min(120, max(0.002, region.span.longitudeDelta * faktor)))
        kartenRegion = region
        withAnimation(.easeInOut(duration: 0.25)) { model.kamera = .region(region) }
    }
}
