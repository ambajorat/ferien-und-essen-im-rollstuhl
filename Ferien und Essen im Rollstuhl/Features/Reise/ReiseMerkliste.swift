//
//  ReiseMerkliste.swift
//  Barrierefrei unterwegs
//
//  Gemerkte Verbindungen. Gespeichert wird nur, welche Verbindung es ist. Fahrplan
//  und Aufzüge werden beim Öffnen neu abgefragt, damit nie ein alter Stand grün ist.
//

import SwiftUI
import Observation

struct GemerkteReise: Codable, Identifiable, Hashable {
    let suche: ReiseSuche
    let abfahrt: Date       // laut Fahrplan, ohne Verspätung
    let ankunft: Date
    let linien: [String]
    /// Kennung zum Auffrischen. Fehlt bei Reisen, die vor dieser Funktion gemerkt wurden.
    var verbindungsId: String?
    /// Vom Nutzer bestätigt: Einstiegshilfe für diese Verbindung ist angemeldet (seit).
    var hilfeAngemeldet: Date?
    /// Auftragsnummer oder Treffpunkt, frei eingetragen.
    var hilfeNotiz: String?

    var id: String {
        "\(suche.von.id)|\(suche.nach.id)|\(Int(abfahrt.timeIntervalSince1970))|\(linien.joined(separator: ","))"
    }

    init(_ reise: Reise) {
        suche = reise.suche
        abfahrt = reise.geplanteAbfahrt
        ankunft = reise.ankunft
        linien = reise.linien
        verbindungsId = reise.verbindungsId
    }

    func passt(zu reise: Reise) -> Bool {
        reise.geplanteAbfahrt == abfahrt && reise.linien == linien
    }
}

@Observable
final class ReiseMerkliste {
    static let shared = ReiseMerkliste()
    private static let storeKey = "reise.merkliste"

    private(set) var reisen: [GemerkteReise] = []

    private init() {
        guard let daten = UserDefaults.standard.data(forKey: Self.storeKey),
              let liste = try? JSONDecoder().decode([GemerkteReise].self, from: daten) else { return }
        // Vergangene Reisen verschwinden einen Tag nach der Ankunft.
        let grenze = Date().addingTimeInterval(-24 * 3600)
        reisen = liste.filter { $0.ankunft > grenze }
    }

    func istGemerkt(_ reise: Reise) -> Bool {
        let id = GemerkteReise(reise).id
        return reisen.contains { $0.id == id }
    }

    func gemerkt(_ reise: Reise) -> GemerkteReise? {
        let id = GemerkteReise(reise).id
        return reisen.first { $0.id == id }
    }

    /// Bestätigt die Anmeldung der Einstiegshilfe und merkt die Reise dabei.
    func setzeHilfe(_ reise: Reise, angemeldet: Bool) {
        if angemeldet && !istGemerkt(reise) { umschalten(reise) }
        aendere(reise) { $0.hilfeAngemeldet = angemeldet ? Date() : nil }
    }

    /// Merkt die neueste Kennung, falls sie sich geändert hat.
    func setzeVerbindungsId(_ reise: Reise) {
        guard let neu = reise.verbindungsId, let alt = gemerkt(reise), alt.verbindungsId != neu else { return }
        aendere(reise) { $0.verbindungsId = neu }
    }

    func setzeNotiz(_ reise: Reise, _ text: String) {
        aendere(reise) { $0.hilfeNotiz = text.isEmpty ? nil : text }
    }

    private func aendere(_ reise: Reise, _ aenderung: (inout GemerkteReise) -> Void) {
        let id = GemerkteReise(reise).id
        guard let i = reisen.firstIndex(where: { $0.id == id }) else { return }
        aenderung(&reisen[i])
        speichern()
    }

    func umschalten(_ reise: Reise) {
        let neu = GemerkteReise(reise)
        if reisen.contains(where: { $0.id == neu.id }) {
            entferne(neu)
        } else {
            reisen = (reisen + [neu]).sorted { $0.abfahrt < $1.abfahrt }
            speichern()
        }
    }

    func entferne(_ reise: GemerkteReise) {
        reisen.removeAll { $0.id == reise.id }
        speichern()
    }

    private func speichern() {
        if let daten = try? JSONEncoder().encode(reisen) {
            UserDefaults.standard.set(daten, forKey: Self.storeKey)
        }
    }
}

// MARK: - Anzeige im Tab „Gemerkt"

struct GemerkteReiseZeile: View {
    let reise: GemerkteReise

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(reise.suche.titel).fontWeight(.semibold)
            Text("\(reise.abfahrt.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))), "
                 + "\(reise.abfahrt.formatted(date: .omitted, time: .shortened)) – "
                 + reise.ankunft.formatted(date: .omitted, time: .shortened))
                .font(.subheadline)
                .monospacedDigit()
            Text(reise.linien.joined(separator: ", ")).font(.caption).foregroundStyle(.secondary)
            if reise.hilfeAngemeldet != nil {
                Label("Einstiegshilfe angemeldet", systemImage: "checkmark.circle")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.Eignung.gut)
            } else {
                Text("Einstiegshilfe nicht als angemeldet markiert")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Sucht die gemerkte Verbindung neu und zeigt sie mit dem aktuellen Aufzugsstand.
struct GemerkteReiseView: View {
    let gemerkt: GemerkteReise

    @State private var reise: Reise?
    @State private var stand: Date?
    @State private var meldung: String?

    var body: some View {
        ZStack {   // fester Rahmen, damit .task beim Wechsel nicht erneut startet
            if let reise {
                ReiseDetailView(reise: reise, stand: stand, ausSuche: false)
            } else {
                List {
                    Section { GemerkteReiseZeile(reise: gemerkt) }
                    if let meldung {
                        Section {
                            Label(meldung, systemImage: "exclamationmark.circle").foregroundStyle(.secondary)
                            if gemerkt.hilfeAngemeldet != nil {
                                if let notiz = gemerkt.hilfeNotiz { LabeledContent("Notiz", value: notiz) }
                                Link("Mobilitätsservice anrufen: 030 65212888",
                                     destination: ReiseDetailView.mobilitaetsservice)
                                    .tint(Theme.akzent)
                            }
                        }
                    }
                }
                .overlay { if meldung == nil { ProgressView("Prüfe Aufzüge …") } }
                .navigationTitle("Verbindung")
                .navigationBarTitleDisplayMode(.inline)
            }
        }
        .task { await laden() }
        .refreshable { await laden() }
    }

    private func laden() async {
        do {
            // Aus der Merkliste lesen: Dort steht die neueste Kennung.
            let neuester = ReiseMerkliste.shared.reisen.first { $0.id == gemerkt.id } ?? gemerkt
            reise = try await ReisePruefer().aktuell(neuester)
            if let reise { ReiseMerkliste.shared.setzeVerbindungsId(reise) }
            stand = Date()
            meldung = reise == nil
                ? "Diese Verbindung wurde nicht mehr gefunden. Vielleicht hat sich der Fahrplan geändert. Bitte neu suchen."
                : nil
        } catch {
            guard !Task.isCancelled else { return }
            // Keinen alten Stand stehen lassen, der wie ein aktueller aussieht.
            reise = nil
            meldung = "Verbindung gerade nicht erreichbar. Zum Aktualisieren nach unten ziehen."
        }
    }
}
