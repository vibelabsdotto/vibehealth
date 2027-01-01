import Foundation
import Observation

/// Works out the next ring by itself, day after day, and keeps iPhone and strap on it.
@Observable final class AlarmKeeper {
    private(set) var settings: AlarmSettings { didSet { if settings != oldValue { defaults.set(try? JSONEncoder().encode(settings), forKey: "alarm") } } }
    private(set) var plan: AlarmPlan?
    /// What the strap has in its memory, as far as it said so.
    private(set) var strap: StrapAlarm? { didSet { if strap != oldValue { defaults.set(try? JSONEncoder().encode(strap), forKey: "strapAlarm") } } }
    /// What the iPhone has.
    private(set) var phone: Set<AlarmPlan.Ring> = []
    private(set) var mayRing: Bool?
    private(set) var mayRemind: Bool?
    private(set) var hasFailed = false
    /// Someone tapped the evening's notification.
    var isPlanWanted = false
    /// The dark screen of the night. Can be put aside without ending anything.
    var isNightShown = false
    var bedtime: Bedtime? { settings.bedtime }
    /// Whether something rings at the end of the coming night.
    var isArmed: Bool { bedtime != nil || settings.isOn && plan?.isSkipped == false }

    /// The coming night as the screens show it. In sleep mode, once the evening is here, that is the night you would get by going to bed now.
    func outlook(_ now: Date = .now) -> AlarmPlan? {
        guard var plan, settings.mode == .sleep, bedtime == nil, plan.isNear(now) else { return plan }
        let night = Bedtime(at: now, days: days)
        plan.night = SleepPlan.Tonight(need: night.need, awake: night.awake, lightsOut: now, wake: night.wake)
        plan.next = plan.night
        return plan
    }

    /// The way to the strap.
    @ObservationIgnored var tellStrap: (AlarmOrder?) async -> Void = { _ in }
    private let bell: any Bell
    private let defaults: UserDefaults
    private var days: [DayKey: Day] = [:]
    private var work: Task<Void, Never>?
    private var pause: Task<Void, Never>?
    private var reminder: Reminder??

    /// Enough to finish the evening.
    static let notice: TimeInterval = 3600
    /// So long the ring is left alone.
    static let ringing: TimeInterval = 120

    init(bell: any Bell, defaults: UserDefaults) {
        self.bell = bell
        self.defaults = defaults
        settings = defaults.data(forKey: "alarm").flatMap { try? JSONDecoder().decode(AlarmSettings.self, from: $0) } ?? .init()
        strap = defaults.data(forKey: "strapAlarm").flatMap { try? JSONDecoder().decode(StrapAlarm.self, from: $0) }
        mayRing = bell.mayRing
        isNightShown = bedtime != nil
    }

    // MARK: Yours to decide

    func turn(_ isOn: Bool) async {
        settings.isOn = isOn
        settings.skipped = nil
        update(isUp: !isOn)
        guard isOn else { return }
        await askToRing()
        if await bell.mayRemind() == nil { _ = await bell.askToRemind() }
        reminder = nil
        update()
    }

    func askToRing() async {
        if bell.mayRing == nil { _ = await bell.askToRing() }
        update()
    }

    /// Good night. From now on it is about enough sleep, whatever the clock says.
    func goodNight(now: Date = .now) async {
        settings.bedtime = Bedtime(at: now, days: days)
        isNightShown = true
        update(now: now)
        await askToRing()
    }

    /// The alarm of this one night, by hand. `nil` gives it back.
    func wake(at date: Date?, now: Date = .now) {
        guard var bedtime else { return }
        bedtime.isByHand = date != nil
        bedtime.wake = date ?? bedtime.planned
        settings.bedtime = bedtime
        replan(now)
        wait(1)
    }

    /// Up before the alarm. After a few hours this morning is done with, before that it was no night at all and the usual alarm is back.
    func goodMorning(now: Date = .now) {
        guard let bedtime else { return }
        settings.bedtime = nil
        settings.next = nil
        if now.timeIntervalSince(bedtime.start) > 3 * 3600 { settings.rang = now }
        isNightShown = false
        update(isUp: true, now: now)
    }

