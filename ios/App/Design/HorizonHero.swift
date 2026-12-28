import SwiftUI

/// What the horizon is made of: the stress over 24 hours, or the last two weeks of recovery where a day has no pulse of its own.
struct DayLine: Equatable {
    static let count = 145
    enum Source: Equatable { case stress(start: Date), recovery(first: DayKey, days: Int) }

    var source: Source
    /// 0 at the bottom of the scale, 1 at its top.
    var heights: [Double]
    /// Where a value was measured. Elsewhere there is ground but no line.
    var known: [Bool]
    /// Stress from 0 to 3 as the line shows it.
    var levels: [Double?] = []
    /// Where sport interrupts the line, 0 to 1.
    var sports: [Double] = []

    var isEmpty: Bool { !known.contains(true) }
    /// Where the line ends, 0 to 1.
    var until: Double { known.lastIndex(of: true).map { Double($0) / Double(Self.count - 1) } ?? 0 }

    func height(at x: Double) -> Double {
        let position = min(max(x, 0), 1) * Double(heights.count - 1), index = min(Int(position), heights.count - 2)
        return heights[index] + (heights[index + 1] - heights[index]) * (position - Double(index))
    }

    /// `resting` stands in where the day has no night of its own.
    init(day: Day, resting: Double?) {
        let start = day.curve.start
        source = .stress(start: start)
        var sums = Array(repeating: (total: 0.0, count: 0), count: Self.count)
        for point in Stress.levels(day, fallback: resting, includesNight: true) {
            let index = Int((point.date.timeIntervalSince(start) / 600).rounded())
            if let level = point.level, sums.indices.contains(index) { sums[index].total += level; sums[index].count += 1 }
        }
        let measured = sums.map { $0.count > 0 ? $0.total / Double($0.count) : nil }
        known = measured.map { $0 != nil }
        let line = Self.calm(Self.bridged(measured), reach: 1)
        levels = zip(line, known).map { $1 ? $0 : nil }
        // The scale is the same every day, so a calm day looks calm.
        heights = line.map(Self.height(of:))
        sports = day.activities.compactMap { activity in
            let x = (activity.start.timeIntervalSince(start) + activity.end.timeIntervalSince(activity.start) / 2) / 86400
            return x > 0.03 && x < until && level(at: x) == nil ? x : nil
        }
        settle()
    }

    func level(at x: Double) -> Double? {
        guard !levels.isEmpty else { return nil }
        return levels[min(max(Int((x * Double(Self.count - 1)).rounded()), 0), Self.count - 1)]
    }

    nonisolated static func height(of level: Double) -> Double { min(0.06 + level / 2.7, 1) }

    /// `scores` ends with the day on screen.
    init(scores: [Double?], first: DayKey) {
        source = .recovery(first: first, days: scores.count)
        // Leaves a little ground behind the last day, so that its dot does not stick to the edge.
        let last = Double(scores.count - 1), end = 0.93
        let spots = (0..<Self.count).map { min(Double($0) / Double(Self.count - 1) / end, 1) * last }
        let full = Self.filled(scores, with: 0)
        known = spots.enumerated().map { index, spot in
            Double(index) / Double(Self.count - 1) <= end + 0.001 && scores[Int(spot.rounded())] != nil
        }
        heights = Self.calm(spots.map { spot in
            let index = min(Int(spot), full.count - 2)
            return 0.08 + 0.84 * (full[index] + (full[index + 1] - full[index]) * (spot - Double(index))) / 100
        })
        settle()
    }

    private static func filled(_ values: [Double?], with fallback: Double) -> [Double] {
        var last = values.first { $0 != nil } ?? nil
        return values.map { value in
            if let value { last = value }
            return last ?? fallback
        }
    }

    /// Straight from one side of a gap to the other. Sport is no stress, and must not leave a peak without a line.
    private static func bridged(_ values: [Double?]) -> [Double] {
        let measured = values.indices.filter { values[$0] != nil }
        guard let first = measured.first, let last = measured.last else { return values.map { _ in 0 } }
        var result = values.indices.map { values[$0] ?? ($0 < first ? values[first]! : values[last]!) }
        for (from, to) in zip(measured, measured.dropFirst()) where to - from > 1 {
            for index in from + 1..<to { result[index] = values[from]! + (values[to]! - values[from]!) * Double(index - from) / Double(to - from) }
        }
        return result
    }

    /// Two passes of a short mean: calm enough to look at, close enough to recognise the day.
    private static func calm(_ values: [Double], reach: Int = 2) -> [Double] {
        var values = values
        for _ in 0..<2 {
            values = values.indices.map { index in
                let window = values[max(0, index - reach)...min(values.count - 1, index + reach)]
                return window.reduce(0, +) / Double(window.count)
            }
        }
        return values
    }

