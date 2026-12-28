import Foundation

/// Turns samples and minutes into a finished day.
nonisolated enum DayBuilder {
    struct Body: Sendable, Codable, Equatable {
        var maximumRate = 190.0
    }

    /// Samples of the search window for the night that belongs to `key`: noon before until 2 pm.
    static func nightWindow(_ key: DayKey) -> Range<Int> {
        let midnight = key.date.timeIntervalSince1970
        return Int(midnight - 12 * 3600)..<Int(midnight + 14 * 3600)
    }

    static func build(_ key: DayKey, samples: [Sample], minutes: [Minute], nextNight: Date?, baseline: [VibeCheck.Night],
                      previous: Day?, body: Body, now: Date) -> Day {
        var day = Day(key: key)
        day.baselineNights = baseline.count

        // Once per-second data has expired, the night that was derived from it stays.
        if let night = SleepAnalysis.night(in: samples) {
            day.night = night
            let range = Int(night.start.timeIntervalSince1970)..<Int(night.end.timeIntervalSince1970)
            let asleep = samples[(samples.firstIndex { $0.time >= range.lowerBound } ?? 0)..<(samples.firstIndex { $0.time >= range.upperBound } ?? samples.count)]
            let windows = Dictionary(grouping: asleep) { $0.time / 300 }.values.map { $0.flatMap(\.rr) }
            day.hrv = Statistics.mean(windows.compactMap(Vitals.rmssd))
            day.respiration = Statistics.median(windows.compactMap(Vitals.respiration))
            day.restingRate = Vitals.restingRate(asleep)
        } else if let previous {
            day.night = previous.night
            day.hrv = previous.hrv
            day.respiration = previous.respiration
            day.restingRate = previous.restingRate
        }

        if let night = day.night, let hrv = day.hrv, let resting = day.restingRate {
            let result = VibeCheck.evaluate(.init(hrv: hrv, restingRate: resting, minutesAsleep: night.minutesAsleep), baseline: baseline)
            day.score = result.score
            day.factors = result.factors
        }

        let begin = day.night?.start ?? key.date
        let end = min(nextNight ?? begin.addingTimeInterval(86400), begin.addingTimeInterval(86400), now)
        day.curve = curve(minutes, from: begin, to: end)

        let awake = (day.night?.end ?? key.date).timeIntervalSince1970
        let active = minutes.filter { Double($0.time) >= awake && Double($0.time) < end.timeIntervalSince1970 }
        if active.count >= 10 {
            let resting = day.restingRate ?? 60
            let maximum = max(body.maximumRate, Double(active.map(\.high).max() ?? 0))
            let impulses = active.map { Load.impulse(Load.reserve($0.rate, resting: resting, maximum: maximum)) }
            day.strain = Load.strain(impulses.reduce(0, +))
            day.zones = active.reduce(into: Array(repeating: 0, count: 5)) { zones, minute in
                if let zone = Load.zone(minute.rate, maximum: maximum) { zones[zone] += 1 }
            }
            day.activities = activities(active, resting: resting, maximum: maximum)
            day.maximumRate = Int(maximum)
        }
        return day
    }

    /// Ten-minute medians on a five-minute grid: calm enough to be a landscape, true enough to be a chart.
    static func curve(_ minutes: [Minute], from start: Date, to end: Date) -> Curve {
        guard end > start else { return Curve() }
        let origin = Int(start.timeIntervalSince1970)
        let step = Int(Curve.step)
        var buckets: [Int: [Double]] = [:]
        for minute in minutes { buckets[(minute.time - origin).floorDivided(by: step), default: []].append(minute.rate) }
        let count = Int((end.timeIntervalSince(start) / Curve.step).rounded(.up))
        let values = (0..<count).map { index -> UInt8 in
            guard buckets[index] != nil || buckets[index + 1] != nil && buckets[index - 1] != nil else { return 0 }
            let around = (buckets[index] ?? []) + (buckets[index + 1] ?? [])
            return UInt8(clamping: Int((Statistics.median(around) ?? 0).rounded()))
        }
        return Curve(start: start, values: values)
    }

    /// At least ten minutes above half the heart-rate reserve; pauses up to five minutes belong to it.
    private static func activities(_ minutes: [Minute], resting: Double, maximum: Double) -> [Activity] {
        var groups: [[Minute]] = []
        for minute in minutes where Load.reserve(minute.rate, resting: resting, maximum: maximum) >= 0.45 {
            if let last = groups.last?.last, minute.time - last.time <= 5 * 60 { groups[groups.count - 1].append(minute) } else {
                groups.append([minute])
            }
        }
        return groups.filter { $0.count >= 10 }.map { group in
            let impulse = group.reduce(0) { $0 + Load.impulse(Load.reserve($1.rate, resting: resting, maximum: maximum)) }
            return Activity(start: Date(timeIntervalSince1970: Double(group.first!.time)),
                            end: Date(timeIntervalSince1970: Double(group.last!.time + 60)),
                            averageRate: Int(Statistics.mean(group.map(\.rate))!.rounded()),
                            maximumRate: group.map(\.high).max()!, strain: Load.strain(impulse))
        }
    }
}

extension Int {
    nonisolated func floorDivided(by divisor: Int) -> Int { Int((Double(self) / Double(divisor)).rounded(.down)) }
}
