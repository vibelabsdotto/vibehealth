import Foundation

nonisolated enum Statistics {
    static func mean(_ values: [Double]) -> Double? { values.isEmpty ? nil : values.reduce(0, +) / Double(values.count) }

    static func deviation(_ values: [Double]) -> Double? {
        guard values.count > 1, let mean = mean(values) else { return nil }
        return (values.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(values.count - 1)).squareRoot()
    }

    static func percentile(_ values: [Double], _ fraction: Double) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let position = fraction * Double(sorted.count - 1)
        let lower = Int(position)
        let upper = min(lower + 1, sorted.count - 1)
        return sorted[lower] + (sorted[upper] - sorted[lower]) * (position - Double(lower))
    }

    static func median(_ values: [Double]) -> Double? { percentile(values, 0.5) }
}

nonisolated enum Vitals {
    /// RMSSD in milliseconds (Task Force, 1996), after dropping impossible intervals and ectopic beats
    /// that jump more than 20 % away from their neighbourhood (Malik, 1989).
    static func rmssd(_ intervals: [Int]) -> Double? {
        let clean = normal(intervals)
        var sum = 0.0
        var count = 0
        for (previous, next) in zip(clean, clean.dropFirst()) {
            guard let previous, let next else { continue }
            sum += (next - previous) * (next - previous)
            count += 1
        }
        return count >= 30 ? (sum / Double(count)).squareRoot() : nil
    }

    /// Rejected beats stay as `nil`, so two beats around a gap are never compared.
    private static func normal(_ intervals: [Int]) -> [Double?] {
        let values = intervals.map(Double.init)
        return values.indices.map { index in
            let value = values[index]
            guard (300...2000).contains(value) else { return nil }
            let window = values[max(0, index - 2)...min(values.count - 1, index + 2)].filter { (300...2000).contains($0) }
            guard let median = Statistics.median(window), abs(value - median) <= 0.2 * median else { return nil }
            return value
        }
    }

    /// Breaths per minute from respiratory sinus arrhythmia: the strongest rhythm between 0.15 and 0.4 Hz
    /// in the R-R intervals of one five-minute window.
    static func respiration(_ intervals: [Int]) -> Double? {
        let clean = normal(intervals).compactMap(\.self)
        guard clean.count >= 120, let mean = Statistics.mean(clean) else { return nil }
        var times: [Double] = []
        var clock = 0.0
        for interval in clean { clock += interval / 1000; times.append(clock) }
        var best = (power: 0.0, frequency: 0.0)
        var total = 0.0
        var steps = 0.0
        for frequency in stride(from: 0.15, through: 0.40, by: 0.005) {
            var real = 0.0, imaginary = 0.0
            for (time, interval) in zip(times, clean) {
                let angle = 2 * Double.pi * frequency * time
                real += (interval - mean) * cos(angle)
                imaginary += (interval - mean) * sin(angle)
            }
            let power = real * real + imaginary * imaginary
            total += power
            steps += 1
            if power > best.power { best = (power, frequency) }
        }
        // Without a clear peak there is no breathing rhythm to report.
        guard total > 0, best.power > 4 * total / steps else { return nil }
        return best.frequency * 60
    }

    /// Slow against breathing rhythm in the R-R intervals (Task Force, 1996), as a logarithm.
    /// In deep sleep heart and breath swing together and it falls, in dreams it rises.
    static func balance(_ intervals: [Int]) -> Double? {
        let clean = normal(intervals).compactMap(\.self)
        guard clean.count >= 120, let mean = Statistics.mean(clean) else { return nil }
        let first = 0.04, step = 0.01, breath = 11
        var real = Array(repeating: 0.0, count: 37), imaginary = real
        var clock = 0.0
        for (index, interval) in clean.enumerated() {
            clock += interval / 1000
            let value = (interval - mean) * (0.5 - 0.5 * cos(2 * .pi * Double(index) / Double(clean.count)))
            // From one frequency to the next the angle grows by the same step, so it takes two sines a beat and not 37.
            var (x, y) = (cos(2 * .pi * first * clock), sin(2 * .pi * first * clock))
            let (dx, dy) = (cos(2 * .pi * step * clock), sin(2 * .pi * step * clock))
            for bin in real.indices {
                real[bin] += value * x
                imaginary[bin] += value * y
                (x, y) = (x * dx - y * dy, x * dy + y * dx)
            }
        }
        let power = zip(real, imaginary).map { $0 * $0 + $1 * $1 }
        let slow = power[..<breath].reduce(0, +), fast = power[breath...].reduce(0, +)
        return slow > 0 && fast > 0 ? log(slow / fast) : nil
    }

    /// The mean pulse while asleep. WHOOP's resting rate is within one beat of it, so its days and ours can be compared.
    static func restingRate(_ samples: ArraySlice<Sample>, in night: Night) -> Double? {
        var spans = night.spans[...]
        let rates = samples.compactMap { sample -> Double? in
            while let span = spans.first, Int(span.end.timeIntervalSince1970) <= sample.time { spans.removeFirst() }
            return sample.worn && spans.first?.stage != .awake ? sample.heartRate.map(Double.init) : nil
        }
        return rates.count >= 1200 ? Statistics.mean(rates) : nil
    }
}

