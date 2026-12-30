//
//  ReiseDetailView.swift
//  Barrierefrei unterwegs
//
//  Eine Verbindung mit allen Halten: Kommt man zum Gleis und wieder weg?
//

import SwiftUI

struct ReiseDetailView: View {
    let reise: Reise
    let stand: Date?
    /// Aus der Trefferliste geöffnet: Dann führt „zurück" zu den anderen Verbindungen.
    var ausSuche = true

    @State private var merkliste = AufzugMerkliste.shared
    @State private var reisen = ReiseMerkliste.shared
    @State private var aktiviert = false
    @State private var alarmFehler = false
    @State private var fragtEntfernen = false
    @Environment(\.dismiss) private var dismiss

    static let mobilitaetsservice = URL(string: "tel:+493065212888")!

    /// Nur Bahnhöfe mit DB-Nummer lassen sich abonnieren.
    private var abonnierbar: [BahnhofTreffer] { reise.bahnhoefe.filter { $0.stationNumber != nil } }
    private var alarmAn: Bool {
        !abonnierbar.isEmpty && abonnierbar.allSatisfy { merkliste.hasAlert(id: merkId($0)) }
    }
    private func merkId(_ b: BahnhofTreffer) -> String {
        b.stationNumber.map { "station:\($0)" } ?? "name:\(b.name)"
    }

