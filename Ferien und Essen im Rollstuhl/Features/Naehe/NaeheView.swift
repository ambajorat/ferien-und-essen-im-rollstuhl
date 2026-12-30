import SwiftUI
import MapKit
import CoreLocation

@Observable
final class NaeheModel {
    var adresse = ""
    var orte: [BarriereOrt] = []
    var laedt = false
    var fehler: String?
    var artFilter: BarriereArt?          // nil = alle
    var maxEntfernungMeter: Double = 0   // 0 = aus
    var suchtext = ""                    // Suche über die geladenen Orte
    /// Mittelpunkt der letzten Suche (Standort oder geocodierte Adresse).
    var zentrum: CLLocationCoordinate2D?
    var kamera: MapCameraPosition = .region(.init(
        center: .init(latitude: 53.55, longitude: 9.99),
        span: .init(latitudeDelta: 0.05, longitudeDelta: 0.05)))

    /// Bezugspunkt für Entfernung/Sortierung.
    /// Ist eine Adresse eingegeben, zählt der **gesuchte Ort** (Entfernungen ab Adresse);
    /// sonst der aktuelle GPS-Standort. Jeweils mit sinnvollem Fallback.
    func bezug(standort: CLLocation?) -> CLLocation? {
        let zentrumLoc = zentrum.map { CLLocation(latitude: $0.latitude, longitude: $0.longitude) }
        if !adresse.trimmingCharacters(in: .whitespaces).isEmpty {
            return zentrumLoc ?? standort
        }
        return standort ?? zentrumLoc
    }

    /// Filtert nach Art und Entfernung; sortiert nach Nähe zum Bezugspunkt.
    @ObservationIgnored private var cacheSchluessel = ""
    @ObservationIgnored private var cacheErgebnis: [BarriereOrt] = []

    /// Gecachte Variante – die View fragt pro Render mehrfach (Kontextzeile, Liste/Karte).
    func gefiltert(standort: CLLocation?) -> [BarriereOrt] {
        let pos = standort.map { "\(Int($0.coordinate.latitude * 2000)),\(Int($0.coordinate.longitude * 2000))" } ?? "-"
        let z = zentrum.map { "\($0.latitude),\($0.longitude)" } ?? "-"
        let schluessel = [suchtext, "\(String(describing: artFilter))", "\(maxEntfernungMeter)", adresse,
                          z, pos, "\(orte.count)", String(describing: orte.last?.id), "\(ladeGeneration)", "\(laedt)"]
            .joined(separator: "|")
        if schluessel == cacheSchluessel { return cacheErgebnis }
        let ergebnis = berechneGefiltert(standort: standort)
        cacheSchluessel = schluessel
        cacheErgebnis = ergebnis
        return ergebnis
    }

    private func berechneGefiltert(standort: CLLocation?) -> [BarriereOrt] {
        let bezugspunkt = bezug(standort: standort)
        let q = suchtext.trimmingCharacters(in: .whitespaces)
        return orte
            .filter { artFilter == nil || $0.art == artFilter }
            .filter { o in
                q.isEmpty
                || o.name.localizedCaseInsensitiveContains(q)
                || o.details.contains { $0.localizedCaseInsensitiveContains(q) }
                || o.kennzeichnungen.contains { $0.text.localizedCaseInsensitiveContains(q) }
            }
            .filter { o in
                guard maxEntfernungMeter > 0, let b = bezugspunkt else { return true }
                return (o.entfernungMeter(von: b) ?? .greatestFiniteMagnitude) <= maxEntfernungMeter
            }
            // Entfernung EINMAL pro Eintrag (schnelle Formel) statt 2 CLLocations pro Vergleich.
            .map { o in (o, bezugspunkt.map { schnelleDistanz($0.coordinate.latitude, $0.coordinate.longitude, o.lat, o.lon) }
                              ?? .greatestFiniteMagnitude) }
            .sorted { $0.1 < $1.1 }
            .map(\.0)
    }

    /// Kurze Zusammenfassung „3 Toiletten · 2 Parkplätze · 1 Hotel" (nur vorhandene Arten).
    var zusammenfassung: String {
        // Gewählte Art: nur deren Zahl, ausgeschrieben („4 Sportstätten")
        if let a = artFilter {
            let n = orte.filter { $0.art == a }.count
            return "\(n) \(n == 1 ? a.label : a.mehrzahl)"
        }
        // Alle Arten: Kurzformen, damit die Zeile nicht abgeschnitten wird
        return BarriereArt.allCases.compactMap { art in
            let n = orte.filter { $0.art == art }.count
            return n == 0 ? nil : "\(n) \(art.kurz)"
        }.joined(separator: " · ")
    }

