import SwiftUI

/// The light behind the day. Its colour is the state, and the more recovered you are, the further it reaches.
struct Aura: View {
    var level: Level
    /// 0 to 1.
    var amount: Double
    var beat: Date?
    var isMoving = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion || !isMoving || phase != .active)) { context in
            Light(time: context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 100_000), reach: 0.40 + 0.60 * amount, colors: level.light)
                .brightness(0.05 * pulse(context.date))
        }
        .background(Color.black)
        .accessibilityHidden(true)
    }

    /// Every heartbeat brightens the light a little.
    private func pulse(_ now: Date) -> Double {
        guard let beat, !reduceMotion else { return 0 }
        let age = now.timeIntervalSince(beat)
        return age < 0 || age > 1.2 ? 0 : exp(-age * 5) * min(age * 18, 1)
    }

    /// Four columns and five rows of colour. Slow waves move the inner points like folds in cloth.
    private struct Light: View, Animatable {
        var time: Double
        var reach: Double
        var colors: [Color]
        var animatableData: Double { get { reach } set { reach = newValue } }

        var body: some View {
            let bright = colors[0], full = colors[1], deep = colors[2]
            MeshGradient(width: 4, height: 5, points: points, colors: [
                full.mix(with: deep, by: 0.72), full.mix(with: deep, by: 0.6), full.mix(with: deep, by: 0.45), full.mix(with: deep, by: 0.4),
                full.mix(with: deep, by: 0.5), full.mix(with: deep, by: 0.12), full, full.mix(with: bright, by: 0.3),
                deep, full.mix(with: deep, by: 0.4), full.mix(with: bright, by: 0.3), full.mix(with: deep, by: 0.2),
                .black, deep.mix(with: .black, by: 0.45), deep.mix(with: .black, by: 0.3), deep.mix(with: .black, by: 0.6),
                .black, .black, .black, .black,
            ])
        }

        private var points: [SIMD2<Float>] {
            let rows: [Double] = [0, 0.26, 0.54, 0.84, 1]
            return (0..<5).flatMap { row in
                (0..<4).map { column in
                    let x = Double(column) / 3, edge = column == 0 || column == 3
                    // The last row stays on the lower edge, whatever the reach.
                    guard row > 0, row < 4 else { return SIMD2(Float(x), row == 0 ? 0 : 1) }
                    let phase = Double(row) * 1.7 + Double(column) * 2.3
                    let sway = 0.045 * sin(time * 0.33 + phase) + 0.02 * sin(time * 0.71 + phase * 1.9)
                    return SIMD2(Float(x + (edge ? 0 : 0.07 * sin(time * 0.27 + phase * 1.3))), Float(min(rows[row] * reach + sway * reach, 0.98)))
                }
            }
        }
    }
}
