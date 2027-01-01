import ActivityKit
import AlarmKit
import AppIntents
import SwiftUI
import UserNotifications

/// The iPhone's half of the alarm. The sample world gets one that stays quiet.
protocol Bell: AnyObject {
    /// `nil` as long as nobody was asked.
    var mayRing: Bool? { get }
    func askToRing() async -> Bool
    /// From now on exactly these. None takes back everything that is set.
    func set(_ rings: Set<AlarmPlan.Ring>) async throws
    func mayRemind() async -> Bool?
    func askToRemind() async -> Bool
    func remind(_ reminder: Reminder?) async
}

/// The one word in the evening.
nonisolated struct Reminder: Equatable, Sendable {
    static let category = "night", morning = "morning"
    enum Answer: String { case confirm, skip }
    var date: Date
    var lightsOut: Date
    var wake: Date
    var need: Double
    var isSleepMode = false
}

/// AlarmKit keeps the alarm itself: it rings with the app closed, after a restart, in silent mode and in every Focus.
final class SystemBell: Bell {
    var mayRing: Bool? {
        switch AlarmManager.shared.authorizationState {
        case .authorized: true
        case .denied: false
        default: nil
        }
    }

    @concurrent func askToRing() async -> Bool { (try? await AlarmManager.shared.requestAuthorization()) == .authorized }
    func set(_ rings: Set<AlarmPlan.Ring>) async throws { try await Self.set(rings, tint: Stage.light.tint) }

    @concurrent private static func set(_ rings: Set<AlarmPlan.Ring>, tint: Color) async throws {
        let manager = AlarmManager.shared, alarms = try manager.alarms
        // One that is ringing belongs to whoever stops it, and it is there again tomorrow.
        guard !alarms.contains(where: { $0.state == .alerting }) else { return }
        var missing = rings, old: [UUID] = []
        for alarm in alarms where alarm.schedule.flatMap(AlarmPlan.Ring.init).flatMap({ missing.remove($0) }) == nil { old.append(alarm.id) }
        // The new ones come first, so that there is never a moment without.
        let title: LocalizedStringResource = "Guten Morgen"
        for ring in missing {
            let attributes = AlarmAttributes<NoMetadata>(presentation: AlarmPresentation(alert: .init(title: title)), tintColor: tint)
            _ = try await manager.schedule(id: UUID(), configuration: .alarm(schedule: ring.schedule, attributes: attributes, stopIntent: StopAlarm()))
        }
        for id in old { try? manager.cancel(id: id) }
    }

    // MARK: Evening

    private let center = UNUserNotificationCenter.current()

    func mayRemind() async -> Bool? {
        switch await center.notificationSettings().authorizationStatus {
        case .notDetermined: nil
        case .denied: false
        default: true
        }
    }

    func askToRemind() async -> Bool { (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false }

    func remind(_ reminder: Reminder?) async {
        let waiting = await center.pendingNotificationRequests().first { $0.identifier == Reminder.category }
        center.removePendingNotificationRequests(withIdentifiers: [Reminder.category])
        guard let reminder else { return center.removeDeliveredNotifications(withIdentifiers: [Reminder.category]) }
        let morning = DayKey(reminder.wake).description
        // Moved forward past this moment, it comes now. One that has already been shown does not come again.
        let isDue = waiting?.content.userInfo[Reminder.morning] as? String == morning && reminder.lightsOut > .now
        guard reminder.date > .now || isDue else { return }
        center.setNotificationCategories([UNNotificationCategory(identifier: Reminder.category, actions: [
            UNNotificationAction(identifier: Reminder.Answer.confirm.rawValue, title: String(localized: "Passt")),
            UNNotificationAction(identifier: Reminder.Answer.skip.rawValue, title: String(localized: "Diesmal ohne Wecker")),
        ], intentIdentifiers: [])])
        let content = UNMutableNotificationContent()
        content.title = String(localized: "Licht aus um \(Words.time(reminder.lightsOut))")
        content.body = reminder.isSleepMode
            ? String(localized: "Tippe auf „Jetzt schlafen“, wenn es so weit ist. Sonst klingelt der Wecker um \(Words.time(reminder.wake)).")
            : String(localized: "Dein Wecker geht um \(Words.time(reminder.wake)). Das reicht für \(Words.clock(reminder.need)) h Schlaf.")
        content.categoryIdentifier = Reminder.category
        content.sound = .default
        content.userInfo = [Reminder.morning: morning]
        let time = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: max(reminder.date, .now.addingTimeInterval(3)))
        try? await center.add(UNNotificationRequest(identifier: Reminder.category, content: content, trigger: UNCalendarNotificationTrigger(dateMatching: time, repeats: false)))
    }
}

private nonisolated struct NoMetadata: AlarmMetadata {}

private nonisolated extension AlarmPlan.Ring {
    static let names: [Locale.Weekday] = [.sunday, .monday, .tuesday, .wednesday, .thursday, .friday, .saturday]

    var schedule: Alarm.Schedule {
        .relative(.init(time: .init(hour: minutes / 60, minute: minutes % 60), repeats: .weekly(weekdays.sorted().map { Self.names[$0 - 1] })))
    }

    init?(_ schedule: Alarm.Schedule) {
        guard case let .relative(relative) = schedule, case let .weekly(days) = relative.repeats else { return nil }
        self.init(minutes: relative.time.hour * 60 + relative.time.minute, weekdays: Set(days.compactMap { Self.names.firstIndex(of: $0) }.map { $0 + 1 }))
    }
}

/// Stopping the alarm wakes the app: the next ring is set, and the night is already here when you look at it.
struct StopAlarm: LiveActivityIntent {
    static let title: LocalizedStringResource = "Wecker ausschalten"
    static let isDiscoverable = false

    func perform() async throws -> some IntentResult {
        await Host.current?.wokenUp()
        return .result()
    }
}

/// For made-up nights. Takes everything and makes no sound.
final class SilentBell: Bell {
    private(set) var mayRing: Bool?
    private var mayNotify: Bool?
    private(set) var rings: Set<AlarmPlan.Ring> = []
    private(set) var reminder: Reminder?
    private let answer: Bool

    init(answer: Bool = true, isAsked: Bool = false) {
        self.answer = answer
        if isAsked { (mayRing, mayNotify) = (answer, answer) }
    }

    func askToRing() async -> Bool { mayRing = answer; return answer }
    func set(_ rings: Set<AlarmPlan.Ring>) async throws { self.rings = rings }
    func mayRemind() async -> Bool? { mayNotify }
    func askToRemind() async -> Bool { mayNotify = answer; return answer }
    func remind(_ reminder: Reminder?) async { self.reminder = reminder }
}
