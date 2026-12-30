//
//  ReiseView.swift
//  Barrierefrei unterwegs
//
//  Tab „Bahnhöfe" mit Umschalter: „Reise" (Verbindungen mit geprüften Wegen zum
//  Gleis) und „Aufzüge" (Status je Bahnhof).
//

import SwiftUI

enum BahnhofsBereich: String {
    case reise, aufzuege
}

struct BahnhoefeTab: View {
    @AppStorage("bu_bahnhoefe_bereich") private var bereich = BahnhofsBereich.reise
    @State private var reise = ReiseModel()   // bleibt beim Umschalten erhalten

    var body: some View {
        switch bereich {
        case .reise: ReiseView(model: reise, bereich: $bereich)
        case .aufzuege: BahnhoefeView(bereich: $bereich)
        }
    }
}

struct BereichsUmschalter: View {
    @Binding var bereich: BahnhofsBereich

    var body: some View {
        Picker("Bereich", selection: $bereich) {
            Text("Reise").tag(BahnhofsBereich.reise)
            Text("Aufzüge").tag(BahnhofsBereich.aufzuege)
        }
        .pickerStyle(.segmented)
        .frame(minWidth: 200)
    }
}

// MARK: - Suche und Verbindungen

struct ReiseView: View {
    @Bindable var model: ReiseModel
    @Binding var bereich: BahnhofsBereich
    @AppStorage("bu_reise_umstieg") private var umstieg = 15
    @State private var waehlt: Feld?
    private let favoriten = ReiseFavoriten.shared

    private enum Feld: String, Identifiable {
        case von, nach
        var id: String { rawValue }
    }

    var body: some View {
        NavigationStack {
            List {
                eingabe
                if let fehler = model.fehler {
                    Section {
                        Label(fehler, systemImage: "wifi.exclamationmark").foregroundStyle(.secondary)
                    }
                }
                ergebnisse
                strecken
                quellen
            }
            .navigationTitle("Reise")
            .toolbar {
                ToolbarItem(placement: .principal) { BereichsUmschalter(bereich: $bereich) }
            }
            .sheet(item: $waehlt) { feld in
                OrtsWahl(titel: feld == .von ? "Start" : "Ziel") { ort in
                    if feld == .von { model.von = ort } else { model.nach = ort }
                }
            }
        }
    }

    private var eingabe: some View {
        Section {
            HStack(spacing: Theme.Abstand.s) {
                VStack(spacing: 0) {
                    ortsKnopf("Von", ort: model.von, feld: .von)
                    Divider()
                    ortsKnopf("Nach", ort: model.nach, feld: .nach)
                }
                Button { model.tauschen() } label: {
                    Image(systemName: "arrow.up.arrow.down")
                        .font(.title3)
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.borderless)
                .tint(Theme.akzent)
                .accessibilityLabel("Start und Ziel tauschen")
            }
            DatePicker("Abfahrt", selection: $model.abfahrt, in: Calendar.current.startOfDay(for: Date())...)
            Picker("Zeit zum Umsteigen", selection: $umstieg) {
                ForEach([5, 10, 15, 20, 30, 45], id: \.self) { Text("mind. \($0) Min.").tag($0) }
            }
            Button {
                Task { await model.suchen(umstieg: umstieg) }
            } label: {
                HStack {
                    if model.laedt { ProgressView() }
                    Text(model.laedt ? "Prüfe Aufzüge …" : "Verbindungen suchen").font(.headline)
                }
                .frame(maxWidth: .infinity, minHeight: 32)
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.akzent)
            .foregroundStyle(.black)
            .disabled(model.von == nil || model.nach == nil || model.laedt)
            if let von = model.von, let nach = model.nach {
                let strecke = Strecke(von: von, nach: nach)
                let gemerkt = favoriten.istGemerkt(strecke)
                Button { favoriten.umschalten(strecke) } label: {
                    Label(gemerkt ? "Strecke gemerkt" : "Strecke merken",
                          systemImage: gemerkt ? "heart.fill" : "heart")
                        .frame(maxWidth: .infinity, minHeight: 32)
                }
                .tint(Theme.akzent)
                .accessibilityHint(gemerkt ? "Entfernt die Strecke aus „Meine Strecken“." : "")
            }
        }
    }

