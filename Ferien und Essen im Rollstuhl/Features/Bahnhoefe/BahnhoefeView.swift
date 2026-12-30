//
//  BahnhoefeView.swift
//  Barrierefrei unterwegs
//
//  Eigener Tab „Bahnhöfe": zeigt oben die Bahnhöfe mit Störungen in der Nähe
//  (aus Standort), darunter Suchtreffer, Merkliste und Attribution.
//

import SwiftUI
import CoreLocation

struct BahnhoefeView: View {
    @Binding var bereich: BahnhofsBereich
    @State private var suchtext = ""
    @State private var treffer: [BahnhofTreffer] = []
    @State private var nahe: [BahnhofNaehe] = []
    @State private var laedtSuche = false
    @State private var laedtNaehe = false
    @State private var fehler: String?
    @State private var merkliste = AufzugMerkliste.shared

    @Environment(LocationService.self) private var location

    var body: some View {
        NavigationStack {
            List {
                // 1) Standard: Bahnhöfe mit Störungen in der Nähe
                if suchtext.isEmpty {
                    naeheSektion
                    merklistenSektion
                    einstiegsHinweis
                } else {
                    // 2) Suche: Treffer + optional Merkliste-Filter
                    suchErgebnisse
                }

                if let fehler {
                    Section {
                        Label(fehler, systemImage: "wifi.exclamationmark")
                            .foregroundStyle(.secondary)
                    }
                }

                Section {
                    Text("Live-Status: Deutsche Bahn (FaSta, CC BY 4.0), BVG Berlin, HVV Hamburg, "
                         + "KVB Köln, MVG München, VGF Frankfurt, BOGESTRA Bochum, brokenlifts.org. "
                         + "Wien: Aufzugsstandorte aus Stadt Wien OGD (ohne Live-Status). "
                         + "Österreich (übrige): OpenStreetMap (ohne Live-Status). "
                         + "Schweiz: Rollstuhl-Zugänglichkeit pro Bahnhof aus SBB BehiG "
                         + "(autonom / mit Assistenz / nicht barrierefrei); Aufzugsstandorte "
                         + "aus OpenStreetMap – Live-Aufzugsstatus für die Schweiz aktuell "
                         + "nicht öffentlich verfügbar. Statusänderungen erscheinen mit "
                         + "einigen Minuten Verzögerung.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Aufzüge")
            .toolbar {
                ToolbarItem(placement: .principal) { BereichsUmschalter(bereich: $bereich) }
            }
            .searchable(text: $suchtext, prompt: "Bahnhof suchen, z.B. Pinneberg")
            .autocorrectionDisabled()
            .overlay { if laedtSuche || laedtNaehe { ProgressView() } }
            .task { await naeheLaden() }
            .task(id: suchtext) { await suchen() }
            .refreshable {
                await naeheLaden(erzwingen: true)
                if !suchtext.isEmpty { await suchen(sofort: true) }
            }
            .navigationDestination(for: BahnhofTreffer.self) { t in
                BahnhofDetailView(bahnhofName: t.name, stationNumber: t.stationNumber)
            }
            .navigationDestination(for: AufzugMerkliste.Eintrag.self) { e in
                BahnhofDetailView(bahnhofName: e.titel, stationNumber: e.stationNumber)
            }
        }
    }

    // MARK: - Sektionen

    @ViewBuilder private var naeheSektion: some View {
        if !nahe.isEmpty {
            Section("Bahnhöfe in deiner Nähe") {
                ForEach(nahe) { n in
                    NavigationLink(value: n.alsTreffer) { NaheBahnhofZeile(nahe: n) }
                        .swipeActions(edge: .trailing) {
                            Button { merkliste.merkeBahnhof(n.alsTreffer) } label: {
                                Label("Merken", systemImage: "heart")
                            }
                            .tint(Theme.akzent)
                        }
                }
            }
        } else if location.standort == nil {
            Section("In der Nähe") {
                Label("Für die Umgebungsansicht wird dein Standort gebraucht – "
                      + "in den Einstellungen freigeben oder oben nach einem Bahnhof suchen.",
                      systemImage: "location.slash")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        } else if !laedtNaehe {
            Section("In der Nähe") {
                Label("Keine Bahnhöfe mit Aufzugsdaten im Umkreis gefunden – "
                      + "nutze oben die Suche.",
                      systemImage: "tram.circle")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private var merklistenSektion: some View {
        if !merkliste.eintraege.isEmpty {
            Section("Merkliste") {
                ForEach(merkliste.eintraege) { eintrag in
                    // ZStack-Trick: unsichtbarer NavigationLink im Hintergrund,
                    // Row-Content vorne mit klickbarer Bell — sonst frisst der
                    // NavigationLink den Button-Tap.
                    ZStack {
                        NavigationLink(value: eintrag) { EmptyView() }.opacity(0)
                        MerklistenZeile(eintrag: eintrag)
                    }
                }
                .onDelete { offsets in
                    for i in offsets { merkliste.entferne(id: merkliste.eintraege[i].id) }
                }
            }
        }
    }

    @ViewBuilder private var einstiegsHinweis: some View {
        if nahe.isEmpty && merkliste.eintraege.isEmpty && location.standort != nil {
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    Label("Suche nach deinem Bahnhof", systemImage: "magnifyingglass")
                    Text("Finde heraus, ob die Aufzüge an deinem Bahnhof funktionieren – "
                         + "und lass dich benachrichtigen, wenn sich etwas ändert.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
            }
        }
    }

    @ViewBuilder private var suchErgebnisse: some View {
        if !treffer.isEmpty {
            Section("Bahnhöfe") {
                ForEach(treffer) { t in
                    NavigationLink(value: t) { BahnhofZeile(treffer: t) }
                        .swipeActions(edge: .trailing) {
                            Button { merkliste.merkeBahnhof(t) } label: {
                                Label("Merken", systemImage: "heart")
                            }
                            .tint(Theme.akzent)
                        }
                }
            }
        } else if suchtext.count >= 2 && !laedtSuche && fehler == nil {
            Section {
                Text("Kein Bahnhof gefunden. Die Suche kennt alle Bahnhöfe mit "
                     + "DB-Aufzügen sowie U-/S-Bahnhöfe in Berlin.")
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Laden

    private func naeheLaden(erzwingen: Bool = false) async {
        // Standort holen (nutzt den letzten bekannten, sonst frischen Fix).
        // `await` in einem `??`-autoclosure geht nicht – deshalb ausgeschrieben.
        let standort: CLLocation?
        if erzwingen {
            standort = await location.aktuellePosition(erzwingeNeu: true)
        } else if let bekannt = location.standort {
            standort = bekannt
        } else {
            standort = await location.aktuellePosition()
        }
        guard let standort else { return }

        laedtNaehe = true; defer { laedtNaehe = false }
        do {
            nahe = try await AufzugAPI.shared.bahnhoefeInDerNaehe(
                lat: standort.coordinate.latitude,
                lon: standort.coordinate.longitude)
            fehler = nil
        } catch {
            // Nähe-Fehler nur zeigen, wenn wir auch sonst nichts haben.
            if merkliste.eintraege.isEmpty { fehler = "Aufzugsdaten gerade nicht erreichbar." }
        }
    }

    private func suchen(sofort: Bool = false) async {
        guard suchtext.count >= 2 else { treffer = []; return }
        if !sofort {
            // kleines Debounce, damit nicht jeder Tastendruck eine Anfrage auslöst
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
        }
        laedtSuche = true; defer { laedtSuche = false }
        do {
            treffer = try await AufzugAPI.shared.sucheBahnhoefe(suchtext)
            fehler = nil
        } catch is CancellationError {
        } catch {
            fehler = "Aufzugsdaten gerade nicht erreichbar."
        }
    }
}

// MARK: - Zeilen

struct BahnhofZeile: View {
    let treffer: BahnhofTreffer

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(treffer.name)
                Text("\(treffer.lifts) \(treffer.lifts == 1 ? "Aufzug" : "Aufzüge")")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if treffer.defekt > 0 {
                Text("\(treffer.defekt) defekt")
                    .font(.caption.bold())
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(.red.opacity(0.2), in: Capsule())
                    .foregroundStyle(.red)
            } else {
                Text("alle OK")
                    .font(.caption.bold())
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(.green.opacity(0.15), in: Capsule())
                    .foregroundStyle(.green)
            }
        }
    }
}

/// Zeile für die Nähe-Sektion: wie `BahnhofZeile` plus Distanz-Label.
struct NaheBahnhofZeile: View {
    let nahe: BahnhofNaehe

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(nahe.name)
                HStack(spacing: 8) {
                    Label(distanzText, systemImage: "location.fill")
                        .foregroundStyle(.secondary)
                    Text("· \(nahe.lifts) \(nahe.lifts == 1 ? "Aufzug" : "Aufzüge")")
                        .foregroundStyle(.secondary)
                }
                .font(.caption)
            }
            Spacer()
            if nahe.defekt > 0 {
                Text("\(nahe.defekt) defekt")
                    .font(.caption.bold())
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(.red.opacity(0.2), in: Capsule())
                    .foregroundStyle(.red)
            } else {
                Text("alle OK")
                    .font(.caption.bold())
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(.green.opacity(0.15), in: Capsule())
                    .foregroundStyle(.green)
            }
        }
    }

    private var distanzText: String {
        nahe.distanceKm < 1 ? "\(Int(nahe.distanceKm * 1000)) m" : String(format: "%.1f km", locale: Locale(identifier: "de_DE"), nahe.distanceKm)
    }
}

struct MerklistenZeile: View {
    let eintrag: AufzugMerkliste.Eintrag
    @State private var merkliste = AufzugMerkliste.shared

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(eintrag.titel)
                if let sub = eintrag.untertitel {
                    Text(sub).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Button {
                Task { await merkliste.setzeAlert(id: eintrag.id, aktiv: !merkliste.hasAlert(id: eintrag.id)) }
            } label: {
                Image(systemName: merkliste.hasAlert(id: eintrag.id) ? "bell.fill" : "bell")
            }
            .buttonStyle(.borderless)
            .tint(Theme.akzent)
            .accessibilityLabel(merkliste.hasAlert(id: eintrag.id)
                                ? "Alert deaktivieren"
                                : "Alert bei Störung aktivieren")
        }
    }
}

#Preview {
    BahnhoefeView(bereich: .constant(.aufzuege))
        .environment(LocationService())
        .preferredColorScheme(.dark)
        .tint(Theme.akzent)
}
