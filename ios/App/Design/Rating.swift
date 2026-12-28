import SwiftUI

/// How a value compares with your own last 30 days, and whether that is good news.
nonisolated struct Rating: Equatable, Sendable {
    enum Verdict: Sendable { case better, usual, worse, higher, lower, unusuallyHigh, unusuallyLow }
    var verdict: Verdict
    var average: Double
    var usual: ClosedRange<Double>?
    var isAbove: Bool
    var yesterday: Double?
    /// Its own words, where usual is not the measure.
    var name: String?

    var tint: Color {
        switch verdict {
        case .better: Color(hex: 0x2CE66B)
        case .worse, .unusuallyHigh, .unusuallyLow: Color(hex: 0xFF8A3D)
        case .usual, .higher, .lower: .muted
        }
    }

    /// For large type, where grey would look switched off.
    var figureTint: Color { tint == .muted ? .ink : tint }
    /// For a dot at the end of a line.
    var dotTint: Color { tint == .muted ? Color(hex: 0xC7C7CC) : tint }

    var words: String {
        if let name { return name }
        return switch verdict {
        case .better: String(localized: "Besser als sonst")
        case .usual: String(localized: "Wie sonst")
        case .worse: String(localized: "Schlechter als sonst")
        case .higher: String(localized: "Höher als sonst")
        case .lower: String(localized: "Niedriger als sonst")
        case .unusuallyHigh: String(localized: "Auffällig hoch")
        case .unusuallyLow: String(localized: "Auffällig niedrig")
        }
    }

    /// Where the long words leave no room for the number they are about.
    var shortWords: String {
        if let name { return name }
        return switch verdict {
        case .better: String(localized: "Besser")
        case .worse: String(localized: "Schlechter")
        case .higher: String(localized: "Höher")
        case .lower: String(localized: "Niedriger")
        case .usual, .unusuallyHigh, .unusuallyLow: words
        }
    }

    var symbol: String { name != nil && verdict == .better ? "checkmark" : verdict == .usual ? "equal" : isAbove ? "arrowtriangle.up.fill" : "arrowtriangle.down.fill" }
}

nonisolated extension Metric {
    /// Which way is good. `calm` values should simply stay where they are, `open` ones are neither good nor bad.
    enum Goal { case up, down, calm, open }
    var goal: Goal {
        switch self {
        case .recovery, .hrv, .spo2, .vo2max, .sleep, .performance, .deep, .rem, .efficiency, .consistency, .steps: .up
        case .resting, .disturbances, .debt, .stress: .down
        case .respiration, .skin: .calm
        case .average, .peak, .strain, .energy: .open
        }
    }

    func verdict(_ value: Double, usual: ClosedRange<Double>) -> Rating.Verdict {
        guard !usual.contains(value) else { return .usual }
        let isAbove = value > usual.upperBound
        return switch goal {
        case .up: isAbove ? .better : .worse
        case .down: isAbove ? .worse : .better
        case .calm: isAbove ? .unusuallyHigh : .unusuallyLow
        case .open: isAbove ? .higher : .lower
        }
    }

    /// As precise as it is shown, so that no difference appears between two equal numbers.
    func shown(_ value: Double) -> Double {
        switch self {
        case .respiration, .strain, .stress, .skin: (value * 10).rounded() / 10
        default: value.rounded()
        }
    }

    /// With its unit, for running text.
    func full(_ value: Double) -> String {
        switch unit {
        case "%": String(localized: "\(text(value)) %")
        case let unit?: "\(text(value)) \(unit)"
        case nil: text(value)
        }
    }

    /// Two percentages are points apart.
    var step: String? { unit == "%" ? String(localized: "Pkt.") : unit }

    /// The distance in the unit of the metric, always with its sign.
    func difference(_ value: Double) -> String {
        let shown = text(abs(value)).replacingOccurrences(of: "+", with: "")
        guard shown.contains(where: { $0.isNumber && $0 != "0" }) else { return "±0" }
        return (value > 0 ? "+" : "−") + shown
    }
}