    /// Behind the last value the ground sinks slowly. The rest of the day is still open.
    private mutating func settle() {
        guard let last = known.lastIndex(of: true) else { heights = Array(repeating: 0, count: Self.count); return }
        for index in heights.indices where index > last {
            let progress = min(Double(index - last) / 18, 1)
            heights[index] = heights[last] * (1 - progress * progress * (3 - 2 * progress)) + 0.02
        }
    }

    /// Labels under the line: hours, or days.
    var marks: [(x: Double, text: String)] {
        switch source {
        case let .stress(start):
            let first = Calendar.current.startOfDay(for: start)
            return [6, 12, 18, 30, 36, 42].compactMap { hour in
                let x = first.addingTimeInterval(Double(hour) * 3600).timeIntervalSince(start) / 86400
                return x > 0.03 && x < 0.97 ? (x, String(format: "%02d", hour % 24)) : nil
            }
        case let .recovery(first, days):
            return stride(from: 1, to: days, by: 4).map { ((Double($0) / Double(days - 1)) * 0.93, first.advanced(by: $0).date.formatted(.dateTime.day().month(.defaultDigits))) }
        }
    }
}

extension AppModel {
    func line(_ key: DayKey) -> DayLine {
        let day = day(key)
        guard day.curve.tellsADay else { return DayLine(scores: values(.recovery, through: key, count: 14), first: key.advanced(by: -13)) }
        return DayLine(day: day, resting: day.restingRate ?? days.values.filter { $0.key < key && $0.restingRate != nil }.max { $0.key < $1.key }?.restingRate
            ?? Statistics.percentile(day.curve.values.filter { $0 > 0 }.map(Double.init), 0.05))
    }
}

/// Lets one day's line flow into the next.
nonisolated struct Heights: VectorArithmetic {
    var values: [Double] = []
    static let zero = Heights()
    private static func join(_ left: Self, _ right: Self, _ work: (Double, Double) -> Double) -> Self {
        let count = max(left.values.count, right.values.count)
        return Heights(values: (0..<count).map { work($0 < left.values.count ? left.values[$0] : 0, $0 < right.values.count ? right.values[$0] : 0) })
    }
    static func + (left: Self, right: Self) -> Self { join(left, right, +) }
    static func - (left: Self, right: Self) -> Self { join(left, right, -) }
    mutating func scale(by factor: Double) { values = values.map { $0 * factor } }
    var magnitudeSquared: Double { values.reduce(0) { $0 + $1 * $1 } }
}

/// Black ground with a white edge. Stress glows underneath it in its colours.
private struct Ground: View, Animatable {
    var heights: Heights
    var known: [Bool]
    var isStress: Bool
    var growth: Double
    var animatableData: AnimatablePair<Heights, Double> {
        get { AnimatablePair(heights, growth) }
        set { heights = newValue.first; growth = newValue.second }
    }

    var body: some View {
        Canvas { context, size in
            let points = heights.values.enumerated().map { HorizonHero<EmptyView>.point(Double($0) / Double(max(heights.values.count - 1, 1)), $1 * growth, in: size) }
            guard points.count == known.count else { return }
            var body = Path.monotone(points)
            body.addLine(to: CGPoint(x: size.width, y: size.height))
            body.addLine(to: CGPoint(x: 0, y: size.height))
            context.fill(body, with: .color(.black))
            let top = HorizonHero<EmptyView>.point(0, 1, in: size), bottom = HorizonHero<EmptyView>.point(0, 0, in: size)
            func shading(_ stops: [(level: Double, color: Color)]) -> GraphicsContext.Shading {
                .linearGradient(Gradient(stops: stops.map { .init(color: $0.color, location: DayLine.height(of: $0.level)) }), startPoint: bottom, endPoint: top)
            }
            let pieces = Self.pieces(known).map { Path.monotone(Array(points[$0])) }
            if isStress {
                let low = Stress.Zone.low.tint, medium = Stress.Zone.medium.tint, high = Stress.Zone.high.tint
                context.drawLayer { layer in
                    layer.clip(to: body)
                    layer.addFilter(.blur(radius: 12))
                    layer.opacity = 0.78
                    for piece in pieces { layer.stroke(piece, with: shading([(0, low), (0.8, low), (1.2, medium), (1.6, medium), (2, high)]), style: StrokeStyle(lineWidth: 34, lineJoin: .round)) }
                }
            }
            // What was measured gets a full line. Gaps are only hinted at.
            let style = StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round)
            if let first = known.firstIndex(of: true), let last = known.lastIndex(of: true), last > first {
                context.stroke(.monotone(Array(points[first...last])), with: .color(.ink.opacity(0.28)), style: style)
            }
            for piece in pieces { context.stroke(piece, with: isStress ? shading([(1.85, .ink), (2.05, Stress.Zone.high.tint)]) : .color(.ink), style: style) }
        }
        .accessibilityHidden(true)
    }

    /// Where values follow each other without a gap.
    private static func pieces(_ known: [Bool]) -> [ClosedRange<Int>] {
        known.indices.filter { known[$0] }.reduce(into: []) { pieces, index in
            if let last = pieces.last, last.upperBound == index - 1 { pieces[pieces.count - 1] = last.lowerBound...index } else { pieces.append(index...index) }
        }
    }
}

