import Foundation

/// Turns samples and minutes into a finished day.
nonisolated enum DayBuilder {
    struct Body: Sendable, Codable, Equatable {
        enum Sex: String, Codable, Sendable { case female, male }
        var maximumRate = 190.0
        /// Needed for energy only.
        var weight: Double?
        var height: Double?
        var birthYear: Int?
        var sex: Sex?
        /// True once the maximum was entered or measured, not just assumed.
        var isMaximumKnown = false
    }

    /// Samples of the search window for the night that belongs to `key`: noon before until 2 pm.
    static func nightWindow(_ key: DayKey) -> Range<Int> {
        let midnight = key.date.timeIntervalSince1970
        return Int(midnight - 12 * 3600)..<Int(midnight + 14 * 3600)
    }

    /// Everything of a day in which it could have been asleep: the night, a night set by hand that ends later, and naps until the evening.
    static func sleepWindow(_ day: Day) -> Range<Int> {
        let night = nightWindow(day.key), evening = Int(day.key.date.timeIntervalSince1970) + 21 * 3600
        guard let edit = day.sleepEdit else { return night.lowerBound..<evening }
        return min(night.lowerBound, Int(edit.start.timeIntervalSince1970))..<max(evening, Int(edit.end.timeIntervalSince1970))
    }

    /// Fills in the night. Once per-second data has expired, whatever was derived from it stays.
    static func addNight(to day: inout Day, samples: [Sample]) {
        if let edit = day.sleepEdit {
            day.origin = .strap
            guard let night = SleepAnalysis.night(in: samples, from: edit.start, to: edit.end) else {
                // Nothing was measured then, or its seconds are gone. The times still count.
                day.night = (edit.before ?? Night(start: edit.start, end: edit.start, spans: [], hasStages: false)).cut(from: edit.start, to: edit.end)
                return
            }
            return fill(&day, night, samples)
        }
        guard let night = SleepAnalysis.night(in: samples) else { return }
        // While history arrives, or when the strap went on late, only part of a night is known.
        if day.origin == .whoop, !night.outweighs(day.night) { return }
        fill(&day, night, samples)
    }

    private static func fill(_ day: inout Day, _ night: Night, _ samples: [Sample]) {
        let first = samples.firstIndex { $0.time >= Int(night.start.timeIntervalSince1970) } ?? 0
        let last = samples.firstIndex { $0.time >= Int(night.end.timeIntervalSince1970) } ?? samples.count
        let asleep = samples[first..<last]
        // In order, or the last digit differs every time and the day counts as changed.
        let windows = Dictionary(grouping: asleep) { $0.time / 300 }.sorted { $0.key < $1.key }.map { $0.value.flatMap(\.rr) }
        day.origin = .strap
        day.night = night
        day.hrv = Statistics.median(windows.compactMap(Vitals.rmssd))
        day.respiration = Statistics.median(windows.compactMap(Vitals.respiration))
        day.restingRate = Vitals.restingRate(asleep, in: night)
        day.spo2 = oxygen(asleep)
        day.skinRaw = Statistics.median(asleep.compactMap { $0.worn ? $0.skinTemperatureRaw : nil }.map(Double.init).filter(plausibleSkin.contains))
    }

    static func addNaps(to day: inout Day, samples: [Sample]) {
        guard day.origin == .strap, let night = day.night else { day.naps = nil; return }
        let naps = SleepAnalysis.naps(in: samples, after: night.end)
        day.naps = naps.isEmpty ? nil : naps
    }

    /// Every measurement counts once, however many of its seconds gave a value. A few of them are no night.
    static func oxygen(_ asleep: ArraySlice<Sample>) -> Double? {
        let measured = asleep.filter { $0.worn && $0.oxygen != nil }
        let single = Dictionary(grouping: measured) { $0.time / 300 }.sorted { $0.key < $1.key }.compactMap { Statistics.median($0.value.map { Double($0.oxygen!) }) }
        return single.count >= 5 ? Statistics.mean(single) : nil
    }

    /// Everything that depends on the night, the baseline and the hours since waking up.
    static func finish(_ day: inout Day, minutes: [Minute], nextNight: Date?, recent: [Day], body: Body, now: Date) {
        // Falling asleep early in the evening looks like a nap until the night around it is known.
        if let nextNight, let naps = day.naps?.filter({ $0.end <= nextNight }) { day.naps = naps.isEmpty ? nil : naps }
        if day.origin == .strap, let night = day.night {
            let need = SleepPlan.need(base: SleepPlan.base(recent.compactMap { $0.night?.minutesAsleep }),
                                      yesterday: recent.first { $0.key == day.key.advanced(by: -1) })
            day.sleepNeed = need
            day.sleepPerformance = min(night.minutesAsleep / need.total, 1) * 100
            day.consistency = SleepPlan.consistency(night, before: recent.prefix(4).compactMap(\.night))
        }
        day.skinDeviation = skinDeviation(day, recent: recent)

        // WHOOP weighs its HRV differently. Compare like with like as soon as there are enough nights.
        let same = recent.filter { $0.origin == day.origin }.compactMap(\.recoveryNight)
        let baseline = same.count >= Recovery.nightsNeeded ? same : recent.compactMap(\.recoveryNight)
        day.baselineNights = baseline.count
        let result = day.recoveryNight.map { Recovery.evaluate($0, baseline: baseline) }
        day.factors = result?.factors ?? []
        // Days from the WHOOP account keep the recovery WHOOP gave them.
        if day.origin == .strap || day.score == nil { day.score = result?.score }

        let begin = day.night?.start ?? day.key.date
        let end = min(nextNight ?? .distantFuture, begin.addingTimeInterval(86400), now)
        day.curve = minutes.isEmpty ? Curve() : curve(minutes, from: begin, to: end)
        // A few minutes from the strap must not shrink the full day WHOOP has already counted. Today goes on, though.
        let counted = day.origin == .whoop ? day.strain : nil
        if counted != nil, day.key != DayKey(now) { return }
        let awake = (day.night?.end ?? day.key.date).timeIntervalSince1970
        let active = minutes.filter { Double($0.time) >= awake && Double($0.time) < end.timeIntervalSince1970 }
        let resting = day.restingRate ?? 60
        let maximum = max(body.maximumRate, Double(active.map(\.high).max() ?? 0))
        let impulses = active.map { Load.impulse(Load.reserve($0.rate, resting: resting, maximum: maximum)) }
        let strain = active.count < 10 ? nil : Load.strain(impulses.reduce(0, +))
        if let counted, (strain ?? 0) < counted { return }
        day.averageRate = Statistics.mean(minutes.map(\.rate))
        day.peakRate = minutes.map(\.high).max()
        guard let strain else { return }
        day.strain = strain
        day.zones = active.reduce(into: Array(repeating: 0, count: 5)) { zones, minute in
            if let zone = Load.zone(minute.rate, maximum: maximum) { zones[zone] += 1 }
        }
        let named = day.activities.filter { $0.name != nil }
        let found = activities(active, resting: resting, maximum: maximum).map { activity in
            // What you called it stays, even when its edges move with new data.
            var activity = activity
            activity.name = named.first { $0.overlaps(activity) }?.name
            return activity
        }
        // You were there. What you gave a name was an activity, whether or not it looks like one from here.
        day.activities = (found + named.filter { mine in !found.contains { $0.overlaps(mine) } }).sorted { $0.start < $1.start }
        day.maximumRate = Int(maximum)
        day.energy = Energy.total(minutes, resting: resting, maximum: maximum, body: body, year: Calendar.current.component(.year, from: now))
        day.stress = Stress.mean(Stress.levels(day))
    }

    /// A strap on the table or on its charger reads something else. So do nights of early builds, which looked at the wrong field.
    private static let plausibleSkin = 280.0...400.0

    /// WHOOP reports degrees, the strap a bare sensor value of about a tenth of a degree per step. Either way only the change matters.
    private static func skinDeviation(_ day: Day, recent: [Day]) -> Double? {
        func change(_ value: Double?, _ past: [Double]) -> Double? {
            guard let value, past.count >= Recovery.nightsNeeded, let usual = Statistics.median(past) else { return nil }
            return value - usual
        }
        return change(day.skinTemperature, recent.compactMap(\.skinTemperature)) ?? change(day.skinRaw, recent.compactMap(\.skinRaw).filter(plausibleSkin.contains)).map { $0 * 0.1 }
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
        let beats = Walking.beats(minutes)
        let walking = beats.map { beats in
            let sums = Dictionary(grouping: beats) { ($0.key - origin).floorDivided(by: step) }.mapValues { Statistics.mean($0.map(\.value)) ?? 0 }
            // The same ten minutes as the pulse above.
            return (0..<count).map { UInt8(clamping: Int((Statistics.mean([sums[$0], sums[$0 + 1]].compactMap(\.self)) ?? 0).rounded())) }
        }
        return Curve(start: start, values: values, walking: walking)
    }

    /// Ten minutes with two fifths of the heart-rate reserve, or twelve of steady walking that the heart notices. WHOOP finds nothing shorter by itself either.
    /// Pauses up to five minutes belong to it.
    private static func activities(_ minutes: [Minute], resting: Double, maximum: Double) -> [Activity] {
        let steady = Walking.steady(minutes)
        func reserve(_ minute: Minute) -> Double { Load.reserve(minute.rate, resting: resting, maximum: maximum) }
        var groups: [[Minute]] = []
        for minute in minutes where reserve(minute) >= 0.4 || reserve(minute) >= 0.2 && steady.contains(minute.time) {
            if let last = groups.last?.last, minute.time - last.time <= 5 * 60 { groups[groups.count - 1].append(minute) } else {
                groups.append([minute])
            }
        }
        return groups.filter { $0.count >= 12 || $0.count { reserve($0) >= 0.4 } >= 10 }.map { group in
            let impulse = group.reduce(0) { $0 + Load.impulse(reserve($1)) }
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

extension Night {
    /// Whether this night from the strap replaces what the WHOOP account says about the same one.
    nonisolated func outweighs(_ account: Night?) -> Bool { account.map { minutesAsleep >= 0.8 * $0.minutesAsleep } ?? true }
}

extension Day {
    /// Present when the night can be compared with others.
    nonisolated var recoveryNight: Recovery.Night? {
        guard let night, let hrv, let restingRate, hrv > 0 else { return nil }
        return .init(hrv: hrv, restingRate: restingRate, minutesAsleep: night.minutesAsleep, minutesNeeded: sleepNeed?.total ?? 480)
    }
}