    func choose(_ mode: AlarmSettings.Mode) { settings.mode = mode; updateSoon() }
    func wake(at minutes: Int) { settings.fixed = minutes; updateSoon() }
    /// Only this once. The morning after rings again without anybody having to think of it.
    func skip(_ morning: DayKey? = nil) {
        guard let plan, settings.isOn, morning == nil || morning == plan.morning else { return }
        settings.skipped = plan.morning
        update()
    }
    func unskip() { settings.skipped = nil; update() }
    func confirm(_ morning: DayKey) { settings.confirmed = morning; update() }

    /// You are up. The strap may stop as well and gets its next time.
    func woken() { update(isUp: true) }

    // MARK: Day after day

    /// Safe to call at any time. Without a change nothing happens.
    func update(days: [DayKey: Day]? = nil, isUp: Bool = false, now: Date = .now) {
        if let days { self.days = days }
        pause?.cancel()
        if let next = settings.next, next <= now {
            settings.rang = next
            settings.next = nil
        }
        if let skipped = settings.skipped, skipped < DayKey(now) { settings.skipped = nil }
        if let bedtime {
            settings.bedtime = bedtime.wake > now ? bedtime.following(self.days[DayKey(bedtime.planned)]?.night, now: now) : nil
            if settings.bedtime == nil { isNightShown = false }
        }
        replan(now)
        if !isUp, let rang = settings.rang, now.timeIntervalSince(rang) < Self.ringing {
            return wait(rang.addingTimeInterval(Self.ringing).timeIntervalSince(now) + 1)
        }
        arrange(now)
    }

    /// While the wheel is still turning only the screen follows.
    private func updateSoon() {
        replan(.now)
        wait(1)
    }

    private func wait(_ seconds: TimeInterval) {
        pause?.cancel()
        pause = Task {
            try? await Task.sleep(for: .seconds(seconds))
            if !Task.isCancelled { update() }
        }
    }

    private func replan(_ now: Date) {
        plan = AlarmPlan(settings, days: days, now: now)
        if settings.mode != .fixed, bedtime == nil, let plan { settings.rhythm = plan.ring.minutes }
    }

    private func arrange(_ now: Date) {
        let plan = settings.isOn || bedtime != nil ? plan : nil
        settings.next = plan?.next.wake
        mayRing = bell.mayRing
        // A strap that never had an alarm from here is left alone.
        let order: AlarmOrder? = plan.map { .ring($0.next.wake) } ?? (strap == nil || strap?.time == nil && strap?.proof == .accepted ? nil : .off)
        let reminder = plan.map { Reminder(date: $0.next.lightsOut.addingTimeInterval(-Self.notice), lightsOut: $0.next.lightsOut, wake: $0.next.wake, need: $0.next.need,
                                                  isSleepMode: settings.mode == .sleep) }
        // One after the other, so that the last word is the one that counts.
        work = Task { [work] in
            await work?.value
            await tellStrap(order)
            do {
                // Setting one without having asked would ask by itself.
                if plan == nil || bell.mayRing == true { try await bell.set(plan?.rings ?? []) }
                phone = bell.mayRing == true ? plan?.rings ?? [] : []
                hasFailed = false
            } catch {
                phone = []
                hasFailed = plan != nil
            }
            mayRemind = await bell.mayRemind()
            if self.reminder != .some(reminder) {
                self.reminder = .some(reminder)
                await bell.remind(reminder)
            }
        }
    }

    /// Until everything asked for so far is done.
    func settle() async { while let running = work { await running.value; if running == work { return } } }

    func strapSaid(_ alarm: StrapAlarm) { strap = alarm }
    func strapLeft() { strap = nil }

    func erase() async {
        settings = .init()
        update()
        await settle()
        (strap, plan) = (nil, nil)
        for key in ["alarm", "strapAlarm"] { defaults.removeObject(forKey: key) }
    }
}