    /// Suchradius: folgt dem Entfernungsfilter, sonst 5 km (1–5 km).
    /// Größerer Standard deckt auch ländliche Gegenden ab; dank lokalem Feed günstig.
    private var suchRadius: Double {
        min(5000, max(1000, maxEntfernungMeter > 0 ? maxEntfernungMeter : 5000))
    }

    /// „In meiner Nähe“ – um den aktuellen Standort laden.
    func ladenFuerStandort(_ standort: CLLocation) async {
        await laden(um: standort.coordinate)
        await WidgetDaten.aktualisieren(standort: standort)   // Widget mitversorgen
    }

    /// Am zuletzt gesuchten Mittelpunkt neu laden (z. B. nach Umkreis-Änderung).
    func neuLaden() async {
        if let z = zentrum { await laden(um: z) }
    }

    /// Manuelle Adresse → Geocoding → laden.
    func ladenFuerAdresse() async {
        let text = adresse.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        laedt = true; fehler = nil
        guard let koord = await Geocoder.koordinate(fuer: text) else {
            laedt = false
            if orte.isEmpty { fehler = "Adresse nicht gefunden – versuch es genauer (Ort/PLZ)." }
            return
        }
        await laden(um: koord)
    }

    /// Zählt Ladevorgänge; ein langsamer, veralteter Lauf darf den neueren
    /// nicht überschreiben (sonst „Ergebnisse verschwinden wieder“).
    private var ladeGeneration = 0

    private func laden(um zentrum: CLLocationCoordinate2D) async {
        ladeGeneration += 1
        let generation = ladeGeneration
        func aktuell() -> Bool { generation == ladeGeneration }

        fehler = nil
        self.zentrum = zentrum
        kamera = .region(.init(center: zentrum,
                               span: .init(latitudeDelta: 0.05, longitudeDelta: 0.05)))

        // Schnellweg: vorgebackener Feed (einmal geladen, lokal gefiltert) – schnell &
        // zuverlässig, unabhängig von Overpass. Nur wenn er (noch) fehlt oder im Umkreis
        // nichts liefert, geht es unten über Live-Overpass weiter.
        laedt = orte.isEmpty
        if let ausFeed = await OrteFeed.shared.imUmkreis(um: zentrum, radiusMeter: suchRadius),
           !ausFeed.isEmpty {
            guard aktuell() else { return }
            orte = ausFeed
            laedt = false
            return
        }

        // Fallback – Stale-while-revalidate: letzten bekannten Stand sofort zeigen,
        // dann im Hintergrund aktualisieren. Spinner nur, wenn wir gar nichts haben.
        if let cache = OverpassService.poiCacheStand(um: zentrum, radiusMeter: suchRadius) {
            orte = cache
            laedt = false
        } else {
            laedt = true
        }
        defer { if aktuell() { laedt = false } }

        do {
            let gefunden = try await OverpassService.barrierefreiePOIs(
                um: zentrum, radiusMeter: suchRadius)
            guard aktuell() else { return }
            orte = gefunden
            if gefunden.isEmpty {
                fehler = "Keine Einträge im Umkreis gefunden – OpenStreetMap kennt hier (noch) keine."
            }
        } catch {
            guard aktuell() else { return }
            // Nur Fehler zeigen, wenn wir wirklich nichts anzeigen können.
            if orte.isEmpty { fehler = "Daten konnten nicht geladen werden." }
        }
    }
}

struct NaeheView: View {
    @State private var model = NaeheModel()
    /// Karte + Liste zusammen (2.7); die Wahl bleibt gespeichert.
    @AppStorage("bu_ansicht_naehe") private var ansicht = OrtsAnsicht.geteilt
    @State private var kartenRegion: MKCoordinateRegion?
    /// Ort, dessen Detailseite offen ist (seit 2.6 für alle Arten; Route startet dort).
    @State private var detail: BarriereOrt?
    @State private var suchtStandort = false
    /// EIN Feld für Adresse/Ort UND Suche in den Ergebnissen (wie Essen/Ferien, 1.6).
    @State private var eingabe = ""
    @Environment(LocationService.self) private var location

