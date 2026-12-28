import SwiftUI

/// The outline of a chart that stands on the horizon.
nonisolated enum Profile: Equatable, Sendable {
    /// Heights at equal distances.
    case smooth([Double])
    /// Terraces with a start and end between 0 and 1.
    case steps([Step])

    struct Step: Equatable, Sendable { var from: Double; var to: Double; var height: Double }

    func height(at x: Double) -> Double {
        switch self {
        case let .smooth(heights):
            guard heights.count > 1 else { return heights.first ?? 0 }
            let position = min(max(x, 0), 1) * Double(heights.count - 1), index = min(Int(position), heights.count - 2)
            return heights[index] + (heights[index + 1] - heights[index]) * (position - Double(index))
        case let .steps(steps): return steps.first { x >= $0.from && x < $0.to }?.height ?? steps.last?.height ?? 0
        }
    }

    func shape(band: CGFloat, base: CGFloat, rise: Double = 1) -> ProfileShape { ProfileShape(profile: self, band: band, base: base, rise: rise) }

    static func level(_ stage: Stage) -> Double {
        switch stage {
        case .awake: 1
        case .rem: 0.72
        case .light: 0.42
        case .deep: 0.14
        }
    }

    static func night(_ night: Night) -> Profile {
        let length = max(night.end.timeIntervalSince(night.start), 1)
        return .steps(night.spans.map {
            Step(from: $0.start.timeIntervalSince(night.start) / length, to: $0.end.timeIntervalSince(night.start) / length, height: level($0.stage))
        })
    }

    /// Strain so far, on the same 24 hours as the landscape.
    static func strain(_ day: Day) -> Profile { .smooth(strainCourse(day).map { $0 / 21 }) }

    static func strainCourse(_ day: Day) -> [Double] {
        let resting = day.restingRate ?? 60, maximum = Double(day.maximumRate ?? 190)
        let wake = day.night?.end ?? day.curve.start
        var total = 0.0
        var course = [0.0]
        for (index, value) in day.curve.values.enumerated() {
            let date = day.curve.start.addingTimeInterval(Double(index) * Curve.step)
            if value > 0, date >= wake { total += 5 * Load.impulse(Load.reserve(Double(value), resting: resting, maximum: maximum)) }
            course.append(Load.strain(total))
        }
        // The stored value comes from minutes. The five-minute curve only gives the course.
        guard let last = course.last, last > 0, let strain = day.strain else { return course }
        return course.map { $0 * strain / last }
    }
}

nonisolated struct ProfileShape: Shape {
    var profile: Profile
    var band: CGFloat
    var base: CGFloat
    var rise: Double
    var animatableData: Double {
        get { rise }
        set { rise = newValue }
    }

    func path(in rect: CGRect) -> Path {
        func y(_ height: Double) -> CGFloat { rect.maxY - base - band * CGFloat(height * rise) }
        var path = Path()
        switch profile {
        case let .smooth(heights):
            guard heights.count > 1 else { return path }
            path = .monotone(heights.enumerated().map { index, height in
                CGPoint(x: rect.minX + rect.width * CGFloat(index) / CGFloat(heights.count - 1), y: y(height))
            })
        case let .steps(steps):
            guard let first = steps.first else { return path }
            path.move(to: CGPoint(x: rect.minX + rect.width * first.from, y: y(first.height)))
            for step in steps {
                path.addLine(to: CGPoint(x: rect.minX + rect.width * step.from, y: y(step.height)))
                path.addLine(to: CGPoint(x: rect.minX + rect.width * step.to, y: y(step.height)))
            }
        }
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}
