import CoreMotion
import SwiftUI

extension Color {
    /// Text on a filled surface.
    nonisolated static let onFill = Color(hex: 0x07100A)
    nonisolated static let sheet = Color(hex: 0x0D0D0D)
}

extension Level {
    var fill: LinearGradient {
        let tint = self == .dialedIn ? Color(hex: 0x27CF66) : tint
        return LinearGradient(colors: [tint, tint.mix(with: light[1], by: 0.45)], startPoint: .top, endPoint: .bottom)
    }
}

/// A liquid surface. `slope` keeps it level when the phone is tilted.
nonisolated struct Wave: Shape {
    var surface: CGFloat
    var swell: CGFloat
    var time: Double
    var slope: CGFloat
    var animatableData: CGFloat { get { surface } set { surface = newValue } }

    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
            for x in stride(from: rect.minX, through: rect.maxX + 6, by: 6) {
                let wave = sin(x * 0.0165 + time * 0.9) * swell + sin(x * 0.031 - time * 1.25) * swell * 0.45
                path.addLine(to: CGPoint(x: x, y: surface + wave - (x - rect.midX) * slope))
            }
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            path.closeSubpath()
        }
    }
}

/// How the phone is held, for the surface only.
@Observable final class Tilt {
    private(set) var slope: CGFloat = 0
    /// Rises when the phone is moved and calms down again.
    private(set) var stir: CGFloat = 0
    @ObservationIgnored private let manager = CMMotionManager()

    func start() {
        guard manager.isDeviceMotionAvailable, !manager.isDeviceMotionActive else { return }
        manager.deviceMotionUpdateInterval = 1 / 30
        manager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let self, let motion else { return }
            let target = min(max(motion.gravity.x, -0.6), 0.6) * 0.22, step = (target - slope) * 0.12
            slope += step
            stir = min(stir * 0.965 + abs(step) * 26, 9)
        }
    }

    func stop() { manager.stopDeviceMotionUpdates() }
}

/// The screen is as full as you are recovered.
struct LevelHero: View {
    var level: Level
    var score: Int?
    var nights: Int?
    var text: String
    var rise: Double
    var isTextShown: Bool
    var beat: Date?
    var isMoving: Bool
    var height: CGFloat
    @State private var tilt = Tilt()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.scenePhase) private var phase

    /// Full means up to here, just below the buttons.
    static let top: CGFloat = 112

    private var share: Double { score.map { Double($0) / 100 } ?? nights.map { Double($0) / Double(Recovery.nightsNeeded + 1) } ?? 0.02 }

    var body: some View {
        let isActive = isMoving && !reduceMotion && phase == .active
        let surface = Self.top + (height - Self.top) * (1 - share * rise)
        ZStack(alignment: .topLeading) {
            Color.black
            words.foregroundStyle(Color.ink)
            TimelineView(.animation(minimumInterval: 1 / 40, paused: !isActive)) { context in
                ZStack(alignment: .topLeading) {
                    level.fill
                    words.foregroundStyle(Color.onFill)
                }
                .clipShape(Wave(surface: surface, swell: reduceMotion ? 0 : 4.5 + tilt.stir + 3 * pulse(context.date),
                                time: context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 100_000), slope: tilt.slope))
            }
        }
        .frame(height: height + 40, alignment: .top)
        .onChange(of: isActive, initial: true) { _, isActive in if isActive { tilt.start() } else { tilt.stop() } }
        .onDisappear { tilt.stop() }
    }

    /// Green days stand below the surface as a whole. On the others the number floats in it.
    private var words: some View {
        let digits: CGFloat = 200 * 0.73, surface = Self.top + (height - Self.top) * (1 - share)
        let isBelow = share >= 0.67
        let number = isBelow ? surface + 98 : min(max(surface - digits / 2, Self.top + 156), height - 30 - digits)
        return ZStack(alignment: .topLeading) {
            VStack(alignment: .leading, spacing: 6) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Erholung").font(.headline).opacity(0.8)
                    Text(level.name).font(.title.weight(.bold)).opacity(isTextShown ? 1 : 0)
                }
                if !isBelow { sentence }
            }
            .frame(height: number - 16, alignment: .bottomLeading)
            ScoreNumber(score: score, nights: nights, rise: rise, size: 200).offset(x: -5, y: number)
            if isBelow { sentence.offset(y: number + digits + 14) }
        }
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    @ViewBuilder private var sentence: some View {
        if !typeSize.isAccessibilitySize {
            Text(text).font(.title3.weight(.medium)).lineLimit(3).minimumScaleFactor(0.8).fixedSize(horizontal: false, vertical: true)
                .padding(.trailing, 6).opacity(isTextShown ? 1 : 0)
        }
    }

    private func pulse(_ now: Date) -> Double {
        guard let beat else { return 0 }
        let age = now.timeIntervalSince(beat)
        return age < 0 || age > 1.2 ? 0 : exp(-age * 5) * min(age * 18, 1)
    }
}

// MARK: Charts of the sheet

/// The day in bars: night grey, day white, activities in the colour of the day.
struct DayBars: View {
    var day: Day
    @State private var scrub: Int?
    @Environment(\.level) private var level
    private static let count = 72