    var body: some View {
        List {
            Section { kopf }
            Section("Halte") {
                ForEach(reise.halte) { HaltZeile(halt: $0) }
            }
            einstieg
            if !abonnierbar.isEmpty { alarm }
        }
        .navigationTitle("Verbindung")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    // Mit der Reise ginge auch die Anmeldung samt Notiz verloren.
                    if hilfe.wrappedValue { fragtEntfernen = true } else { reisen.umschalten(reise) }
                } label: {
                    Image(systemName: reisen.istGemerkt(reise) ? "heart.fill" : "heart")
                }
                .tint(Theme.akzent)
                .accessibilityLabel(reisen.istGemerkt(reise) ? "Reise nicht mehr merken" : "Reise merken")
            }
        }
        .confirmationDialog("Reise nicht mehr merken?", isPresented: $fragtEntfernen, titleVisibility: .visible) {
            Button("Reise entfernen", role: .destructive) { reisen.umschalten(reise) }
        } message: {
            Text("Dein Vermerk zur Einstiegshilfe wird mit gelöscht. "
                 + "Die Anmeldung bei der Bahn bleibt bestehen.")
        }
    }

    private var kopf: some View {
        VStack(alignment: .leading, spacing: Theme.Abstand.s) {
            Text(reise.suche.titel).font(Theme.titel(24))
            Text(zeitText).font(.subheadline).foregroundStyle(.secondary)
            Label(zusammenfassung, systemImage: reise.stand.symbol)
                .font(.headline)
                .foregroundStyle(reise.stand == .gleisOffen ? Color.primary : reise.stand.farbe)
            if let hinweis = reise.hinweis {
                Text(hinweis).font(.subheadline)
            }
            if reise.stand == .blockiert && ausSuche {
                Button { dismiss() } label: {
                    Text("Andere Verbindung wählen")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 32)
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.akzent)
                .foregroundStyle(.black)
            }
            if let stand {
                Text("Aufzüge Stand \(stand.formatted(date: .omitted, time: .shortened)). "
                     + "Vor der Abfahrt noch einmal prüfen.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, Theme.Abstand.xs)
    }

    private var zeitText: String {
        let tag = reise.abfahrt.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        let ab = reise.abfahrt.formatted(date: .omitted, time: .shortened)
        let an = reise.ankunft.formatted(date: .omitted, time: .shortened)
        return "\(tag), \(ab) – \(an), \(reise.dauerText)"
    }

    private var zusammenfassung: String {
        if reise.stand == .blockiert { return "Dein Weg ist blockiert" }
        let frei = reise.halte.filter { $0.pruefung.stand == .frei }.count
        return "\(frei) von \(reise.halte.count) Wegen bestätigt"
    }

    private var einstieg: some View {
        Section {
            if !reise.unbestaetigt.isEmpty && !hilfe.wrappedValue {
                Text("Ob du mit Rollstuhl mitfahren kannst, ist nicht bestätigt für: "
                     + "\(reise.unbestaetigt.joined(separator: ", ")). "
                     + "Die Mobilitätsservice-Zentrale klärt das und organisiert Hilfe.")
                    .font(.subheadline)
            }
            if !reise.unbestaetigtStadtbahn.isEmpty {
                Text("Auch für \(reise.unbestaetigtStadtbahn.joined(separator: ", ")) ist die Mitnahme "
                     + "nicht bestätigt. Auskunft gibt der örtliche Verkehrsbetrieb.")
                    .font(.subheadline)
            }
            Toggle(isOn: hilfe) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Einstiegshilfe angemeldet")
                    if let seit = reisen.gemerkt(reise)?.hilfeAngemeldet {
                        Text("Von dir bestätigt am \(seit.formatted(date: .abbreviated, time: .omitted))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .tint(Theme.Eignung.gut)
            if hilfe.wrappedValue {
                TextField("Auftragsnummer oder Treffpunkt", text: notiz, axis: .vertical)
            }
            Link(destination: Self.mobilitaetsservice) {
                Label("030 65212888 anrufen", systemImage: "phone.fill").frame(minHeight: 32)
            }
            .tint(Theme.akzent)
        } header: {
            Text("Einstieg in den Zug")
        } footer: {
            Text(hilfe.wrappedValue
                 ? "Gilt nur für diese Verbindung. Nimmst du eine andere oder fällt ein Zug aus, "
                   + "sag der Mobilitätsservice-Zentrale Bescheid."
                 : "Der Schalter ist dein Vermerk, die App meldet nichts bei der Bahn an. "
                   + "Die Reise wird dabei gemerkt.")
        }
    }

    private var hilfe: Binding<Bool> {
        Binding(get: { reisen.gemerkt(reise)?.hilfeAngemeldet != nil },
                set: { reisen.setzeHilfe(reise, angemeldet: $0) })
    }
    private var notiz: Binding<String> {
        Binding(get: { reisen.gemerkt(reise)?.hilfeNotiz ?? "" },
                set: { reisen.setzeNotiz(reise, $0) })
    }

    private var alarm: some View {
        Section {
            Button {
                Task { await alarmEinschalten() }
            } label: {
                Label(alarmAn ? "Benachrichtigung ist an" : "Bei Störung benachrichtigen",
                      systemImage: alarmAn ? "bell.fill" : "bell")
                    .frame(minHeight: 32)
            }
            .tint(Theme.akzent)
            .disabled(alarmAn || aktiviert)
            if alarmFehler {
                Text("Das hat nicht geklappt. Prüfe, ob Mitteilungen für die App erlaubt sind.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        } footer: {
            Text("Gilt für alle Aufzüge in \(abonnierbar.map(\.name).joined(separator: ", ")). "
                 + "Ausschalten kannst du es unter „Aufzüge“ in der Merkliste.")
        }
    }

    private func alarmEinschalten() async {
        aktiviert = true
        defer { aktiviert = false }
        for b in abonnierbar {
            merkliste.merkeBahnhof(b)
            await merkliste.setzeAlert(id: merkId(b), aktiv: true)
        }
        alarmFehler = !alarmAn
    }
}

struct HaltZeile: View {
    let halt: ReiseHalt

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Abstand.s) {
            if let davor = halt.davor {
                Text(davor).font(.subheadline).foregroundStyle(.secondary)
            }
            HStack(alignment: .top, spacing: Theme.Abstand.m) {
                Text(halt.zeit.formatted(date: .omitted, time: .shortened))
                    .font(.body.weight(.bold)).monospacedDigit()
                    .frame(minWidth: 52, alignment: .leading)
                VStack(alignment: .leading, spacing: 3) {
                    Text(halt.ortText).fontWeight(.semibold)
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Image(systemName: halt.pruefung.stand.symbol).accessibilityHidden(true)
                        Text("\(halt.rolle): \(halt.pruefung.titel)")
                    }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(halt.pruefung.stand.farbe)
                    if !halt.pruefung.text.isEmpty {
                        Text(halt.pruefung.text).font(.subheadline).foregroundStyle(.secondary)
                    }
                    if let bahnsteig = halt.pruefung.bahnsteig {
                        Text(bahnsteig).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .padding(.vertical, Theme.Abstand.xs)
        .accessibilityElement(children: .combine)
    }
}
