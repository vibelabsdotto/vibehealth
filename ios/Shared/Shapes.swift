import SwiftUI

// What app and widget draw with.

extension Color {
    /// Text on a filled surface.
    nonisolated static let onFill = Color(hex: 0x07100A)
    nonisolated static let sheet = Color(hex: 0x0D0D0D)
}

extension Level {
    /// Full colour at the surface, deeper below. `surface` is where it begins, as a share of the height.
    func fill(from surface: Double = 0) -> LinearGradient {
        let tint = self == .dialedIn ? Color(hex: 0x27CF66) : tint
        return LinearGradient(stops: [.init(color: tint, location: 0.05), .init(color: tint.mix(with: light[1], by: 0.5), location: 0.5), .init(color: light[1], location: 1)],
                              startPoint: UnitPoint(x: 0.5, y: min(surface, 0.8)), endPoint: UnitPoint(x: 0.5, y: min(surface, 0.8) + 0.75))
    }
}

/// A liquid surface. `slope` keeps it level when the phone is tilted.
nonisolated struct Wave: Shape {
    var surface: CGFloat
    var swell: CGFloat
    var time: Double
    var slope: CGFloat
    var animatableData: CGFloat { get { surface } set { surface = newValue } }

    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
            for x in stride(from: rect.minX, through: rect.maxX + 6, by: 6) {
                let wave = sin(x * 0.0165 + time * 0.9) * swell + sin(x * 0.031 - time * 1.25) * swell * 0.45
                path.addLine(to: CGPoint(x: x, y: surface + wave - (x - rect.midX) * slope))
            }
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            path.closeSubpath()
        }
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
            let from = points[index], to = points[index + 1], third = (to.x - from.x) / 3
            path.addCurve(to: to, control1: CGPoint(x: from.x + third, y: from.y + tangents[index] * third),
                          control2: CGPoint(x: to.x - third, y: to.y - tangents[index + 1] * third))
        }
        return path
    }
}