/// The light of your state ends where your day begins. Scrolling lifts the day in front of the number.
struct HorizonHero<Title: View>: View {
    var line: DayLine
    var level: Level
    var height: CGFloat
    var score: Int?
    var nights: Int?
    /// Stands in the sky when there is no number.
    var note: String?
    var rise: Double
    /// 0 to 3: right now, or the mean of a day that is over.
    var stress: Double?
    var isNow: Bool
    var beat: Date?
    var isMoving: Bool
    var fade: Fade
    var read: (Double) -> (when: String, what: String)
    @ViewBuilder var title: Title
    @State private var scrub: Double?
    @State private var width: CGFloat = 393
    private var size: CGSize { CGSize(width: width, height: height) }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Tall enough that sleep and strain end where the tab bar begins.
    static func height(on screen: CGFloat) -> CGFloat { 472 + min(max(screen - 818, 0), 70) }
    static func point(_ x: Double, _ height: Double, in size: CGSize) -> CGPoint { CGPoint(x: size.width * x, y: size.height - 32 - 114 * height) }

    /// How far to scroll until the line comes close to the number, which itself moves at a fifth of the speed.
    static func fadeStart(_ line: DayLine, height: CGFloat) -> CGFloat {
        let below = line.heights.prefix(DayLine.count * 3 / 5).max() ?? 0
        return max((height - 32 - 114 * below - numberBottom - 16) / 0.8 - 36, 4)
    }
    private static var numberBottom: Double { 308 }