    var body: some View {
        let step = 86400 / Double(Self.count), start = day.curve.start
        let rates = (0..<Self.count).map { index -> Int? in
            let date = start.addingTimeInterval(Double(index) * step)
            let values = (0..<4).compactMap { day.curve.rate(at: date.addingTimeInterval(Double($0) * 300)) }
            return values.isEmpty ? nil : values.reduce(0, +) / values.count
        }
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Dein Tag").font(.headline)
                Spacer()
                Group {
                    if let scrub {
                        Text("\(start.addingTimeInterval(Double(scrub) * step).formatted(date: .omitted, time: .shortened)), \(rates[scrub].map { "\($0) bpm" } ?? String(localized: "keine Messung"))").foregroundStyle(Color.ink)
                    } else if let range = day.curve.range {
                        Text("\(range.lowerBound) – \(range.upperBound) bpm").foregroundStyle(Color.muted)
                    }
                }
                .font(.subheadline.weight(.medium)).monospacedDigit()
            }
            GeometryReader { proxy in
                Canvas { context, size in
                    let slot = size.width / CGFloat(Self.count), low = Double(day.curve.range?.lowerBound ?? 50) - 8, high = max(Double(day.curve.range?.upperBound ?? 120), low + 70)
                    for (index, rate) in rates.enumerated() {
                        let date = start.addingTimeInterval((Double(index) + 0.5) * step), x = CGFloat(index) * slot
                        guard let rate else {
                            context.fill(Path(ellipseIn: CGRect(x: x + slot / 2 - 1, y: size.height - 2, width: 2, height: 2)), with: .color(.white.opacity(0.2)))
                            continue
                        }
                        let height = max(size.height * (Double(rate) - low) / (high - low), 3)
                        let isActive = day.activities.contains { $0.start <= date && $0.end >= date }, isNight = day.night.map { $0.start <= date && $0.end >= date } ?? false
                        let color = isActive ? level.tint : isNight ? Color.white.opacity(0.34) : .ink
                        context.fill(Path(roundedRect: CGRect(x: x + slot * 0.18, y: size.height - height, width: slot * 0.64, height: height), cornerRadius: slot * 0.32),
                                     with: .color(color.opacity(scrub == nil || scrub == index ? 1 : 0.4)))
                    }
                }
                .contentShape(Rectangle())
                .gesture(HorizontalPan { x in scrub = min(max(Int(x / proxy.size.width * CGFloat(Self.count)), 0), Self.count - 1) } onEnd: { scrub = nil })
                ForEach(DayLine(day: day).marks, id: \.x) { mark in
                    Text(mark.text).font(.label).monospacedDigit().foregroundStyle(Color.faint).fixedSize().position(x: proxy.size.width * mark.x, y: 102)
                }
            }
            .frame(height: 88).padding(.bottom, 20)
        }
        .sensoryFeedback(.selection, trigger: scrub) { $0 != nil && $1 != nil }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Dein Tag")
        .accessibilityValue(day.curve.range.map { "\($0.lowerBound) bis \($0.upperBound) bpm" } ?? "")
    }
}

/// The night in one strip: its course, or only its shares if nothing more is known.
struct NightStrip: View {
    var night: Night
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Deine Nacht").font(.headline)
                Spacer()
                Text("\(night.start.formatted(date: .omitted, time: .shortened)) – \(night.end.formatted(date: .omitted, time: .shortened))")
                    .font(.subheadline.weight(.medium)).monospacedDigit().foregroundStyle(Color.muted)
            }
            Canvas { context, size in
                if night.spans.isEmpty {
                    let stages: [Stage] = [.deep, .rem, .light, .awake], total = max(stages.reduce(0) { $0 + night.minutes(in: $1) }, 1)
                    var x: CGFloat = 0
                    for stage in stages {
                        let width = size.width * night.minutes(in: stage) / total
                        context.fill(Path(roundedRect: CGRect(x: x, y: size.height / 2 - 10, width: max(width - 3, 2), height: 20), cornerRadius: 5), with: .color(stage.shade))
                        x += width
                    }
                } else {
                    let lane = size.height / 4, total = night.end.timeIntervalSince(night.start)
                    for span in night.spans {
                        let x = size.width * span.start.timeIntervalSince(night.start) / total, width = size.width * span.end.timeIntervalSince(span.start) / total
                        context.fill(Path(roundedRect: CGRect(x: x, y: lane * CGFloat(span.stage.rawValue) + 1, width: max(width - 1, 1.5), height: lane - 2), cornerRadius: 3), with: .color(span.stage.shade))
                    }
                }
            }
            .frame(height: night.spans.isEmpty ? 24 : 52)
            if night.hasStages {
                HStack(spacing: 14) {
                    ForEach([Stage.deep, .rem, .light, .awake], id: \.self) { stage in
                        HStack(spacing: 5) {
                            Circle().fill(stage.shade).frame(width: 7, height: 7)
                            Text("\(Text(stage.name)) \(Words.clock(night.minutes(in: stage)))")
                        }
                    }
                }
                .font(.caption.weight(.medium)).monospacedDigit().foregroundStyle(Color.muted).lineLimit(1).minimumScaleFactor(0.7)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
