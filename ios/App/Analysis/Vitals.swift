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

    /// Lowest five-minute average.
    static func restingRate(_ samples: ArraySlice<Sample>) -> Double? {
        let buckets = Dictionary(grouping: samples.filter { $0.worn && $0.heartRate != nil }) { $0.time / 300 }
        return buckets.values.filter { $0.count >= 60 }
            .compactMap { Statistics.mean($0.map { Double($0.heartRate!) }) }.min()
    }
}

/// Cardiovascular load on the 0–21 scale WHOOP users know. Own formula, not WHOOP's.
nonisolated enum Load {
    /// Share of heart-rate reserve (Karvonen, 1957).
    static func reserve(_ rate: Double, resting: Double, maximum: Double) -> Double {
        maximum > resting ? min(max((rate - resting) / (maximum - resting), 0), 1) : 0
    }

    /// Training impulse of one minute (Banister, 1991). Everyday heart rates below 30 % reserve do not count.
    static func impulse(_ reserve: Double) -> Double {
        reserve < 0.3 ? 0 : reserve * 0.64 * exp(1.92 * reserve)
    }

    /// Rises quickly at first and never quite reaches 21.
    static func strain(_ impulse: Double) -> Double { 21 * (1 - exp(-impulse / 110)) }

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
