import Foundation

/// Recomputes days whenever new measurements arrive. Works off the main thread.
actor Analyst {
    /// Goes up when nights or activities are worked out differently. The app then reads again whatever seconds it still has.
    static let version = 4
    private let store: Store
    init(store: Store) { self.store = store }

    /// Rebuilds everything touched by data between `first` and `last`. The thirty days after it change too, because their baseline moves.
    func rebuild(since first: Date, until last: Date? = nil, known: [Day], body: DayBuilder.Body, now: Date = .now) async throws -> [Day] {
        var days = Dictionary(known.map { ($0.key, $0) }, uniquingKeysWith: { $1 })
        let start = DayKey(first)
        let end = min(last.map { DayKey($0).advanced(by: 1) } ?? DayKey(now), DayKey(now))
        var key = start
        while key <= end {
            var day = days[key] ?? Day(key: key)
            let samples = try await store.samples(in: DayBuilder.sleepWindow(day))
            let since = Int(first.timeIntervalSince1970)
            // A night that was over before the first new value stays. After a flight its window would cut it off.
            if let edit = day.sleepEdit {
                if Int(edit.end.timeIntervalSince1970) > since { DayBuilder.addNight(to: &day, samples: samples) }
            } else {
                let noon = DayBuilder.nightWindow(key).upperBound
                let night = samples.prefix { $0.time < noon }
                if !night.isEmpty, noon > since { DayBuilder.addNight(to: &day, samples: Array(night)) }
            }
            if !samples.isEmpty { DayBuilder.addNaps(to: &day, samples: samples) }
            days[key] = day
            key = key.advanced(by: 1)
        }
        return try await finish(from: start.advanced(by: -1), through: min(end.advanced(by: 30), DayKey(now)), days: days, body: body, now: now)
    }

    /// The cheap part, once a minute while the strap is live.
    func refreshToday(known: [Day], body: DayBuilder.Body, now: Date = .now) async throws -> [Day] {
        let days = Dictionary(known.map { ($0.key, $0) }, uniquingKeysWith: { $1 })
        return try await finish(from: DayKey(now).advanced(by: -1), through: DayKey(now), days: days, body: body, now: now)
    }

    private func finish(from start: DayKey, through end: DayKey, days: [DayKey: Day], body: DayBuilder.Body, now: Date) async throws -> [Day] {
        var days = days
        let today = DayKey(now)
        var changed: [Day] = []
        var key = start
        while key <= end {
            if var day = days[key] ?? (key == today ? Day(key: key) : nil) {
                let recent = (1...30).compactMap { days[key.advanced(by: -$0)] }
                let begin = Int((day.night?.start ?? key.date).timeIntervalSince1970)
                let minutes = try await store.minutes(in: begin..<(begin + 86400))
                DayBuilder.finish(&day, minutes: minutes, nextNight: days[key.advanced(by: 1)]?.night?.start,
                                  recent: recent, body: body, now: now)
                let midnight = Int(key.date.timeIntervalSince1970), next = Int(key.advanced(by: 1).date.timeIntervalSince1970)
                if let counted = try await store.steps(in: midnight..<next) { day.countSteps(band: counted) }
                days[key] = day
                changed.append(day)
            }
            key = key.advanced(by: 1)
        }
        try await store.save(days: changed.filter { !$0.isEmpty })
        return changed
    }
}