    var body: some View {
        NavigationStack {
            VStack(spacing: 8) {
                EntprelltesSuchFeld(text: $eingabe, prompt: "Adresse, Ort oder Name",
                                 suchtStandort: suchtStandort,
                                 absenden: { eingabeAbsenden() },
                                 standort: { standortSuchen() },
                                 loeschen: { eingabe = ""; model.suchtext = "" })
                .onChange(of: eingabe) { _, neu in
                    // `eingabe` kommt schon entprellt aus dem EntprelltesSuchFeld.
                    // Adressen lösen keine Live-Namenssuche aus – Enter sucht den Ort.
                    model.suchtext = (neu == model.adresse || Geocoder.siehtAusWieAdresse(neu)) ? "" : neu
                }
                .onChange(of: model.adresse) { _, neu in eingabe = neu }

                ChipZeile {
                    // Art als direkte Chips – das ist der Hauptmodus, kein Feinfilter.
                    artChip(.toilette, "Toiletten", "toilet.fill")
                    artChip(.parkplatz, "Parkplätze", "parkingsign")
                    artChip(.hotel, "Hotels", "bed.double.fill")
                    artChip(.ladestation, "E-Laden", "bolt.car.fill")
                    artChip(.sport, "Sport", "sportscourt.fill")
                    if model.bezug(standort: location.standort) != nil {
                        UmkreisChip(maxMeter: $model.maxEntfernungMeter)
                    }
                }

                kontextZeile

                if model.laedt { ProgressView().frame(maxHeight: .infinity) }
                else if let fehler = model.fehler, model.orte.isEmpty {
                    ContentUnavailableView(fehler, systemImage: "mappin.slash")
                }
                else if model.orte.isEmpty {
                    ContentUnavailableView(
                        "Barrierefreie Orte finden",
                        systemImage: "figure.roll",
                        description: Text("Toiletten, Parkplätze, Hotels, E-Ladestationen und Sportstätten in der Nähe.\nTippe auf 📍 in der Suchleiste oder gib eine Adresse ein."))
                }
                else { KarteListeRahmen(ansicht: ansicht, karte: { karte }, liste: { liste }) }
            }
            .padding(.horizontal)
            .navigationTitle("In der Nähe")
            .navigationDestination(item: $detail) { ort in
                OrtDetailView(ort: ort, entfernung: ort.entfernungText(von: model.bezug(standort: location.standort)))
            }
            .toolbar {
                ToolbarItem {
                    AnsichtKnopf(ansicht: $ansicht)
                }
            }
            .onChange(of: model.maxEntfernungMeter) {
                // Umkreis geändert → neu laden (holt entsprechend mehr/weniger Orte).
                if model.zentrum != nil { Task { await model.neuLaden() } }
            }
            .task {
                // Beim ersten Erscheinen automatisch die Umgebung laden, wenn der
                // Standort schon da ist (der Start-Task in RootTabView holt ihn).
                if model.orte.isEmpty, let standort = location.standort {
                    await model.ladenFuerStandort(standort)
                }
            }
        }
    }