extension AppModel {
    func rating(_ metric: Metric, _ key: DayKey) -> Rating? {
        guard let value = value(metric, key), let usual = usual(metric, before: key),
              let average = Statistics.mean((1...30).compactMap { self.value(metric, key.advanced(by: -$0)) }) else { return nil }
        // A steady value leaves its narrow range by a hair. Under 3 % nobody would notice.
        // Neither would anyone see why a value on the edge of its range should be outside.
        let isClose = abs(metric.shown(value) - metric.shown(average)) < 0.03 * abs(average)
            || (metric.shown(usual.lowerBound)...metric.shown(usual.upperBound)).contains(metric.shown(value))
        return Rating(verdict: isClose ? .usual : metric.verdict(value, usual: usual), average: average, usual: usual, isAbove: value > average, yesterday: self.value(metric, key.advanced(by: -1)))
    }
}

/// Arrow for the direction, colour for good or bad.
struct RatingLabel: View {
    var rating: Rating
    var metric: Metric
    var hasAverage = true
    /// Shows what the words are based on instead of the average.
    var hasRange = false

    private var reference: String? {
        if hasRange, let usual = rating.usual { return String(localized: "üblich \(metric.text(usual.lowerBound))–\(metric.text(usual.upperBound)) h") }
        // The skin value already is the distance to the average.
        return hasAverage && metric != .skin ? "Ø \(metric.unit == "h" ? metric.full(rating.average) : metric.text(rating.average))" : nil
    }

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: rating.symbol).font(.system(size: 8, weight: .heavy)).frame(width: 10)
            // The average gives way before the words are cut.
            ViewThatFits(in: .horizontal) {
                if let reference {
                    line(rating.words, reference)
                    line(rating.shortWords, reference)
                }
                Text(rating.words)
            }
        }
        .font(.footnote.weight(.medium)).monospacedDigit().foregroundStyle(rating.tint)
        .lineLimit(1).minimumScaleFactor(0.65)
    }

    private func line(_ words: String, _ reference: String) -> some View {
        HStack(spacing: 6) {
            Text(words)
            Text(reference).foregroundStyle(Color.muted).fontWeight(.regular)
        }
    }
}

/// Against your average and against the day before, side by side.
struct ComparisonCard: View {
    let model: AppModel
    var metric: Metric
    var key: DayKey

    var body: some View {
        // The skin value already is the distance to the average.
        if let value = model.value(metric, key), let rating = model.rating(metric, key), metric != .skin || rating.yesterday != nil {
            Card {
                HStack(alignment: .top, spacing: 16) {
                    if metric != .skin {
                        side("Zu deinem Schnitt", metric.shown(value) - metric.shown(rating.average), base: String(localized: "Ø 30 Tage davor \(metric.full(rating.average))"), tint: rating.figureTint)
                    }
                    if let yesterday = rating.yesterday {
                        if metric != .skin { Rectangle().fill(Color.hairline).frame(width: 1) }
                        side("Zum Tag davor", metric.shown(value) - metric.shown(yesterday), base: String(localized: "davor \(metric.full(yesterday))"), tint: tint(metric.shown(value) - metric.shown(yesterday), average: rating.average))
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func side(_ title: LocalizedStringKey, _ difference: Double, base: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.cardTitle).foregroundStyle(Color.muted)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(metric.difference(difference)).font(.cardNumber)
                if let unit = metric.step { Text(unit).font(.subheadline.weight(.medium)) }
            }
            .foregroundStyle(tint).lineLimit(1).minimumScaleFactor(0.7)
            Text(base).font(.footnote).monospacedDigit().foregroundStyle(Color.muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    /// A small step from one day to the next is neither good nor bad.
    private func tint(_ difference: Double, average: Double) -> Color {
        guard abs(difference) >= 0.05 * abs(average) else { return .ink }
        return switch metric.goal {
        case .up: Color(hex: difference > 0 ? 0x2CE66B : 0xFF8A3D)
        case .down: Color(hex: difference < 0 ? 0x2CE66B : 0xFF8A3D)
        case .calm, .open: .ink
        }
    }
}
