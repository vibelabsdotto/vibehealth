import Foundation

/// The daily score. Compares last night with your own recent nights, never with other people.
nonisolated enum VibeCheck {
    static let nightsNeeded = 4

    struct Night: Sendable {
        var hrv: Double
        var restingRate: Double
        var minutesAsleep: Double
    }

    struct Result: Sendable {
        var score: Int?
        var factors: [Factor]
    }

    /// HRV counts half, resting heart rate and sleep a quarter each.
    static func evaluate(_ night: Night, baseline: [Night]) -> Result {
        guard baseline.count >= nightsNeeded else { return Result(score: nil, factors: []) }
        // HRV is log-normal, so it is compared on a log scale (Plews et al., 2013).
        let hrv = deviation(log(night.hrv), in: baseline.map { log($0.hrv) }, floor: 0.12)
        let resting = deviation(night.restingRate, in: baseline.map(\.restingRate), floor: 1.5)
        let need = sleepNeed(baseline.map(\.minutesAsleep))
        let sleep = (night.minutesAsleep - need) / 60

        let factors = [
            Factor(kind: .hrv, value: night.hrv, usual: exp(hrv.mean - hrv.spread)...exp(hrv.mean + hrv.spread),
                   effect: 0.5 * hrv.z),
            Factor(kind: .restingRate, value: night.restingRate,
                   usual: (resting.mean - resting.spread)...(resting.mean + resting.spread), effect: -0.25 * resting.z),
            Factor(kind: .sleep, value: night.minutesAsleep, usual: (need - 45)...(need + 45),
                   effect: 0.25 * min(max(sleep, -3), 1)),
        ]
        let pull = factors.reduce(0) { $0 + $1.effect }
        // An entirely ordinary night lands at 62.
        let score = 100 / (1 + exp(-(1.5 * pull + 0.5)))
        return Result(score: Int(score.rounded()), factors: factors.sorted { abs($0.effect) > abs($1.effect) })
    }

    /// Eight hours, moved gently towards what you usually sleep.
    static func sleepNeed(_ recent: [Double]) -> Double {
        guard let mean = Statistics.mean(recent) else { return 480 }
        return min(max(0.7 * 480 + 0.3 * mean, 420), 540)
    }

    private static func deviation(_ value: Double, in values: [Double], floor: Double) -> (z: Double, mean: Double, spread: Double) {
        let mean = Statistics.mean(values) ?? value
        let spread = max(Statistics.deviation(values) ?? floor, floor)
        return (min(max((value - mean) / spread, -3), 3), mean, spread)
    }
}
