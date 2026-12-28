import SwiftUI

/// The day as a small being. Your body gives it colour, skin and eyes, your entry gives it a face.
nonisolated struct Creature: Equatable, Sendable {
    /// 0 to 100.
    var recovery: Int?
    /// 0 to 3.
    var stress: Double?
    /// 0 to 21.
    var strain: Double?
    /// 0 to 100.
    var sleep: Double?
    /// `nil` sleeps until there is an entry.
    var mood: (lightness: Double, tension: Double)?
    var gratitude = 0
    var seed: UInt64
    /// Days since the reference date. Five shapes and six ornaments make thirty days without a repetition.
    private var number: Int

    static func == (lhs: Creature, rhs: Creature) -> Bool { lhs.values(turn: .zero, assembly: 1) == rhs.values(turn: .zero, assembly: 1) }

    init(day: Day, moods: [Mood]) {
        recovery = day.score
        stress = day.stress
        strain = day.strain
        sleep = day.sleepPerformance ?? day.night.map { min($0.minutesAsleep / 480, 1) * 100 }
        if !moods.isEmpty {
            mood = (moods.map(\.lightness).reduce(0, +) / Double(moods.count), moods.map(\.tension).reduce(0, +) / Double(moods.count))
        }
        gratitude = min(moods.reduce(0) { $0 + $1.gratitude.count }, 3)
        // The date alone decides about shape and ornament, so every day keeps its own.
        number = Int((day.key.date.timeIntervalSinceReferenceDate / 86400).rounded())
        seed = day.key.description.utf8.reduce(14_695_981_039_346_656_037) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }
    }

    /// A good day, for the first launch.
    static var example: Creature {
        var creature = Creature(day: Day(key: DayKey(string: "2026-05-17")), moods: [])
        (creature.recovery, creature.stress, creature.strain, creature.sleep, creature.mood, creature.gratitude) = (88, 0.8, 12, 90, (0.84, 0.35), 3)
        return creature
    }

    /// In the order the shader reads them.
    func values(turn: CGPoint, assembly: Double) -> [Double] {
        var generator = Generator(state: seed)
        let body = Self.colour(recovery), stressed = min(max((stress ?? 0.6) / 3, 0), 1), slept = min(max((sleep ?? 75) / 100, 0), 1)
        let rim = Self.mix(stressed < 0.5 ? (0.24, 0.65, 1) : (0.21, 0.87, 0.55), stressed < 0.5 ? (0.21, 0.87, 0.55) : (1, 0.57, 0.19), stressed < 0.5 ? stressed * 2 : stressed * 2 - 1)
        let belly = Self.mix((0.42, 0.24, 0.96), (0.36, 0.72, 1), slept)
        let harmonics = [0.055, 0.04, 0.02, 0.05].map { $0 * generator.next(in: -1...1) }
        // A curl on a pear looks like something else, so it gets arms.
        let shape = number * 2 % 5, feature = shape == 2 && number * 5 % 6 == 3 ? 5 : number * 5 % 6
        return [body.0, body.1, body.2, rim.0, rim.1, rim.2, belly.0, belly.1, belly.2,
                stressed, min(max((strain ?? 8) / 21, 0), 1), min(max((0.82 - slept) / 0.45, 0), 1),
                mood?.lightness ?? 0.5, mood?.tension ?? 0.3, mood == nil ? 0 : 1, Double(gratitude),
                turn.x, turn.y] + harmonics + [Double(feature), generator.next(in: 0...6.28), assembly, Double(shape)]
    }

    private static func colour(_ score: Int?) -> (Double, Double, Double) {
        guard let score else { return (0.70, 0.71, 0.75) }
        switch score {
        case 80...: return (0.13, 0.93, 0.40)
        case 67...: return (0.42, 0.88, 0.30)
        case 50...: return (1, 0.84, 0.12)
        case 34...: return (1, 0.68, 0.10)
        default: return (1, 0.25, 0.30)
        }
    }

    private static func mix(_ a: (Double, Double, Double), _ b: (Double, Double, Double), _ t: Double) -> (Double, Double, Double) {
        (a.0 + (b.0 - a.0) * t, a.1 + (b.1 - a.1) * t, a.2 + (b.2 - a.2) * t)
    }

    private struct Generator {
        var state: UInt64
        mutating func next(in range: ClosedRange<Double>) -> Double {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return range.lowerBound + Double((z ^ (z >> 31)) >> 11) / Double(1 << 53) * (range.upperBound - range.lowerBound)
        }
    }
}

/// Numbers that a change moves together.
nonisolated struct Values: VectorArithmetic, Sendable {
    var numbers: [Double] = []
    static var zero: Values { Values() }
    static func + (lhs: Values, rhs: Values) -> Values { join(lhs, rhs, +) }
    static func - (lhs: Values, rhs: Values) -> Values { join(lhs, rhs, -) }
    mutating func scale(by factor: Double) { for index in numbers.indices { numbers[index] *= factor } }
    var magnitudeSquared: Double { numbers.reduce(0) { $0 + $1 * $1 } }
    private static func join(_ a: Values, _ b: Values, _ operation: (Double, Double) -> Double) -> Values {
        let count = max(a.numbers.count, b.numbers.count)
        return Values(numbers: (0..<count).map { operation($0 < a.numbers.count ? a.numbers[$0] : 0, $0 < b.numbers.count ? b.numbers[$0] : 0) })
    }
}

struct CreatureView: View {
    var creature: Creature
    /// Where it looks, -1 to 1.
    var turn = CGPoint.zero
    /// 0 is a handful of droplets, 1 is whole.
    var assembly = 1.0
    var isAlive = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase

    var body: some View {
        let isMoving = isAlive && !reduceMotion && phase == .active
        TimelineView(.animation(minimumInterval: 1 / 40, paused: !isMoving)) { context in
            CreatureBody(values: Values(numbers: creature.values(turn: turn, assembly: assembly)),
                         time: isMoving ? context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 10_000) : 1.4)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

/// A day before its entry: a plain pearl, as large as the one that everything flows into.
struct Pearl: View {
    var creature: Creature
    /// The canvas on which a creature assembles.
    static let stage: CGFloat = 330
    var body: some View {
        CreatureView(creature: creature, assembly: 0).frame(width: Self.stage, height: Self.stage).frame(width: 64, height: 64).allowsHitTesting(false)
    }
}

private struct CreatureBody: View, Animatable {
    var values: Values
    var time: Double
    var animatableData: Values {
        get { values }
        set { values = newValue }
    }
    var body: some View {
        Rectangle().fill(.white).colorEffect(ShaderLibrary.creature(.boundingRect, .float(time), .floatArray(values.numbers.map(Float.init))))
    }
}
