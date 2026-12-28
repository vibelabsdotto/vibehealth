import SwiftUI
import WidgetKit

@main
struct VibeWidgetBundle: WidgetBundle {
    var body: some Widget { VibeWidget() }
}

struct VibeEntry: TimelineEntry {
    var date: Date
    var snapshot: Snapshot?
    /// Yesterday's recovery says nothing about today. Until four in the morning the day is not over yet.
    var current: Snapshot? {
        guard let snapshot else { return nil }
        let calendar = Calendar.current
        return calendar.isDate(snapshot.day, inSameDayAs: date) || calendar.isDate(snapshot.day, inSameDayAs: date.addingTimeInterval(-4 * 3600)) ? snapshot : nil
    }
}

struct VibeProvider: TimelineProvider {
    private static let preview = Snapshot(day: .now, score: 86, sleep: 94, minutesAsleep: 462, strain: 8.4, isSample: true)

    func placeholder(in context: Context) -> VibeEntry { VibeEntry(date: .now, snapshot: Self.preview) }
    func getSnapshot(in context: Context, completion: @escaping (VibeEntry) -> Void) {
        completion(VibeEntry(date: .now, snapshot: context.isPreview ? Snapshot.read() ?? Self.preview : Snapshot.read()))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<VibeEntry>) -> Void) {
        let snapshot = Snapshot.read()
        let morning = Calendar.current.nextDate(after: .now, matching: DateComponents(hour: 4), matchingPolicy: .nextTime) ?? .now.addingTimeInterval(86400)
        completion(Timeline(entries: [VibeEntry(date: .now, snapshot: snapshot), VibeEntry(date: morning, snapshot: snapshot)], policy: .atEnd))
    }
}

struct VibeWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "vibe", provider: VibeProvider()) { VibeWidgetView(entry: $0) }
            .configurationDisplayName("Erholung")
            .description("Erholung, Schlaf und Belastung von heute.")
            .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

struct VibeWidgetView: View {
    var entry: VibeEntry
    @Environment(\.widgetFamily) private var family

    private var score: Int? { entry.current?.score }
    private var level: Level { Level(score) }
    private var number: String { score.map(String.init) ?? "–" }
    private var spoken: Text { score.map { Text("Erholung \($0) Prozent, \(level.name)") } ?? Text("Erholung noch offen") }

    var body: some View {
        switch family {
        case .accessoryInline:
            (score == nil ? Text("Erholung noch offen") : Text("Erholung \(number) %")).containerBackground(.clear, for: .widget)
        case .accessoryCircular:
            Gauge(value: Double(score ?? 0), in: 0...100) { Text("%") } currentValueLabel: { Text(number).fontWeight(.heavy) }
                .gaugeStyle(.accessoryCircular).accessibilityLabel(spoken).containerBackground(.clear, for: .widget)
        case .accessoryRectangular:
            HStack(spacing: 10) {
                Text(number).font(.system(size: 42, weight: .heavy)).tracking(-1.5).widgetAccentable()
                VStack(alignment: .leading, spacing: 1) {
                    Text(score == nil ? String(localized: "Erholung") : level.name).font(.headline)
                    if let sleep = entry.current?.sleep { Text("Schlaf \(Int(sleep.rounded())) %") }
                    if let strain = entry.current?.strain { Text("Belastung \(strain.formatted(.number.precision(.fractionLength(1))))") }
                }
                .font(.caption)
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine).containerBackground(.clear, for: .widget)
        default: home
        }
    }

    private var home: some View {
        HStack(alignment: .bottom, spacing: 16) {
            VStack(alignment: .leading, spacing: 0) {
                Text(entry.current?.isSample == true ? "Beispiel" : "Erholung").font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink.opacity(0.9))
                Spacer(minLength: 0)
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text(number).font(.system(size: 62, weight: .heavy)).tracking(-3)
                    if score != nil { Text("%").font(.system(size: 22, weight: .heavy)).opacity(0.8) }
                }
                .lineLimit(1).minimumScaleFactor(0.7).padding(.vertical, -6)
                Text(score == nil ? String(localized: "Noch offen") : level.name).font(.subheadline.weight(.semibold)).padding(.top, 4)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if family == .systemMedium {
                VStack(alignment: .leading, spacing: 12) {
                    value("Schlaf", entry.current?.sleep.map { "\(Int($0.rounded())) %" }, share: (entry.current?.sleep ?? 0) / 100)
                    value("Belastung", entry.current?.strain.map { $0.formatted(.number.precision(.fractionLength(1))) }, share: (entry.current?.strain ?? 0) / 21)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .foregroundStyle(Color.ink)
        .accessibilityElement(children: .combine)
        .containerBackground(for: .widget) {
            let light = level.light
            LinearGradient(stops: [.init(color: light[1], location: 0), .init(color: light[2], location: 0.35 + 0.4 * Double(score ?? 10) / 100), .init(color: .black, location: 1)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }

    private func value(_ title: LocalizedStringKey, _ text: String?, share: Double) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.caption.weight(.medium)).foregroundStyle(Color.ink.opacity(0.8))
                Spacer(minLength: 4)
                Text(text ?? "–").font(.headline).monospacedDigit()
            }
            GeometryReader { proxy in
                Capsule().fill(Color.track)
                if share > 0 { Capsule().fill(Color.ink).frame(width: max(proxy.size.width * min(share, 1), 4)) }
            }
            .frame(height: 4)
        }
    }
}
