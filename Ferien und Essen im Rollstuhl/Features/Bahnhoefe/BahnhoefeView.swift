//
//  BahnhoefeView.swift
//  Barrierefrei unterwegs
//
//  Neue Kategorie "Bahnhöfe": Aufzugsstatus suchen, merken, Alerts.
//  Einstieg als vierte Kategorie in "In der Nähe" (siehe NaeheView).
//

import SwiftUI

struct BahnhoefeView: View {
    @State private var suchtext = ""
    @State private var treffer: [BahnhofTreffer] = []
    @State private var laedt = false
    @State private var fehler: String?
    @State private var merkliste = AufzugMerkliste.shared
    @State private var zeigeNtfyHinweis = false

    var body: some View {
        List {
            if !merkliste.eintraege.isEmpty && suchtext.isEmpty {
                Section("Gemerkt") {
                    ForEach(merkliste.eintraege) { eintrag in
                        NavigationLink(value: eintrag) {
                            MerklistenZeile(eintrag: eintrag)
                        }
                    }
                    .onDelete { offsets in
                        for i in offsets { merkliste.entferne(id: merkliste.eintraege[i].id) }
                    }
                }
            }

            if let fehler {
                Section {
                    Label(fehler, systemImage: "wifi.exclamationmark")
                        .foregroundStyle(.secondary)
                }
            }

            if !treffer.isEmpty {
                Section("Bahnhöfe") {
                    ForEach(treffer) { t in
                        NavigationLink(value: t) {
                            BahnhofZeile(treffer: t)
                        }
                        .swipeActions(edge: .trailing) {
                            Button {
                                merkliste.merkeBahnhof(t)
                            } label: {
                                Label("Merken", systemImage: "heart")
                            }
                            .tint(Theme.akzent)
                        }
                    }
                }
            } else if suchtext.count >= 2 && !laedt && fehler == nil {
                Section {
                    Text("Kein Bahnhof gefunden. Die Suche kennt alle Bahnhöfe mit "
                         + "DB-Aufzügen sowie U-/S-Bahnhöfe in Berlin.")
                        .foregroundStyle(.secondary)
                }
            }

            if suchtext.isEmpty && merkliste.eintraege.isEmpty {
                Section {
                    VStack(alignment: .leading, spacing: 12) {
                        Label("Bahnhof suchen", systemImage: "magnifyingglass")
                        Text("Finde heraus, ob die Aufzüge an deinem Bahnhof funktionieren – "
                             + "und lass dich benachrichtigen, wenn sich etwas ändert.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                }
            }

            Section {
                Text("Datenquellen: Deutsche Bahn AG (FaSta, CC BY 4.0) und brokenlifts.org. "
                     + "Statusänderungen erscheinen mit einigen Minuten Verzögerung.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Bahnhöfe")
        .searchable(text: $suchtext, prompt: "Bahnhof suchen, z.B. Pinneberg")
        .autocorrectionDisabled()
        .overlay { if laedt { ProgressView() } }
        .task(id: suchtext) {
            await suchen()
        }
        .navigationDestination(for: BahnhofTreffer.self) { t in
            BahnhofDetailView(bahnhofName: t.name, stationNumber: t.stationNumber)
        }
        .navigationDestination(for: AufzugMerkliste.Eintrag.self) { e in
            BahnhofDetailView(bahnhofName: e.titel, stationNumber: e.stationNumber)
        }
        .toolbar {
            if merkliste.hatAktiveAlerts {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        zeigeNtfyHinweis = true
                    } label: {
                        Image(systemName: "bell.badge")
                    }
                    .tint(Theme.akzent)
                }
            }
        }
        .sheet(isPresented: $zeigeNtfyHinweis) { NtfyHinweisView() }
    }

    private func suchen() async {
        guard suchtext.count >= 2 else { treffer = []; return }
        // kleines Debounce, damit nicht jeder Tastendruck eine Anfrage auslöst
        try? await Task.sleep(for: .milliseconds(350))
        guard !Task.isCancelled else { return }
        laedt = true; defer { laedt = false }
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
                Text("\(treffer.lifts) Aufzüge")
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
            Toggle(isOn: Binding(
                get: { eintrag.subscriptionId != nil },
                set: { neu in Task { await merkliste.setzeAlert(id: eintrag.id, aktiv: neu) } }
            )) {
                Image(systemName: "bell")
            }
            .toggleStyle(.button)
            .tint(Theme.akzent)
            .accessibilityLabel("Benachrichtigung bei Störung")
        }
    }
}

#Preview {
    NavigationStack { BahnhoefeView() }
        .preferredColorScheme(.dark)
        .tint(Theme.akzent)
}
