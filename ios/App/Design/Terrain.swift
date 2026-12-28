import SwiftUI

/// Heart rate as terrain. A fixed 24 hours wide, one height per ten minutes, 0 is the plain.
nonisolated struct Terrain: Sendable, Equatable {
    static let count = 145
    static let span: TimeInterval = 86400
    var heights: [Double]

    static let plain = Terrain(heights: Array(repeating: plainHeight, count: count))
    static let plainHeight = 0.05

    /// Calm swells for places without measurements. Deliberately too smooth to pass for a heart rate.
    static func swell(_ phase: Double, height: Double = 0.3) -> Terrain {
        Terrain(heights: (0..<count).map { index in
            let x = Double(index) / Double(count - 1)
            return height * (0.62 + 0.30 * sin(x * 4.4 + phase) + 0.08 * sin(x * 9.1 + phase * 2.3))
        })
    }

    /// `rate` answers with beats per minute or `nil` for a gap.
    init(start: Date, scale: ClosedRange<Double>, rate: (Date) -> Double?) {
        var known: [(index: Int, height: Double)] = []
        for index in 0..<Self.count {
            let date = start.addingTimeInterval(Double(index) * 600)
            let around = [-300.0, 0, 300].compactMap { rate(date.addingTimeInterval($0)) }.sorted()
            guard !around.isEmpty else { continue }
            known.append((index, Self.height(around[around.count / 2], scale: scale)))
        }
        var raw = [Double?](repeating: nil, count: Self.count)
        for (index, height) in known { raw[index] = height }
        // Short gaps are bridged, long ones fall back to the plain.
        for (left, right) in zip(known, known.dropFirst()) where right.index - left.index > 1 && right.index - left.index <= 6 {
            for index in (left.index + 1)..<right.index {
                let share = Double(index - left.index) / Double(right.index - left.index)
                raw[index] = left.height + (right.height - left.height) * share
            }
        }
        // The measured part ends as a slope, not as a cliff.
        if let last = known.last {
            for (offset, share) in [0.55, 0.22, 0.06].enumerated() where last.index + offset + 1 < Self.count {
                raw[last.index + offset + 1] = Self.plainHeight + (last.height - Self.plainHeight) * share
            }
        }
        let filled = raw.map { $0 ?? Self.plainHeight }
        heights = filled.indices.map { index in
            // A light three-point filter turns readings into hills without moving a peak.
            guard index > 0, index < filled.count - 1, raw[index] != nil else { return filled[index] }
            return max(filled[index - 1] * 0.25 + filled[index] * 0.5 + filled[index + 1] * 0.25, Self.plainHeight)
        }
    }

    init(heights: [Double]) { self.heights = heights }

    /// Square root, so that a quiet night keeps its shape next to a hard workout.
    static func height(_ rate: Double, scale: ClosedRange<Double>) -> Double {
        let share = (rate - scale.lowerBound) / (scale.upperBound - scale.lowerBound)
        return max(min(share, 1), 0).squareRoot() * (1 - plainHeight) + plainHeight
    }

    func height(at x: Double) -> Double {
        let position = min(max(x, 0), 1) * Double(heights.count - 1)
        let index = min(Int(position), heights.count - 2)
        return heights[index] + (heights[index + 1] - heights[index]) * (position - Double(index))
    }

    func peak(in range: ClosedRange<Double>) -> Double {
        let last = Double(heights.count - 1)
        let bounds = Int(max(range.lowerBound, 0) * last)...Int(min(range.upperBound, 1) * last)
        return heights[bounds].max() ?? 0
    }
}

/// A filled ridge. `rise` lets it grow out of the plain.
nonisolated struct Ridge: Shape {
    var terrain: Terrain
    var band: CGFloat
    /// Distance of the plain from the lower edge.
    var base: CGFloat
    var rise: Double = 1
    /// An open line along the crest instead of the filled body.
    var isCrest = false
    var until: Double = 1

    var animatableData: AnimatablePair<Double, CGFloat> {
        get { .init(rise, base) }
        set { rise = newValue.first; base = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        let heights = terrain.heights
        let step = rect.width / CGFloat(heights.count - 1)
        let limit = isCrest ? max(Int(until * Double(heights.count - 1)), 1) : heights.count - 1
        let points = (0...limit).map { index in
            CGPoint(x: rect.minX + CGFloat(index) * step,
                    y: rect.maxY - base - band * CGFloat(Terrain.plainHeight + (heights[index] - Terrain.plainHeight) * rise))
        }
        var path = Path.monotone(points)
        if !isCrest {
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
            path.closeSubpath()
        }
        return path
    }
}

extension Path {
    /// Fritsch–Carlson interpolation. Never overshoots, so no peak is higher than what was measured.
    nonisolated static func monotone(_ points: [CGPoint]) -> Path {
        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: first)
        guard points.count > 2 else {
            points.dropFirst().forEach { path.addLine(to: $0) }
            return path
        }
        let slopes = zip(points, points.dropFirst()).map { ($1.y - $0.y) / max($1.x - $0.x, .ulpOfOne) }
        var tangents = [slopes[0]]
        for index in 1..<slopes.count {
            let left = slopes[index - 1], right = slopes[index]
            tangents.append(left * right <= 0 ? 0 : 2 * left * right / (left + right))
        }
        tangents.append(slopes[slopes.count - 1])
        for index in 0..<slopes.count {
            let from = points[index], to = points[index + 1]
            let third = (to.x - from.x) / 3
            path.addCurve(to: to, control1: CGPoint(x: from.x + third, y: from.y + tangents[index] * third),
                          control2: CGPoint(x: to.x - third, y: to.y - tangents[index + 1] * third))
        }
        return path
    }
}