/// Cardiovascular load on the 0–21 scale WHOOP users know. Own formula, not WHOOP's.
nonisolated enum Load {
    /// Share of heart-rate reserve (Karvonen, 1957).
    static func reserve(_ rate: Double, resting: Double, maximum: Double) -> Double {
        maximum > resting ? min(max((rate - resting) / (maximum - resting), 0), 1) : 0
    }

    /// Training impulse of one minute (Banister, 1991). Everyday heart rates below a quarter of the reserve do not count.
    static func impulse(_ reserve: Double) -> Double {
        reserve < 0.25 ? 0 : reserve * 0.64 * exp(1.92 * reserve)
    }

    /// Logarithmic: the first minutes of effort count most, the way from 18 to 21 is long.
    /// The scale was fitted against activities with a known WHOOP strain and lands about one point away from it on average.
    static func strain(_ impulse: Double) -> Double { min(21 * log(1 + impulse / 3) / log(151), 21) }

    /// The strain that suits a recovery, in whole numbers.
    static func target(_ recovery: Int) -> ClosedRange<Double> {
        let low = (4 + 0.1 * Double(recovery)).rounded()
        return low...(low + 4)
    }

    /// Zones 1–5 start at 50, 60, 70, 80 and 90 % of maximum heart rate.
    static func zone(_ rate: Double, maximum: Double) -> Int? {
        let index = Int((rate / maximum * 10).rounded(.down)) - 5
        return index < 0 ? nil : min(index, 4)
    }

    static func zoneBounds(maximum: Double) -> [ClosedRange<Int>] {
        (0..<5).map { index in
            let low = Int((maximum * (0.5 + 0.1 * Double(index))).rounded())
            let high = index == 4 ? Int(maximum) : Int((maximum * (0.6 + 0.1 * Double(index))).rounded()) - 1
            return low...max(low, high)
        }
    }
}

nonisolated enum Energy {
    /// kcal of all recorded minutes: resting burn (Mifflin-St Jeor, 1990), and during effort what the heart rate says (Keytel, 2005).
    static func total(_ minutes: [Minute], resting: Double, maximum: Double, body: DayBuilder.Body, year: Int) -> Double? {
        guard let weight = body.weight, let height = body.height, let born = body.birthYear, let sex = body.sex, !minutes.isEmpty else { return nil }
        let age = Double(year - born), isMale = sex == .male
        let base = (10 * weight + 6.25 * height - 5 * age + (isMale ? 5 : -161)) / 1440
        return minutes.reduce(0) { sum, minute in
            guard Load.reserve(minute.rate, resting: resting, maximum: maximum) >= 0.3 else { return sum + 1.2 * base }
            let effort = isMale ? -55.0969 + 0.6309 * minute.rate + 0.1988 * weight + 0.2017 * age
                : -20.4022 + 0.4472 * minute.rate - 0.1263 * weight + 0.074 * age
            return sum + max(effort / 4.184, 1.2 * base)
        }
    }
}

