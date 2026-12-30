import SwiftUI

extension Stress.Zone {
    var name: String {
        switch self {
        case .low: String(localized: "Niedrig")
        case .medium: String(localized: "Moderat")
        case .high: String(localized: "Hoch")
        }
    }

    /// Blue is calm, green is awake, orange is under pressure.
    var tint: Color { [Skyline.low, Skyline.medium, Skyline.high][rawValue] }
}

/// Stress now, over the day, and how the hours were split.
struct StressView: View {
    let model: AppModel
    let key: DayKey
    @State private var period = Period.month

    var body: some View {
        let day = model.day(key), now = key == model.currentKey ? model.stressNow : nil, levels = Stress.levels(day), known = levels.filter { !$0.isAsleep }.compactMap(\.level)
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
                Card { StressCurve(day: day, levels: levels, mean: day.stress, height: 150) }
                ComparisonCard(model: model, metric: .stress, key: key)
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
                            Circle().fill(zone.tint).frame(width: 8, height: 8)
                            Text(zone.name).font(.body)
                            Spacer()
                            Text(Words.duration(Double(minutes[zone.rawValue]))).font(.rowNumber)
                        }
                        Meter(value: Double(minutes[zone.rawValue]) / Double(max(minutes.reduce(0, +), 1)), tint: zone.tint)
                    }
                    .padding(.vertical, 10)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}

/// The day from falling asleep as a line that changes colour with its height. Sleep and activities are marked above it.
struct StressCurve: View {
    var day: Day
    var levels: [Stress.Point]
    var mean: Double?
    /// Of this moment, for today.
    var now: Double?
    var height: CGFloat = 104
    @State private var scrub: Date?
    /// Room for the symbols.
    private static let lane: CGFloat = 24

    private struct Mark: Hashable {
        var start: Date, end: Date
        var symbol: String
        var tint: Color
    }
    private var marks: [Mark] {
        let night = day.night.map { Mark(start: $0.start, end: $0.end, symbol: "moon.fill", tint: Stage.light.tint) }
        return [night].compactMap(\.self) + day.activities.map { Mark(start: $0.start, end: $0.end, symbol: $0.symbol(in: day.curve), tint: Stress.Zone.low.tint) }
    }

