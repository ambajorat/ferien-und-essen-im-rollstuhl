//
//  BahnhofDetailView.swift
//  Barrierefrei unterwegs
//
//  Alle Aufzüge eines Bahnhofs: Status, Lage, Karte, Störungshistorie.
//

import SwiftUI
import MapKit

struct BahnhofDetailView: View {
    let bahnhofName: String
    let stationNumber: Int?

    @State private var aufzuege: [Aufzug] = []
    @State private var laedt = true
    @State private var fehler: String?
    @State private var merkliste = AufzugMerkliste.shared
    @State private var rollstuhlZugang: RollstuhlZugang?   // BehiG-Info (CH)
    @State private var stoerungen: [AufzugStoerung] = []   // SBB SIRI-SX (CH)
    /// true, sobald die SBB-Störungsmeldungen wirklich geladen sind. Ohne sie
    /// heißt „keine Störung" nur, dass wir nichts wissen.
    @State private var sbbBekannt = false

    // FaSta/brokenlifts INACTIVE + SBB-SIRI-SX-Störungen. CH-OSM-Aufzüge stehen
    // in FaSta auf UNKNOWN, deshalb kein Doppelzähl-Risiko.
    private var defekte: Int { aufzuege.filter(\.istDefekt).count + stoerungen.count }
    private var alleUnbekannt: Bool {
        !aufzuege.isEmpty && aufzuege.allSatisfy(\.istUnbekannt)
    }
    /// Alle Aufzüge sind CH-OSM und der SBB-Feed meldet keine Störung –
    /// wir wissen es dann so verlässlich, wie SBB es weiss.
    private var alleSbbAbgedeckt: Bool {
        sbbBekannt
            && !aufzuege.isEmpty
            && aufzuege.allSatisfy(\.istOsmSchweiz)
            && stoerungen.isEmpty
            && defekte == 0
    }
    /// Aufzüge, deren Betrieb niemand bestätigt: Status unbekannt oder Abfrage zu alt.
    /// CH-OSM-Aufzüge zählen nur dazu, wenn die SBB-Meldungen fehlen.
    private var unbestaetigt: Int {
        aufzuege.filter { lift in
            if lift.istDefekt { return false }
            if lift.istOsmSchweiz { return !sbbBekannt }
            return lift.state != "ACTIVE" || lift.datenAlt
        }.count
    }
    /// Kopfzeile. Grün nur, wenn für jeden Aufzug ein aktueller Status vorliegt,
    /// also nicht beim Laden, nach einem Fehler oder bei unklaren Aufzügen.
    private var kopf: (titel: String, symbol: String, farbe: Color) {
        let anzahl = aufzuege.count
        if defekte > 0 {
            return ("\(defekte) von \(anzahl) \(anzahl == 1 ? "Aufzug" : "Aufzügen") defekt",
                    "exclamationmark.triangle.fill", .red)
        }
        if aufzuege.isEmpty {
            return (laedt ? "Status wird geladen …" : "Keine Aufzugsdaten", "questionmark.circle.fill", .gray)
        }
        if alleSbbAbgedeckt {
            return (anzahl == 1 ? "Aufzug – keine Störung gemeldet (SBB)"
                                : "Alle Aufzüge – keine Störung gemeldet (SBB)",
                    "checkmark.circle.fill", .green)
        }
        if !sbbBekannt && aufzuege.allSatisfy(\.istOsmSchweiz) {
            return (laedt ? "Status wird geladen …" : "Status unklar – SBB-Meldungen nicht erreichbar",
                    "questionmark.circle.fill", .gray)
        }
        if alleUnbekannt {
            return ("\(anzahl) Aufzugsstandorte · kein Live-Status", "questionmark.circle.fill", .gray)
        }
        if unbestaetigt > 0 {
            return (anzahl == 1 ? "Status des Aufzugs unklar"
                                : "Status bei \(unbestaetigt) von \(anzahl) Aufzügen unklar",
                    "questionmark.circle.fill", .gray)
        }
        return (anzahl == 1 ? "Aufzug in Betrieb" : "Alle Aufzüge in Betrieb", "checkmark.circle.fill", .green)
    }
    private var bahnhofMerkId: String {
        stationNumber.map { "station:\($0)" } ?? "name:\(bahnhofName)"
    }

