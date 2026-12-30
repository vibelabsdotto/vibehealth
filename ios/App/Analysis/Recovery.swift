import Foundation

/// Recovery in percent. Compares last night with your own recent nights, never with other people.
nonisolated enum Recovery {
    static let nightsNeeded = 4

    struct Night: Sendable {
        var hrv: Double
        var restingRate: Double
        var minutesAsleep: Double
        var minutesNeeded: Double = 480
    }

    struct Result: Sendable {
        var score: Int?
        var factors: [Factor]
    }

    /// Own formula. The weights were fitted against nights with a known WHOOP recovery and land
    /// about six points away from it on average. HRV decides most of it, as it does there.
    static func evaluate(_ night: Night, baseline: [Night]) -> Result {
        guard baseline.count >= nightsNeeded else { return Result(score: nil, factors: []) }
        // HRV is log-normal, so it is compared on a log scale (Plews et al., 2013).
        let hrv = deviation(log(night.hrv), in: baseline.map { log($0.hrv) }, floor: 0.06)
        let resting = deviation(night.restingRate, in: baseline.map(\.restingRate), floor: 1.5)
        let sleep = min(night.minutesAsleep / max(night.minutesNeeded, 1), 1)
        let usualSleep = min(Statistics.mean(baseline.map { min($0.minutesAsleep / max($0.minutesNeeded, 1), 1) }) ?? 0.85, 1)

        let factors = [
            Factor(kind: .hrv, value: night.hrv, usual: exp(hrv.mean - hrv.spread)...exp(hrv.mean + hrv.spread), effect: hrv.z),
            Factor(kind: .restingRate, value: night.restingRate,
                   usual: (resting.mean - resting.spread)...(resting.mean + resting.spread), effect: -0.1 * resting.z),
            Factor(kind: .sleep, value: night.minutesAsleep, usual: (night.minutesNeeded * 0.85)...night.minutesNeeded,
                   effect: 1.6 * (sleep - usualSleep)),
        ]
        let score = 100 / (1 + exp(0.1 - hrv.z + 0.1 * resting.z - 0.9 * sleep))
        return Result(score: min(max(Int(score.rounded()), 1), 99), factors: factors.sorted { abs($0.effect) > abs($1.effect) })
    }

    private static func deviation(_ value: Double, in values: [Double], floor: Double) -> (z: Double, mean: Double, spread: Double) {
        let mean = Statistics.mean(values) ?? value
        let spread = max(Statistics.deviation(values) ?? floor, floor)
        return (min(max((value - mean) / spread, -3), 3), mean, spread)
    }
}

nonisolated enum SleepPlan {
    /// Eight hours, moved gently towards what you usually sleep.
    static func base(_ recent: [Double]) -> Double {
        guard let mean = Statistics.mean(recent) else { return 480 }
        return min(max(0.7 * 480 + 0.3 * mean, 420), 540)
    }

    /// What the body asks for after yesterday: missing sleep comes back at about three quarters unless a nap made up for it, hard days add up to an hour and a half.
    static func need(base: Double, yesterday: Day?) -> SleepNeed {
        let missing = yesterday.flatMap { day in day.night.map { max((day.sleepNeed?.total ?? base) - $0.minutesAsleep - day.minutesNapped, 0) } } ?? 0
        let strain = yesterday?.strain ?? 0
        return SleepNeed(base: base, debt: min(0.73 * missing, 120), strain: min(0.0104 * strain * strain * strain, 90))
    }

    /// What the coming night should look like: enough sleep before the time you usually wake up.
    struct Tonight: Sendable, Equatable {
        /// Minutes of sleep.
        var need: Double
        var lightsOut: Date
        var wake: Date
    }

    static func tonight(after day: Day, recent: [Day]) -> Tonight? {
        let days = [day] + recent.prefix(29), nights = days.prefix(14).compactMap(\.night)
        guard nights.count >= 3 else { return nil }
        let need = need(base: base(days.compactMap { $0.night?.minutesAsleep }), yesterday: day).total
        // Counted from noon, so that waking up before and after midnight are not a day apart.
        let calendar = Calendar.current
        let wakes = nights.map { night in
            let time = calendar.dateComponents([.hour, .minute], from: night.end)
            return Double(((time.hour ?? 0) * 60 + (time.minute ?? 0) + 720) % 1440)
        }
        guard let middle = Statistics.median(wakes) else { return nil }
        let minutes = (Int(middle) + 720) % 1440
        guard let wake = calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: day.key.advanced(by: 1).date) else { return nil }
        let exact = wake.addingTimeInterval(-need * 60).timeIntervalSince1970
        return Tonight(need: need, lightsOut: Date(timeIntervalSince1970: (exact / 300).rounded(.down) * 300), wake: wake)
    }

    /// How closely bed and wake times match the nights before, in percent.
    static func consistency(_ night: Night, before: [Night]) -> Double? {
        guard before.count >= 3 else { return nil }
        func shift(_ date: Date, _ other: Date) -> Double {
            let minutes = date.timeIntervalSince(other) / 60
            return abs(minutes - (minutes / 1440).rounded() * 1440)
        }
        let shifts = before.map { (shift(night.start, $0.start) + shift(night.end, $0.end)) / 2 }
        return min(max(100 - (Statistics.mean(shifts) ?? 0) * 0.35, 0), 100)
    }
}
