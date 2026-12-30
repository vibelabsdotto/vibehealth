import SwiftUI

/// The day as a black mountain with a white edge. Stress glows underneath it in its colours. App and widget draw it alike.
nonisolated enum Skyline {
    static let low = Color(hex: 0x3EA6FF), medium = Color(hex: 0x35DD8B), high = Color(hex: 0xFF9130)

    /// How high a stress level from 0 to 3 stands, 0 to 1. The scale is the same every day, so a calm day looks calm.
    static func height(of level: Double) -> Double { min(0.06 + level / 2.7, 1) }

    static func tint(at height: Double) -> Color { height < Self.height(of: 1) ? low : height < Self.height(of: 2) ? medium : high }

    /// Straight from one side of a gap to the other. Sport is no stress, and must not leave a peak without a line.
    static func bridged(_ values: [Double?]) -> [Double] {
        let measured = values.indices.filter { values[$0] != nil }
        guard let first = measured.first, let last = measured.last else { return values.map { _ in 0 } }
        var result = values.indices.map { values[$0] ?? ($0 < first ? values[first]! : values[last]!) }
        for (from, to) in zip(measured, measured.dropFirst()) where to - from > 1 {
            for index in from + 1..<to { result[index] = values[from]! + (values[to]! - values[from]!) * Double(index - from) / Double(to - from) }
        }
        return result
    }

    /// `last` is where the line ends when that is not the last known value, as in the middle of an activity.
    /// `ground` and `peak` are where the heights 0 and 1 lie. `scale` is 1 on the full width of an iPhone.
    static func draw(_ points: [CGPoint], known: [Bool], last: Int? = nil, isStress: Bool, ground: CGFloat, peak: CGFloat, scale: CGFloat, in context: GraphicsContext, size: CGSize) {
        guard points.count == known.count, !points.isEmpty else { return }
        var body = Path.monotone(points)
        body.addLine(to: CGPoint(x: size.width, y: size.height))
        body.addLine(to: CGPoint(x: 0, y: size.height))
        context.fill(body, with: .color(.black))

        func shading(_ stops: [(level: Double, color: Color)]) -> GraphicsContext.Shading {
            .linearGradient(Gradient(stops: stops.map { .init(color: $0.color, location: height(of: $0.level)) }), startPoint: CGPoint(x: 0, y: ground), endPoint: CGPoint(x: 0, y: peak))
        }
        let pieces = pieces(known).map { Path.monotone(Array(points[$0])) }
        if isStress {
            context.drawLayer { layer in
                layer.clip(to: body)
                layer.addFilter(.blur(radius: 12 * scale))
                layer.opacity = 0.78
                for piece in pieces { layer.stroke(piece, with: shading([(0, low), (0.8, low), (1.2, medium), (1.6, medium), (2, high)]), style: StrokeStyle(lineWidth: 34 * scale, lineJoin: .round)) }
            }
        }
        // What was measured gets a full line. Gaps are only hinted at.
        let style = StrokeStyle(lineWidth: max(2.4 * scale, 1.8), lineCap: .round, lineJoin: .round)
        if let first = known.firstIndex(of: true), let last = last ?? known.lastIndex(of: true), last > first {
            context.stroke(.monotone(Array(points[first...last])), with: .color(.ink.opacity(0.28)), style: style)
        }
        for piece in pieces { context.stroke(piece, with: isStress ? shading([(1.85, .ink), (2.05, high)]) : .color(.ink), style: style) }
    }

    /// Where values follow each other without a gap.
    private static func pieces(_ known: [Bool]) -> [ClosedRange<Int>] {
        known.indices.filter { known[$0] }.reduce(into: []) { pieces, index in
            if let last = pieces.last, last.upperBound == index - 1 { pieces[pieces.count - 1] = last.lowerBound...index } else { pieces.append(index...index) }
        }
    }
}
