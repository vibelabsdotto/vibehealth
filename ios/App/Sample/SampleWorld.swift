import Foundation

/// A made-up person with a plausible body. Same seed, same life.
/// Used for looking around without a strap and for testing; never mixed with real measurements.
nonisolated struct SampleWorld: Sendable {
    var seed: UInt64 = 7

    struct Plan: Sendable {
        var night: Night
        var hrv: Double
        var resting: Double
        /// Start, length in minutes and share of heart-rate reserve.
        var efforts: [(start: Date, minutes: Double, intensity: Double)]
        /// Slow ups and downs of an ordinary day, different every day.
        var drift: [(period: Double, phase: Double, height: Double)]
    }

    struct Random: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }

        mutating func normal() -> Double {
            let u = Double.random(in: 1e-9..<1, using: &self), v = Double.random(in: 0..<1, using: &self)
            return (-2 * log(u)).squareRoot() * cos(2 * .pi * v)
        }
    }

    private func random(_ salt: Int) -> Random { Random(state: seed &* 1_000_003 &+ UInt64(bitPattern: Int64(salt)) &* 7919) }

    func plan(_ key: DayKey) -> Plan {
        let midnight = key.date
        let index = Int((midnight.timeIntervalSince1970 / 86400).rounded())
        var random = random(index)
        let weekday = Calendar.current.component(.weekday, from: midnight)
        let isWeekend = weekday == 1 || weekday == 7

        // Form drifts over weeks, single nights scatter around it.
        let form = 0.10 * sin(Double(index) / 11) + 0.08 * sin(Double(index) / 37)
        let rough = random.next() % 9 == 0 ? 0.28 : 0
        let hrv = 64 * exp(form + 0.13 * random.normal() - rough)
        let resting = 51 - 9 * form + 1.3 * random.normal() + 14 * rough

        let bed = midnight.addingTimeInterval((-0.75 + (isWeekend ? 1 : 0) + 0.45 * random.normal()) * 3600)
        let length = (7.5 + (isWeekend ? 0.7 : 0) + 0.55 * random.normal() - 3 * rough) * 3600
        let night = Self.night(from: bed, length: min(max(length, 4.5 * 3600), 9.6 * 3600), random: &random)

        var efforts: [(start: Date, minutes: Double, intensity: Double)] = []
        let wake = night.end
        efforts.append((wake.addingTimeInterval(3000 + 900 * random.normal()), 18, 0.32))
        efforts.append((midnight.addingTimeInterval(12.6 * 3600 + 1200 * random.normal()), 22, 0.28))
        switch random.next() % 5 {
        case 0, 1: efforts.append((midnight.addingTimeInterval(17.6 * 3600 + 2400 * random.normal()), 42 + 8 * random.normal(), 0.70))
        case 2: efforts.append((midnight.addingTimeInterval(18.4 * 3600), 65, 0.52))
        default: efforts.append((midnight.addingTimeInterval(19 * 3600), 25, 0.3))
        }
        // Stairs, errands, a tense call: short and scattered.
        for _ in 0..<(8 + Int(random.next() % 6)) {
            let start = wake.addingTimeInterval(Double.random(in: 0.3...15, using: &random) * 3600)
            efforts.append((start, Double.random(in: 3...16, using: &random), Double.random(in: 0.2...0.38, using: &random)))
        }
        let drift = [9400.0, 4700, 2300, 1300].map { period in
            (period * Double.random(in: 0.8...1.25, using: &random), Double.random(in: 0...6.28, using: &random), 0.012 + 0.02 * Double.random(in: 0...1, using: &random))
        }
        return Plan(night: night, hrv: hrv, resting: resting, efforts: efforts, drift: drift)
    }

    private static func night(from start: Date, length: Double, random: inout Random) -> Night {
        var spans: [StageSpan] = []
        var clock = start
        let end = start.addingTimeInterval(length)
        func add(_ stage: Stage, _ minutes: Double) {
            guard clock < end else { return }
            let next = min(clock.addingTimeInterval((max(minutes, 1) * 2).rounded() * 30), end)
            if spans.last?.stage == stage { spans[spans.count - 1].end = next } else { spans.append(StageSpan(stage: stage, start: clock, end: next)) }
            clock = next
        }
        var cycle = 0.0
        while clock < end {
            add(.light, 14 + 5 * random.normal())
            add(.deep, max(36 - 11 * cycle + 5 * random.normal(), 0.5))
            add(.light, 17 + 5 * random.normal())
            if random.next() % 2 == 0 { add(.awake, 3 + 2 * random.normal()) }
            add(.rem, max(10 + 9 * cycle + 4 * random.normal(), 4))
            cycle += 1
        }
        if spans.last?.stage == .awake { spans.removeLast() }
        return Night(start: start, end: spans.last!.end, spans: spans, hasStages: true)
    }

    /// Heart rate without beat-to-beat noise.
    func rate(at date: Date, plan: Plan, next: Plan) -> Double {
        let time = date.timeIntervalSince1970
        let wave = 2.2 * sin(time / 410) + 1.6 * sin(time / 173 + 2) + 1.1 * sin(time / 67)
        for night in [plan.night, next.night] where date >= night.start && date < night.end {
            let base = night == plan.night ? plan.resting : next.resting
            let progress = date.timeIntervalSince(night.start) / night.end.timeIntervalSince(night.start)
            let settle = 9 * exp(-date.timeIntervalSince(night.start) / 2700) - 2.5 * sin(progress * .pi)
            switch night.spans.first(where: { date < $0.end })?.stage ?? .light {
            case .deep: return base - 3 + settle + 0.2 * wave
            case .light: return base + settle + 0.7 * wave
            case .rem: return base + 4 + settle + 1.8 * wave
            case .awake: return base + 16 + settle + wave
            }
        }
        let hour = Double(Calendar.current.component(.hour, from: date))
        var reserve = 0.10 + 0.03 * sin((hour - 9) / 24 * 2 * .pi) + 0.010 * wave
        for part in plan.drift { reserve += part.height * sin(time / part.period * 2 * .pi + part.phase) }
        for effort in plan.efforts {
            let elapsed = date.timeIntervalSince(effort.start) / 60
            guard elapsed > -2 else { continue }
            let rise = 1 / (1 + exp(-(elapsed - 3) / 1.6))
            let fall = elapsed < effort.minutes ? 1 : exp(-(elapsed - effort.minutes) / 9)
            let intervals = effort.intensity > 0.6 ? 0.09 * sin(elapsed / 2.1) : 0.02 * sin(elapsed)
            reserve = max(reserve, (effort.intensity + intervals) * rise * fall)
        }
        return plan.resting + reserve * (188 - plan.resting)
    }

    // MARK: Ready-made history

    static let body = DayBuilder.Body(maximumRate: 190, weight: 76, height: 180, birthYear: 1996, sex: .male, isMaximumKnown: true)

    /// Minutes and finished days up to `end`, without going through per-second samples.
    func history(days count: Int, until end: Date) -> (days: [Day], minutes: [Minute]) {
        let today = DayKey(end)
        var days: [Day] = [], minutes: [Minute] = [], counter = 5000
        let body = Self.body
        for offset in stride(from: -count, through: 0, by: 1) {
            let key = today.advanced(by: offset)
            let plan = plan(key), next = self.plan(key.advanced(by: 1))
            var dayMinutes: [Minute] = []
            var random = random(offset &+ 90_000)
            var time = (Int(plan.night.start.timeIntervalSince1970) / 60) * 60
            let stop = Int(min(end, next.night.start).timeIntervalSince1970)
            while time < stop {
                let rate = rate(at: Date(timeIntervalSince1970: Double(time)), plan: plan, next: next) + 0.8 * random.normal()
                // The long efforts are done on foot: a run, or the way to somewhere.
                if let effort = plan.efforts.first(where: { $0.minutes > 17 && (0..<$0.minutes * 60).contains(Double(time) - $0.start.timeIntervalSince1970) }) {
                    counter += effort.intensity > 0.45 ? 195 : 120
                }
                dayMinutes.append(Minute(time: time, rate: rate, low: Int(rate - 4), high: Int(rate + 5), motion: 0, steps: counter))
                time += 60
            }
            guard plan.night.end < end else { break }
            var known = Day(key: key)
            known.night = plan.night
            known.hrv = plan.hrv
            known.restingRate = plan.resting
            known.respiration = 14.6 + 0.5 * random.normal()
            known.skinRaw = 334 + 2.5 * random.normal() - 45 * log(plan.hrv / 64)
            known.steps = max(1200, Int((7600 + 2600 * random.normal()) * end.timeIntervalSince(plan.night.end).clamped(to: 0...54000) / 54000))
            known.bandSteps = known.steps.map { Int(Double($0) * Day.stepsPerStep) }
            known.phoneSteps = known.steps.map { Int(Double($0) * 0.84) }
            known.spo2 = min(96.3 + 0.6 * random.normal(), 99)
            DayBuilder.finish(&known, minutes: dayMinutes, nextNight: next.night.start, recent: days.suffix(30).reversed(),
                              body: body, now: end)
            days.append(known)
            minutes += dayMinutes
        }
        return (days, minutes)
    }

    func moods(days count: Int, until end: Date) -> [Mood] {
        // What was written fits the mood.
        let light: [LocalizedStringResource] = [
            "Langer Spaziergang am See, Kopf ist frei.", "", "Mit Freunden gekocht. Spät geworden, war es wert.", "", "Release ist draußen!", "Endlich mal ausgeschlafen.", "",
        ]
        let heavy: [LocalizedStringResource] = [
            "Zu viele Termine hintereinander.", "", "Unruhig, keine Ahnung warum.", "Gut trainiert, danach richtig müde.", "", "Kaffee um 17 Uhr war keine gute Idee.", "",
        ]
        let thanks: [LocalizedStringResource] = [
            "Kaffee in Ruhe, bevor der Tag losging", "Ein langes Gespräch mit meiner Schwester", "Sonne auf dem Balkon", "Dass das Knie wieder mitmacht",
            "Das Team, das einfach liefert", "Frische Bettwäsche", "Ein freier Abend ohne Handy", "Gutes Essen mit Freunden", "Der Weg am Fluss", "Ausschlafen",
        ]
        return (0..<count).compactMap { offset in
            let key = DayKey(end).advanced(by: -offset)
            var random = random(offset &+ 40_000)
            guard random.next() % 5 != 0 else { return nil }
            let date = key.date.addingTimeInterval((20 + 1.2 * random.normal()) * 3600)
            guard date < end else { return nil }
            let plan = plan(key)
            let body = (log(plan.hrv / 64)) * 1.4
            let lightness = min(max(0.58 + body + 0.17 * random.normal(), 0.04), 0.96), notes = lightness > 0.5 ? light : heavy
            return Mood(date: date, lightness: lightness,
                        tension: min(max(0.4 - body * 0.6 + 0.2 * random.normal(), 0.04), 0.96),
                        note: String(localized: notes[(offset * 3 + 2) % notes.count]),
                        gratitude: (0..<Int(random.next() % 4)).map { String(localized: thanks[(offset * 3 + $0 * 7) % thanks.count]) }, updated: date)
        }
    }

    // MARK: Per-second stream

    /// One sample per second including beats and posture, like the strap records it.
    func samples(from start: Date, to end: Date) -> [Sample] {
        var result: [Sample] = []
        result.reserveCapacity(Int(end.timeIntervalSince(start)))
        var random = random(Int(start.timeIntervalSince1970))
        var key = DayKey(start)
        var plan = plan(key), next = self.plan(key.advanced(by: 1))
        var beat = start.timeIntervalSince1970
        var posture = SIMD3<Float>(0.1, 0.3, 0.94)
        for time in Int(start.timeIntervalSince1970)..<Int(end.timeIntervalSince1970) {
            let date = Date(timeIntervalSince1970: Double(time))
            if time % 600 == 0, DayKey(date) != key {
                key = DayKey(date)
                plan = self.plan(key)
                next = self.plan(key.advanced(by: 1))
            }
            let rate = rate(at: date, plan: plan, next: next)
            let night = [plan.night, next.night].first { date >= $0.start && date < $0.end }
            let stage = night?.spans.first { date < $0.end }?.stage
            let hrv = night == nil ? 32.0 : (night == plan.night ? plan.hrv : next.hrv)

            var intervals: [Int] = []
            while beat < Double(time + 1) {
                let mean = 60_000 / rate
                // Breathing accounts for most of the difference between neighbouring beats.
                let depth = 1.27 * hrv / (2 * sin(.pi * 0.245 * mean / 1000))
                // In deep sleep the heart follows the breath, in dreams it goes its own slow ways.
                let (breath, slow) = switch stage { case .deep: (1.1, 0.2); case .rem: (0.7, 1.1); default: (1.0, 0.6) }
                let interval = mean + depth * (breath * sin(2 * .pi * 0.245 * beat) + slow * sin(2 * .pi * 0.09 * beat)) + 0.3 * hrv * random.normal()
                intervals.append(Int(min(max(interval, 320), 1900)))
                beat += max(interval, 320) / 1000
            }
            let restless = switch stage {
            case nil: 0.30
            case .awake: 0.22
            case .light: 0.0011
            case .rem: 0.0007
            case .deep: 0.0002
            }
            if Double.random(in: 0..<1, using: &random) < restless {
                let vector = SIMD3(Float(random.normal()), Float(random.normal()), Float(random.normal()))
                posture = vector / (vector * vector).sum().squareRoot()
            }
            result.append(Sample(time: time, heartRate: Int(rate.rounded()), rr: Array(intervals.prefix(4)), gravity: posture))
        }
        return result
    }
}

extension Comparable {
    nonisolated func clamped(to range: ClosedRange<Self>) -> Self { min(max(self, range.lowerBound), range.upperBound) }
}
