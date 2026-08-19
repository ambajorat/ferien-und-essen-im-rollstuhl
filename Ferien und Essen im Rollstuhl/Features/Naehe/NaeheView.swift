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
    func gefiltert(standort: CLLocation?) -> [BarriereOrt] {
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
            .sorted {
                ($0.entfernungMeter(von: bezugspunkt) ?? .greatestFiniteMagnitude)
                    < ($1.entfernungMeter(von: bezugspunkt) ?? .greatestFiniteMagnitude)
            }
    }

    /// Kurze Zusammenfassung „3 Toiletten · 2 Parkplätze · 1 Hotel" (nur vorhandene Arten).
    var zusammenfassung: String {
        BarriereArt.allCases.compactMap { art in
            let n = orte.filter { $0.art == art }.count
            return n == 0 ? nil : "\(n) \(n == 1 ? art.label : art.mehrzahl)"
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
    @State private var zeigtKarte = false
    @State private var kartenRegion: MKCoordinateRegion?
    @State private var suchtStandort = false
    @Environment(LocationService.self) private var location

    var body: some View {
        NavigationStack {
            VStack(spacing: 8) {
                sucheZeile
                artFilter
                HStack(spacing: Theme.Abstand.s) {
                    if model.bezug(standort: location.standort) != nil {
                        UmkreisChip(maxMeter: $model.maxEntfernungMeter)
                    }
                    Spacer(minLength: 0)
                    Picker("Ansicht", selection: $zeigtKarte) {
                        Label("Liste", systemImage: "list.bullet").tag(false)
                        Label("Karte", systemImage: "map").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 240)
                }

                if !model.orte.isEmpty {
                    BestandSucheFeld(text: $model.suchtext,
                                     prompt: "In den Ergebnissen suchen")
                }

                if model.laedt { ProgressView().frame(maxHeight: .infinity) }
                else if let fehler = model.fehler, model.orte.isEmpty {
                    ContentUnavailableView(fehler, systemImage: "mappin.slash")
                }
                else if model.orte.isEmpty {
                    ContentUnavailableView(
                        "Barrierefreie Orte finden",
                        systemImage: "figure.roll",
                        description: Text("Toiletten, Behindertenparkplätze und Hotels in der Nähe.\nTippe auf 📍 in der Suchleiste oder gib eine Adresse ein."))
                }
                else if zeigtKarte { karte } else { liste }
            }
            .padding(.horizontal)
            .navigationTitle("In der Nähe")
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

    /// Suchleiste mit integriertem Standort-Button (ersetzt den Kompass oben links).
    private var sucheZeile: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Adresse oder Ort", text: $model.adresse)
                    .submitLabel(.search)
                    .autocorrectionDisabled()
                    .onSubmit { adresseSuchen() }
                if model.adresse.isEmpty {
                    // Standort verwenden – im Feld, großes Tap-Ziel, mit Lade-Spinner.
                    Button { standortSuchen() } label: {
                        if suchtStandort {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "location.fill").foregroundStyle(Theme.akzent)
                        }
                    }
                    .disabled(suchtStandort)
                    .accessibilityLabel("Meinen Standort verwenden")
                } else {
                    Button { model.adresse = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .accessibilityLabel("Eingabe löschen")
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 9)
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10))

            Button("Suchen") { adresseSuchen() }
                .buttonStyle(.borderedProminent)
                .disabled(model.adresse.trimmingCharacters(in: .whitespaces).isEmpty)
        }
    }

    /// Adresse suchen und die Karte anschließend an diese Stelle springen lassen.
    private func adresseSuchen() {
        tastaturSchliessen()
        kartenRegion = nil          // gemerkte Kartenposition verwerfen → springt zur Suche
        Task { await model.ladenFuerAdresse() }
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

    private var artFilter: some View {
        Picker("Art", selection: $model.artFilter) {
            Text("Alle").tag(BarriereArt?.none)
            Label("Toiletten", systemImage: "toilet.fill").tag(BarriereArt?.some(.toilette))
            Label("Parkplätze", systemImage: "parkingsign").tag(BarriereArt?.some(.parkplatz))
            Label("Hotels", systemImage: "bed.double.fill").tag(BarriereArt?.some(.hotel))
        }
        .pickerStyle(.segmented)
    }

    private var liste: some View {
        List {
            if !model.orte.isEmpty {
                Text("\(model.zusammenfassung) im Umkreis")
                    .font(.footnote).foregroundStyle(.secondary)
                    .listRowSeparator(.hidden)
            }
            ForEach(model.gefiltert(standort: location.standort)) { ort in
                BarriereOrtZeile(ort: ort, entfernung: ort.entfernungText(von: model.bezug(standort: location.standort)))
            }
        }
        .listStyle(.plain)
        .scrollDismissesKeyboard(.immediately)
    }

    private var karte: some View {
        Map(position: $model.kamera) {
            ForEach(model.gefiltert(standort: location.standort)) { ort in
                Annotation(ort.name, coordinate: ort.koordinate) {
                    BarriereMarker(ort: ort)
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
        withAnimation(.easeInOut(duration: 0.25)) { model.kamera = .region(region) }
    }
}

// MARK: - Zeile & Marker

private struct BarriereOrtZeile: View {
    let ort: BarriereOrt
    let entfernung: String?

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
                HStack(spacing: Theme.Abstand.s) {
                    Text(ort.eignung.label)
                    if let entfernung {
                        Label(entfernung, systemImage: "location.fill")
                            .foregroundStyle(Theme.akzent)
                    }
                }
                .font(.subheadline).foregroundStyle(.secondary)
                if !ort.kennzeichnungen.isEmpty || offenJetzt != nil {
                    HStack(spacing: Theme.Abstand.xs + 2) {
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
            Button {
                AppleKarten.oeffnen(ort)
            } label: {
                Image(systemName: "arrow.triangle.turn.up.right.circle.fill")
                    .font(.title2).foregroundStyle(Theme.akzent)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Route zu \(ort.name)")
        }
        .padding(.vertical, Theme.Abstand.xs + 2)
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
        case .eingeschraenkt: .orange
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
        case .warnung: .orange
        }
    }
}

private struct BarriereMarker: View {
    let ort: BarriereOrt
    var body: some View {
        Image(systemName: ort.art.symbol)
            .font(.callout)
            .foregroundStyle(.white)
            .padding(7)
            .background(farbe, in: Circle())
            .overlay(Circle().stroke(.white, lineWidth: 1.5))
            .shadow(radius: 2)
            .onTapGesture { AppleKarten.oeffnen(ort) }
            .accessibilityLabel("\(ort.art.label): \(ort.name), \(ort.eignung.label)")
    }
    private var farbe: Color {
        if ort.eignung == .eingeschraenkt { return .orange }
        switch ort.art {
        case .toilette: return .blue
        case .parkplatz: return .green
        case .hotel: return .indigo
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