    /// Antippen füllt Start und Ziel und sucht ab jetzt.
    @ViewBuilder private var strecken: some View {
        if !favoriten.strecken.isEmpty {
            Section {
                ForEach(favoriten.strecken) { strecke in
                    Button {
                        model.von = strecke.von
                        model.nach = strecke.nach
                        model.abfahrt = Date()
                        Task { await model.suchen(umstieg: umstieg) }
                    } label: {
                        HStack {
                            Text("\(strecke.von.name) – \(strecke.nach.name)")
                                .foregroundStyle(Color.primary)
                                .multilineTextAlignment(.leading)
                            Spacer(minLength: Theme.Abstand.s)
                            Image(systemName: "magnifyingglass")
                                .foregroundStyle(Theme.akzent)
                                .accessibilityHidden(true)
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .disabled(model.laedt)
                    .accessibilityHint("Sucht Verbindungen ab jetzt.")
                    .swipeActions {
                        Button("Entfernen", role: .destructive) { favoriten.umschalten(strecke) }
                    }
                }
            } header: {
                Text("Meine Strecken")
            } footer: {
                Text("Antippen sucht Verbindungen ab jetzt. Zum Entfernen nach links wischen.")
            }
        }
    }

    private func ortsKnopf(_ titel: String, ort: ReiseOrt?, feld: Feld) -> some View {
        Button { waehlt = feld } label: {
            HStack {
                Text(titel).foregroundStyle(.secondary).frame(width: 52, alignment: .leading)
                Text(ort?.name ?? "Bahnhof wählen")
                    .fontWeight(ort == nil ? .regular : .semibold)
                    .foregroundStyle(ort == nil ? Color.secondary : Color.primary)
                Spacer(minLength: 0)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("\(titel): \(ort?.name ?? "Bahnhof wählen")")
    }

    @ViewBuilder private var ergebnisse: some View {
        if !model.reisen.isEmpty {
            Section {
                ForEach(model.reisen) { reise in
                    NavigationLink {
                        ReiseDetailView(reise: reise, stand: model.stand)
                    } label: {
                        ReiseZeile(reise: reise)
                    }
                }
            } header: {
                Text("Verbindungen")
            } footer: {
                if let stand = model.stand {
                    Text("Aufzüge Stand \(stand.formatted(date: .omitted, time: .shortened)). "
                         + "Vor der Abfahrt noch einmal prüfen.")
                }
            }
        } else if model.gesucht {
            Section { Text("Keine Verbindung gefunden.").foregroundStyle(.secondary) }
        }
    }

    private var quellen: some View {
        Section {
            VStack(alignment: .leading, spacing: Theme.Abstand.xs) {
                Text("Geprüft wird der Weg zum Gleis, nicht der Einstieg in den Zug. "
                     + "Angaben ohne Gewähr.")
                Link("Fahrplandaten: Transitous und Quellen", destination: ReiseAPI.quellen)
                Text("Aufzüge: Deutsche Bahn (FaSta, CC BY 4.0) und Verkehrsverbünde. "
                     + "Bahnsteige: DB InfraGO (OpenStation), Stand Dezember 2026.")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }
}

struct ReiseZeile: View {
    let reise: Reise

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Abstand.xs) {
            ViewThatFits(in: .horizontal) {
                HStack { zeiten; Spacer(); StandPille(stand: reise.stand) }
                VStack(alignment: .leading, spacing: Theme.Abstand.xs) { zeiten; StandPille(stand: reise.stand) }
            }
            Text("\(reise.linien.joined(separator: ", ")) · \(reise.dauerText) · \(reise.umstiegsText)")
                .font(.subheadline)
            if let hinweis = reise.hinweis {
                Text(hinweis).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }

    private var zeiten: some View {
        Text("\(reise.abfahrt.formatted(date: .omitted, time: .shortened)) – "
             + reise.ankunft.formatted(date: .omitted, time: .shortened))
            .font(.headline)
            .monospacedDigit()
    }
}

/// Wie `EignungsPille`: Die Aussage steht im Text, Farbe ist nur Zusatz.
struct StandPille: View {
    let stand: WegStand

    var body: some View {
        Text(stand.titel)
            .font(.caption.weight(.semibold))
            .lineLimit(1)
            .padding(.horizontal, Theme.Abstand.s).padding(.vertical, 3)
            .foregroundStyle(stand.farbe)
            .background(stand == .gleisOffen ? Color.clear : stand.farbe.opacity(0.18), in: Capsule())
            .overlay {
                if stand == .gleisOffen {
                    Capsule().strokeBorder(Color.primary.opacity(0.35), lineWidth: 1)
                }
            }
    }
}

extension WegStand {
    var farbe: Color {
        switch self {
        case .frei: Theme.Eignung.gut
        case .gleisOffen: .secondary
        case .unklar: Theme.Eignung.mittel
        case .blockiert: .red
        }
    }
}

// MARK: - Bahnhof wählen

struct OrtsWahl: View {
    let titel: String
    var waehlen: (ReiseOrt) -> Void

    @State private var text = ""
    @State private var treffer: [ReiseOrt] = []
    @State private var laedt = false
    @State private var fehler = false
    private let favoriten = ReiseFavoriten.shared
    @Environment(\.dismiss) private var dismiss

    private var eingabe: String { text.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        NavigationStack {
            List {
                if fehler {
                    Label("Suche gerade nicht erreichbar.", systemImage: "wifi.exclamationmark")
                        .foregroundStyle(.secondary)
                }
                if eingabe.count < 3 {
                    Section {
                        ForEach(favoriten.orte) { zeile($0) }
                    } header: {
                        if !favoriten.orte.isEmpty { Text("Favoriten") }
                    } footer: {
                        if favoriten.orte.isEmpty {
                            Text("Such einen Bahnhof und tippe auf das Herz. Dann steht er beim nächsten Mal hier.")
                        }
                    }
                } else {
                    ForEach(treffer) { zeile($0) }
                }
            }
            .overlay { if laedt && treffer.isEmpty { ProgressView() } }
            .navigationTitle(titel)
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: "Bahnhof, z.B. Pinneberg")
            .autocorrectionDisabled()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
            }
            .task(id: text) { await suchen() }
        }
    }

    /// Zwei getrennte Tippflächen: Zeile wählt den Ort, Herz merkt ihn als Favorit.
    private func zeile(_ ort: ReiseOrt) -> some View {
        let gemerkt = favoriten.istFavorit(ort)
        return HStack(spacing: 0) {
            Button {
                waehlen(ort)
                dismiss()
            } label: {
                HStack {
                    Image(systemName: ort.istBahnhof ? "tram.fill" : "mappin")
                        .foregroundStyle(Theme.akzent)
                        .frame(width: 28)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading) {
                        Text(ort.name).foregroundStyle(Color.primary)
                        if let gebiet = ort.gebiet, gebiet != ort.name {
                            Text(gebiet).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)

            Button { favoriten.umschalten(ort) } label: {
                Image(systemName: gemerkt ? "heart.fill" : "heart")
                    .font(.title3)
                    .foregroundStyle(Theme.akzent)
                    .frame(width: 48, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(gemerkt ? "\(ort.name) aus Favoriten entfernen"
                                        : "\(ort.name) als Favorit speichern")
        }
    }

    private func suchen() async {
        let anfrage = eingabe
        guard anfrage.count >= 3 else { treffer = []; return }
        try? await Task.sleep(for: .milliseconds(400))   // nicht bei jedem Tastendruck fragen
        guard !Task.isCancelled else { return }
        laedt = true
        defer { laedt = false }
        do {
            let neu = try await ReiseAPI.shared.orte(anfrage)
            guard !Task.isCancelled else { return }
            treffer = neu
            fehler = false
        } catch {
            if !Task.isCancelled { fehler = true }
        }
    }
}