    var body: some View {
        let still = reduceMotion
        ZStack(alignment: .topLeading) {
            Aura(level: level, amount: (0.62 + 0.38 * Double(score ?? 0) / 100) * rise, beat: beat, isMoving: isMoving).frame(height: height + 88)
                .visualEffect { content, proxy in content.offset(y: still ? 0 : -proxy.frame(in: .scrollView).minY) }
            VStack(alignment: .leading, spacing: 0) {
                heading.frame(height: 58, alignment: .bottomLeading)
                    // Makes room for the buttons before it reaches them.
                    .visualEffect { content, proxy in content.opacity(still ? 1 : 1 - max(0, min((108 - proxy.frame(in: .scrollView).minY) / 34, 1))) }
                number
            }
            .padding(.horizontal, 20).padding(.top, 108)
            .visualEffect { content, proxy in
                let y = proxy.frame(in: .scrollView).minY
                return content.offset(y: still ? 0 : y > 0 ? -y * 0.7 : -y * 0.8)
            }
            if isQuiet { calmSea } else {
                Ground(heights: Heights(values: line.heights), known: line.known, isStress: !line.levels.isEmpty, growth: rise).frame(height: height)
                if !line.isEmpty {
                    ForEach(line.sports, id: \.self) { x in
                        Image(systemName: "figure.run").font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.ink.opacity(0.7))
                            .position(x: width * x, y: Self.point(x, line.height(at: x), in: size).y - 14)
                            .opacity(rise > 0.98 && scrub == nil ? 1 : 0).accessibilityHidden(true)
                    }
                    dot
                    caption
                }
                ForEach(line.marks, id: \.x) { mark in
                    Text(mark.text).font(.label).monospacedDigit().foregroundStyle(Color.faint).dynamicTypeSize(...DynamicTypeSize.xLarge).fixedSize().position(x: width * mark.x, y: height - 14)
                }
                .accessibilityHidden(true)
            }
        }
        .frame(height: isQuiet ? 290 : height, alignment: .top)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .contentShape(Rectangle())
        .gesture(HorizontalPan(isEnabled: !line.isEmpty) { x in scrub = min(max(x / width, 0), line.until) } onEnd: { withAnimation(.easeOut(duration: 0.2)) { scrub = nil } })
        .sensoryFeedback(.selection, trigger: scrub.map { Int($0 * 72) }) { $0 != nil && $1 != nil }
    }

    /// Nothing measured yet. The horizon lies flat and close.
    private var isQuiet: Bool { line.isEmpty && score == nil && nights == nil }
    private var calmSea: some View {
        VStack(spacing: 0) {
            Spacer()
            Rectangle().fill(Color.ink.opacity(0.55)).frame(height: 2.4)
                .overlay { if beat != nil { BeatDot(beat: beat, size: 11) } }
            Color.black.frame(height: 24)
        }
        .frame(height: 290)
        .accessibilityHidden(true)
    }

    /// Names the line, just above its quiet start.
    private var caption: some View {
        let peak = line.heights.prefix(DayLine.count * 2 / 5).max() ?? 0
        return name.font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(Color.ink)
            .dynamicTypeSize(...DynamicTypeSize.xLarge).fixedSize()
            .offset(x: 20, y: Self.point(0, peak, in: size).y - 30).opacity(rise > 0.98 && scrub == nil ? 1 : 0)
            // Gone before the number sinks into it.
            .visualEffect { content, proxy in content.opacity(1 - max(0, min(-proxy.frame(in: .scrollView).minY / 26, 1))) }
            .allowsHitTesting(false).accessibilityHidden(true)
    }

    private var name: Text {
        switch line.source {
        case .stress:
            guard let level = stress else { return Text("Stress") }
            let value = "\(Words.number(level, digits: 1)) \(Stress.Zone(level).name)"
            return isNow ? Text("Stress jetzt \(value)") : Text("Stress im Schnitt \(value)")
        case let .recovery(_, days): return Text("Erholung, \(days) Tage")
        }
    }

    private var dot: some View {
        let edge = 10 / width, x = min(max(scrub ?? line.until, edge), 1 - edge), spot = Self.point(x, line.height(at: x), in: size)
        return ZStack {
            if scrub != nil { Rectangle().fill(Color.white.opacity(0.5)).frame(width: 1, height: height - 30 - spot.y).offset(y: (height - 30 - spot.y) / 2) }
            BeatDot(beat: beat, size: 11, tint: line.levels.isEmpty ? nil : (line.level(at: x) ?? stress).map { Stress.Zone($0).tint })
        }
        .position(spot)
        .opacity(rise > 0.98 ? 1 : 0)
        .allowsHitTesting(false).accessibilityHidden(true)
    }

    @ViewBuilder private var heading: some View {
        if let scrub {
            let reading = read(scrub)
            VStack(alignment: .leading, spacing: 0) {
                Text(reading.when).font(.headline).foregroundStyle(Color.ink.opacity(0.85))
                Text(reading.what).font(.title.weight(.bold))
            }
            .monospacedDigit()
        } else {
            title
        }
    }

    private var number: some View {
        Group {
            if let note, score == nil, nights == nil {
                Text(note).font(.title2.weight(.semibold)).foregroundStyle(Color.ink.opacity(0.85)).lineLimit(3).frame(maxWidth: 300, alignment: .leading).padding(.top, 6)
            } else {
                ScoreNumber(score: score, nights: nights, rise: rise, size: 176).padding(.top, 14)
            }
        }
            .modifier(Fading(fade: fade))
            .opacity(scrub == nil ? 1 : 0.3)
            .animation(.easeOut(duration: 0.2), value: scrub == nil)
    }
}

/// The number of the day, or how many nights are still missing.
struct ScoreNumber: View {
    var score: Int?
    var nights: Int?
    var rise = 1.0
    var size: CGFloat

    var body: some View {
        let size = score == 100 ? size * 0.86 : size
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            // The wide space keeps the tight tracking from cutting into the last digit. The negative padding takes it back.
            if let score {
                Text("\(score)\u{2005}").font(.number(size)).tracking(-size * 0.052).padding(.trailing, -size * 0.17)
                    .contentTransition(.numericText(value: Double(score)))
                Text("%").font(.number(size * 0.3)).opacity(0.82).padding(.leading, 4)
            } else if let nights {
                Text("\(nights)\u{2005}").font(.number(size)).tracking(-size * 0.052).padding(.trailing, -size * 0.17)
                Text("von \(Recovery.nightsNeeded + 1) Nächten").font(.title2.weight(.bold)).opacity(0.82).padding(.leading, 6)
            }
        }
        .lineLimit(1)
        // The digits themselves are what counts, not the room above and below them.
        .frame(height: size * 0.73, alignment: .center)
        .dynamicTypeSize(.large)
        // Readable at once. Only the light and the line rise.
        .scaleEffect(0.96 + 0.04 * min(rise, 1), anchor: .bottomLeading)
        .opacity(rise > 0 ? 1 : 0)
        .animation(.easeOut(duration: 0.28), value: rise > 0)
    }
}

/// How much of the number is gone while it is scrolled away. Read only where it is applied, so scrolling redraws nothing else.
@Observable final class Fade { var amount = 0.0 }

struct Fading: ViewModifier {
    var fade: Fade
    func body(content: Content) -> some View { content.opacity(1 - fade.amount) }
}