    /// Art-Chip: Tippen wählt die Art, nochmal Tippen = alle.
    private func artChip(_ art: BarriereArt, _ text: String, _ symbol: String) -> some View {
        Button {
            model.artFilter = model.artFilter == art ? nil : art
        } label: {
            FilterChipLabel(symbol: model.artFilter == art ? "checkmark" : symbol,
                            text: text, aktiv: model.artFilter == art)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(text)
        .accessibilityAddTraits(model.artFilter == art ? .isSelected : [])
    }

    /// Absenden: Treffen geladene Orte auf den Text (Name/Details), bleibt die
    /// Ergebnissuche stehen – sonst wird der Text als Adresse/Ort geocodiert.
    private func eingabeAbsenden() {
        tastaturSchliessen()
        let q = eingabe.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        // Adresse (Hausnummer, Komma, „…straße") → immer Ortssuche. Ladestationen tragen
        // ihre Adresse in den Details; sonst würde die Straße nur die Liste filtern.
        if Geocoder.siehtAusWieAdresse(q) { adresseSuchen(); return }
        let treffer = model.orte.contains { o in
            o.name.localizedCaseInsensitiveContains(q) || o.details.contains { $0.localizedCaseInsensitiveContains(q) }
        }
        if treffer { model.suchtext = q; return }
        adresseSuchen()
    }

    /// Eingabe als Adresse/Ort laden und die Karte dorthin springen lassen.
    private func adresseSuchen() {
        tastaturSchliessen()
        kartenRegion = nil          // gemerkte Kartenposition verwerfen → springt zur Suche
        model.suchtext = ""
        model.adresse = eingabe.trimmingCharacters(in: .whitespaces)
        Task { await model.ladenFuerAdresse() }
    }

    @ViewBuilder private var kontextZeile: some View {
        if !model.suchtext.trimmingCharacters(in: .whitespaces).isEmpty {
            let anzahl = model.gefiltert(standort: location.standort).count
            KontextZeile(symbol: "magnifyingglass", text: "„\(model.suchtext)“ · \(anzahl) Treffer") {
                Button("Als Ort suchen") { adresseSuchen() }
                    .font(.caption.weight(.semibold))
            }
        } else if !model.orte.isEmpty {
            KontextZeile(symbol: model.adresse.isEmpty ? "location.fill" : "mappin.circle.fill",
                         text: "\(model.zusammenfassung) im Umkreis")
        }
    }

    /// „Meinen Standort" – robust: erzwingt einen frischen Fix, mit Spinner.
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
            ForEach(model.gefiltert(standort: location.standort)) { ort in
                BarriereOrtZeile(ort: ort, entfernung: ort.entfernungText(von: model.bezug(standort: location.standort)),
                                 oeffneDetail: { detail = ort })
            }
        }
        .listStyle(.plain)
        .scrollDismissesKeyboard(.immediately)
    }

    /// In der geteilten Ansicht nur die 150 nächsten Marker – die Karte ist dort immer sichtbar.
    private var kartenOrte: [BarriereOrt] {
        let alle = model.gefiltert(standort: location.standort)
        return ansicht == .geteilt ? Array(alle.prefix(150)) : alle
    }

    private var karte: some View {
        Map(position: $model.kamera) {
            ForEach(kartenOrte) { ort in
                Annotation(ort.name, coordinate: ort.koordinate) {
                    BarriereMarker(ort: ort, oeffneDetail: { detail = ort })
                }
            }
            UserAnnotation()
        }
        .onMapCameraChange(frequency: .onEnd) { ctx in kartenRegion = ctx.region }
        .onAppear { if let region = kartenRegion { model.kamera = .region(region) } }
        .overlay(alignment: .bottomTrailing) {
            MapZoomButtons(zoomIn: { zoom(0.5) }, zoomOut: { zoom(2) })
        }
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private func zoom(_ faktor: Double) {
        guard var region = kartenRegion else { return }
        region.span = MKCoordinateSpan(
            latitudeDelta: min(120, max(0.002, region.span.latitudeDelta * faktor)),
            longitudeDelta: min(120, max(0.002, region.span.longitudeDelta * faktor)))
        kartenRegion = region
        withAnimation(sanft(.easeInOut(duration: 0.25))) { model.kamera = .region(region) }
    }
}

// MARK: - Zeile & Marker

