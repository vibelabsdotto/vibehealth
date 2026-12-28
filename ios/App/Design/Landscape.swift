import SwiftUI

/// The day as a landscape: sky, the days before as distant ridges, today's heart rate in front.
struct Landscape: View {
    static let height: CGFloat = 404
    private static let plain: CGFloat = 376
    private static let band: CGFloat = 104
    private static let numeralSize: CGFloat = 224

    let scene: DayScene
    var day: Day
    var moods: [Mood] = []
    var isLive = false
    var beat: Date?
    /// 0 is clear air, 1 is thick fog.
    var fog: Double = 0
    var reveal: Reveal = .done
    var isInteractive = true
    var openScore: () -> Void = {}
    var openYesterday: () -> Void = {}

    struct Reveal: Equatable {
        var back = [1.0, 1.0, 1.0]
        var front = 1.0
        var numeral = 1.0
        static let done = Reveal()
        static let hidden = Reveal(back: [0, 0, 0], front: 0, numeral: 0)
    }

    @State private var scrub: Double?
    @State private var width: CGFloat = 393
    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .headline) private var readoutHeight: CGFloat = 22

    var body: some View {
        ZStack(alignment: .top) {
            sky
            ForEach(0..<3, id: \.self) { index in backRidge(index) }
            fogBands
            if !isNumeralInFront { numeral }
            frontRidge
            waymarks
            if scene.isMeasured { marker }
            axis
            if isNumeralInFront { numeral }
            if let scrub { readout(scrub) }
        }
        .frame(height: Self.height)
        .contentShape(Rectangle())
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .gesture(HorizontalPan(isEnabled: isInteractive && scene.isMeasured) { x in move(to: x) } onEnd: {
            withAnimation(.easeOut(duration: 0.25)) { scrub = nil }
        })
        .sensoryFeedback(.selection, trigger: scrubbedHour) { $1 != nil && $0 != nil }
        .sensoryFeedback(.impact(flexibility: .rigid, intensity: 0.8), trigger: scrubbedEvent) { $1 != nil }
        .accessibilityElement(children: .contain)
    }

    // MARK: Air

    private var sky: some View {
        palette.sky
            .overlay(Color.black.opacity(nightDepth))
            .frame(height: Self.height)
            .visualEffect { content, proxy in
                content.offset(y: max(-proxy.frame(in: .scrollView).minY, 0) * 0.5)
            }
            .accessibilityHidden(true)
    }

    /// Scrubbing into the night darkens the sky, the colour of the day stays.
    private var nightDepth: Double {
        guard let scrub, let night = day.night else { return 0 }
        let date = scene.date(at: scrub)
        let inside = min(date.timeIntervalSince(night.start), night.end.timeIntervalSince(date)) / 1800
        return min(max(inside, 0), 1) * (colorScheme == .dark ? 0.4 : 0.28)
    }

    private func backRidge(_ index: Int) -> some View {
        let ridge = Ridge(terrain: scene.back[index], band: [118, 104, 88][index], base: Self.height - Self.plain + [52, 30, 10][index],
                          rise: reveal.back[index])
        return ridge
            .fill(palette.ridges[index])
            .overlay(Color.black.opacity(nightDepth * 0.8).mask(ridge))
            .opacity(reduceMotion ? reveal.back[index] : 1)
            .frame(height: Self.height)
            .visualEffect { content, proxy in
                content.offset(y: max(-proxy.frame(in: .scrollView).minY, 0) * [0.32, 0.22, 0.11][index])
            }
            .onTapGesture { if index == 2 { openYesterday() } }
            .accessibilityHidden(true)
    }

    private var fogBands: some View {
        ZStack(alignment: .top) {
            ForEach(0..<3, id: \.self) { index in
                let side: CGFloat = index == 1 ? -1 : 1
                UnevenRoundedRectangle(topLeadingRadius: 30, bottomLeadingRadius: 30, bottomTrailingRadius: 30, topTrailingRadius: 30)
                    .fill(palette.horizon.opacity([0.55, 0.62, 0.7][index]))
                    .frame(width: width * [0.92, 1.1, 1.25][index], height: [34, 42, 52][index])
                    .offset(x: side * (width * 0.16 + (1 - fog) * width * 1.15), y: [212, 256, 304][index])
                    .opacity(min(fog * 3, 1))
            }
        }
        .frame(width: width, height: Self.height, alignment: .top)
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    // MARK: Numeral

    private var isNumeralInFront: Bool { typeSize.isAccessibilitySize }

    @ViewBuilder private var numeral: some View {
        if let score = scene.score {
            let size = score == 100 ? 196 : Self.numeralSize
            let font = UIFont.systemFont(ofSize: size, weight: .heavy, width: .compressed)
            let text = String(score)
            let breadth = (text as NSString).size(withAttributes: [.font: font]).width / max(width, 1)
            let peak = scene.isMeasured ? scene.front.peak(in: (0.5 - breadth / 2)...(0.5 + breadth / 2)) : 0.35
            let crest = Self.plain - Self.band * CGFloat(peak)
            let baseline = min(crest + font.capHeight * (isNumeralInFront ? -0.05 : 0.09), Self.plain - 34)
            let sunk = (1 - reveal.numeral) * (reduceMotion ? 0 : 190)

            Button(action: openScore) {
                VStack(spacing: 0) {
                    Text("Vibe Check · \(Text(scene.weather.name))")
                        .font(.label)
                        .opacity(scrub == nil ? reveal.numeral : 0)
                        .padding(.bottom, 10)
                    Text(text)
                        .font(.system(size: size, weight: .heavy).width(.compressed))
                        .tracking(-4)
                        .padding(.leading, -4)
                        .frame(height: font.capHeight, alignment: .bottom)
                        .offset(y: -font.descender)
                }
                .foregroundStyle(palette.text)
                .contentShape(Rectangle())
            }
            .buttonStyle(.quiet)
            .alignmentGuide(.top) { $0.height - baseline }
            .opacity(scrub == nil ? (reduceMotion ? reveal.numeral : 1) : 0.35)
            .offset(y: sunk)
            .visualEffect { content, proxy in
                content.offset(y: max(-proxy.frame(in: .scrollView).minY, 0) * 0.62)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Vibe Check \(score) von 100, \(Text(scene.weather.name))")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(.default, openScore)
        }
    }

    // MARK: Today

    private var front: Ridge { Ridge(terrain: scene.front, band: Self.band, base: Self.height - Self.plain, rise: reveal.front) }

    private var frontRidge: some View {
        front
            .fill(palette.ground)
            .overlay { if colorScheme == .dark { crest.stroke(palette.text.opacity(0.12), lineWidth: 0.5) } }
            .frame(height: Self.height)
            .opacity(reduceMotion ? reveal.front : 1)
            .allowsHitTesting(false)
            .accessibilityElement()
            .accessibilityHidden(!scene.isMeasured)
            .accessibilityLabel("Herzfrequenz über den Tag")
            .accessibilityValue(spokenValue)
            .accessibilityAdjustableAction { direction in
                let step = 900 / Terrain.span
                let current = scrub ?? scene.lived
                scrub = min(max(current + (direction == .increment ? step : -step), 0), scene.lived)
            }
    }

    private var crest: Ridge {
        var ridge = front
        ridge.isCrest = true
        return ridge
    }

    private func point(at fraction: Double) -> CGPoint {
        let height = Terrain.plainHeight + (scene.front.height(at: fraction) - Terrain.plainHeight) * reveal.front
        return CGPoint(x: fraction * width, y: Self.plain - Self.band * height)
    }

    /// Now. Ticks with every beat that arrives, hollow without a strap.
    @ViewBuilder private var marker: some View {
        let isToday = abs(scene.date(at: scene.lived).timeIntervalSinceNow) < 5400
        if isToday, scrub == nil {
            let spot = point(at: scene.lived)
            BeatDot(isLive: isLive, beat: beat)
                .position(x: min(max(spot.x, 8), width - 8), y: spot.y)
                .frame(width: width, height: Self.height)
                .opacity(reveal.front > 0.98 ? 1 : 0)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private var waymarks: some View {
        ForEach(moods) { mood in
            let fraction = scene.fraction(of: mood.date)
            if (0...1).contains(fraction) {
                let spot = point(at: fraction)
                VStack(spacing: 0) {
                    Circle().fill(palette.text).frame(width: 6, height: 6)
                    Rectangle().fill(palette.text).frame(width: 1.5, height: 12)
                }
                .position(x: spot.x, y: spot.y - 8)
                .frame(width: width, height: Self.height)
                .opacity(reveal.front)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
    }

    private var axis: some View {
        let calendar = Calendar.current
        let hours = (0...24).compactMap { offset -> (Double, Int)? in
            guard let hour = calendar.nextDate(after: scene.start.addingTimeInterval(Double(offset) * 3600 - 1),
                                               matching: DateComponents(minute: 0), matchingPolicy: .nextTime) else { return nil }
            let value = calendar.component(.hour, from: hour), fraction = scene.fraction(of: hour)
            return value % 6 == 0 && (0.03...0.97).contains(fraction) ? (fraction, value) : nil
        }
        return ZStack {
            if scene.isMeasured {
                ForEach(hours, id: \.0) { fraction, hour in
                    Text(String(format: "%02d", hour))
                        .font(.label).monospacedDigit()
                        .foregroundStyle(palette.secondary)
                        .position(x: fraction * width, y: Self.plain + 14)
                }
            }
        }
        .frame(width: width, height: Self.height)
        .opacity(reveal.front)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    // MARK: Scrubbing

    private func move(to x: CGFloat) {
        let fraction = min(max(x / max(width, 1), 0), scene.lived)
        if scrub == nil { withAnimation(.easeOut(duration: 0.15)) { scrub = fraction } } else { scrub = fraction }
    }

    private func readout(_ fraction: Double) -> some View {
        let spot = point(at: fraction)
        return ZStack(alignment: .top) {
            Rectangle().fill(palette.text)
                .frame(width: 1, height: max(spot.y - 138, 0))
                .position(x: spot.x, y: 138 + max(spot.y - 138, 0) / 2)
            Circle().fill(palette.text).frame(width: 9, height: 9).position(spot)
            Text(reading(at: fraction))
                .font(.readout)
                .foregroundStyle(palette.text)
                .contentTransition(.identity)
                .padding(.top, 110)
        }
        .frame(width: width, height: Self.height)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func reading(at fraction: Double) -> String {
        let date = scene.date(at: fraction)
        var parts = [date.formatted(date: .omitted, time: .shortened)]
        if let rate = day.curve.rate(at: date) { parts.append("\(rate) bpm") } else { parts.append(String(localized: "keine Daten")) }
        if let stage = day.night?.stage(at: date) { parts.append(String(localized: stage.name)) }
        return parts.joined(separator: " · ")
    }

    private var spokenValue: String { reading(at: scrub ?? scene.lived) }

    private var scrubbedHour: Int? { scrub.map { Calendar.current.component(.hour, from: scene.date(at: $0)) } }

    /// Falling asleep, waking up, workouts and notes are felt while passing them.
    private var scrubbedEvent: Int? {
        guard let scrub else { return nil }
        var events = moods.map(\.date) + day.activities.map(\.start)
        if let night = day.night { events += [night.end] }
        return events.firstIndex { abs(scene.fraction(of: $0) - scrub) < 0.006 }
    }
}

/// A dot that moves two points with every real beat.
struct BeatDot: View {
    var isLive: Bool
    var beat: Date?
    var size: CGFloat = 11
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let moves = isLive && !reduceMotion
        Circle()
            .fill(isLive ? palette.accent : palette.ground)
            .stroke(isLive ? palette.ground : palette.accent, lineWidth: 2)
            .frame(width: size, height: size)
            .keyframeAnimator(initialValue: 0.0, trigger: beat) { dot, lift in
                dot.offset(y: moves ? -lift : 0).scaleEffect(moves ? 1 + lift * 0.06 : 1)
            } keyframes: { _ in
                CubicKeyframe(2, duration: 0.09)
                SpringKeyframe(0, duration: 0.4, spring: .snappy)
            }
    }
}

extension ButtonStyle where Self == QuietButtonStyle {
    static var quiet: QuietButtonStyle { QuietButtonStyle() }
}

struct QuietButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.55 : 1)
            .animation(.easeOut(duration: configuration.isPressed ? 0.05 : 0.25), value: configuration.isPressed)
    }
}

extension Night {
    nonisolated func stage(at date: Date) -> Stage? { spans.first { date >= $0.start && date < $0.end }?.stage }
}

extension Stage {
    nonisolated var name: LocalizedStringResource {
        switch self {
        case .awake: "Wach"
        case .rem: "REM"
        case .light: "Leicht"
        case .deep: "Tief"
        }
    }
}
