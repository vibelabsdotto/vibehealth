import Foundation

/// Everything the landscape of one day is drawn from.
nonisolated struct DayScene: Equatable, Sendable {
    var key: DayKey
    var score: Int?
    var weather: Weather
    var start: Date
    var front: Terrain
    /// Far to near: the days before, aligned by clock time.
    var back: [Terrain]
    /// Where the measured part ends. The rest of the day is still a plain.
    var lived: Double
    var isMeasured: Bool

    func fraction(of date: Date) -> Double { date.timeIntervalSince(start) / Terrain.span }
    func date(at fraction: Double) -> Date { start.addingTimeInterval(fraction * Terrain.span) }

    static let empty = DayScene(key: .today, weather: .fog, start: DayKey.today.date, front: .swell(1.2, height: 0.16),
                                back: [.swell(0.2, height: 0.55), .swell(2.6, height: 0.42), .swell(4.4, height: 0.3)],
                                lived: 0, isMeasured: false)
}

extension AppModel {
    func scene(_ key: DayKey) -> DayScene {
        let day = day(key)
        var scene = DayScene.empty
        scene.key = key
        scene.score = day.score
        scene.weather = Weather(score: day.score)
        guard !day.curve.isEmpty, let range = day.curve.range else {
            scene.start = day.night?.start ?? key.date
            return scene
        }
        let start = day.curve.start
        let scale = Self.scale(low: day.restingRate ?? Double(range.lowerBound), high: Double(range.upperBound))
        scene.start = start
        scene.front = Terrain(start: start, scale: scale) { day.curve.rate(at: $0).map(Double.init) }
        let last = day.curve.values.lastIndex { $0 > 0 } ?? 0
        scene.lived = min(max(scene.fraction(of: start.addingTimeInterval(Double(last) * Curve.step)), 0), 1)
        scene.isMeasured = true
        scene.back = [3, 2, 1].map { offset in
            let candidates = [self.day(key.advanced(by: -offset)), self.day(key.advanced(by: 1 - offset))].map(\.curve)
            let shift = -86400 * Double(offset)
            guard !candidates[0].isEmpty else { return DayScene.empty.back[3 - offset] }
            return Terrain(start: start, scale: scale) { date in
                candidates.lazy.compactMap { $0.rate(at: date.addingTimeInterval(shift)) }.first.map(Double.init)
            }
        }
        return scene
    }

    private static func scale(low: Double, high: Double) -> ClosedRange<Double> { (low - 6)...max(high, low + 85) }
}