    var body: some View {
        List {
            Section {
                HStack {
                    Image(systemName: kopf.symbol)
                        .font(.title2)
                        .foregroundStyle(kopf.farbe)
                    VStack(alignment: .leading) {
                        Text(kopf.titel)
                            .font(.headline)
                        if let op = aufzuege.first?.operatorName {
                            Text(op).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.vertical, 4)
            }

            if !stoerungen.isEmpty {
                Section("Aktuelle Aufzugsstörung (SBB)") {
                    ForEach(stoerungen) { s in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(alignment: .top) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .font(.title3).foregroundStyle(.red)
                                    .frame(width: 28)
                                VStack(alignment: .leading, spacing: 2) {
                                    if let f = s.facilityName {
                                        Text(f).font(.subheadline).bold()
                                    }
                                    if let sum = s.summary {
                                        Text(sum).font(.caption).foregroundStyle(.secondary)
                                    }
                                    if let d = s.duration {
                                        Text(d).font(.caption2).foregroundStyle(.secondary)
                                    }
                                }
                            }
                            if let rec = s.recommendation {
                                Text(rec).font(.caption2).foregroundStyle(.secondary)
                                    .padding(.leading, 28).padding(.top, 2)
                            }
                        }
                        .padding(.vertical, 2)
                        .accessibilityElement(children: .combine)
                    }
                }
            }

            if let z = rollstuhlZugang {
                Section("Barrierefreiheit (BehiG)") {
                    HStack(alignment: .top) {
                        Image(systemName: z.symbol)
                            .font(.title3)
                            .foregroundStyle(z.level == "autonom" ? .green
                                           : z.level == "mit_assistenz" ? .orange
                                           : .secondary)
                            .frame(width: 28)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(z.text).font(.subheadline)
                            Text("Quelle: SBB BehiG-Bestandsaufnahme")
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
            }

            if hatKoordinaten {
                Section {
                    karte
                        .frame(height: 220)
                        .listRowInsets(EdgeInsets())
                        .accessibilityHidden(true) // Infos stehen vollständig in der Liste
                }
            }

            Section("Aufzüge") {
                ForEach(aufzuege) { lift in
                    AufzugZeile(lift: lift,
                                sbbStoerung: stoerung(fuer: lift),
                                sbbBekannt: sbbBekannt)
                }
            }

            if let fehler {
                Section {
                    Label(fehler, systemImage: "wifi.exclamationmark")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle(bahnhofName)
        .navigationBarTitleDisplayMode(.inline)
        .overlay { if laedt { ProgressView() } }
        .refreshable { await laden() }
        .task { await laden() }
        .toolbar {
            // Alert-Bell erscheint erst, wenn der Bahnhof gemerkt ist –
            // ohne Merken kann man auch nicht abonnieren.
            if merkliste.istGemerkt(id: bahnhofMerkId), stationNumber != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task {
                            await merkliste.setzeAlert(
                                id: bahnhofMerkId,
                                aktiv: !merkliste.hasAlert(id: bahnhofMerkId))
                        }
                    } label: {
                        Image(systemName: merkliste.hasAlert(id: bahnhofMerkId)
                              ? "bell.fill" : "bell")
                    }
                    .tint(Theme.akzent)
                    .accessibilityLabel(merkliste.hasAlert(id: bahnhofMerkId)
                                        ? "Alert für diesen Bahnhof deaktivieren"
                                        : "Alert bei Störung an diesem Bahnhof aktivieren")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    if merkliste.istGemerkt(id: bahnhofMerkId) {
                        merkliste.entferne(id: bahnhofMerkId)
                    } else {
                        merkliste.merkeBahnhof(BahnhofTreffer(
                            name: bahnhofName, stationNumber: stationNumber,
                            lifts: aufzuege.count, defekt: defekte))
                    }
                } label: {
                    Image(systemName: merkliste.istGemerkt(id: bahnhofMerkId)
                          ? "heart.fill" : "heart")
                }
                .tint(Theme.akzent)
                .accessibilityLabel("Bahnhof merken")
            }
        }
    }

    private var hatKoordinaten: Bool {
        aufzuege.contains { $0.lat != nil && $0.lon != nil }
    }

    /// OSM-Node-IDs aller SBB-gemeldeten defekten Aufzüge – für Karten-Färbung.
    private var defekteOsmNodes: Set<Int64> {
        Set(stoerungen.compactMap { $0.osmNodeId })
    }

    /// Passende SBB-Störung zu einem Aufzug (Match über OSM-Node-ID).
    /// nil für DE/AT-Aufzüge oder wenn kein Ausfall gemeldet ist.
    private func stoerung(fuer lift: Aufzug) -> AufzugStoerung? {
        guard let node = lift.osmNodeId else { return nil }
        return stoerungen.first { $0.osmNodeId == node }
    }

    private var karte: some View {
        let punkte = aufzuege.filter { $0.lat != nil && $0.lon != nil }
        let mitte = CLLocationCoordinate2D(
            latitude: punkte.compactMap(\.lat).reduce(0, +) / Double(max(punkte.count, 1)),
            longitude: punkte.compactMap(\.lon).reduce(0, +) / Double(max(punkte.count, 1)))
        return Map(initialPosition: .region(MKCoordinateRegion(
            center: mitte,
            span: MKCoordinateSpan(latitudeDelta: 0.004, longitudeDelta: 0.004)))) {
            ForEach(punkte) { lift in
                // Rot: FaSta INACTIVE oder SBB SIRI-SX gemeldet.
                // Grün: FaSta ACTIVE mit frischen Daten, oder CH-OSM-Aufzug
                //       ohne SBB-Störung (SBB würde eine melden).
                // Grau: alles andere (UNKNOWN ohne Feed-Abdeckung, z. B. AT).
                let defektPerSbb = lift.osmNodeId.map(defekteOsmNodes.contains) ?? false
                let defekt = lift.istDefekt || defektPerSbb
                let sbbOhne = lift.istOsmSchweiz && sbbBekannt && !defektPerSbb
                let fastaOK = lift.state == "ACTIVE" && !lift.datenAlt
                let farbe: Color = defekt ? .red
                                          : (sbbOhne || fastaOK) ? .green
                                                                 : .gray
                // Zustand auch über Symbol und Titel, nicht nur über die Farbe
                Marker((lift.description ?? "Aufzug") + (defekt ? " – defekt" : ""),
                       systemImage: defekt ? "exclamationmark.triangle.fill"
                                    : (sbbOhne || fastaOK) ? "arrow.up.arrow.down" : "questionmark",
                       coordinate: CLLocationCoordinate2D(latitude: lift.lat!,
                                                          longitude: lift.lon!))
                .tint(farbe)
            }
        }
    }

    private func laden() async {
        do {
            var geladen = try await AufzugAPI.shared.aufzuege(bahnhofName: bahnhofName)
            if let stationNumber {
                // Bei DB-Bahnhöfen exakt filtern (die Namenssuche ist unscharf)
                let exakt = geladen.filter { $0.stationNumber == stationNumber }
                if !exakt.isEmpty { geladen = exakt }
            }
            aufzuege = geladen.sorted {
                ($0.istDefekt ? 0 : 1, $0.description ?? "") < ($1.istDefekt ? 0 : 1, $1.description ?? "")
            }
            fehler = nil
        } catch {
            fehler = "Aufzugsdaten gerade nicht erreichbar."
        }
        // BehiG-Zugänglichkeit parallel dazu holen – hat kein eigenes Ladeindikator,
        // weil sie nur ein netter Bonus ist. Wenn der Server 404 antwortet
        // (Bahnhof nicht in BfR / DE-Bahnhof), bleibt die Sektion einfach leer.
        rollstuhlZugang = try? await AufzugAPI.shared.rollstuhlZugang(
            bahnhofName: bahnhofName, didok: stationNumber)
        // SBB SIRI-SX Aufzugsstörungen (CH). Leere Liste bei DE/AT oder ohne Ausfall.
        // Bei einem Fehler bleiben bereits gemeldete Störungen stehen.
        do {
            stoerungen = try await AufzugAPI.shared.liftStoerungen(bahnhofName: bahnhofName)
            sbbBekannt = true
        } catch {
            sbbBekannt = false
        }
        laedt = false
    }
}

// MARK: - Aufzug-Zeile mit ausklappbarer Historie

struct AufzugZeile: View {
    let lift: Aufzug
    var sbbStoerung: AufzugStoerung? = nil
    var sbbBekannt = false
    @State private var merkliste = AufzugMerkliste.shared
    @State private var zeigeHistorie = false
    @State private var historie: [AufzugEvent] = []

    /// Wirklicher Defekt-Zustand: FaSta INACTIVE oder SBB SIRI-SX gemeldet.
    private var defekt: Bool { lift.istDefekt || sbbStoerung != nil }

    /// CH-Aufzug ohne aktive SBB-Störung → wir haben zwar keinen positiven
    /// Live-Ping, aber der Verkehrsverbund würde defekt gemeldet haben.
    /// Anzeige daher grün mit klarem Quellen-Hinweis, nicht "unbekannt".
    private var sbbOhneStoerung: Bool {
        lift.istOsmSchweiz && sbbBekannt && sbbStoerung == nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top) {
                Text(defekt ? "🔴" : sbbOhneStoerung ? "🟢" : lift.statusSymbol)
                VStack(alignment: .leading, spacing: 2) {
                    // SBB-Störung liefert einen präziseren Aufzug-Namen –
                    // OSM-Fallback "Aufzug" wird dadurch aussagekräftig.
                    Text(sbbStoerung?.facilityName
                         ?? lift.description?.trimmingCharacters(in: .whitespaces).nilIfEmpty
                         ?? "Aufzug ohne Bezeichnung")
                        .font(.body)
                    Text(statusZeile)
                        .font(.caption)
                        .foregroundStyle(defekt ? .red : .secondary)
                }
                Spacer()
                // Alert-Glocke – nur sichtbar, wenn der Aufzug gemerkt ist
                if merkliste.istGemerkt(id: lift.id) {
                    Button {
                        Task {
                            await merkliste.setzeAlert(
                                id: lift.id,
                                aktiv: !merkliste.hasAlert(id: lift.id))
                        }
                    } label: {
                        Image(systemName: merkliste.hasAlert(id: lift.id) ? "bell.fill" : "bell")
                    }
                    .buttonStyle(.borderless)
                    .tint(Theme.akzent)
                    .accessibilityLabel(merkliste.hasAlert(id: lift.id)
                                        ? "Alert deaktivieren"
                                        : "Alert bei Störung aktivieren")
                }
                Button {
                    if merkliste.istGemerkt(id: lift.id) {
                        merkliste.entferne(id: lift.id)
                    } else {
                        merkliste.merkeAufzug(lift)
                    }
                } label: {
                    Image(systemName: merkliste.istGemerkt(id: lift.id) ? "heart.fill" : "heart")
                }
                .buttonStyle(.borderless)
                .tint(Theme.akzent)
                .accessibilityLabel("Aufzug merken")
            }

            Button(zeigeHistorie ? "Historie ausblenden" : "Störungshistorie") {
                zeigeHistorie.toggle()
                if zeigeHistorie && historie.isEmpty {
                    Task {
                        historie = (try? await AufzugAPI.shared.aufzug(id: lift.id).history) ?? []
                    }
                }
            }
            .font(.caption)
            .buttonStyle(.borderless)
            .tint(Theme.akzent)

            if zeigeHistorie {
                if historie.isEmpty {
                    Text("Noch keine Ereignisse erfasst.")
                        .font(.caption2).foregroundStyle(.secondary)
                } else {
                    ForEach(historie.prefix(8), id: \.self) { e in
                        Text("\(kurzDatum(e.createdAt))  \(eventText(e))")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(lift.description?.trimmingCharacters(in: .whitespaces).nilIfEmpty ?? "Aufzug ohne Bezeichnung"), \(lift.statusText)")
    }

    private var statusZeile: String {
        // SBB-Störung hat Vorrang: konkretes „Außer Betrieb" mit Dauer,
        // sonst wäre der Text weiter "Status unbekannt" (FaSta UNKNOWN).
        if let s = sbbStoerung {
            var t = "Außer Betrieb (SBB)"
            if let dur = s.duration { t += " · \(dur)" }
            return t
        }
        if sbbOhneStoerung {
            return "Keine Störung gemeldet (SBB)"
        }
        var s = lift.statusText
        // FaSta liefert oft "not available" als Erklärung – das ist nur Rauschen,
        // der Status selbst sagt schon "Außer Betrieb". Nur echte Zusatzinfos anzeigen.
        if let grund = lift.stateExplanation, lift.istDefekt {
            let g = grund.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let raus = ["not available", "unknown", "inactive", "außer betrieb"]
            if !raus.contains(where: g.contains) {
                s += " – \(grund)"
            }
        }
        if let seit = lift.defektSeit {
            s += " (seit \(seit.formatted(.relative(presentation: .named))))"
        }
        // Datenalter offen legen: „In Betrieb" ohne Alter ist gefährlich, wenn wir
        // seit einer Stunde nichts gehört haben. Bei aktuellen Daten (<15 min) sparen
        // wir uns die Zeile – iOS-Nutzer werden vom Live-Poll ohnehin erwarten.
        if lift.datenAlt, let text = lift.lastSeenText {
            s += " · zuletzt geprüft \(text)"
        }
        return s
    }

    private func eventText(_ e: AufzugEvent) -> String {
        switch e.event {
        case "disrupted": return "Ausgefallen" + (e.explanation.map { " – \($0)" } ?? "")
        case "restored": return "Wieder in Betrieb"
        case "new": return "Erstmals erfasst"
        default: return "\(e.oldState ?? "?") → \(e.newState ?? "?")"
        }
    }

    private func kurzDatum(_ iso: String) -> String {
        guard let d = ISO8601DateFormatter().date(from: iso) else { return iso }
        return d.formatted(date: .numeric, time: .shortened)
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
