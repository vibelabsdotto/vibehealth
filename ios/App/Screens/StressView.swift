import SwiftUI

extension Stress.Zone {
    var name: String {
        switch self {
        case .low: String(localized: "Niedrig")
        case .medium: String(localized: "Mittel")
        case .high: String(localized: "Hoch")
        }
    }

    var shade: Color { .white.opacity([0.3, 0.6, 1][rawValue]) }
}

/// Stress now, over the day, and how the hours were split.
struct StressView: View {
    let model: AppModel
    let key: DayKey
    @State private var period = Period.month

    var body: some View {
        let day = model.day(key), now = key == model.currentKey ? model.stressNow : nil, levels = Stress.levels(day), known = levels.compactMap(\.level)
        DetailPage(title: "Stress") {
            if let now {
                HStack(alignment: .center) {
                    Figure(value: Words.number(now, digits: 1), unit: String(localized: "von 3"), line: String(localized: "Gerade jetzt \(Stress.Zone(now).name.lowercased())"))
                    BeatDot(beat: model.lastHeartbeat, size: 18).padding(.trailing, 12)
                }
            } else {
                Figure(value: day.stress.map { Words.number($0, digits: 1) }, unit: String(localized: "von 3"),
                       line: day.stress == nil ? missing(day) : String(localized: "Im Schnitt über den Tag"))
            }
        } content: {
            if !known.isEmpty {
                Card { StressBars(levels: levels, mean: day.stress) }
                zones(Stress.minutes(levels))
            }
            Picker("Zeitraum", selection: $period) { ForEach(Period.allCases) { Text($0.title).tag($0) } }.pickerStyle(.segmented).padding(.top, 8)
            Card { TrendChart(model: model, metric: .stress, end: key, period: period, height: 190) }
            Card {
                Text("Was ist das?").font(.headline)
                Text(Metric.stress.explanation).font(.subheadline).foregroundStyle(Color.muted).padding(.top, 6)
            }
        }
        .sensoryFeedback(.selection, trigger: period)
    }

    private func missing(_ day: Day) -> String {
        day.origin == .whoop && day.curve.isEmpty ? String(localized: "WHOOP gibt den Stress nicht heraus. Er kommt vom Band, sobald du es trägst.") : String(localized: "Noch keine Messung")
    }

    private func zones(_ minutes: [Int]) -> some View {
        Card {
            Text("So lange war dein Stress").font(.headline).padding(.bottom, 4)
            Rows {
                ForEach(Stress.Zone.allCases.reversed(), id: \.self) { zone in
                    VStack(spacing: 8) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(zone.name).font(.body)
                            Spacer()
                            Text(Words.duration(Double(minutes[zone.rawValue]))).font(.rowNumber)
                        }
                        Meter(value: Double(minutes[zone.rawValue]) / Double(max(minutes.reduce(0, +), 1)), tint: zone.shade)
                    }
                    .padding(.vertical, 10)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}

/// The waking day in bars, taller and brighter the higher the stress. Exercise leaves a gap.
struct StressBars: View {
    var levels: [(date: Date, level: Double?)]
    var mean: Double?
    /// Of this moment, for today.
    var now: Double?
    @State private var scrub: Int?
    @Environment(\.level) private var level
    private static let count = 60

    var body: some View {
        let start = levels.first?.date ?? .now, end = max(levels.last?.date ?? .now, start.addingTimeInterval(16 * 3600)), step = end.timeIntervalSince(start) / Double(Self.count)
        let bars = (0..<Self.count).map { index -> Double? in
            let from = start.addingTimeInterval(Double(index) * step), to = from.addingTimeInterval(step)
            return Statistics.mean(levels.compactMap { $0.date >= from && $0.date < to ? $0.level : nil })
        }
        let last = bars.lastIndex { $0 != nil }
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Stress").font(.headline)
                Spacer()
                Group {
                    if let scrub {
                        Text("\(start.addingTimeInterval((Double(scrub) + 0.5) * step).formatted(date: .omitted, time: .shortened)), \(bars[scrub].map { "\(Words.number($0, digits: 1)) \(Stress.Zone($0).name.lowercased())" } ?? String(localized: "keine Messung"))").foregroundStyle(Color.ink)
                    } else if let now {
                        Text("Jetzt \(Words.number(now, digits: 1)), \(Stress.Zone(now).name.lowercased())").foregroundStyle(Color.ink)
                    } else if let mean {
                        Text("Ø \(Words.number(mean, digits: 1)) von 3").foregroundStyle(Color.muted)
                    }
                }
                .font(.subheadline.weight(.medium)).monospacedDigit()
            }
            GeometryReader { proxy in
                Canvas { context, size in
                    let slot = size.width / CGFloat(Self.count)
                    for line in 1...2 {
                        let y = size.height * (1 - CGFloat(line) / 3)
                        context.fill(Path(CGRect(x: 0, y: y, width: size.width, height: 1)), with: .color(.hairline))
                    }
                    for (index, value) in bars.enumerated() {
                        let x = CGFloat(index) * slot
                        guard let value else {
                            context.fill(Path(ellipseIn: CGRect(x: x + slot / 2 - 1, y: size.height - 2, width: 2, height: 2)), with: .color(.white.opacity(0.2)))
                            continue
                        }
                        let height = max(size.height * value / 3, 3), shade = index == last && now != nil ? level.tint : Stress.Zone(value).shade
                        context.fill(Path(roundedRect: CGRect(x: x + slot * 0.18, y: size.height - height, width: slot * 0.64, height: height), cornerRadius: slot * 0.32),
                                     with: .color(shade.opacity(scrub == nil || scrub == index ? 1 : 0.4)))
                    }
                }
                .contentShape(Rectangle())
                .gesture(HorizontalPan { x in scrub = min(max(Int(x / proxy.size.width * CGFloat(Self.count)), 0), Self.count - 1) } onEnd: { scrub = nil })
                ForEach(hours(from: start, to: end), id: \.x) { mark in
                    Text(mark.text).font(.label).monospacedDigit().foregroundStyle(Color.faint).fixedSize().position(x: proxy.size.width * mark.x, y: 86)
                }
            }
            .frame(height: 72).padding(.bottom, 20)
        }
        .sensoryFeedback(.selection, trigger: scrub) { $0 != nil && $1 != nil }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Stress")
        .accessibilityValue((now ?? mean).map { "\(Words.number($0, digits: 1)) von 3, \(Stress.Zone($0).name)" } ?? "")
    }

    private func hours(from start: Date, to end: Date) -> [(x: Double, text: String)] {
        let first = Calendar.current.startOfDay(for: start), total = end.timeIntervalSince(start)
        return stride(from: 0, through: 48, by: 4).compactMap { hour in
            let x = first.addingTimeInterval(Double(hour) * 3600).timeIntervalSince(start) / total
            return x > 0.03 && x < 0.97 ? (x, String(format: "%02d", hour % 24)) : nil
        }
    }
}
