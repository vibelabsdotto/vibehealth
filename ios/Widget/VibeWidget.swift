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
    private static let preview = Snapshot(day: .now, score: 86, sleep: 94, minutesAsleep: 462, strain: 8.4, isSample: true,
                                          line: (0..<49).map { index in
                                              let x = Double(index) / 48
                                              return x > 0.86 ? nil : 0.1 + 0.16 / (1 + exp(-(x - 0.3) / 0.02)) + 0.14 * exp(-pow((x - 0.34) / 0.035, 2)) + 0.66 * exp(-pow((x - 0.7) / 0.05, 2))
                                          })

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
            .contentMarginsDisabled()
    }
}

struct VibeWidgetView: View {
    var entry: VibeEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.widgetRenderingMode) private var rendering
    @Environment(\.showsWidgetContainerBackground) private var showsBackground

    private var score: Int? { entry.current?.score }
    /// Sample data says so everywhere, also where there is hardly any room.
    private var isSample: Bool { entry.current?.isSample == true }
    private var level: Level { Level(score) }
    private var number: String { score.map(String.init) ?? "–" }
    private var spoken: Text { score.map { isSample ? Text("Beispieldaten, Erholung \($0) Prozent") : Text("Erholung \($0) Prozent, \(level.name)") } ?? Text("Erholung noch offen") }

    var body: some View {
        switch family {
        case .accessoryInline:
            (score == nil ? Text("Erholung noch offen") : isSample ? Text("Beispiel: Erholung \(number) %") : Text("Erholung \(number) %")).containerBackground(.clear, for: .widget)
        case .accessoryCircular:
            Gauge(value: Double(score ?? 0), in: 0...100) { isSample ? Text("Bsp.") : Text("%") } currentValueLabel: { Text(number).fontWeight(.heavy) }
                .gaugeStyle(.accessoryCircular).accessibilityLabel(spoken).containerBackground(.clear, for: .widget)
        case .accessoryRectangular:
            HStack(spacing: 10) {
                Text(number).font(.system(size: 42, weight: .heavy)).tracking(-1.5).widgetAccentable()
                VStack(alignment: .leading, spacing: 1) {
                    Text(isSample ? String(localized: "Beispiel") : score == nil ? String(localized: "Erholung") : level.name).font(.headline)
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

    // MARK: Home screen

    private var isFilled: Bool { entry.current?.look == "level" }
    private var share: Double { Double(score ?? 2) / 100 }

    private var home: some View {
        ZStack {
            words(Color.ink)
            // The part of the text that is under the surface.
            if isFilled, showsBackground, rendering == .fullColor {
                GeometryReader { proxy in words(Color.onFill).clipShape(surface(proxy.size)) }.accessibilityHidden(true)
            }
        }
        .containerBackground(for: .widget) {
            GeometryReader { proxy in
                if isFilled {
                    ZStack {
                        Color.black
                        level.fill(from: 1 - share).clipShape(surface(proxy.size))
                    }
                } else {
                    horizon(proxy.size)
                }
            }
        }
    }

    private func surface(_ size: CGSize) -> Wave { Wave(surface: size.height * (1 - share), swell: 3, time: 1.2, slope: 0) }

    private func words(_ ink: Color) -> some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 0) {
                Text(isSample ? String(localized: "Beispiel") : level.name).font(.subheadline.weight(.semibold))
                if isFilled { Spacer(minLength: 0) }
                if score == nil {
                    Text("Deine Erholung steht hier nach der nächsten Nacht.").font(.footnote).opacity(0.8).padding(.top, 4)
                } else {
                    HStack(alignment: .firstTextBaseline, spacing: 2) {
                        Text(number).font(.system(size: isFilled ? 76 : 64, weight: .heavy)).tracking(-3)
                        Text("%").font(.system(size: 22, weight: .heavy)).opacity(0.8)
                    }
                    .lineLimit(1).minimumScaleFactor(0.7).padding(.top, isFilled ? 0 : -6).padding(.bottom, isFilled ? -12 : 0)
                }
                if !isFilled { Spacer(minLength: 0) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if family == .systemMedium {
                VStack(alignment: .leading, spacing: 0) {
                    value("Schlaf", entry.current?.sleep.map { "\(Int($0.rounded())) %" })
                    if isFilled { Spacer(minLength: 0) } else { Color.clear.frame(height: 8) }
                    value("Belastung", entry.current?.strain.map { $0.formatted(.number.precision(.fractionLength(1))) })
                    if !isFilled { Spacer(minLength: 0) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .foregroundStyle(ink)
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .combine)
    }

    private func value(_ title: LocalizedStringKey, _ text: String?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.caption.weight(.medium)).opacity(0.8)
            Text(text ?? "–").font(.title2.weight(text == nil ? .regular : .bold)).monospacedDigit().opacity(text == nil ? 0.6 : 1)
        }
    }

    /// The light of the day, cut off by its pulse.
    private func horizon(_ size: CGSize) -> some View {
        let light = level.light, line = entry.current?.line ?? [], last = line.last { $0 != nil } ?? nil
        let filled = line.reduce(into: [Double]()) { result, value in result.append(value ?? result.last ?? 0) }
        let isMeasured = line.contains { $0 != nil }
        let end = line.lastIndex { $0 != nil } ?? 0
        return ZStack {
            MeshGradient(width: 3, height: 3, points: [[0, 0], [0.5, 0], [1, 0], [0, 0.45], [0.6, 0.5], [1, 0.4], [0, 1], [0.5, 1], [1, 1]], colors: [
                light[1].mix(with: light[2], by: 0.55), light[1].mix(with: light[2], by: 0.3), light[1],
                light[1].mix(with: light[2], by: 0.45), light[1].mix(with: light[0], by: 0.2), light[1].mix(with: light[0], by: 0.35),
                .black, light[2], light[2],
            ])
            Canvas { context, size in
                let base = size.height - 14, rise = size.height * 0.34
                let points = filled.enumerated().map { index, value in
                    // Behind the last value the rest of the day is still open.
                    let after = Double(max(index - end, 0)) / 6, height = value * max(1 - after * after, 0)
                    return CGPoint(x: size.width * Double(index) / Double(max(filled.count - 1, 1)), y: base - rise * height)
                }
                var ground = isMeasured ? Path.monotone(points) : Path { $0.move(to: CGPoint(x: 0, y: base)); $0.addLine(to: CGPoint(x: size.width, y: base)) }
                ground.addLine(to: CGPoint(x: size.width, y: size.height))
                ground.addLine(to: CGPoint(x: 0, y: size.height))
                context.fill(ground, with: .color(.black))
                var start: Int?
                for index in 0...line.count {
                    let isKnown = index < line.count && line[index] != nil
                    if isKnown, start == nil { start = index }
                    if !isKnown, let first = start {
                        context.stroke(.monotone(Array(points[first..<index])), with: .color(.ink), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                        start = nil
                    }
                }
                if last != nil { context.fill(Path(ellipseIn: CGRect(x: points[end].x - 4, y: points[end].y - 4, width: 8, height: 8)), with: .color(level.tint)) }
            }
        }
    }
}
