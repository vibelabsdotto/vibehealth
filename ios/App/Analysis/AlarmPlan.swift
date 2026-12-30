import Foundation

/// How you want to be woken. Stays that way until you change it.
nonisolated struct AlarmSettings: Codable, Sendable, Equatable {
    enum Mode: String, Codable, Sendable { case rhythm, fixed }
    var isOn = false
    var mode = Mode.rhythm
    /// Minutes after midnight.
    var fixed = 7 * 60
    /// Your usual wake time as last worked out, for weeks without nights.
    var rhythm: Int?
    /// The one morning that goes without.
    var skipped: DayKey?
    /// The morning you said yes to the evening before.
    var confirmed: DayKey?
    /// The next ring as it was last set, and the last one that is over.
    var next: Date?
    var rang: Date?
}

/// The coming night and the ring at its end. Worked out anew whenever something changes, always with the same answer for the same morning.
nonisolated struct AlarmPlan: Sendable, Equatable {
    /// What the iPhone gets: a time of day and the days it counts for. It repeats, so it still rings when the app has not run for days.
    struct Ring: Sendable, Equatable {
        /// Minutes after midnight.
        var minutes: Int
        /// 1 is Sunday, as in `Calendar`.
        var weekdays: Set<Int>
    }

    var night: SleepPlan.Tonight
    /// The next ring. The night after this one while the coming morning is left out.
    var next: SleepPlan.Tonight
    var ring: Ring
    var morning: DayKey
    /// The last nights, newest first.
    var recent: [Night]

    var isSkipped: Bool { night.wake != next.wake }

    init?(_ settings: AlarmSettings, days: [DayKey: Day], now: Date, calendar: Calendar = .current) {
        let today = calendar.startOfDay(for: now)
        func midnight(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset, to: today) ?? today }
        func key(_ offset: Int) -> DayKey { DayKey(midnight(offset), calendar: calendar) }
        /// Only nights before that morning count. Its own one arrives in pieces while you are still asleep.
        func past(_ offset: Int) -> [Day] { (1...30).compactMap { days[key(offset - $0)] } }
        func minutes(_ offset: Int) -> Int? {
            settings.mode == .fixed ? settings.fixed : SleepPlan.usualWake(past(offset).prefix(14).compactMap(\.night), calendar: calendar) ?? settings.rhythm
        }
        func time(_ minutes: Int, _ offset: Int) -> Date { calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: midnight(offset)) ?? midnight(offset) }
        func night(_ offset: Int, _ minutes: Int) -> SleepPlan.Tonight {
            SleepPlan.tonight(until: time(minutes, offset), after: days[key(offset - 1)], recent: past(offset))
        }
        func isAhead(_ offset: Int, _ minutes: Int) -> Bool {
            let wake = time(minutes, offset)
            // One ring per morning, also when the night that just ended moves the usual time a little further.
            if wake <= now || settings.rang.map({ wake < $0.addingTimeInterval(6 * 3600) }) == true { return false }
            if settings.mode == .fixed || settings.next.map({ DayKey($0, calendar: calendar) }) == key(offset) { return true }
            // Up before the usual time: from here on it is about the next night.
            guard let day = days[key(offset)], let night = day.night else { return true }
            return night.end > now || (day.sleepPerformance ?? 100) < 70
        }

        let mornings = (0...3).compactMap { offset in minutes(offset).flatMap { isAhead(offset, $0) ? (offset: offset, minutes: $0) : nil } }
        guard let coming = mornings.first, let ringing = mornings.first(where: { key($0.offset) != settings.skipped }) else { return nil }
        self.night = night(coming.offset, coming.minutes)
        next = night(ringing.offset, ringing.minutes)
        morning = key(coming.offset)
        recent = past(coming.offset).prefix(14).compactMap(\.night)
        let without = (0..<ringing.offset).filter { time(ringing.minutes, $0) > now }.map { calendar.component(.weekday, from: midnight($0)) }
        ring = Ring(minutes: ringing.minutes, weekdays: Set(1...7).subtracting(without))
    }
}

nonisolated extension SleepPlan {
    /// The middle of the last seven wake times, as minutes after midnight in steps of five.
    static func usualWake(_ nights: [Night], calendar: Calendar = .current) -> Int? {
        let wakes = nights.prefix(7).map { night in
            let time = calendar.dateComponents([.hour, .minute], from: night.end)
            return Double((time.hour ?? 0) * 60 + (time.minute ?? 0))
        }
        guard wakes.count >= 3 else { return nil }
        // Measured from their own centre on the dial, so that it does not matter where on the clock somebody sleeps.
        let angles = wakes.map { $0 / 720 * .pi }
        let centre = atan2(angles.reduce(0) { $0 + sin($1) }, angles.reduce(0) { $0 + cos($1) }) / .pi * 720
        guard let middle = Statistics.median(wakes.map { ($0 - centre).remainder(dividingBy: 1440) }) else { return nil }
        return (Int(((centre + middle) / 5).rounded()) * 5 + 2880) % 1440
    }

    static func tonight(until wake: Date, after day: Day?, recent: [Day]) -> Tonight {
        let nights = recent.compactMap(\.night)
        let need = need(base: base(nights.map(\.minutesAsleep)), yesterday: day).total
        let awake = min(Statistics.median(nights.prefix(7).map { $0.minutesInBed - $0.minutesAsleep }) ?? 0, 60)
        let exact = wake.addingTimeInterval(-(need + awake) * 60).timeIntervalSince1970
        return Tonight(need: need, awake: awake, lightsOut: Date(timeIntervalSince1970: (exact / 300).rounded(.down) * 300), wake: wake)
    }
}
