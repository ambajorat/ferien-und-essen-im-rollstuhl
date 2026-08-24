import WidgetKit
import SwiftUI

// „Nächste Toilette" auf dem Homescreen. Die App schreibt die Toiletten im
// Umkreis (plus letzten Standort) in die App-Group; das Widget zeigt daraus
// die nächsten – bewusst ohne eigene Standortabfrage und ohne Netz (schnell,
// akkuschonend, und der Feed wäre fürs Widget-Speicherlimit zu groß).

struct ToilettenCache: Codable {
    struct Ort: Codable {
        let name: String
        let lat: Double
        let lon: Double
        let kennzeichnungen: [String]
        let zeit: String?
    }
    let standortLat: Double
    let standortLon: Double
    let stand: Date
    let toiletten: [Ort]

    static let gruppe = "group.blase-und-darm.Ferien-und-Essen-im-Rollstuhl"
    static let datei = "naechste-toiletten.json"

    static func laden() -> ToilettenCache? {
        guard let url = FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: gruppe)?
            .appendingPathComponent(datei),
            let daten = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(ToilettenCache.self, from: daten)
    }
}

struct ToilettenEintrag: TimelineEntry {
    let date: Date
    let cache: ToilettenCache?
}

struct ToilettenProvider: TimelineProvider {
    func placeholder(in context: Context) -> ToilettenEintrag {
        .init(date: .now, cache: .init(standortLat: 53.55, standortLon: 9.99, stand: .now, toiletten: [
            .init(name: "Öffentliche Toilette", lat: 53.551, lon: 9.992, kennzeichnungen: ["Euro-Schlüssel"], zeit: nil),
            .init(name: "Rathaus", lat: 53.550, lon: 9.993, kennzeichnungen: ["kostenlos"], zeit: nil),
            .init(name: "Hauptbahnhof", lat: 53.552, lon: 10.006, kennzeichnungen: [], zeit: nil),
        ]))
    }
    func getSnapshot(in context: Context, completion: @escaping (ToilettenEintrag) -> Void) {
        completion(.init(date: .now, cache: ToilettenCache.laden() ?? placeholder(in: context).cache))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<ToilettenEintrag>) -> Void) {
        let eintrag = ToilettenEintrag(date: .now, cache: ToilettenCache.laden())
        completion(Timeline(entries: [eintrag], policy: .after(.now.addingTimeInterval(30 * 60))))
    }
}

private func entfernungText(_ meter: Double) -> String {
    meter < 1000 ? "\(Int((meter / 10).rounded()) * 10) m"
                 : String(format: "%.1f km", locale: Locale(identifier: "de_DE"), meter / 1000)
}

private func meter(von c: ToilettenCache, zu o: ToilettenCache.Ort) -> Double {
    let dlat = (o.lat - c.standortLat) * 111_000
    let dlon = (o.lon - c.standortLon) * 111_000 * cos(c.standortLat * .pi / 180)
    return (dlat * dlat + dlon * dlon).squareRoot()
}

struct ToilettenWidgetView: View {
    var eintrag: ToilettenEintrag
    @Environment(\.widgetFamily) private var familie

    private var sortiert: [(ToilettenCache.Ort, Double)] {
        guard let c = eintrag.cache else { return [] }
        return c.toiletten.map { ($0, meter(von: c, zu: $0)) }.sorted { $0.1 < $1.1 }
    }

    var body: some View {
        Group {
            if sortiert.isEmpty {
                leer
            } else {
                switch familie {
                case .accessoryRectangular: sperrbildschirm
                case .systemMedium: liste(max: 3)
                default: klein
                }
            }
        }
        .containerBackground(Color(red: 0.07, green: 0.07, blue: 0.08), for: .widget)
    }

    private var leer: some View {
        VStack(spacing: 6) {
            Image(systemName: "toilet.fill").font(.title2).foregroundStyle(.orange)
            Text("App einmal öffnen, damit Toiletten in der Nähe geladen werden.")
                .font(.caption2).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
    }

    private var klein: some View {
        let (ort, m) = sortiert[0]
        return VStack(alignment: .leading, spacing: 4) {
            Label("Toilette", systemImage: "toilet.fill")
                .font(.caption.weight(.semibold)).foregroundStyle(.orange)
            Spacer(minLength: 0)
            Text(entfernungText(m)).font(.title2.weight(.bold)).foregroundStyle(.white)
            Text(ort.name).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
            if let k = ort.kennzeichnungen.first {
                Text(k).font(.caption2.weight(.medium)).foregroundStyle(.green)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func liste(max n: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Barrierefreie Toiletten", systemImage: "toilet.fill")
                .font(.caption.weight(.semibold)).foregroundStyle(.orange)
            ForEach(Array(sortiert.prefix(n)), id: \.0.name) { ort, m in
                HStack(spacing: 8) {
                    Text(entfernungText(m))
                        .font(.footnote.weight(.bold)).foregroundStyle(.white)
                        .frame(width: 58, alignment: .leading)
                    Text(ort.name).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                    Spacer(minLength: 0)
                    if let k = ort.kennzeichnungen.first {
                        Text(k).font(.caption2).foregroundStyle(.green)
                    }
                }
                .accessibilityElement(children: .combine)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var sperrbildschirm: some View {
        let (ort, m) = sortiert[0]
        return VStack(alignment: .leading, spacing: 1) {
            Label("Toilette \(entfernungText(m))", systemImage: "toilet.fill")
                .font(.headline)
            Text(ort.name).font(.caption).lineLimit(1)
            if let k = ort.kennzeichnungen.first { Text(k).font(.caption2) }
        }
        .accessibilityElement(children: .combine)
    }
}

struct ToilettenWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "ToilettenWidget", provider: ToilettenProvider()) {
            ToilettenWidgetView(eintrag: $0)
        }
        .configurationDisplayName("Nächste Toilette")
        .description("Zeigt die nächsten barrierefreien Toiletten – Stand: letzter Standort in der App.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular])
    }
}

@main
struct ToilettenWidgetBundle: WidgetBundle {
    var body: some Widget { ToilettenWidget() }
}
