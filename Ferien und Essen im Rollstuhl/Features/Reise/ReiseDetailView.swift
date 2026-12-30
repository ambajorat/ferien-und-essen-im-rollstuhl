//
//  ReiseDetailView.swift
//  Barrierefrei unterwegs
//
//  Eine Verbindung mit allen Halten: Kommt man zum Gleis und wieder weg?
//

import SwiftUI

struct ReiseDetailView: View {
    let reise: Reise
    let titel: String
    let stand: Date?

    @State private var merkliste = AufzugMerkliste.shared
    @State private var aktiviert = false
    @State private var alarmFehler = false
    @Environment(\.dismiss) private var dismiss

    private static let mobilitaetsservice = URL(string: "tel:+493065212888")!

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
            if !reise.unbestaetigt.isEmpty { einstieg }
            if !abonnierbar.isEmpty { alarm }
        }
        .navigationTitle("Verbindung")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var kopf: some View {
        VStack(alignment: .leading, spacing: Theme.Abstand.s) {
            Text(titel).font(Theme.titel(24))
            Text(zeitText).font(.subheadline).foregroundStyle(.secondary)
            Label(zusammenfassung, systemImage: reise.stand.symbol)
                .font(.headline)
                .foregroundStyle(reise.stand == .gleisOffen ? Color.primary : reise.stand.farbe)
            if let hinweis = reise.hinweis {
                Text(hinweis).font(.subheadline)
            }
            if reise.stand == .blockiert {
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
        Section("Einstieg in den Zug") {
            Text("Ob du mit Rollstuhl mitfahren kannst, ist nicht bestätigt für: "
                 + "\(reise.unbestaetigt.joined(separator: ", ")). "
                 + "Die Mobilitätsservice-Zentrale klärt das und organisiert Hilfe.")
                .font(.subheadline)
            Link(destination: Self.mobilitaetsservice) {
                Label("030 65212888 anrufen", systemImage: "phone.fill").frame(minHeight: 32)
            }
            .tint(Theme.akzent)
        }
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
                VStack(alignment: .leading, spacing: 3) {
                    Text(halt.ortText).fontWeight(.semibold)
                    Label("\(halt.rolle): \(halt.pruefung.titel)", systemImage: halt.pruefung.stand.symbol)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(halt.pruefung.stand.farbe)
                    if !halt.pruefung.text.isEmpty {
                        Text(halt.pruefung.text).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .padding(.vertical, Theme.Abstand.xs)
        .accessibilityElement(children: .combine)
    }
}
