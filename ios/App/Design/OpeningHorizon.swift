import SwiftUI

/// The horizon before there is a day: a promise at first, flat while searching, and then your own pulse running along it.
struct OpeningHorizon: View {
    enum Stage { case promise, searching, live, quiet }
    var stage: Stage
    var beat: Date?
    /// Where the ground begins, as a share of the height.
    var ground: Double
    @State private var beats: [Date] = []
    @State private var drawn = 0.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let level: Level = stage == .promise || stage == .live ? .lockedIn : .unknown
        GeometryReader { proxy in
            ZStack(alignment: .top) {
                Aura(level: level, amount: 0.9, beat: beat).frame(height: max(proxy.size.height * ground + 90, 120))
                TimelineView(.animation(paused: reduceMotion || stage == .quiet)) { context in
                    Line(ground: ground, day: stage == .promise ? 1 : 0, drawn: drawn, stage: stage, beats: beats, now: context.date, isStill: reduceMotion, tint: level.tint)
                }
            }
        }
        .background(Color.black)
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.9), value: stage)
        .animation(.easeInOut(duration: 0.7), value: ground)
        .onAppear { withAnimation(reduceMotion ? nil : .easeInOut(duration: 1.9).delay(0.25)) { drawn = 1 } }
        .onChange(of: beat) { _, beat in if let beat { beats = beats.suffix(5) + [beat] } }
        .accessibilityHidden(true)
    }

    private struct Line: View, Animatable {
        var ground: Double
        /// 1 shows the outline of a whole day, 0 is flat.
        var day: Double
        var drawn: Double
        var stage: Stage
        var beats: [Date]
        var now: Date
        var isStill: Bool
        var tint: Color
        var animatableData: AnimatablePair<Double, AnimatablePair<Double, Double>> {
            get { AnimatablePair(ground, AnimatablePair(day, drawn)) }
            set { ground = newValue.first; day = newValue.second.first; drawn = newValue.second.second }
        }

        var body: some View {
            Canvas { context, size in
                let base = size.height * ground
                let points = stride(from: 0, through: size.width + 2, by: 2).map { CGPoint(x: $0, y: base - lift($0 / size.width)) }
                var line = Path()
                line.addLines(points)
                var body = line
                body.addLine(to: CGPoint(x: size.width, y: size.height))
                body.addLine(to: CGPoint(x: 0, y: size.height))
                context.fill(body, with: .color(.black))
                guard stage != .quiet else { return }
                let end = day > 0 ? 0.845 * drawn + (1 - day) * 0.2 : 1
                context.stroke(line.trimmedPath(from: 0, to: min(end, 1)), with: .color(.ink.opacity(stage == .searching ? 0.55 : 1)), style: StrokeStyle(lineWidth: 2.6, lineCap: .round, lineJoin: .round))
                if stage == .promise, let spot = line.trimmedPath(from: 0, to: min(end, 1)).currentPoint {
                    context.fill(Path(ellipseIn: CGRect(x: spot.x - 11, y: spot.y - 11, width: 22, height: 22)), with: .color(tint.opacity(0.3)))
                    context.fill(Path(ellipseIn: CGRect(x: spot.x - 6, y: spot.y - 6, width: 12, height: 12)), with: .color(tint))
                }
            }
        }

        /// One beat as an optical sensor sees it: a steep rise, a peak, and a smaller second wave. `age` runs back from the front of the wave.
        private func pulse(_ age: Double) -> Double {
            let bump = { (middle: Double, width: Double, height: Double) in height * exp(-pow((age - middle) / width, 2) / 2) }
            return bump(0.05, age < 0.05 ? 0.014 : 0.034, 66) + bump(0.15, 0.036, 24)
        }

        private func lift(_ x: Double) -> Double {
            let bump = { (middle: Double, width: Double, height: Double) in height * exp(-pow((x - middle) / width, 2) / 2) }
            var y = day * (30 / (1 + exp(-(x - 0.26) / 0.022)) + bump(0.31, 0.032, 22) + bump(0.47, 0.045, 14) + bump(0.72, 0.052, 104))
            guard !isStill else { return y }
            switch stage {
            case .searching:
                // One soft wave after the other, like listening into the room.
                let place = (now.timeIntervalSinceReferenceDate / 2.6).truncatingRemainder(dividingBy: 1) * 1.4 - 0.2
                y += bump(place, 0.05, 16)
            case .live:
                for beat in beats {
                    let place = now.timeIntervalSince(beat) * 0.42 - 0.05
                    guard place < 1.2 else { continue }
                    y += pulse(place - x)
                }
            default: break
            }
            return y
        }
    }
}
