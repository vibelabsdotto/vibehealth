import SwiftUI

/// The coming night as a valley under the horizon. The light goes out on its left edge, the alarm stands on the right one.
/// The last nights lie behind it: the closer they are together, the steadier you sleep. The deeper, the more sleep.
struct NightValley: View {
    var night: SleepPlan.Tonight
    var recent: [Night]
    var now: Date
    /// Whether something is going to ring.
    var isArmed: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let start = max(night.lightsOut, min(now, night.wake)), share = night.share(at: now)
        // The last nights moved to the same clock as the coming one.
        let past = recent.prefix(7).map { last in
            let days = (night.wake.timeIntervalSince(last.end) / 86400).rounded() * 86400
            return Valley(start: last.start.timeIntervalSince1970 + days, end: last.end.timeIntervalSince1970 + days, depth: min(last.minutesAsleep / max(night.need, 1), 1.1))
        }
        // The coming night stays the widest thing here, however far off the usual ones it is.
        let first = start.timeIntervalSince1970, last = night.wake.timeIntervalSince1970, room = 5 * 3600.0
        let from = max(min(first, Statistics.percentile(past.map(\.start), 0.15) ?? first), first - room)
        let to = min(max(last, Statistics.percentile(past.map(\.end), 0.85) ?? last), last + room)
        let edge = (to - from) * 0.1
        Drawing(plan: Valley(start: first, end: last, depth: share), from: from - edge, to: to + edge, armed: isArmed ? 1 : 0,
                past: past, now: now.timeIntervalSince1970, minutes: night.need * share)
            .animation(reduceMotion ? nil : .smooth(duration: 0.45), value: night)
            .animation(.smooth(duration: 0.35), value: isArmed)
            .accessibilityElement(children: .combine)
    }

    nonisolated struct Valley: Equatable {
        /// Seconds since 1970.
        var start: Double
        var end: Double
        /// 1 is all the sleep you need.
        var depth: Double

        /// Leaves the horizon softly, stays down, and comes back up.
        func height(at time: Double) -> Double {
            let slope = (end - start) * 0.42
            guard slope > 0, time > start, time < end else { return 0 }
            let x = min((time - start) / slope, (end - time) / slope, 1)
            return depth * x * x * (3 - 2 * x)
        }
    }

    private struct Drawing: View, Animatable {
        var plan: Valley
        var from: Double
        var to: Double
        var armed: Double
        var past: [Valley]
        var now: Double
        /// Minutes of sleep that fit in.
        var minutes: Double

        private var amount: some View {
            VStack(spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(Words.clock(minutes)).font(.number(30)).tracking(-1).monospacedDigit().contentTransition(.numericText())
                    Text("h").font(.headline)
                }
                Text("Schlaf").font(.subheadline.weight(.medium)).foregroundStyle(Color.ink.opacity(0.75))
            }
            .fixedSize().dynamicTypeSize(...DynamicTypeSize.xxLarge)
        }

        /// Leaves room above for the glow of the alarm.
        static let horizon = 26.0

        var animatableData: AnimatablePair<AnimatablePair<AnimatablePair<Double, Double>, Double>, AnimatablePair<AnimatablePair<Double, Double>, Double>> {
            get { .init(.init(.init(plan.start, plan.end), plan.depth), .init(.init(from, to), armed)) }
            set {
                (plan.start, plan.end, plan.depth) = (newValue.first.first.first, newValue.first.first.second, newValue.first.second)
                (from, to, armed) = (newValue.second.first.first, newValue.second.first.second, newValue.second.second)
            }
        }

        var body: some View {
            Canvas { context, size in
                let horizon = Self.horizon, depth = size.height - horizon - 4
                let x = { (time: Double) in size.width * (time - from) / max(to - from, 1) }
                func points(_ valley: Valley, _ range: ClosedRange<Double>) -> [CGPoint] {
                    (0...120).map { step in
                        let time = range.lowerBound + (range.upperBound - range.lowerBound) * Double(step) / 120
                        return CGPoint(x: x(time), y: horizon + depth * valley.height(at: time) / 1.1)
                    }
                }
                func line(_ valley: Valley, _ range: ClosedRange<Double>) -> Path { Path { $0.addLines(points(valley, range)) } }

                for valley in past where valley.end > valley.start {
                    context.stroke(line(valley, valley.start...valley.end), with: .color(.white.opacity(0.2)), style: StrokeStyle(lineWidth: 1, lineCap: .round))
                }

                guard plan.end > plan.start else { return }
                let course = line(plan, plan.start...plan.end), light = Stage.light.tint, deep = Stage.deep.tint
                var inside = course
                inside.closeSubpath()
                context.drawLayer { layer in
                    layer.clip(to: inside)
                    layer.fill(inside, with: .color(.black.opacity(0.4)))
                    layer.fill(inside, with: .linearGradient(Gradient(colors: [deep.opacity(0.10), deep.opacity(0.42)]), startPoint: CGPoint(x: 0, y: horizon), endPoint: CGPoint(x: 0, y: size.height)))
                    layer.addFilter(.blur(radius: 14))
                    layer.stroke(course, with: .linearGradient(Gradient(colors: [light, deep]), startPoint: CGPoint(x: 0, y: horizon), endPoint: CGPoint(x: 0, y: size.height)),
                                 style: StrokeStyle(lineWidth: 34, lineJoin: .round))
                }
                let style = StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round)
                context.stroke(line(plan, from...plan.start), with: .color(.ink.opacity(0.28)), style: style)
                context.stroke(line(plan, plan.end...to), with: .color(.ink.opacity(0.28)), style: style)
                context.stroke(course, with: .color(.ink), style: style)

                func dot(_ time: Double, _ radius: CGFloat) -> Path { Path(ellipseIn: CGRect(x: x(time) - radius, y: horizon - radius, width: 2 * radius, height: 2 * radius)) }
                context.fill(dot(plan.start, 5), with: .color(.ink))
                if armed > 0 {
                    context.drawLayer { layer in
                        layer.addFilter(.blur(radius: 7))
                        layer.fill(dot(plan.end, 11), with: .color(.ink.opacity(0.6 * armed)))
                    }
                }
                context.fill(dot(plan.end, 7), with: .color(.paper))
                context.fill(dot(plan.end, 7), with: .color(.ink.opacity(armed)))
                context.stroke(dot(plan.end, 6), with: .color(.ink), lineWidth: 2)
                if now > from, now < plan.start - 600 { context.fill(dot(now, 3.5), with: .color(.muted)) }
            }
            // Nights far off the usual ones fade out at the sides.
            .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.06), .init(color: .black, location: 0.94), .init(color: .clear, location: 1)],
                                 startPoint: .leading, endPoint: .trailing))
            .overlay {
                GeometryReader { proxy in
                    // A short night has no room for its number, so it stands below.
                    let middle = proxy.size.width * ((plan.start + plan.end) / 2 - from) / max(to - from, 1), floor = Self.horizon + (proxy.size.height - Self.horizon) * plan.depth / 1.1
                    amount.position(x: min(max(middle, 70), proxy.size.width - 70), y: plan.depth > 0.75 ? Self.horizon + (floor - Self.horizon) * 0.42 : min(floor + 34, proxy.size.height - 24))
                }
            }
        }
    }
}

/// A time in large type. AM and PM stay small.
struct BigTime: View {
    var date: Date
    var size: CGFloat
    var body: some View {
        let parts = Words.time(date).split(whereSeparator: \.isWhitespace)
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(parts.first.map(String.init) ?? "").font(.number(size)).tracking(-size / 26).monospacedDigit().contentTransition(.numericText(value: date.timeIntervalSince1970))
            if parts.count > 1 { Text(parts[1]).font(.system(size: size * 0.36, weight: .bold)).foregroundStyle(Color.muted) }
        }
        .lineLimit(1).minimumScaleFactor(0.6)
    }
}