/// How far the heart runs above its resting rate, without what walking adds. 0 is calm, 3 is high, as on WHOOP's scale. Own formula.
nonisolated enum Stress {
    enum Zone: Int, CaseIterable, Sendable {
        case low, medium, high
        /// Judges the number as it is shown, with one digit.
        init(_ level: Double) {
            let shown = (level * 10).rounded() / 10
            self = shown < 1 ? .low : shown < 2 ? .medium : .high
        }
    }

    struct Point: Sendable, Equatable {
        var date: Date
        /// `nil` without a pulse.
        var level: Double?
        var isAsleep = false
    }

    static func level(_ rate: Double, resting: Double, maximum: Double) -> Double {
        min(max((rate - resting + 8) / (0.4 * (maximum - resting)), 0), 1) * 3
    }

    /// Minutes awake in each zone, from low to high.
    static func minutes(_ levels: [Point]) -> [Int] {
        levels.reduce(into: [0, 0, 0]) { sums, point in if !point.isAsleep, let level = point.level { sums[Zone(level).rawValue] += Int(Curve.step / 60) } }
    }

    static func mean(_ levels: [Point]) -> Double? { Statistics.mean(levels.compactMap { $0.isAsleep ? nil : $0.level }) }

    /// The whole day from falling asleep. `fallback` stands in for the resting rate of a day without a night.
    static func levels(_ day: Day, fallback: Double? = nil) -> [Point] {
        guard let resting = day.restingRate ?? fallback else { return [] }
        let maximum = Double(day.maximumRate ?? 190), awake = day.night?.end ?? .distantPast
        return day.curve.values.enumerated().map { index, rate in
            let date = day.curve.start.addingTimeInterval(Double(index) * Curve.step)
            let walking = day.curve.walking.flatMap { $0.indices.contains(index) ? $0[index] : nil } ?? 0
            return Point(date: date, level: rate > 0 ? level(Double(rate) - Double(walking), resting: resting, maximum: maximum) : nil, isAsleep: date < awake)
        }
    }
}

/// What walking adds to the pulse. Fitted against a day with WHOOP's own stress curve beside it, where it brought the walks from 2.2 to WHOOP's 1.4.
nonisolated enum Walking {
    /// Steps per minute for each minute, keyed by its time. `nil` when nothing counted steps.
    static func pace(_ minutes: [Minute]) -> [Int: Double]? {
        guard minutes.contains(where: { $0.steps != nil }) else { return nil }
        var result: [Int: Double] = [:], last: (time: Int, steps: Int)?
        for minute in minutes {
            var pace = 0.0
            if let last, let steps = minute.steps {
                let passed = max(Double(minute.time - last.time) / 60, 1)
                // A counter that fell began anew, and nobody takes more than 250 steps a minute.
                if passed <= 5 { pace = min(max(Double(steps - last.steps) / passed, 0), 250) / Day.stepsPerStep }
            }
            if let steps = minute.steps { last = (minute.time, steps) }
            result[minute.time] = pace
        }
        return result
    }

    /// Beats per minute that come from walking, for each minute, keyed by its time. `nil` when nothing counted steps.
    static func beats(_ minutes: [Minute]) -> [Int: Double]? {
        guard let paces = pace(minutes) else { return nil }
        var result: [Int: Double] = [:], effort = 0.0, last: Int?
        for minute in minutes {
            let pace = paces[minute.time] ?? 0, passed = last.map { max(Double(minute.time - $0) / 60, 1) } ?? 1
            last = minute.time
            // The heart needs about three minutes to answer and six to calm down.
            effort += (pace - effort) * (1 - exp(-passed / (pace > effort ? 3 : 6)))
            result[minute.time] = 0.3 * effort
        }
        return result
    }

    /// The minutes on the way somewhere. Around the house the wrist collects steps too, but never minute after minute.
    static func steady(_ minutes: [Minute]) -> Set<Int> {
        guard let paces = pace(minutes) else { return [] }
        return Set(paces.keys.filter { time in Statistics.median((-2...2).map { paces[time + 60 * $0] ?? 0 })! >= 60 })
    }
}
