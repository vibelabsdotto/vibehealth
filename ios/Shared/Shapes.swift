import SwiftUI

// What app and widget draw with.

extension Color {
    nonisolated static let sheet = Color(hex: 0x0D0D0D)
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
            let from = points[index], to = points[index + 1], third = (to.x - from.x) / 3
            path.addCurve(to: to, control1: CGPoint(x: from.x + third, y: from.y + tangents[index] * third),
                          control2: CGPoint(x: to.x - third, y: to.y - tangents[index + 1] * third))
        }
        return path
    }
}
