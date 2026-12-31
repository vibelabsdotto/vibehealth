import Foundation

/// A calendar day in the user's time zone, written as `2026-12-28`.
nonisolated struct DayKey: Hashable, Comparable, Sendable, Codable, CustomStringConvertible {
    let description: String

    init(_ date: Date, calendar: Calendar = .current) {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        description = String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
    }

    init(string: String) { description = string }
    init(from decoder: Decoder) throws { description = try decoder.singleValueContainer().decode(String.self) }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(description)
    }

    static var today: DayKey { DayKey(.now) }
    static func < (lhs: DayKey, rhs: DayKey) -> Bool { lhs.description < rhs.description }

    /// Midnight at the start of the day.
    var date: Date {
        let parts = description.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return .distantPast }
        return Calendar.current.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])) ?? .distantPast
    }

    func advanced(by days: Int) -> DayKey {
        DayKey(Calendar.current.date(byAdding: .day, value: days, to: date)!)
    }
}

/// Everything known about one day. A day begins when you fall asleep the evening before.
nonisolated struct Day: Codable, Sendable, Identifiable, Equatable {
    enum Origin: String, Codable, Sendable {
        case strap
        /// Daily values from the WHOOP account. No heart-rate curve and no sleep phases over time.
        case whoop
    }
    var key: DayKey
    var origin = Origin.strap
    /// Recovery in percent. Missing until there is a personal baseline.
    var score: Int?
    var night: Night?
    /// Set when you corrected the night yourself. Every calculation then keeps to these times.
    var sleepEdit: SleepEdit?
    var naps: [Nap]?
    var hrv: Double?
    var restingRate: Double?
    var respiration: Double?
    /// Blood oxygen in percent, from the WHOOP account or as the strap puts it.
    var spo2: Double?
    /// Skin temperature at night in °C, from the WHOOP account.
    var skinTemperature: Double?
    /// The strap's own sensor reading at night. Only comparable with itself.
    var skinRaw: Double?
    /// Difference to your usual nights in °C.
    var skinDeviation: Double?
    var sleepNeed: SleepNeed?
    /// Sleep performance and consistency in percent.
    var sleepPerformance: Double?
    var consistency: Double?
    var strain: Double?
    /// Whole-day energy in kcal.
    var energy: Double?
    var steps: Int?
    /// What the two counters say on their own. `steps` is what becomes of them.
    var bandSteps: Int?
    var phoneSteps: Int?
    /// The strap takes other movements of the wrist for steps, too: 247 for 200 that were counted aloud.
    static let stepsPerStep = 1.21
    /// 0 is calm, 3 is high. Average of the waking hours.
    var stress: Double?
    var averageRate: Double?
    var peakRate: Int?
    /// Minutes in heart-rate zones 1–5.
    var zones: [Int] = []
    var activities: [Activity] = []
    var factors: [Factor] = []
    /// Nights the baseline is made of.
    var baselineNights = 0
    var curve = Curve()
    var maximumRate: Int?

    var id: DayKey { key }
    var isEmpty: Bool { night == nil && curve.isEmpty && strain == nil }
    var minutesNapped: Double { naps?.reduce(0) { $0 + $1.minutes } ?? 0 }

    mutating func editSleep(from start: Date, to end: Date) {
        sleepEdit = SleepEdit(start: start, end: end, before: sleepEdit == nil ? night : sleepEdit?.before)
    }

    /// Back to what the strap says. With its seconds at hand the night is worked out anew afterwards.
    mutating func undoSleepEdit() {
        guard let edit = sleepEdit else { return }
        sleepEdit = nil
        night = edit.before
        guard night == nil else { return }
        (hrv, restingRate, respiration, spo2, skinRaw, skinDeviation) = (nil, nil, nil, nil, nil, nil)
        (sleepNeed, sleepPerformance, consistency, naps) = (nil, nil, nil, nil)
    }

    /// Against steps counted by hand the strap was a good fifth too high (OpenStrap, 2026). The iPhone misses every step without it.
    /// So the strap is brought down first, and then the higher count is the truer one.
    mutating func countSteps(band: Int? = nil, phone: Int? = nil) {
        // Until now the iPhone was the only source.
        if bandSteps == nil, phoneSteps == nil { phoneSteps = steps }
        if let band { bandSteps = band }
        if let phone { phoneSteps = phone }
        steps = [bandSteps.map { Int((Double($0) / Self.stepsPerStep).rounded()) }, phoneSteps].compactMap(\.self).max()
    }
}

/// Minutes of sleep the night should have had.
nonisolated struct SleepNeed: Codable, Sendable, Equatable {
    var base: Double
    var debt: Double
    var strain: Double
    var total: Double { base + debt + strain }
}

