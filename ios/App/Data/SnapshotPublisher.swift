import Foundation
import WidgetKit

extension Snapshot {
    static func publish(_ day: Day, isSample: Bool) {
        let snapshot = Snapshot(day: day.key.date, score: day.score, minutesAsleep: day.night?.minutesAsleep, strain: day.strain,
                                start: day.curve.start, rates: day.curve.values, isSample: isSample)
        guard snapshot != read() else { return }
        snapshot.write()
        WidgetCenter.shared.reloadAllTimelines()
    }

    static func clear() {
        remove()
        WidgetCenter.shared.reloadAllTimelines()
    }
}
