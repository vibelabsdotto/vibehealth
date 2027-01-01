import Foundation

/// How you want to be woken. Stays that way until you change it.
nonisolated struct AlarmSettings: Codable, Sendable, Equatable {
    /// In sleep mode the alarm belongs to no time of day. It is set when you say good night, and your rhythm is only there in case you forget.
    enum Mode: String, Codable, Sendable { case rhythm, fixed, sleep }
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
    /// The night that is running since you said good night.
    var bedtime: Bedtime?
}

/// A night without a time of day: the alarm waits until you have slept enough, and moves along while the strap reports how you sleep.
///
/// How much sleep weighs against steady times was measured on a year of nights with a known recovery. Each tenth of the needed sleep was worth
/// seven points of recovery. Getting up at another time than usual made no difference that could be told from chance, and neither did
/// sleeping beyond the need. So enough sleep comes first, and the usual time decides about the half hour after it.
nonisolated struct Bedtime: Codable, Sendable, Equatable {
    var start: Date
    var wake: Date
    /// Where the alarm stood at first.
    var planned: Date
    /// Minutes of sleep, and minutes you usually lie awake in between.
    var need: Double
    var awake: Double
    var usual: Date?
    /// Minutes slept so far, as far as the strap has told.
    var slept: Double?
    /// You moved the alarm. Then it stays where you put it.
    var isByHand = false

    /// Steady times are worth this much more sleep.
    static let pull: TimeInterval = 30 * 60
    /// Lying awake for hours must not carry the alarm into the afternoon.
    static let limit: TimeInterval = 90 * 60
    /// Less than this is not worth telling iPhone and strap.
    static let step: TimeInterval = 10 * 60
    /// An alarm about to ring is left alone.
    static let still: TimeInterval = 20 * 60

    init(at now: Date, days: [DayKey: Day], calendar: Calendar = .current) {
        let morning = calendar.startOfDay(for: now.addingTimeInterval(8 * 3600)), key = DayKey(morning, calendar: calendar)
        let recent = (1...30).compactMap { days[key.advanced(by: -$0)] }
        let night = SleepPlan.tonight(until: now, after: days[key.advanced(by: -1)], recent: recent)
        (start, wake, planned, need, awake) = (now, now, now, night.need, night.awake)
        usual = SleepPlan.usualWake(recent.prefix(14).compactMap(\.night), calendar: calendar)
            .flatMap { calendar.date(bySettingHour: $0 / 60, minute: $0 % 60, second: 0, of: morning) }
        wake = enough(after: 0, at: now)
        planned = wake
    }

    /// When the alarm should ring if `slept` minutes are done at `time`. What is missing takes its share of lying awake, too.
    private func enough(after slept: Double, at time: Date) -> Date {
        let full = time.addingTimeInterval(max(need - slept, 0) * (1 + awake / max(need, 1)) * 60)
        let wake = usual.map { max(full, min($0, full.addingTimeInterval(Self.pull))) } ?? full
        return Date(timeIntervalSince1970: (wake.timeIntervalSince1970 / 300).rounded(.up) * 300)
    }

    /// The same night, as far as the strap has told about it.
    func following(_ night: Night?, now: Date) -> Bedtime {
        guard let night, night.end > start, night.end <= now else { return self }
        var next = self
        next.slept = night.cut(from: max(start, night.start), to: night.end).minutesAsleep
        guard !isByHand, wake.timeIntervalSince(now) > Self.still else { return next }
        let better = min(max(enough(after: next.slept ?? 0, at: night.end), now.addingTimeInterval(Self.still)), planned.addingTimeInterval(Self.limit))
        if abs(better.timeIntervalSince(wake)) >= Self.step { next.wake = better }
        return next
    }
}

/// The coming night and the ring at its end. Worked out anew whenever something changes, always with the same answer for the same morning.
nonisolated struct AlarmPlan: Sendable, Equatable {
    /// What the iPhone gets: a time of day and the days it counts for. It repeats, so it still rings when the app has not run for days.
    struct Ring: Sendable, Hashable {
        /// Minutes after midnight.
        var minutes: Int
        /// 1 is Sunday, as in `Calendar`.
        var weekdays: Set<Int>
    }

    var night: SleepPlan.Tonight
    /// The next ring. The night after this one while the coming morning is left out.
    var next: SleepPlan.Tonight
    var ring: Ring
    /// The usual ring of the days after a night with its own one.
    var daily: Ring?
    var morning: DayKey
    /// The last nights, newest first.
    var recent: [Night]

    var isSkipped: Bool { night.wake != next.wake }
    /// Everything the iPhone should have.
    var rings: Set<Ring> { Set([ring, daily].compactMap(\.self)) }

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
        func ring(_ minutes: Int, from offset: Int) -> Ring {
            let without = (0..<offset).filter { time(minutes, $0) > now }.map { calendar.component(.weekday, from: midnight($0)) }
            return Ring(minutes: minutes, weekdays: Set(1...7).subtracting(without))
        }
        if let bedtime = settings.bedtime, bedtime.wake > now {
            // It takes the place of that morning's usual ring.
            morning = DayKey(bedtime.wake, calendar: calendar)
            let parts = calendar.dateComponents([.hour, .minute, .weekday], from: bedtime.wake)
            self.night = SleepPlan.Tonight(need: bedtime.need, awake: bedtime.awake, lightsOut: bedtime.start, wake: bedtime.wake)
            next = self.night
            self.ring = Ring(minutes: (parts.hour ?? 0) * 60 + (parts.minute ?? 0), weekdays: [parts.weekday ?? 1])
            daily = settings.isOn ? mornings.first { [morning] in key($0.offset) > morning && key($0.offset) != settings.skipped }.map { ring($0.minutes, from: $0.offset) } : nil
            recent = (1...30).compactMap { [morning] in days[morning.advanced(by: -$0)]?.night }.prefix(14).map(\.self)
            return
        }
        guard let coming = mornings.first, let ringing = mornings.first(where: { key($0.offset) != settings.skipped }) else { return nil }
        self.night = night(coming.offset, coming.minutes)
        next = night(ringing.offset, ringing.minutes)
        morning = key(coming.offset)
        recent = past(coming.offset).prefix(14).compactMap(\.night)
        self.ring = ring(ringing.minutes, from: ringing.offset)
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
