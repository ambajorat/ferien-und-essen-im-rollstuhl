import SwiftUI

// Bausteine für den schlanken Eingabekopf (1.6): EIN Suchfeld, eine Chip-Zeile
// (Filter-Knopf + Gemerkt + aktive Filter) und eine Kontextzeile. Die Feinfilter
// wohnen in einem Sheet (`FilterSheetRahmen`), statt dauerhaft Platz zu belegen.

/// Gemeinsames Suchfeld für Ort/Adresse UND Namen. Rechts: Löschen (bei Text)
/// oder der Standort-Pfeil (bei leerem Feld).
struct EinheitsSuchFeld: View {
    @Binding var text: String
    var prompt: String
    var suchtStandort: Bool
    var absenden: () -> Void
    var standort: () -> Void
    var loeschen: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField(prompt, text: $text)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .onSubmit(absenden)
            if !text.isEmpty {
                Button(action: loeschen) {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .accessibilityLabel("Eingabe löschen")
            } else {
                Button(action: standort) {
                    if suchtStandort {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "location.fill").foregroundStyle(Theme.akzent)
                    }
                }
                .disabled(suchtStandort)
                .accessibilityLabel("Meinen Standort verwenden")
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 9)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10))
    }
}

/// „Filter" bzw. „Filter · 2" – öffnet das Filter-Sheet; orange, sobald etwas aktiv ist.
struct FilterKnopfChip: View {
    var anzahl: Int
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            FilterChipLabel(symbol: "slider.horizontal.3",
                            text: anzahl == 0 ? "Filter" : "Filter · \(anzahl)",
                            aktiv: anzahl > 0)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(anzahl == 0 ? "Filter" : "Filter, \(anzahl) aktiv")
    }
}

/// Aktiver Filter als entfernbarer Chip („ab 6 Punkten ✕").
struct AktivFilterChip: View {
    let text: String
    var entfernen: () -> Void

    var body: some View {
        Button(action: entfernen) {
            HStack(spacing: 6) {
                Text(text).font(.subheadline.weight(.semibold)).lineLimit(1)
                Image(systemName: "xmark").font(.caption2.weight(.bold))
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            .foregroundStyle(Theme.akzent)
            .background(Theme.akzent.opacity(0.16), in: Capsule(style: .continuous))
            .overlay { Capsule(style: .continuous).strokeBorder(Theme.akzent.opacity(0.35), lineWidth: 1) }
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Filter \(text) entfernen")
    }
}

/// Dezente Zeile unter den Chips: worauf sich die Liste bezieht + Trefferzahl.
struct KontextZeile<Zusatz: View>: View {
    let symbol: String
    let text: String
    @ViewBuilder var zusatz: () -> Zusatz

    init(symbol: String, text: String, @ViewBuilder zusatz: @escaping () -> Zusatz = { EmptyView() }) {
        self.symbol = symbol; self.text = text; self.zusatz = zusatz
    }

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).foregroundStyle(Theme.akzent)
            Text(text).lineLimit(1)
            Spacer(minLength: 0)
            zusatz()
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }
}

/// Rahmen für die Filter-Sheets: Titel, „Zurücksetzen", Inhalt als Form,
/// unten ein Knopf mit der Trefferzahl. Änderungen wirken sofort (Live-Vorschau).
struct FilterSheetRahmen<Inhalt: View>: View {
    var titel = "Filter"
    var knopfText: String
    var zuruecksetzen: () -> Void
    @ViewBuilder var inhalt: () -> Inhalt
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form { inhalt() }
                .safeAreaInset(edge: .bottom) {
                    Button { dismiss() } label: {
                        Text(knopfText)
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent)
                    .padding(.horizontal).padding(.bottom, 8)
                    .background(.bar)
                }
                .navigationTitle(titel)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Zurücksetzen", action: zuruecksetzen)
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Fertig") { dismiss() }
                    }
                }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

/// Mindestpunkte-Auswahl fürs Sheet (ohne den erklärenden Untertitel der alten Zeile –
/// der steht jetzt als Fußzeile der Section).
struct PunkteAuswahl: View {
    @Binding var schwelle: Int
    var body: some View {
        Picker("Mindestpunkte", selection: $schwelle) {
            Text("alle").tag(0)
            ForEach([5, 6, 7, 8], id: \.self) { Text("\($0)+").tag($0) }
        }
        .pickerStyle(.segmented)
    }
}

/// Suchfeld mit eigenem Text-State: Tippen rendert nur dieses Feld neu, nicht den
/// ganzen Tab (Liste/Karte mit tausenden Einträgen). Nach außen geht der Text erst
/// nach einer Tipp-Pause – oder sofort beim Absenden/Löschen.
struct EntprelltesSuchFeld: View {
    @Binding var text: String
    var prompt: String
    var suchtStandort: Bool
    var absenden: () -> Void
    var standort: () -> Void
    var loeschen: () -> Void
    var verzoegerung: Duration = .milliseconds(300)

    @State private var lokal = ""
    @State private var zuletztGesendet = ""

    var body: some View {
        EinheitsSuchFeld(text: $lokal, prompt: prompt, suchtStandort: suchtStandort,
                         absenden: { senden(); absenden() },
                         standort: standort,
                         loeschen: { lokal = ""; senden(); loeschen() })
            .onAppear { lokal = text; zuletztGesendet = text }
            .onChange(of: text) { _, neu in
                // Von außen gesetzt (z. B. geladener Ortsname) → übernehmen.
                // Eigene, gerade gesendete Werte nicht zurückspielen (sonst Zeichenverlust).
                if neu != zuletztGesendet { lokal = neu; zuletztGesendet = neu }
            }
            .task(id: lokal) {
                guard lokal != zuletztGesendet else { return }
                try? await Task.sleep(for: verzoegerung)
                guard !Task.isCancelled else { return }
                senden()
            }
    }

    private func senden() {
        zuletztGesendet = lokal
        if text != lokal { text = lokal }
    }
}

/// Für schnelle Suche: klein, ohne Akzente („Café" → „cafe"). Threadsicher.
nonisolated func suchFaltung(_ s: String) -> String {
    s.lowercased()   // schnell; folding(diacriticInsensitive) war beim Indexbau zu langsam
}

/// Schnelle Luftlinie in Metern (äquirektangulär, auf Stadtebene genau genug) –
/// ohne CLLocation-Objekte. Zum Sortieren/Filtern tausender Einträge.
nonisolated func schnelleDistanz(_ lat1: Double, _ lon1: Double, _ lat2: Double, _ lon2: Double) -> Double {
    let x = (lon2 - lon1) * cos((lat1 + lat2) * .pi / 360) * 111_320
    let y = (lat2 - lat1) * 110_540
    return (x * x + y * y).squareRoot()
}
