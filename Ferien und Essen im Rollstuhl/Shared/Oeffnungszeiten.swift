import Foundation

/// Macht rohe OSM-`opening_hours` lesbar („Mo-Fr 12:00-16:00; Su off" →
/// „Mo–Fr 12–16 Uhr · So geschlossen") und beantwortet für die gängigen
/// Formate „gerade geöffnet?". Kein vollständiger Parser – was nicht sicher
/// verstanden wird, bleibt (eingedeutscht) stehen und liefert `offen == nil`.
enum Oeffnungszeiten {
    /// Erkennt, ob ein Detail-String eine Öffnungszeit ist (statt z. B. „Wickeltisch").
    static func istZeitangabe(_ s: String) -> Bool {
        s == "24/7" || s.range(of: #"\d{1,2}:\d{2}"#, options: .regularExpression) != nil
            || s.range(of: #"^(Mo|Tu|We|Th|Fr|Sa|Su|PH)\b"#, options: .regularExpression) != nil
    }

    // MARK: Lesbar machen

    private static let tage: [(String, String)] = [
        ("Mo", "Mo"), ("Tu", "Di"), ("We", "Mi"), ("Th", "Do"), ("Fr", "Fr"), ("Sa", "Sa"), ("Su", "So"), ("PH", "Feiertag"),
    ]

    private static let monate: [(String, String)] = [
        ("Jan", "Jan."), ("Feb", "Feb."), ("Mar", "März"), ("Apr", "Apr."), ("May", "Mai"), ("Jun", "Juni"),
        ("Jul", "Juli"), ("Aug", "Aug."), ("Sep", "Sept."), ("Oct", "Okt."), ("Nov", "Nov."), ("Dec", "Dez."),
    ]

    static func lesbar(_ roh: String) -> String {
        let s = roh.trimmingCharacters(in: .whitespaces)
        if s == "24/7" { return "rund um die Uhr" }
        var t = s
        // „Dec 24" → „24. Dez.", dann einzelne Monatsnamen („Dec" → „Dez.")
        for (en, de) in monate {
            t = t.replacingOccurrences(of: #"\b\#(en) (\d{1,2})\b"#, with: "$1. \(de)", options: .regularExpression)
            t = t.replacingOccurrences(of: #"\b\#(en)\b"#, with: de, options: .regularExpression)
        }
        for (en, de) in tage {
            t = t.replacingOccurrences(of: #"\b\#(en)\b"#, with: de, options: .regularExpression)
        }
        t = t.replacingOccurrences(of: #"\boff\b"#, with: "geschlossen", options: .regularExpression)
        t = t.replacingOccurrences(of: #"\bclosed\b"#, with: "geschlossen", options: .regularExpression)
        // „12:00-16:00" → „12–16 Uhr", „11:30-21:00" → „11:30–21 Uhr"
        t = t.replacingOccurrences(
            of: #"(\d{1,2}):(\d{2})-(\d{1,2}):(\d{2})"#,
            with: "$1:$2–$3:$4", options: .regularExpression)
        t = t.replacingOccurrences(of: ":00", with: "")
        t = t.replacingOccurrences(of: #"\b0(\d)"#, with: "$1", options: .regularExpression)   // 08 → 8
        t = t.replacingOccurrences(of: #"(\d)–(\d{1,2}(?::\d{2})?)(?![\d:])"#, with: "$1–$2 Uhr", options: .regularExpression)
        t = t.replacingOccurrences(of: "-", with: "–")   // Tagesbereiche Mo-Fr → Mo–Fr
        t = t.replacingOccurrences(of: ";", with: " ·")
        return t.replacingOccurrences(of: ",", with: ", ").replacingOccurrences(of: "  ", with: " ")
    }

    // MARK: Gerade geöffnet?

    /// true/false, wenn sicher auswertbar; nil bei unbekannten Formaten.
    static func offen(_ roh: String, jetzt: Date = Date()) -> Bool? {
        let s = roh.trimmingCharacters(in: .whitespaces)
        if s == "24/7" { return true }
        let cal = Calendar(identifier: .gregorian)
        let wt = (cal.component(.weekday, from: jetzt) + 5) % 7   // Mo=0 … So=6
        let minuten = cal.component(.hour, from: jetzt) * 60 + cal.component(.minute, from: jetzt)

        var ergebnis: Bool? = nil
        var verstanden = false
        // Regeln durchgehen; spätere Regeln überschreiben frühere (OSM-Semantik).
        for regel in s.split(separator: ";").map({ $0.trimmingCharacters(in: .whitespaces) }) where !regel.isEmpty {
            if regel.hasPrefix("PH") { continue }   // Feiertagsregel: ignorieren, Rest bleibt auswertbar
            guard let (tageSet, zeiten, geschlossen) = parse(regel) else { return nil }
            verstanden = true
            guard tageSet.contains(wt) else { continue }
            if geschlossen { ergebnis = false; continue }
            ergebnis = zeiten.contains { $0.contains(minuten) }
        }
        return verstanden ? (ergebnis ?? false) : nil
    }

    private static let tagIndex = ["Mo": 0, "Tu": 1, "We": 2, "Th": 3, "Fr": 4, "Sa": 5, "Su": 6]

    /// „Mo-Fr,Sa 10:00-18:00" → (Tage, Zeitfenster, geschlossen). nil = nicht verstanden.
    private static func parse(_ regel: String) -> (Set<Int>, [Range<Int>], Bool)? {
        var tageSet = Set<Int>()
        var rest = regel
        // Tage-Teil abtrennen (alles vor der ersten Ziffer bzw. „off")
        if let m = rest.range(of: #"^([A-Za-z]{2}(-[A-Za-z]{2})?)(,[A-Za-z]{2}(-[A-Za-z]{2})?)*"#, options: .regularExpression) {
            let tageTeil = String(rest[m])
            rest = rest[m.upperBound...].trimmingCharacters(in: .whitespaces)
            for teil in tageTeil.split(separator: ",") {
                let grenzen = teil.split(separator: "-").map(String.init)
                guard let a = tagIndex[grenzen[0]] else { return nil }   // PH o. Ä. → nicht verstanden
                let b = grenzen.count > 1 ? (tagIndex[grenzen[1]] ?? -1) : a
                guard b >= 0 else { return nil }
                if a <= b { tageSet.formUnion(a...b) } else { tageSet.formUnion(a...6); tageSet.formUnion(0...b) }
            }
        } else {
            tageSet = Set(0...6)   // keine Tage genannt = täglich
        }
        if rest == "off" || rest == "closed" { return (tageSet, [], true) }
        var fenster: [Range<Int>] = []
        for z in rest.split(separator: ",").map({ $0.trimmingCharacters(in: .whitespaces) }) {
            let teile = z.split(separator: "-").map(String.init)
            guard teile.count == 2, let von = minuten(teile[0]), let bis = minuten(teile[1]) else { return nil }
            if bis > von { fenster.append(von..<bis) }
            else { fenster.append(von..<1440); fenster.append(0..<bis) }   // über Mitternacht
        }
        guard !fenster.isEmpty else { return nil }
        return (tageSet, fenster, false)
    }

    private static func minuten(_ hhmm: String) -> Int? {
        let p = hhmm.split(separator: ":").compactMap { Int($0) }
        guard p.count == 2, (0...24).contains(p[0]), (0..<60).contains(p[1]) else { return nil }
        return p[0] * 60 + p[1]
    }
}