    var body: some View {
        let start = levels.first?.date ?? .now, awake = levels.first { !$0.isAsleep }?.date ?? start
        let end = max(levels.last?.date ?? .now, awake.addingTimeInterval(16 * 3600)), points = smooth
        let pointed = scrub.flatMap { date in points.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) } }
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("Stress").font(.headline)
                Spacer()
                if let scrub {
                    if let level = pointed?.level, abs(pointed!.date.timeIntervalSince(scrub)) < 900 {
                        let time = pointed!.date.formatted(date: .omitted, time: .shortened)
                        reading(level, at: pointed!.isAsleep ? String(localized: "\(time), Schlaf")
                            : day.activities.contains { $0.start <= pointed!.date && pointed!.date <= $0.end } ? String(localized: "\(time), Aktivität") : time)
                    } else {
                        Text("\(scrub.formatted(date: .omitted, time: .shortened)), keine Messung").foregroundStyle(Color.muted)
                    }
                } else if let now {
                    reading(now, at: String(localized: "Jetzt"))
                } else if let mean {
                    reading(mean, at: String(localized: "Ø des Tages"))
                }
            }
            .font(.subheadline.weight(.medium)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
            HStack(spacing: 8) {
                GeometryReader { proxy in
                    Canvas { context, size in draw(context, size, points, start: start, end: end, pointed: scrub == nil ? nil : pointed) }
                        .contentShape(Rectangle())
                        .gesture(HorizontalPan { x in scrub = start.addingTimeInterval(min(max(x / proxy.size.width, 0), 1) * end.timeIntervalSince(start)) } onEnd: { scrub = nil })
                    ForEach(hours(from: start, to: end), id: \.x) { mark in
                        Text(mark.text).font(.label).monospacedDigit().foregroundStyle(Color.faint).fixedSize().position(x: proxy.size.width * mark.x, y: Self.lane + height + 14)
                    }
                    ForEach(marks, id: \.self) { mark in
                        let middle = mark.start.addingTimeInterval(mark.end.timeIntervalSince(mark.start) / 2).timeIntervalSince(start) / end.timeIntervalSince(start)
                        Image(systemName: mark.symbol).font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.ink)
                            .position(x: min(max(proxy.size.width * middle, 8), proxy.size.width - 8), y: Self.lane / 2 - 3)
                    }
                }
                VStack(spacing: 0) {
                    ForEach([3, 2, 1, 0], id: \.self) { mark in
                        Text("\(mark)").frame(height: 0)
                        if mark > 0 { Spacer(minLength: 0) }
                    }
                }
                .font(.label).monospacedDigit().foregroundStyle(Color.faint).frame(width: 10).padding(.top, Self.lane)
            }
            .frame(height: Self.lane + height).padding(.bottom, 20)
        }
        .sensoryFeedback(.selection, trigger: scrub.map { Int($0.timeIntervalSince1970 / 900) }) { $0 != nil && $1 != nil }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Stress")
        .accessibilityValue((now ?? mean).map { "\(Words.number($0, digits: 1)) von 3, \(Stress.Zone($0).name)" } ?? "")
    }

    private func reading(_ level: Double, at when: String) -> some View {
        let zone = Stress.Zone(level)
        return HStack(spacing: 6) {
            Text(when).foregroundStyle(Color.muted)
            Circle().fill(zone.tint).frame(width: 8, height: 8)
            Text("\(Words.number(level, digits: 1)) \(zone.name)").foregroundStyle(Color.ink)
        }
    }

    /// Mean of 15 minutes around each point. The single five minutes only flicker.
    private var smooth: [Stress.Point] {
        levels.indices.map { index in
            var point = levels[index]
            if point.level != nil { point.level = Statistics.mean(levels[max(index - 1, 0)...min(index + 1, levels.count - 1)].compactMap(\.level)) }
            return point
        }
    }

    private func draw(_ context: GraphicsContext, _ size: CGSize, _ points: [Stress.Point], start: Date, end: Date, pointed: Stress.Point?) {
        let total = end.timeIntervalSince(start)
        let place = { (date: Date, level: Double) in CGPoint(x: size.width * date.timeIntervalSince(start) / total, y: Self.lane + 3 + (size.height - Self.lane - 6) * (1 - level / 3)) }
        for mark in marks {
            let left = max(place(mark.start, 3).x, 0), right = min(place(mark.end, 3).x, size.width), ceiling = place(mark.start, 3).y
            guard right > left else { continue }
            context.fill(Path(CGRect(x: left, y: ceiling, width: right - left, height: size.height - ceiling)),
                         with: .linearGradient(Gradient(colors: [.white.opacity(0.1), .white.opacity(0.03)]), startPoint: CGPoint(x: 0, y: ceiling), endPoint: CGPoint(x: 0, y: size.height)))
            context.fill(Path(roundedRect: CGRect(x: left, y: ceiling - 1, width: right - left, height: 3), cornerRadius: 1.5), with: .color(mark.tint))
        }
        for line in 0...3 {
            context.fill(Path(CGRect(x: 0, y: place(start, Double(line)).y, width: size.width, height: 1)), with: .color(.white.opacity(line == 0 ? 0.16 : 0.07)))
        }
        let low = Stress.Zone.low.tint, medium = Stress.Zone.medium.tint, high = Stress.Zone.high.tint
        let colours = { (opacity: Double) in
            Gradient(stops: [(high, 2.06), (medium, 1.94), (medium, 1.06), (low, 0.94)].map { .init(color: $0.0.opacity(opacity), location: place(start, $0.1).y / size.height) })
        }
        let top = CGPoint(x: 0, y: 0), bottom = CGPoint(x: 0, y: size.height)
        var pieces: [[CGPoint]] = [[]]
        for point in points {
            if let level = point.level { pieces[pieces.count - 1].append(place(point.date, level)) } else if pieces.last?.isEmpty == false { pieces.append([]) }
        }
        pieces.removeAll(where: \.isEmpty)
        for piece in pieces {
            guard piece.count > 1 else {
                context.fill(Path(ellipseIn: CGRect(x: piece[0].x - 1.5, y: piece[0].y - 1.5, width: 3, height: 3)), with: .linearGradient(colours(1), startPoint: top, endPoint: bottom))
                continue
            }
            let line = Path.monotone(piece)
            var area = line
            area.addLine(to: CGPoint(x: piece.last!.x, y: size.height))
            area.addLine(to: CGPoint(x: piece.first!.x, y: size.height))
            area.closeSubpath()
            var faded = context
            faded.clip(to: area)
            faded.drawLayer { layer in
                layer.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(colours(0.34), startPoint: top, endPoint: bottom))
                layer.blendMode = .destinationIn
                layer.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(Gradient(colors: [.white, .white.opacity(0.1)]), startPoint: top, endPoint: bottom))
            }
            context.stroke(line, with: .linearGradient(colours(pointed == nil ? 1 : 0.55), startPoint: top, endPoint: bottom), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
        }
        if let pointed, let level = pointed.level {
            let spot = place(pointed.date, level)
            context.fill(Path(CGRect(x: spot.x - 0.5, y: Self.lane, width: 1, height: size.height - Self.lane)), with: .color(.white.opacity(0.35)))
            dot(context, spot, Stress.Zone(level).tint)
        } else if now != nil, let last = points.last(where: { $0.level != nil }), let level = last.level {
            dot(context, place(last.date, level), Stress.Zone(now!).tint)
        }
    }

    private func dot(_ context: GraphicsContext, _ spot: CGPoint, _ tint: Color) {
        for (radius, opacity) in [(11.0, 0.25), (5.5, 1.0)] {
            context.fill(Path(ellipseIn: CGRect(x: spot.x - radius, y: spot.y - radius, width: 2 * radius, height: 2 * radius)), with: .color(tint.opacity(opacity)))
        }
    }

    private func hours(from start: Date, to end: Date) -> [(x: Double, text: String)] {
        let first = Calendar.current.startOfDay(for: start), total = end.timeIntervalSince(start)
        return stride(from: 0, through: 48, by: 4).compactMap { hour in
            let x = first.addingTimeInterval(Double(hour) * 3600).timeIntervalSince(start) / total
            return x > 0.03 && x < 0.97 ? (x, String(format: "%02d", hour % 24)) : nil
        }
    }
}