struct BarriereOrtZeile: View {
    let ort: BarriereOrt
    let entfernung: String?
    /// Gesetzt (Sportstätten): ganze Zeile öffnet die Detailseite, kein Navi-Knopf in der Liste.
    var oeffneDetail: (() -> Void)? = nil
    /// Eine Zeile; bei Barrierefreiheits-Schriftgrößen untereinander.
    @Environment(\.dynamicTypeSize) private var typGroesse
    private var untertitelLayout: AnyLayout {
        typGroesse.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.Abstand.xs))
            : AnyLayout(HStackLayout(spacing: Theme.Abstand.xs + 2))
    }

    var body: some View {
        HStack(spacing: Theme.Abstand.m) {
            Image(systemName: ort.art.symbol)
                .font(.title3)
                .foregroundStyle(farbe)
                .frame(width: 36, height: 36)
                .background(farbe.opacity(0.15), in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Theme.Abstand.xs) {
                Text(ort.name).font(.headline)
                untertitelLayout {
                    Text(ort.eignung.label).lineLimit(1)
                    if let entfernung {
                        // Symbol und Text als festes Paar: ein Label verlor hier mit fixedSize() seinen Text.
                        HStack(spacing: 3) {
                            Image(systemName: "location.fill").accessibilityHidden(true)
                            Text(entfernung).lineLimit(1)
                        }
                        .fixedSize()
                    }
                }
                .font(.subheadline).foregroundStyle(.secondary)
                if !ort.kennzeichnungen.isEmpty || offenJetzt != nil {
                    untertitelLayout {
                        ForEach(ort.kennzeichnungen) { KennzeichnungChip(marke: $0) }
                        // „jetzt geöffnet/geschlossen" – für Toiletten die eigentlich relevante Info.
                        if let offenJetzt {
                            KennzeichnungChip(marke: .init(
                                text: offenJetzt ? "jetzt geöffnet" : "jetzt geschlossen",
                                stil: offenJetzt ? .gut : .warnung))
                        }
                    }
                }
                if !detailsLesbar.isEmpty {
                    Text(detailsLesbar.joined(separator: " · "))
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: Theme.Abstand.s)
            if oeffneDetail != nil {
                Image(systemName: "chevron.right")
                    .font(.callout.weight(.semibold)).foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            } else {
                Button {
                    AppleKarten.oeffnen(ort)
                } label: {
                    Image(systemName: "arrow.triangle.turn.up.right.circle.fill")
                        .font(.title2).foregroundStyle(Theme.akzent)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Route zu \(ort.name)")
            }
        }
        .padding(.vertical, Theme.Abstand.xs + 2)
        .contentShape(Rectangle())
        .onTapGesture { oeffneDetail?() }
        .accessibilityAddTraits(oeffneDetail != nil ? .isButton : [])
        .accessibilityHint(oeffneDetail != nil ? "Öffnet Details mit Route" : "")
    }

    /// Öffnungszeiten aus den Details eingedeutscht („Mo–Fr 12–16 Uhr"), Rest unverändert.
    private var detailsLesbar: [String] {
        ort.details.map { Oeffnungszeiten.istZeitangabe($0) ? Oeffnungszeiten.lesbar($0) : $0 }
    }

    /// Gerade geöffnet? nil, wenn keine (auswertbare) Öffnungszeit vorhanden ist.
    private var offenJetzt: Bool? {
        ort.details.first(where: Oeffnungszeiten.istZeitangabe).flatMap { Oeffnungszeiten.offen($0) }
    }

    private var farbe: Color {
        switch ort.eignung {
        case .barrierefrei: .green
        case .eingeschraenkt: Theme.Eignung.mittel
        case .unbekannt: .gray
        }
    }
}

/// Kleiner farbiger Chip für eine Kennzeichnung (z.B. „Euro-Schlüssel", „kostenlos").
private struct KennzeichnungChip: View {
    let marke: Kennzeichnung
    var body: some View {
        Text(marke.text)
            .font(.caption.weight(.medium))
            .padding(.horizontal, Theme.Abstand.s).padding(.vertical, 3)
            .background(farbe.opacity(0.18), in: Capsule())
            .foregroundStyle(farbe)
    }
    private var farbe: Color {
        switch marke.stil {
        case .gut: .green
        case .neutral: .blue
        case .warnung: Color.secondary
        }
    }
}

struct BarriereMarker: View {
    let ort: BarriereOrt
    var oeffneDetail: (() -> Void)? = nil
    var body: some View {
        Image(systemName: ort.art.symbol)
            .font(.callout)
            .foregroundStyle(ort.eignung == .eingeschraenkt ? Color.black : Color.white)   // Schwarz auf Gelb
            .padding(7)
            .background(farbe, in: Circle())
            .overlay(Circle().stroke(.white, lineWidth: 1.5))
            .shadow(radius: 2)
            .onTapGesture {
                if let oeffneDetail { oeffneDetail() } else { AppleKarten.oeffnen(ort) }
            }
            .accessibilityLabel("\(ort.art.label): \(ort.name), \(ort.eignung.label)")
            .accessibilityAddTraits(.isButton)
            .accessibilityHint(oeffneDetail != nil ? "Öffnet Details" : "Öffnet die Route in Apple Karten")
    }
    private var farbe: Color {
        if ort.eignung == .eingeschraenkt { return Theme.Eignung.mittel }
        switch ort.art {
        case .toilette: return .blue
        case .parkplatz: return .green
        case .hotel: return .indigo
        case .ladestation: return .green
        case .sport: return .teal
        }
    }
}

/// Öffnet einen Ort in Apple Karten mit Fußweg-Route.
enum AppleKarten {
    static func oeffnen(_ ort: BarriereOrt) {
        let item = MKMapItem(placemark: .init(coordinate: ort.koordinate))
        item.name = ort.name
        Nutzmomente.shared.zaehlen()                  // Route gestartet = App hat geholfen
        item.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeWalking])
    }
}
