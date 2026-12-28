import Foundation

/// Recomputes days whenever new measurements arrive. Works off the main thread.
actor Analyst {
    private let store: Store
    init(store: Store) { self.store = store }

    /// Rebuilds everything touched by data since `first`. Later days change too, because the baseline moves.
    func rebuild(since first: Date, known: [Day], body: DayBuilder.Body, now: Date = .now) async throws -> [Day] {
        var days = Dictionary(known.map { ($0.key, $0) }, uniquingKeysWith: { $1 })
        let start = DayKey(first)
        let today = DayKey(now)
        var key = start
        while key <= today {
            let window = DayBuilder.nightWindow(key)
            let samples = try await store.samples(in: window)
            var day = days[key] ?? Day(key: key)
            if !samples.isEmpty { DayBuilder.addNight(to: &day, samples: samples) }
            days[key] = day
            key = key.advanced(by: 1)
        }
        return try await finish(from: start.advanced(by: -1), days: days, body: body, now: now)
    }

    /// The cheap part, once a minute while the strap is live.
    func refreshToday(known: [Day], body: DayBuilder.Body, now: Date = .now) async throws -> [Day] {
        let days = Dictionary(known.map { ($0.key, $0) }, uniquingKeysWith: { $1 })
        return try await finish(from: DayKey(now).advanced(by: -1), days: days, body: body, now: now)
    }

    private func finish(from start: DayKey, days: [DayKey: Day], body: DayBuilder.Body, now: Date) async throws -> [Day] {
        var days = days
        let today = DayKey(now)
        var changed: [Day] = []
        var key = start
        while key <= today {
            if var day = days[key] ?? (key == today ? Day(key: key) : nil) {
                let recent = (1...30).compactMap { days[key.advanced(by: -$0)] }
                // WHOOP weighs its HRV differently. Compare like with like as soon as there are enough nights.
                let same = recent.filter { $0.origin == day.origin }.compactMap(\.vibeNight)
                let baseline = same.count >= VibeCheck.nightsNeeded ? same : recent.compactMap(\.vibeNight)
                let begin = Int((day.night?.start ?? key.date).timeIntervalSince1970)
                let minutes = try await store.minutes(in: begin..<(begin + 86400))
                DayBuilder.finish(&day, minutes: minutes, nextNight: days[key.advanced(by: 1)]?.night?.start,
                                  baseline: baseline, body: body, now: now)
                days[key] = day
                changed.append(day)
            }
            key = key.advanced(by: 1)
        }
        try await store.save(days: changed.filter { !$0.isEmpty })
        return changed
    }
}