nonisolated struct Factor: Codable, Sendable, Equatable, Identifiable {
    enum Kind: String, Codable, Sendable, CaseIterable { case hrv, restingRate, sleep }
    var kind: Kind
    var value: Double
    var usual: ClosedRange<Double>
    /// Signed pull on the score, in standard deviations times weight. Positive is good.
    var effect: Double
    var id: Kind { kind }
}

nonisolated enum Stage: Int, Codable, Sendable, CaseIterable { case awake, rem, light, deep }

nonisolated struct StageSpan: Codable, Sendable, Equatable {
    var stage: Stage
    var start: Date
    var end: Date
    var minutes: Double { end.timeIntervalSince(start) / 60 }
}

nonisolated struct Night: Codable, Sendable, Equatable {
    var start: Date
    var end: Date
    /// Covers `start...end` without gaps.
    var spans: [StageSpan]
    /// False when the strap delivered motion only. Then `light` just means asleep.
    var hasStages: Bool
    /// Minutes per stage in the order of `Stage`, for nights that came without `spans`.
    var totals: [Double]?
    /// Times awake in between, counted by WHOOP for nights without `spans`.
    var wakeups: Int?

    var minutesInBed: Double { end.timeIntervalSince(start) / 60 }
    var minutesAsleep: Double { Stage.allCases.filter { $0 != .awake }.reduce(0) { $0 + minutes(in: $1) } }
    var efficiency: Double { minutesInBed > 0 ? min(minutesAsleep / minutesInBed, 1) : 0 }
    /// Deep and REM sleep.
    var restorative: Double { minutes(in: .deep) + minutes(in: .rem) }
    /// Nobody remembers turning over for a minute, and WHOOP does not count it either.
    var disturbances: Int { wakeups ?? spans.dropFirst().dropLast().count { $0.stage == .awake && $0.minutes > 1 } }
    func minutes(in stage: Stage) -> Double {
        if let totals, totals.indices.contains(stage.rawValue) { return totals[stage.rawValue] }
        return spans.filter { $0.stage == stage }.reduce(0) { $0 + $1.minutes }
    }
}

nonisolated extension Night {
    /// The same night between other times. What it did not know about counts as light sleep.
    func cut(from start: Date, to end: Date) -> Night {
        var cut = spans.compactMap { span -> StageSpan? in
            let from = max(span.start, start), to = min(span.end, end)
            return from < to ? StageSpan(stage: span.stage, start: from, end: to) : nil
        }
        guard let first = cut.first, let last = cut.last else {
            return Night(start: start, end: end, spans: [StageSpan(stage: .light, start: start, end: end)], hasStages: false)
        }
        // You said you were asleep at both ends.
        if first.stage == .awake || first.stage == .light { cut[0] = StageSpan(stage: .light, start: start, end: first.end) } else if first.start > start {
            cut.insert(StageSpan(stage: .light, start: start, end: first.start), at: 0)
        }
        if last.stage == .awake || last.stage == .light { cut[cut.count - 1] = StageSpan(stage: .light, start: cut[cut.count - 1].start, end: end) } else if last.end < end {
            cut.append(StageSpan(stage: .light, start: last.end, end: end))
        }
        return Night(start: start, end: end, spans: cut, hasStages: hasStages)
    }
}

/// When you slept, in your own words.
nonisolated struct SleepEdit: Codable, Sendable, Equatable {
    var start: Date
    var end: Date
    /// The night as it was before the first correction. The way back once its seconds are gone.
    var before: Night?

    static let length = 30.0...960.0

    /// Two times of day as the night of `key`: from noon on it is the evening before, and you wake up at the next chance.
    static func dates(on key: DayKey, asleep: Date, awake: Date, calendar: Calendar = .current) -> Range<Date> {
        let bed = calendar.dateComponents([.hour, .minute], from: asleep), wake = calendar.dateComponents([.hour, .minute], from: awake)
        let day = (bed.hour ?? 0) >= 12 ? key.advanced(by: -1) : key
        let start = calendar.date(bySettingHour: bed.hour ?? 0, minute: bed.minute ?? 0, second: 0, of: day.date) ?? day.date
        return start..<(calendar.nextDate(after: start, matching: wake, matchingPolicy: .nextTime) ?? start)
    }
}

/// Sleep during the day.
nonisolated struct Nap: Codable, Sendable, Equatable, Identifiable {
    var start: Date
    var end: Date
    var minutes: Double { end.timeIntervalSince(start) / 60 }
    var id: Date { start }
}

