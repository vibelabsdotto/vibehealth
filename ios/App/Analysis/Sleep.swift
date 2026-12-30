import Foundation
import simd

/// Finds the night and its stages in the per-second stream of a wrist sensor.
///
/// Sleep window: posture-change method of van Hees et al. (2015, 2018), confirmed by heart rate.
/// Stages: own scoring of heart rate, its rhythm against the breath and movement, smoothed with a Viterbi pass.
/// An estimate, not a sleep lab. Light versus deep is the least certain part.
nonisolated enum SleepAnalysis {
    static let epoch = 30

    struct Epoch: Sendable {
        var time: Int
        var rate: Double?
        var variability: Double?
        /// Every second's pulse.
        var rates: [Double] = []
        /// Largest posture change in degrees.
        var movement: Double
        /// Seconds in which the wrist moved at all.
        var stirred = 0
        /// False for the live stream, which carries nothing but the pulse.
        var hasPosture: Bool
        var intervals: [Int]
        var worn: Bool
    }

    /// Longest sleep window in the samples, which must be sorted by time.
    static func night(in samples: [Sample]) -> Night? {
        let epochs = epochs(from: samples)
        guard let window = window(in: epochs) else { return nil }
        let asleep = Array(epochs[window])
        let hasRate = asleep.filter { $0.rate != nil }.count > asleep.count / 2
        let stages = hasRate ? stages(for: asleep) : wakefulness(asleep)
        return night(asleep, stages: stages, hasStages: hasRate)
    }

    /// The night between two times you set yourself. They stand as they are, only what happened in between is measured.
    static func night(in samples: [Sample], from start: Date, to end: Date) -> Night? {
        let first = Int(start.timeIntervalSince1970) / epoch * epoch, last = Int(end.timeIntervalSince1970) / epoch * epoch
        let known = Dictionary(epochs(from: samples.filter { $0.time >= first && $0.time < last }).map { ($0.time, $0) }, uniquingKeysWith: { $1 })
        // Twenty minutes of data are the least that says anything.
        guard known.values.count(where: \.worn) * epoch >= 20 * 60 else { return nil }
        let asleep = stride(from: first, to: last, by: epoch).map {
            known[$0] ?? Epoch(time: $0, rate: nil, variability: nil, movement: 0, hasPosture: false, intervals: [], worn: false)
        }
        let hasRate = asleep.count { $0.rate != nil } > asleep.count / 2
        var stages = hasRate ? stages(for: asleep) : wakefulness(asleep)
        for index in asleep.indices where !asleep[index].worn { stages[index] = .light }
        for index in stages.indices { if stages[index] == .awake { stages[index] = .light } else { break } }
        for index in stages.indices.reversed() { if stages[index] == .awake { stages[index] = .light } else { break } }
        return night(asleep, stages: stages, hasStages: hasRate)
    }

    /// Sleep during the day. Needs posture, because a quiet hour at the desk has the same pulse.
    static func naps(in samples: [Sample], after wake: Date) -> [Nap] {
        let epochs = epochs(from: samples)
        guard epochs.count > 120 else { return [] }
        let quiet = quietRate(epochs)
        // Within the first hour it is lying on, not a nap.
        let earliest = Int(wake.timeIntervalSince1970) + 3600
        var naps: [Nap] = []
        for block in calmBlocks(in: epochs, quiet: quiet) where epochs[block.lowerBound].time >= earliest && looksAsleep(epochs[block], quiet: quiet) {
            let start = Date(timeIntervalSince1970: Double(epochs[block.lowerBound].time))
            let end = Date(timeIntervalSince1970: Double(epochs[block.upperBound - 1].time + epoch))
            // Turning over does not make it two.
            if let last = naps.last, start.timeIntervalSince(last.end) < 20 * 60 { naps[naps.count - 1].end = end } else { naps.append(Nap(start: start, end: end)) }
        }
        return naps
    }

    static func epochs(from samples: [Sample]) -> [Epoch] {
        guard let first = samples.first, let last = samples.last else { return [] }
        var result: [Epoch] = []
        result.reserveCapacity((last.time - first.time) / epoch + 1)
        var index = 0
        var posture: Double?, lastSeen: (time: Int, gravity: SIMD3<Float>)?
        var time = first.time - first.time % epoch
        while time <= last.time {
            var rates: [Double] = []
            var intervals: [Int] = []
            var movement = 0.0
            var worn = 0, count = 0, stirred = 0
            var fives: [Int: [Double]] = [:]
            while index < samples.count, samples[index].time < time + epoch {
                let sample = samples[index]
                index += 1
                count += 1
                if sample.worn { worn += 1 }
                if let rate = sample.heartRate, sample.worn { rates.append(Double(rate)) }
                intervals += sample.rr
                if let gravity = sample.gravity {
                    fives[(sample.time - time) / 5, default: []].append(angle(gravity))
                    if let lastSeen, sample.time - lastSeen.time <= 2, length(gravity - lastSeen.gravity) > 0.02 { stirred += 1 }
                    lastSeen = (sample.time, gravity)
                }
            }
            for key in fives.keys.sorted() {
                let next = Statistics.median(fives[key]!)!
                if let posture { movement = max(movement, abs(next - posture)) }
                posture = next
            }
            if count == 0 { posture = nil }
            result.append(Epoch(time: time, rate: Statistics.mean(rates), variability: Statistics.deviation(rates), rates: rates,
                                movement: movement, stirred: stirred, hasPosture: !fives.isEmpty, intervals: intervals, worn: count > 0 && worn * 2 >= count))
            time += epoch
        }
        return result
    }

    /// Forearm angle against the horizontal.
    private static func angle(_ g: SIMD3<Float>) -> Double {
        Double(atan2(g.z, (g.x * g.x + g.y * g.y).squareRoot())) * 180 / .pi
    }

    /// At least twenty minutes without a real change of posture.
    private static func calmBlocks(in epochs: [Epoch], quiet: Double) -> [Range<Int>] {
        // Still means less than 5° posture change across five minutes, or a sleeping pulse where posture is unknown.
        let calm = epochs.indices.map { index -> Bool in
            let around = epochs[max(0, index - 5)...min(epochs.count - 1, index + 5)]
            let restless = around.filter { !$0.worn || $0.movement > 5 }.count
            if !epochs[index].hasPosture, let rate = Statistics.median(around.compactMap(\.rate)), rate > quiet { return false }
            return restless <= 2
        }
        var blocks: [Range<Int>] = []
        var start: Int?
        for index in 0...calm.count {
            if index < calm.count, calm[index] { start = start ?? index } else if let begin = start {
                if (index - begin) * epoch >= 20 * 60 { blocks.append(begin..<index) }
                start = nil
            }
        }
        return blocks
    }

    private static func looksAsleep(_ block: ArraySlice<Epoch>, quiet: Double) -> Bool {
        guard block.count(where: \.hasPosture) * 2 > block.count, let rate = Statistics.mean(block.compactMap(\.rate)) else { return false }
        return rate <= quiet
    }

    /// Woken up, tossed about and gone back to sleep: the pulse stays down and the wrist lies still most of the time.
    /// Sitting or lying awake it does so for about a third of the time, and it never stays calm for twenty minutes.
    private static func dozesOn(_ epochs: [Epoch], through gap: Range<Int>, into block: Range<Int>, quiet: Double) -> Bool {
        guard gap.count * epoch < 3 * 3600, looksAsleep(epochs[block], quiet: quiet) else { return false }
        let still = epochs[gap].count { $0.worn && $0.hasPosture && $0.movement <= 5 }
        guard still * 2 >= gap.count, let rate = Statistics.median(epochs[gap].compactMap(\.rate)) else { return false }
        return rate <= quiet
    }

    private static func window(in epochs: [Epoch]) -> Range<Int>? {
        guard epochs.count > 120 else { return nil }
        let quiet = quietRate(epochs)
        let blocks = calmBlocks(in: epochs, quiet: quiet)
        var merged: [Range<Int>] = []
        for block in blocks {
            // A quiet half hour on the sofa looks like sleep to the pulse. Without posture it must be longer than the gap to count.
            let hasPosture = epochs[block].filter(\.hasPosture).count * 2 > block.count
            let reach = hasPosture ? 60 * 60 : min(60 * 60, min(merged.last?.count ?? 0, block.count) * epoch)
            if let last = merged.last, (block.lowerBound - last.upperBound) * epoch < reach {
                merged[merged.count - 1] = last.lowerBound..<block.upperBound
            } else { merged.append(block) }
        }
        let day = Statistics.median(epochs.compactMap(\.rate))
        return merged.indices
            .filter { merged[$0].count * epoch >= 2 * 3600 }
            .filter { index in
                guard let day, let rate = Statistics.mean(epochs[merged[index]].compactMap(\.rate)) else { return true }
                return rate <= day * 1.08
            }
            .map { index in
                // Only forwards. An evening on the sofa never becomes part of the night after it.
                var night = merged[index]
                for next in merged[(index + 1)...] {
                    guard dozesOn(epochs, through: night.upperBound..<next.lowerBound, into: next, quiet: quiet) else { break }
                    night = night.lowerBound..<next.upperBound
                }
                return night
            }
            .max { $0.count < $1.count }
            .map { widened($0, in: epochs, quiet: quiet) }
    }

    /// Dozing off and dozing on belong to the night, though you turn over too often for twenty calm minutes there.
    /// It reaches as far as the wrist lies still for three quarters of every ten minutes, an hour at most.
    private static func widened(_ night: Range<Int>, in epochs: [Epoch], quiet: Double) -> Range<Int> {
        func isStill(_ index: Int) -> Bool { epochs[index].worn && epochs[index].hasPosture && epochs[index].movement <= 5 && epochs[index].stirred < 5 }
        func belongs(_ stretch: Range<Int>) -> Bool {
            guard epochs.indices.contains(stretch.lowerBound), stretch.upperBound <= epochs.count else { return false }
            guard stretch.count(where: isStill) * 4 >= stretch.count * 3, let rate = Statistics.median(epochs[stretch].compactMap(\.rate)) else { return false }
            return rate <= quiet
        }
        var (first, last) = (night.lowerBound, night.upperBound)
        while night.lowerBound - first < 120, belongs(first - 20..<first) { first -= 1 }
        while last - night.upperBound < 120, belongs(last..<last + 20) { last += 1 }
        // The last stretch reaches up to ten minutes further than its first step.
        if first < night.lowerBound { first = (first - 19..<first).first { index in (index..<first).allSatisfy(isStill) } ?? first }
        if last > night.upperBound { last = (last..<last + 19).last { index in (last...index).allSatisfy(isStill) }.map { $0 + 1 } ?? last }
        return first..<last
    }

    /// Up to here a pulse counts as asleep: a little below the middle between night and day, with room for dreams.
    private static func quietRate(_ epochs: [Epoch]) -> Double {
        let rates = epochs.compactMap(\.rate)
        guard let low = Statistics.percentile(rates, 0.1), let high = Statistics.percentile(rates, 0.8) else { return 0 }
        return max(low + 0.45 * (high - low), low * 1.18)
    }

    private static func wakefulness(_ epochs: [Epoch]) -> [Stage] {
        epochs.indices.map { index in
            // Cole-Kripke idea: an epoch counts as awake when it and its neighbours move.
            let around = epochs[max(0, index - 2)...min(epochs.count - 1, index + 2)]
            return around.filter { $0.movement > 12 }.count >= 3 ? .awake : .light
        }
    }

    /// A waking shows as a wrist that moves and a pulse that jumps, or as one that hardly stops moving. It lasts until the pulse has settled again.
    private static func wakings(_ epochs: [Epoch]) -> [Bool] {
        let calm = epochs.indices.map { index in
            Statistics.percentile(epochs[max(0, index - 10)...min(epochs.count - 1, index + 10)].compactMap(\.rate), 0.35)
        }
        var awake = epochs.indices.map { index -> Bool in
            if epochs[index].stirred >= 15 { return true }
            guard epochs[index].stirred >= 3, let calm = calm[index] else { return false }
            let around = epochs[index...min(epochs.count - 1, index + 1)].flatMap(\.rates)
            return (around.max() ?? 0) >= calm + 12
        }
        for index in epochs.indices.dropFirst() where !awake[index] && awake[index - 1] {
            guard let rate = epochs[index].rate, let calm = calm[index] else { continue }
            if rate > calm + 5 { awake[index] = true }
        }
        // Within a minute between two wakings nobody has slept.
        var last: Int?
        for index in epochs.indices where awake[index] {
            if let last, index - last <= 3 { for between in last..<index { awake[between] = true } }
            last = index
        }
        // Half a minute on its own is turning over.
        return awake.indices.map { index in
            awake[index] && (index > 0 && awake[index - 1] || index + 1 < awake.count && awake[index + 1])
        }
    }

    /// Weighed against what WHOOP made of the same nights. Both looked at the same wrist.
    private static func stages(for epochs: [Epoch]) -> [Stage] {
        let awake = wakings(epochs)
        let asleep = epochs.indices.map { awake[$0] ? nil : epochs[$0] }
        let measured = epochs.indices.map { index -> (spread: Double?, balance: Double?, level: Double?) in
            let around = asleep[max(0, index - 5)...min(epochs.count - 1, index + 5)].compactMap(\.self)
            let nearby = asleep[max(0, index - 80)...min(epochs.count - 1, index + 80)].compactMap { $0?.rate }
            let rates = around.flatMap(\.rates)
            let level = Statistics.median(nearby).flatMap { usual in Statistics.mean(rates).map { $0 - usual } }
            return (Statistics.deviation(rates).map { log($0 + 0.3) }, Vitals.balance(around.flatMap(\.intervals)), level)
        }
        let spread = standardized(measured.map(\.spread)), balance = standardized(measured.map(\.balance)), level = standardized(measured.map(\.level))
        let scores = epochs.indices.map { index -> [Double] in
            // A waking interrupts a stage, it does not end it.
            guard !awake[index] else { return [0, 0, 0] }
            let progress = Double(index) / Double(epochs.count)
            // In dreams the pulse wanders and lets go of the breath. In deep sleep it is steady and follows it.
            let unrest = 0.7 * spread[index] + 0.7 * balance[index]
            return [
                -1.1 + 1.1 * unrest + 0.2 * level[index] + 0.5 * progress - (index * epoch < 3600 ? 1.2 : 0),
                0,
                -0.8 - 1.4 * unrest - 0.7 * progress - 0.1 * Double(epochs[index].stirred),
            ]
        }
        return zip(awake, smoothest(scores)).map { $0 ? .awake : [.rem, .light, .deep][$1] }
    }

    /// Missing values become 0, the night's average.
    private static func standardized(_ values: [Double?]) -> [Double] {
        let known = values.compactMap(\.self)
        guard let mean = Statistics.mean(known), let spread = Statistics.deviation(known), spread > 0 else {
            return values.map { _ in 0 }
        }
        return values.map { $0.map { min(max(($0 - mean) / spread, -2.5), 2.5) } ?? 0 }
    }

    /// Viterbi: the most plausible sequence when every change of stage has a price.
    private static func smoothest(_ scores: [[Double]]) -> [Int] {
        let price = 4.5
        guard var total = scores.first else { return [] }
        var origin: [[Int]] = []
        for score in scores.dropFirst() {
            let best = total.indices.max { total[$0] < total[$1] }!
            var from = Array(repeating: 0, count: total.count)
            total = total.indices.map { stage in
                let stays = total[stage] >= total[best] - price
                from[stage] = stays ? stage : best
                return (stays ? total[stage] : total[best] - price) + score[stage]
            }
            origin.append(from)
        }
        var state = total.indices.max { total[$0] < total[$1] }!
        var path = [state]
        for from in origin.reversed() { state = from[state]; path.append(state) }
        return path.reversed()
    }

    private static func night(_ epochs: [Epoch], stages: [Stage], hasStages: Bool) -> Night? {
        // The night starts and ends asleep.
        guard let first = stages.firstIndex(where: { $0 != .awake }),
              let last = stages.lastIndex(where: { $0 != .awake }), last > first else { return nil }
        var spans: [StageSpan] = []
        for index in first...last {
            let start = Date(timeIntervalSince1970: Double(epochs[index].time))
            let end = start.addingTimeInterval(Double(epoch))
            if spans.last?.stage == stages[index] { spans[spans.count - 1].end = end } else {
                spans.append(StageSpan(stage: stages[index], start: start, end: end))
            }
        }
        return Night(start: spans.first!.start, end: spans.last!.end, spans: spans, hasStages: hasStages)
    }
}
