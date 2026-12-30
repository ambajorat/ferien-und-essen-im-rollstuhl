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

    /// Mittelpunkt des geladenen Orts (geocodiert bzw. Hamburg-City) und ob der Ort
    /// aus dem GPS-Standort kam (dann zählt der Standort, sonst der gesuchte Ort).
    var zentrum: CLLocation?
    var ortAusStandort = false

    /// Bezugspunkt für Sortierung, Entfernung und Umkreis: Ist ein Ort eingegeben,
    /// zählt der GESUCHTE Ort („Hamburg" → Hamburg, nicht Pinneberg); beim
    /// Standort-Pfeil der aktuelle Standort. Jeweils mit Fallback.
    func bezug(standort: CLLocation?) -> CLLocation? {
        ortAusStandort ? (standort ?? zentrum) : (zentrum ?? standort)
    }

    /// Filtert nach Punkten, Quelle, Volltext und Entfernung; sortiert nach Nähe
    /// zum Bezugspunkt (falls vorhanden), sonst nach Punkten.
    @ObservationIgnored private var cacheSchluessel = ""
    @ObservationIgnored private var cacheErgebnis: [Restaurant] = []
    @ObservationIgnored private var basisSchluessel = ""
    @ObservationIgnored private var basisErgebnis: [Restaurant] = []

    /// Gecachte Variante – die View fragt pro Render mehrfach (Kontextzeile, Liste, Sheet).
    func gefiltert(standort: CLLocation?) -> [Restaurant] {
        let pos = standort.map { "\(Int($0.coordinate.latitude * 2000)),\(Int($0.coordinate.longitude * 2000))" } ?? "-"
        let schluessel = [suchtext, "\(nurGemerkte)", "\(scoreSchwelle)", "\(String(describing: quellenFilter))",
                          "\(maxEntfernungMeter)", pos, "\(restaurants.count)", String(describing: restaurants.last?.id), "\(bestandKomplett.count)",
                          "\(Merkliste.shared.restaurants.count)", "\(ladeGeneration)", "\(ergaenzeOSM)", "\(laedt)"]
            .joined(separator: "|")
        if schluessel == cacheSchluessel { return cacheErgebnis }
        let ergebnis = berechneGefiltert(standort: standort)
        cacheSchluessel = schluessel
        cacheErgebnis = ergebnis
        return ergebnis
    }

    private func berechneGefiltert(standort: CLLocation?) -> [Restaurant] {
        // Mit Standort nach Nähe sortieren, sonst nach Punkten.
        // Entfernung EINMAL pro Eintrag (schnelle Formel) statt 2 CLLocations pro Vergleich.
        func sortiere(_ liste: [Restaurant]) -> [Restaurant] {
            if let s = standort {
                let la = s.coordinate.latitude, lo = s.coordinate.longitude
                return liste.map { ($0, schnelleDistanz(la, lo, $0.lat, $0.lon)) }
                    .sorted { $0.1 < $1.1 }.map(\.0)
            }
            return liste.sorted { ($0.score ?? 0) > ($1.score ?? 0) }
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
        if q.count >= 3 {   // 1–2 Zeichen treffen zehntausende Einträge → erst ab 3
            let treffer: [Restaurant]
            if !bestandKomplett.isEmpty, suchIndex.count == bestandKomplett.count {
                let f = suchFaltung(q), mitRest = q.count >= 4
                treffer = zip(bestandKomplett, suchIndex).compactMap { r, i in
                    (i.name.contains(f) || (mitRest && i.rest.contains(f))) ? r : nil
                }
            } else {
            // Index noch im Aufbau → NIE den Gesamtbestand (84k) mit localized-Vergleich
            // durchsuchen, sondern nur den geladenen Umkreis (klein, schnell).
            treffer = restaurants.filter { r in
                r.name.localizedCaseInsensitiveContains(q)
                || (q.count >= 4 && ((r.district ?? "").localizedCaseInsensitiveContains(q)
                    || (r.adresse ?? "").localizedCaseInsensitiveContains(q)
                    || r.stadt.localizedCaseInsensitiveContains(q)))
            }
            }
            return Array(sortiere(treffer).prefix(200))
        }

        // Grundliste (ohne Suchtext) separat cachen: Tippen ändert sie nicht → nie neu sortieren.
        let pos = standort.map { "\(Int($0.coordinate.latitude * 2000)),\(Int($0.coordinate.longitude * 2000))" } ?? "-"
        let basisKey = ["\(scoreSchwelle)", "\(String(describing: quellenFilter))", "\(maxEntfernungMeter)",
                        pos, "\(restaurants.count)", String(describing: restaurants.last?.id),
                        "\(ladeGeneration)", "\(ergaenzeOSM)", "\(laedt)"].joined(separator: "|")
        if basisKey == basisSchluessel { return basisErgebnis }
        let ergebnis = sortiere(restaurants
            .filter { scoreSchwelle == 0 || ($0.score ?? 0) >= Double(scoreSchwelle) }
            .filter { quellenFilter == nil || $0.quelle == quellenFilter }
            .filter { r in
                guard maxEntfernungMeter > 0, let s = standort else { return true }
                return schnelleDistanz(s.coordinate.latitude, s.coordinate.longitude, r.lat, r.lon) <= maxEntfernungMeter
            })
        // 2.7: geeignete (ab 6 Punkten) zuerst; innerhalb der Gruppen bleibt die Reihenfolge.
        let geordnet = ergebnis.filter(\.geeignet) + ergebnis.filter { !$0.geeignet }
        basisSchluessel = basisKey
        basisErgebnis = geordnet
        return geordnet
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

    /// Gefalteter Suchindex parallel zu `bestandKomplett` (schnell statt localized-Vergleich).
    @ObservationIgnored private var suchIndex: [(name: String, rest: String)] = []

    func bestandLaden() async {
        guard bestandKomplett.isEmpty else { return }
        defer {
            // Index im Hintergrund bauen – blockiert das Tippen nicht.
            let roh = bestandKomplett.map { ($0.name, "\($0.district ?? "") \($0.adresse ?? "") \($0.stadt)") }
            Task {
                let index = await Task.detached(priority: .utility) {
                    roh.map { (name: suchFaltung($0.0), rest: suchFaltung($0.1)) }
                }.value
                if index.count == bestandKomplett.count { suchIndex = index }
            }
        }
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
    /// Hamburg-Modus (kuratierte Liste) nur bei „Hamburg" als eigenem Wort –
    /// „Hamburger Straße 5, Pinneberg" ist KEIN Hamburg.
    var istHamburg: Bool {
        stadt.range(of: #"\bhamburg\b"#, options: [.regularExpression, .caseInsensitive]) != nil
    }
    /// Nur „Hamburg" eingegeben (keine Adresse/kein Stadtteil)?
    private var nurHamburg: Bool {
        stadt.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare("Hamburg") == .orderedSame
    }

    // MARK: Ein Suchfeld für Ort UND Name (1.6)

    /// Wie viele Einträge im Bestand den Text im NAMEN tragen (nicht Stadt/Adresse).
    func namensTreffer(_ q: String) -> Int {
        // Schnell über den Index, sonst nur über den geladenen Umkreis (nie 84k localized).
        if !bestandKomplett.isEmpty, suchIndex.count == bestandKomplett.count {
            let f = suchFaltung(q)
            return suchIndex.lazy.filter { $0.name.contains(f) }.prefix(50).count
        }
        return restaurants.lazy.filter { $0.name.localizedCaseInsensitiveContains(q) }.prefix(50).count
    }

    /// Sieht die Eingabe wie ein Ort aus? Ja, wenn mehrere Bestandseinträge genau
    /// diese Stadt tragen („Hamburg", „Wien") – dann gewinnt die Ortssuche, auch
    /// wenn zufällig ein Restaurant „Hamburger Hof" heißt.
    func siehtAusWieOrt(_ q: String) -> Bool {
        let basis = bestandKomplett.isEmpty ? restaurants : bestandKomplett
        return basis.lazy.filter { $0.stadt.caseInsensitiveCompare(q) == .orderedSame }.prefix(3).count >= 3
    }

    /// Anzahl aktiver Feinfilter (für „Filter · n").
    var aktiveFilterAnzahl: Int {
        var n = 0
        if scoreSchwelle > 0 { n += 1 }
        if maxEntfernungMeter > 0 { n += 1 }
        if istHamburg && !osmErgaenzen { n += 1 }
        if zeigeUngepruefte { n += 1 }
        return n
    }

    func filterZuruecksetzen() {
        scoreSchwelle = 0; maxEntfernungMeter = 0
        let neuLaden = !osmErgaenzen || zeigeUngepruefte
        osmErgaenzen = true; zeigeUngepruefte = false
        if neuLaden { Task { await laden() } }
    }

    /// Hamburg-Kartenausschnitt (fest, spart die Nominatim-Anfrage).
    static let hamburgBBox = (s: 53.39, w: 9.73, n: 53.74, o: 10.33)

    /// „In meiner Nähe“: Standort → Ortsname (Reverse-Geocoding) → laden.
    func ladenFuerStandort(_ standort: CLLocation) async {
        if let ort = await Self.stadtName(fuer: standort) { stadt = ort }
        ortAusStandort = true
        zentrum = standort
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
                if !ortAusStandort {
                    // Adresse/Stadtteil in Hamburg → Bezugspunkt & Karte auf die Adresse,
                    // nicht pauschal aufs Rathaus.
                    var p = CLLocationCoordinate2D(latitude: 53.5503, longitude: 9.9937)
                    var span = MKCoordinateSpan(latitudeDelta: 0.15, longitudeDelta: 0.25)
                    if !nurHamburg, let g = await Geocoder.koordinate(fuer: stadt) {
                        p = g
                        span = .init(latitudeDelta: 0.03, longitudeDelta: 0.05)
                    }
                    guard aktuell() else { return }
                    zentrum = CLLocation(latitude: p.latitude, longitude: p.longitude)
                    kamera = .region(.init(center: p, span: span))
                }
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
                if !ortAusStandort { zentrum = CLLocation(latitude: p.latitude, longitude: p.longitude) }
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
    /// Karte + Liste zusammen (2.7); die Wahl bleibt gespeichert.
    @AppStorage("bu_ansicht_essen") private var ansicht = OrtsAnsicht.geteilt
    @State private var zeigtVorschlag = false
    @State private var zeigtScoreInfo = false
    @State private var kartenRegion: MKCoordinateRegion?
    @State private var suchtStandort = false
    @State private var zeigtFilter = false
    /// EIN Feld für Ort/Adresse UND Restaurantnamen. Solange die Eingabe nicht dem
    /// geladenen Ort entspricht, läuft live die Namenssuche; Absenden entscheidet
    /// (Namenstreffer → Name, sonst Ort geocodieren).
    @State private var eingabe = ""
    @Environment(LocationService.self) private var location

    /// Gesuchter Ort oder GPS – siehe `RestaurantsModel.bezug`.
    private var bezug: CLLocation? { model.bezug(standort: location.standort) }

    var body: some View {
        NavigationStack {
            VStack(spacing: Theme.Abstand.s) {
                EntprelltesSuchFeld(text: $eingabe, prompt: "Ort, Adresse oder Restaurant",
                                 suchtStandort: suchtStandort,
                                 absenden: { eingabeAbsenden() },
                                 standort: { standortSuchen() },
                                 loeschen: { eingabe = ""; model.suchtext = "" })
                .onChange(of: eingabe) { _, neu in
                    // `eingabe` kommt schon entprellt aus dem EntprelltesSuchFeld.
                    // Adressen lösen keine Live-Namenssuche aus – Enter sucht den Ort.
                    // Namenssuche erst ab 3 Zeichen – vorher bleibt die Liste unverändert.
                    model.suchtext = (neu == model.stadt || Geocoder.siehtAusWieAdresse(neu)
                                      || neu.trimmingCharacters(in: .whitespaces).count < 3) ? "" : neu
                }
                .onChange(of: model.stadt) { _, neu in eingabe = neu }

                ChipZeile {
                    // Merkliste ignoriert die Feinfilter → Knopf und aktive Chips dort ausblenden.
                    if !model.nurGemerkte {
                        FilterKnopfChip(anzahl: model.aktiveFilterAnzahl) { zeigtFilter = true }
                    }
                    if !Merkliste.shared.restaurants.isEmpty || model.nurGemerkte {
                        FilterToggleChip(symbol: "heart", text: "Gemerkt", an: $model.nurGemerkte)
                    }
                    if model.nurGemerkte {
                        // nichts weiter
                    } else if model.scoreSchwelle > 0 {
                        AktivFilterChip(text: "ab \(model.scoreSchwelle) Punkten") { model.scoreSchwelle = 0 }
                    }
                    if model.maxEntfernungMeter > 0, !model.nurGemerkte {
                        AktivFilterChip(text: umkreisText(model.maxEntfernungMeter)) { model.maxEntfernungMeter = 0 }
                    }
                    if model.istHamburg, !model.osmErgaenzen, !model.nurGemerkte {
                        AktivFilterChip(text: "nur geprüfte Liste") { model.osmErgaenzen = true }
                    }
                    if model.zeigeUngepruefte, !model.nurGemerkte {
                        AktivFilterChip(text: "auch ungeprüfte") { model.zeigeUngepruefte = false }
                    }
                }
                .onChange(of: model.osmErgaenzen) { Task { await model.laden() } }
                .onChange(of: model.zeigeUngepruefte) { Task { await model.laden() } }

                kontextZeile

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
                        Text("Ort, Adresse oder Restaurantname eingeben – oder tippe auf \(Image(systemName: "location.fill")) im Suchfeld.")
                    }
                }
                else { KarteListeRahmen(ansicht: ansicht, karte: { karte }, liste: { liste }) }
            }
            .padding(.horizontal)
            .navigationTitle("Essen im Rollstuhl")
            .navigationDestination(for: Restaurant.self) { RestaurantDetailView(restaurant: $0) }
            .toolbar {
                ToolbarItem {
                    Button("Vorschlagen", systemImage: "plus") { zeigtVorschlag = true }
                }
                ToolbarItem {
                    // Fragezeichen statt „i“ – das i-Symbol gehört dem Info-Tab
                    // unten und führte sonst scheinbar auf zwei verschiedene Seiten.
                    Button("Bewertung erklärt", systemImage: "questionmark.circle") { zeigtScoreInfo = true }
                }
                ToolbarItem {
                    // Karte/Liste als Umschalter oben rechts statt eigener Zeile im Kopf.
                    AnsichtKnopf(ansicht: $ansicht)
                }
            }
            .sheet(isPresented: $zeigtFilter) { filterSheet }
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

    /// Absenden entscheidet, was die Eingabe ist: Gibt es Restaurants mit diesem
    /// NAMEN (und sieht der Text nicht wie eine Stadt aus), bleibt die Namenssuche
    /// stehen – sonst wird der Text als Ort/Adresse geocodiert und geladen.
    private func eingabeAbsenden() {
        tastaturSchliessen()
        let q = eingabe.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        if !Geocoder.siehtAusWieAdresse(q), model.namensTreffer(q) > 0, !model.siehtAusWieOrt(q) {
            model.suchtext = q
            return
        }
        alsOrtSuchen()
    }

    /// Eingabe ausdrücklich als Ort behandeln (auch aus der Kontextzeile erreichbar).
    private func alsOrtSuchen() {
        tastaturSchliessen()
        kartenRegion = nil
        model.suchtext = ""
        model.ortAusStandort = false
        model.stadt = eingabe.trimmingCharacters(in: .whitespaces)
        Task { await model.laden() }
    }

    private func umkreisText(_ meter: Double) -> String {
        meter < 1000 ? "\(Int(meter)) m" : "\(Int(meter / 1000)) km"
    }

    /// Worauf sich die Liste bezieht + Trefferzahl; bei Namenssuche der Ausweg „als Ort suchen".
    @ViewBuilder private var kontextZeile: some View {
        let anzahl = model.gefiltert(standort: bezug).count
        if model.nurGemerkte {
            KontextZeile(symbol: "heart.fill", text: "Merkliste · \(anzahl) gemerkt")
        } else if !model.suchtext.trimmingCharacters(in: .whitespaces).isEmpty {
            KontextZeile(symbol: "magnifyingglass",
                         text: "Name „\(model.suchtext)“ · \(anzahl) Treffer") {
                Button("Als Ort suchen") { alsOrtSuchen() }
                    .font(.caption.weight(.semibold))
            }
        } else if !model.stadt.isEmpty {
            let sortierung = bezug == nil ? "beste zuerst" : "geeignete zuerst"
            KontextZeile(symbol: "mappin.circle.fill",
                         text: "\(model.stadt) · \(sortierung) · \(anzahl) Treffer")
        }
    }

    private var filterSheet: some View {
        let anzahl = model.gefiltert(standort: bezug).count
        return FilterSheetRahmen(knopfText: anzahl == 1 ? "1 Restaurant anzeigen" : "\(anzahl) Restaurants anzeigen",
                                 zuruecksetzen: { model.filterZuruecksetzen() }) {
            Section {
                PunkteAuswahl(schwelle: $model.scoreSchwelle)
            } header: {
                Text("Mindestpunkte")
            } footer: {
                Text("Bewertung von 10 – „6+“ = ab 6 Punkten")
            }
            if bezug != nil {
                Section(model.ortAusStandort ? "Umkreis um meinen Standort" : "Umkreis um „\(model.stadt)“") {
                    Picker("Umkreis", selection: $model.maxEntfernungMeter) {
                        Text("alle").tag(0.0)
                        Text("1 km").tag(1000.0)
                        Text("2 km").tag(2000.0)
                        Text("5 km").tag(5000.0)
                        Text("10 km").tag(10000.0)
                    }
                    .pickerStyle(.segmented)
                }
            }
            Section {
                if model.istHamburg {
                    Toggle("Mehr Orte aus OpenStreetMap", systemImage: "map", isOn: $model.osmErgaenzen)
                }
                Toggle("Auch ungeprüfte zeigen", systemImage: "questionmark.circle", isOn: $model.zeigeUngepruefte)
            } footer: {
                Text(model.istHamburg
                     ? "„Mehr Orte“ ergänzt die geprüfte Hamburg-Liste um Community-Einträge. „Ungeprüfte“ sind Restaurants ohne Angabe zur Barrierefreiheit (grau)."
                     : "„Ungeprüfte“ sind Restaurants ohne Angabe zur Barrierefreiheit (grau) – braucht eine Live-Abfrage.")
            }
        }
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

    /// Untertitel: eine Zeile; bei Barrierefreiheits-Schriftgrößen untereinander,
    /// damit nichts abgeschnitten wird (FlowLayout war in List-Zeilen instabil).
    @Environment(\.dynamicTypeSize) private var typGroesse
    private var untertitelLayout: AnyLayout {
        typGroesse.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.Abstand.xs))
            : AnyLayout(HStackLayout(spacing: Theme.Abstand.s))
    }

    private var liste: some View {
        let alle = model.gefiltert(standort: bezug)
        // Gruppen nur in der Grundliste – Namenssuche und Merkliste bleiben eine Liste.
        let gruppiert = !model.nurGemerkte && model.suchtext.trimmingCharacters(in: .whitespaces).isEmpty
        let gut: [Restaurant] = gruppiert ? alle.filter(\.geeignet) : alle
        let rest: [Restaurant] = gruppiert ? alle.filter { !$0.geeignet } : []
        return List {
            if model.ergaenzeOSM {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Ergänze OpenStreetMap-Einträge …")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            if gruppiert {
                if !gut.isEmpty {
                    Section {
                        ForEach(gut) { zeile($0) }
                    } header: {
                        Text("Geeignet · ab 6 Punkten · \(gut.count)")
                    }
                }
                if !rest.isEmpty {
                    Section {
                        ForEach(rest) { zeile($0) }
                    } header: {
                        Text("Weniger geeignet · \(rest.count)")
                    }
                }
            } else {
                ForEach(alle) { zeile($0) }
            }
        }
        .listStyle(.plain)
        .scrollDismissesKeyboard(.immediately)
    }

    private func zeile(_ r: Restaurant) -> some View {
        NavigationLink(value: r) { RestaurantZeile(r: r, bezug: bezug) }
    }

    /// In der geteilten Ansicht nur die ersten 150 Marker (geeignete und nächste zuerst) –
    /// die Karte ist dort immer sichtbar und soll flüssig bleiben.
    private var kartenEintraege: [Restaurant] {
        let alle = model.gefiltert(standort: bezug)
        return ansicht == .geteilt ? Array(alle.prefix(150)) : alle
    }

    private var karte: some View {
        Map(position: $model.kamera) {
            ForEach(kartenEintraege) { r in
                Annotation(r.name, coordinate: r.koordinate) {
                    NavigationLink(value: r) {
                        ScoreBadge(score: r.score)
                            .overlay(alignment: .bottomTrailing) {
                                WCPunkt(r.istGruen ? .gut : .schlecht)
                            }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(verbatim: r.name))
                    .accessibilityValue(Text(verbatim: [
                        r.score.map { "Bewertung \($0.formatted(.number.precision(.fractionLength(0...1)))) von 10" } ?? "keine Bewertung",
                        WCPunkt(r.istGruen ? .gut : .schlecht).text
                    ].joined(separator: ", ")))
                    .accessibilityAddTraits(.isButton)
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
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    /// Zoomt durch Skalieren der aktuellen Kartenregion (Faktor < 1 = rein).
    private func zoom(_ faktor: Double) {
        guard var region = kartenRegion else { return }
        region.span = MKCoordinateSpan(
            latitudeDelta: min(120, max(0.002, region.span.latitudeDelta * faktor)),
            longitudeDelta: min(120, max(0.002, region.span.longitudeDelta * faktor)))
        kartenRegion = region
        withAnimation(sanft(.easeInOut(duration: 0.25))) { model.kamera = .region(region) }
    }
}

/// Eine Restaurant-Zeile – für Liste, Entdecken und Gemerkt.
struct RestaurantZeile: View {
    let r: Restaurant
    let bezug: CLLocation?
    /// Untertitel: eine Zeile; bei Barrierefreiheits-Schriftgrößen untereinander.
    @Environment(\.dynamicTypeSize) private var typGroesse
    private var untertitelLayout: AnyLayout {
        typGroesse.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.Abstand.xs))
            : AnyLayout(HStackLayout(spacing: Theme.Abstand.s))
    }

    var body: some View {
        HStack(spacing: Theme.Abstand.m) {
            ScoreBadge(score: r.score)
            VStack(alignment: .leading, spacing: Theme.Abstand.xs) {
                Text(r.name).font(.headline)
                untertitelLayout {
                    Text(r.quelle.label).lineLimit(1)
                    if let dist = r.entfernungText(von: bezug) {
                        // Symbol und Text als festes Paar: ein Label verlor hier mit fixedSize() seinen Text.
                        HStack(spacing: 3) {
                            Image(systemName: "location.fill").accessibilityHidden(true)
                            Text(dist).lineLimit(1)
                        }
                        .fixedSize()
                    }
                    // „jetzt geöffnet/geschlossen" – nur wenn Öffnungszeiten auswertbar sind.
                    if let offen = r.offenJetzt {
                        Text(offen ? "geöffnet" : "geschlossen")
                            .foregroundStyle(offen ? Color.green : Color.secondary)
                    }
                }
                .font(.subheadline).foregroundStyle(.secondary)
                // Zugang, WC und Platz in Worten.
                EignungsPillenZeile(restaurant: r)
            }
            Spacer(minLength: Theme.Abstand.s)
            if Merkliste.shared.istGemerkt(r) {
                Image(systemName: "heart.fill").foregroundStyle(.red).font(.caption)
                    .accessibilityLabel("Auf der Merkliste")
            }
        }
        .padding(.vertical, Theme.Abstand.xs + 2)
    }
}
