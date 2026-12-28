import Foundation
import WidgetKit

extension Snapshot {
    private static var lastReload = Date.distantPast

    static func publish(_ day: Day, line: DayLine, isSample: Bool) {
        let snapshot = Snapshot(day: day.key.date, score: day.score, sleep: day.sleepPerformance, minutesAsleep: day.night?.minutesAsleep,
                                strain: day.strain.map { ($0 * 10).rounded() / 10 }, isSample: isSample,
                                line: line.isEmpty ? nil : stride(from: 0, to: DayLine.count, by: 3).map { line.known[$0] ? (line.heights[$0] * 100).rounded() / 100 : nil },
                                look: UserDefaults.standard.string(forKey: Look.key))
        let previous = read()
        guard snapshot != previous else { return }
        snapshot.write()
        // iOS allows a few dozen refreshes a day. New scores go out at once, the pulse of the day every quarter of an hour.
        guard previous?.day != snapshot.day || previous?.score != snapshot.score || previous?.sleep != snapshot.sleep || previous?.look != snapshot.look
            || previous?.isSample != isSample || Date.now.timeIntervalSince(lastReload) > 900 else { return }
        lastReload = .now
        WidgetCenter.shared.reloadAllTimelines()
    }

    static func clear() {
        remove()
        WidgetCenter.shared.reloadAllTimelines()
    }
}
