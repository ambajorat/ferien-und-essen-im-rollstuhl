import SwiftUI
import CoreLocation

/// Gemerkt (3.0): Restaurants, Unterkünfte sowie Bahnhöfe und Aufzüge an einem Ort.
struct GemerktView: View {
    @State private var aufzuege = AufzugMerkliste.shared
    @State private var reisen = ReiseMerkliste.shared
    /// Der Ferien-Feed – die Merkliste speichert bei Unterkünften nur die URL.
    @State private var alleUnterkuenfte: [Unterkunft] = []
    @Environment(LocationService.self) private var location

    private var restaurants: [Restaurant] { Merkliste.shared.restaurants }
    private var unterkuenfte: [Unterkunft] {
        alleUnterkuenfte.filter { Merkliste.shared.istGemerkt($0) }
    }
    private var istLeer: Bool {
        Merkliste.shared.istLeer && aufzuege.eintraege.isEmpty && reisen.reisen.isEmpty
    }

    /// Ein Bahnhof mit seinen gemerkten Aufzügen. `bahnhof` fehlt, wenn nur einzelne
    /// Aufzüge gemerkt sind, nicht der Bahnhof selbst.
    private struct BahnhofGruppe: Identifiable {
        let name: String
        var bahnhof: AufzugMerkliste.Eintrag?
        var lifte: [AufzugMerkliste.Eintrag] = []
        var id: String { name }
    }

    /// Gemerkte Einträge nach Bahnhof zusammengefasst, in der Reihenfolge des Merkens.
    private var bahnhofGruppen: [BahnhofGruppe] {
        var gruppen: [BahnhofGruppe] = []
        for eintrag in aufzuege.eintraege {
            let index: Int
            if let vorhanden = gruppen.firstIndex(where: { $0.name == eintrag.titel }) {
                index = vorhanden
            } else {
                gruppen.append(BahnhofGruppe(name: eintrag.titel))
                index = gruppen.count - 1
            }
            if eintrag.liftId == nil {
                gruppen[index].bahnhof = eintrag
            } else {
                gruppen[index].lifte.append(eintrag)
            }
        }
        return gruppen
    }

    var body: some View {
        NavigationStack {
            List {
                if !reisen.reisen.isEmpty {
                    Section("Reisen") {
                        ForEach(reisen.reisen) { r in
                            NavigationLink(value: r) { GemerkteReiseZeile(reise: r) }
                        }
                        .onDelete { offsets in
                            let weg = offsets.map { reisen.reisen[$0] }
                            for r in weg { reisen.entferne(r) }
                        }
                    }
                }
                if !restaurants.isEmpty {
                    Section("Restaurants") {
                        ForEach(restaurants) { r in
                            NavigationLink(value: r) { RestaurantZeile(r: r, bezug: location.standort) }
                        }
                        .onDelete { offsets in
                            let weg = offsets.map { restaurants[$0] }
                            for r in weg { Merkliste.shared.umschalten(r) }
                        }
                    }
                }
                if !unterkuenfte.isEmpty {
                    Section("Unterkünfte") {
                        ForEach(unterkuenfte) { u in
                            NavigationLink(value: u) { UnterkunftZeile(u: u, standort: location.standort) }
                        }
                        .onDelete { offsets in
                            let weg = offsets.map { unterkuenfte[$0] }
                            for u in weg { Merkliste.shared.umschalten(u) }
                        }
                    }
                }
                // Je Bahnhof ein Abschnitt: oben der Bahnhof, darunter seine gemerkten Aufzüge.
                ForEach(bahnhofGruppen) { gruppe in
                    Section {
                        if let bahnhof = gruppe.bahnhof {
                            // Unsichtbarer NavigationLink dahinter, damit die Glocke tippbar bleibt.
                            ZStack {
                                NavigationLink(value: bahnhof) { EmptyView() }.opacity(0)
                                AufzugMerkZeile(eintrag: bahnhof, text: "Ganzer Bahnhof", symbol: "tram.fill")
                            }
                            .swipeActions { entfernenKnopf(bahnhof) }
                        }
                        ForEach(gruppe.lifte) { lift in
                            ZStack {
                                NavigationLink(value: lift) { EmptyView() }.opacity(0)
                                AufzugMerkZeile(eintrag: lift, text: lift.untertitel ?? "Aufzug",
                                                symbol: "arrow.up.arrow.down")
                            }
                            .swipeActions { entfernenKnopf(lift) }
                        }
                    } header: {
                        Text("Bahnhof \(gruppe.name)")
                    }
                }
            }
            .overlay {
                if istLeer {
                    ContentUnavailableView("Noch nichts gemerkt", systemImage: "heart",
                                           description: Text("Tippe bei einem Restaurant, einer Unterkunft, einem Bahnhof oder einer Reise auf das Herz – dann findest du es hier wieder."))
                }
            }
            .navigationTitle("Gemerkt")
            .navigationDestination(for: Restaurant.self) { RestaurantDetailView(restaurant: $0) }
            .navigationDestination(for: Unterkunft.self) { UnterkunftDetailView(unterkunft: $0) }
            .navigationDestination(for: GemerkteReise.self) { GemerkteReiseView(gemerkt: $0) }
            .navigationDestination(for: AufzugMerkliste.Eintrag.self) { e in
                BahnhofDetailView(bahnhofName: e.titel, stationNumber: e.stationNumber)
            }
            .task(id: Merkliste.shared.unterkuenfte.count) {
                // Nur nötig, wenn Unterkünfte gemerkt sind; läuft erneut, sobald eine dazukommt.
                guard alleUnterkuenfte.isEmpty, !Merkliste.shared.unterkuenfte.isEmpty else { return }
                alleUnterkuenfte = (try? await CuratedDataService.unterkuenfte()) ?? []
            }
        }
    }

    private func entfernenKnopf(_ eintrag: AufzugMerkliste.Eintrag) -> some View {
        Button(role: .destructive) {
            aufzuege.entferne(id: eintrag.id)
        } label: {
            Label("Entfernen", systemImage: "trash")
        }
    }
}

/// Zeile unter einem Bahnhof: Symbol, Bezeichnung und die Glocke für Störungsmeldungen.
private struct AufzugMerkZeile: View {
    let eintrag: AufzugMerkliste.Eintrag
    let text: String
    let symbol: String
    @State private var merkliste = AufzugMerkliste.shared

    var body: some View {
        HStack(spacing: Theme.Abstand.m) {
            Image(systemName: symbol)
                .foregroundStyle(.secondary)
                .frame(width: 24)
                .accessibilityHidden(true)
            Text(text)
            Spacer()
            Button {
                Task { await merkliste.setzeAlert(id: eintrag.id, aktiv: !merkliste.hasAlert(id: eintrag.id)) }
            } label: {
                Image(systemName: merkliste.hasAlert(id: eintrag.id) ? "bell.fill" : "bell")
            }
            .buttonStyle(.borderless)
            .tint(Theme.akzent)
            .accessibilityLabel(merkliste.hasAlert(id: eintrag.id)
                                ? "Meldung bei Störung ausschalten"
                                : "Meldung bei Störung einschalten")
        }
    }
}