nonisolated struct Activity: Codable, Sendable, Equatable, Identifiable {
    var start: Date
    var end: Date
    var averageRate: Int
    var maximumRate: Int
    var strain: Double
    /// WHOOP's own word for it, only on days from the WHOOP account.
    var name: String?
    var id: Date { start }

    func overlaps(_ other: Activity) -> Bool { start < other.end && end > other.start }

    /// By its name, or else by how much of the pulse came from walking.
    func symbol(in curve: Curve) -> String {
        switch name {
        case "running": return "figure.run"
        case "walking": return "figure.walk"
        case "hiking-rucking": return "figure.hiking"
        case "cycling": return "figure.outdoor.cycle"
        case "weightlifting": return "figure.strengthtraining.traditional"
        case "hiit": return "figure.highintensity.intervaltraining"
        case "swimming": return "figure.pool.swim"
        case "yoga": return "figure.yoga"
        case "soccer": return "figure.indoor.soccer"
        case "tennis": return "figure.tennis"
        case "commuting": return "tram.fill"
        default: break
        }
        guard let walking = curve.walking else { return "figure.run" }
        let first = Int(start.timeIntervalSince(curve.start) / Curve.step), last = Int(end.timeIntervalSince(curve.start) / Curve.step)
        let beats = walking.indices.filter { (first...max(first, last)).contains($0) }.map { Double(walking[$0]) }
        return switch Statistics.mean(beats) ?? 0 { case 36...: "figure.run"; case 9...: "figure.walk"; default: "figure.mixed.cardio" }
    }
}

/// Heart rate on a fixed grid. Zero marks a gap, so gaps stay visible.
nonisolated struct Curve: Codable, Sendable, Equatable {
    static let step: TimeInterval = 300
    var start = Date.distantPast
    var values: [UInt8] = []
    /// The part of each value that comes from walking. Missing without a step counter.
    var walking: [UInt8]?

    var isEmpty: Bool { !values.contains { $0 > 0 } }
    /// Enough to draw a day. A few stray minutes say nothing about it.
    var tellsADay: Bool { values.count { $0 > 0 } >= 6 }
    var end: Date { start.addingTimeInterval(Double(values.count) * Self.step) }

    func rate(at date: Date) -> Int? {
        let index = Int(date.timeIntervalSince(start) / Self.step)
        guard values.indices.contains(index), values[index] > 0 else { return nil }
        return Int(values[index])
    }

    func date(at fraction: Double) -> Date { start.addingTimeInterval(fraction * end.timeIntervalSince(start)) }
    var range: ClosedRange<Int>? {
        let known = values.filter { $0 > 0 }
        guard let low = known.min(), let high = known.max() else { return nil }
        return Int(low)...Int(high)
    }
}

nonisolated extension Day {
    /// Lowest to highest pulse of the day. The curve is made of averages, so its top lies below the highest single value.
    var pulseRange: ClosedRange<Int>? { curve.range.map { $0.lowerBound...max($0.upperBound, peakRate ?? 0) } }
    /// Strain as it stands on the screen. Comparisons use this, or 12.7 would already count as 13.
    var shownStrain: Double? { strain.map { ($0 * 10).rounded() / 10 } }
}

nonisolated struct Mood: Codable, Sendable, Equatable, Identifiable {
    var id = UUID()
    var date = Date.now
    /// 0 is heavy, 1 is light.
    var lightness: Double
    /// 0 is calm, 1 is wired.
    var tension: Double
    var note = ""
    /// Up to three things you are grateful for.
    var gratitude: [String] = []
    var deleted = false
    var updated = Date.now
}

nonisolated extension Mood {
    /// Entries from before gratitude existed do not carry it.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(id: try values.decode(UUID.self, forKey: .id), date: try values.decode(Date.self, forKey: .date),
                  lightness: try values.decode(Double.self, forKey: .lightness), tension: try values.decode(Double.self, forKey: .tension),
                  note: try values.decodeIfPresent(String.self, forKey: .note) ?? "", gratitude: try values.decodeIfPresent([String].self, forKey: .gratitude) ?? [],
                  deleted: try values.decodeIfPresent(Bool.self, forKey: .deleted) ?? false, updated: try values.decode(Date.self, forKey: .updated))
    }
}

/// Minute averages. Kept forever, the per-second samples are not.
nonisolated struct Minute: Sendable, Equatable {
    var time: Int
    var rate: Double
    var low: Int
    var high: Int
    /// Where the strap's step counter stood.
    var steps: Int?
}

/// Dates travel and rest as Unix seconds.
nonisolated enum Coding {
    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        encoder.dateEncodingStrategy = .secondsSince1970
        return encoder
    }()
    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return decoder
    }()
}
