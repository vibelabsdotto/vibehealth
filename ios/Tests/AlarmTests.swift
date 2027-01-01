import Foundation
import Testing
@testable import VibeHealth

@Suite struct AlarmPlanTests {
    private static let berlin: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }()
    private let calendar = Self.berlin

    private func date(_ text: String, _ calendar: Calendar = berlin) -> Date {
        let parts = text.split { !$0.isNumber }.compactMap { Int($0) }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: parts[3], minute: parts[4]))!
    }

    /// One night per wake time, the last one ends on `day`. Eight hours in bed, half an hour of it awake.
    private func days(until day: String, wakes: [String], hours: Double = 8) -> [DayKey: Day] {
        let last = calendar.startOfDay(for: date(day + " 12:00"))
        return Dictionary(uniqueKeysWithValues: wakes.enumerated().map { index, wake in
            let midnight = calendar.date(byAdding: .day, value: index - wakes.count + 1, to: last)!, time = wake.split(separator: ":").compactMap { Int($0) }
            let end = calendar.date(bySettingHour: time[0], minute: time[1], second: 0, of: midnight)!, start = end.addingTimeInterval(-hours * 3600)
            var day = Day(key: DayKey(midnight, calendar: calendar))
            day.night = Night(start: start, end: end, spans: [StageSpan(stage: .light, start: start, end: end.addingTimeInterval(-3000)), StageSpan(stage: .awake, start: end.addingTimeInterval(-3000), end: end.addingTimeInterval(-1200)),
                                                              StageSpan(stage: .light, start: end.addingTimeInterval(-1200), end: end)], hasStages: true)
            return (day.key, day)
        })
    }

    private func plan(_ settings: AlarmSettings, _ days: [DayKey: Day], _ now: String) throws -> AlarmPlan {
        try #require(AlarmPlan(settings, days: days, now: date(now), calendar: calendar))
    }

    @Test func rhythmFollowsTheLastNights() throws {
        let days = days(until: "2027-01-14", wakes: ["9:30", "6:58", "7:02", "7:05", "6:55", "9:40", "7:01", "7:03"])
        let plan = try plan(.init(isOn: true), days, "2027-01-14 21:00")
        #expect(plan.night.wake == date("2027-01-15 07:00"))
        #expect(plan.ring == .init(minutes: 420, weekdays: Set(1...7)))
        #expect(plan.night.awake == 30)
        // All of the sleep and the usual time awake fit in between, on a grid of five minutes.
        let room = plan.night.wake.timeIntervalSince(plan.night.lightsOut) / 60 - plan.night.need - 30
        #expect((0..<5).contains(room))
        #expect(plan.night.need > 480)
        #expect(plan.night.lightsOut < date("2027-01-14 23:00"))
    }

    /// Wake times on both sides of noon are half an hour apart, not half a day.
    @Test func lateSleepersKeepTheirRhythm() throws {
        let days = days(until: "2027-01-14", wakes: ["11:20", "12:20", "11:43", "12:10", "11:50", "12:05", "11:40"])
        for now in ["2027-01-14 20:00", "2027-01-15 01:00", "2027-01-15 04:30", "2027-01-15 09:00"] {
            let plan = try plan(.init(isOn: true), days, now)
            #expect(plan.night.wake == date("2027-01-15 11:50"), "at \(now)")
            #expect(plan.night.lightsOut > date("2027-01-15 02:00") && plan.night.lightsOut < date("2027-01-15 03:30"))
        }
        // The same around midnight.
        let nightShift = self.days(until: "2027-01-14", wakes: ["23:40", "0:20", "23:55", "0:05", "0:10"])
        #expect(SleepPlan.usualWake(nightShift.values.sorted { $0.key > $1.key }.compactMap(\.night), calendar: calendar) == 5)
    }

    @Test func rhythmNeedsThreeNights() {
        let two = days(until: "2027-01-14", wakes: ["7:00", "7:00"]), now = date("2027-01-14 21:00")
        #expect(AlarmPlan(.init(isOn: true), days: two, now: now, calendar: calendar) == nil)
        // Known once, it holds through weeks without a strap.
        #expect(AlarmPlan(.init(isOn: true, rhythm: 415), days: two, now: now, calendar: calendar)?.next.wake == date("2027-01-15 06:55"))
        #expect(AlarmPlan(.init(isOn: true, mode: .fixed, fixed: 400), days: [:], now: now, calendar: calendar)?.next.wake == date("2027-01-15 06:40"))
    }

    @Test func fixedTimeOnBothSidesOfMidnight() throws {
        let settings = AlarmSettings(isOn: true, mode: .fixed, fixed: 6 * 60 + 30), days = days(until: "2027-01-14", wakes: Array(repeating: "9:00", count: 7))
        #expect(try plan(settings, days, "2027-01-14 23:30").night.wake == date("2027-01-15 06:30"))
        #expect(try plan(settings, days, "2027-01-15 00:30").night.wake == date("2027-01-15 06:30"))
        #expect(try plan(settings, days, "2027-01-15 06:30").night.wake == date("2027-01-16 06:30"))
        #expect(try plan(settings, days, "2027-01-14 23:30").night.lightsOut == plan(settings, days, "2027-01-15 00:30").night.lightsOut)
        // An alarm just after midnight belongs to an evening before it.
        let early = try plan(.init(isOn: true, mode: .fixed, fixed: 10), days, "2027-01-14 15:00")
        #expect(early.night.wake == date("2027-01-15 00:10"))
        #expect(early.night.lightsOut < date("2027-01-14 16:00"))
    }

    @Test func tooLittleTimeLeft() throws {
        let night = try plan(.init(isOn: true, mode: .fixed, fixed: 360), days(until: "2027-01-14", wakes: Array(repeating: "7:00", count: 7)), "2027-01-15 02:00").night
        let share = night.share(at: date("2027-01-15 02:00"))
        #expect(share > 0.4 && share < 0.5)
        #expect(night.share(at: night.lightsOut) == 1)
        #expect(night.share(at: night.lightsOut.addingTimeInterval(-3600)) == 1)
        #expect(night.share(at: night.wake) == 0)
    }

    /// The clock on the wall decides when it rings, the hours that really pass when the light goes out.
    @Test(arguments: [("2027-03-27", "2027-03-28", 23.0), ("2027-10-30", "2027-10-31", 25.0)]) func clockChange(evening: String, morning: String, length: Double) throws {
        let days = days(until: evening, wakes: Array(repeating: "7:00", count: 7))
        for settings in [AlarmSettings(isOn: true), AlarmSettings(isOn: true, mode: .fixed, fixed: 420)] {
            let plan = try plan(settings, days, evening + " 20:00")
            #expect(plan.night.wake == date(morning + " 07:00"))
            #expect(plan.night.wake.timeIntervalSince(date(evening + " 07:00")) == length * 3600)
            #expect((0..<5).contains(plan.night.wake.timeIntervalSince(plan.night.lightsOut) / 60 - plan.night.need - plan.night.awake))
            #expect(plan.ring.minutes == 420)
        }
    }

    /// In another time zone a fixed time means the new clock. The rhythm stays with the body.
    @Test func anotherTimeZone() throws {
        var newYork = calendar
        newYork.timeZone = TimeZone(identifier: "America/New_York")!
        let days = days(until: "2027-01-14", wakes: Array(repeating: "11:45", count: 7)), now = date("2027-01-14 23:00")
        #expect(AlarmPlan(.init(isOn: true, mode: .fixed, fixed: 420), days: days, now: now, calendar: newYork)?.next.wake == date("2027-01-15 07:00", newYork))
        #expect(AlarmPlan(.init(isOn: true), days: days, now: now, calendar: newYork)?.next.wake == date("2027-01-15 11:45"))
    }

    @Test func skippingLastsOneMorning() throws {
        let days = days(until: "2027-01-14", wakes: Array(repeating: "7:00", count: 7))
        var settings = AlarmSettings(isOn: true, mode: .fixed, fixed: 420)
        settings.skipped = DayKey(string: "2027-01-15")
        let evening = try plan(settings, days, "2027-01-14 21:00")
        #expect(evening.isSkipped)
        #expect(evening.night.wake == date("2027-01-15 07:00"))
        #expect(evening.next.wake == date("2027-01-16 07:00"))
        // 15 January 2027 is a Friday. The iPhone rings on all other days, even if the app never runs again.
        #expect(evening.ring.weekdays == [1, 2, 3, 4, 5, 7])
        let after = try plan(settings, days, "2027-01-15 08:00")
        #expect(!after.isSkipped)
        #expect(after.next.wake == date("2027-01-16 07:00"))
        #expect(after.ring.weekdays == Set(1...7))
    }

    /// The night that just ended moves the usual time a little further. That must not ring again.
    @Test func oneRingPerMorning() throws {
        let days = days(until: "2027-01-15", wakes: ["7:00", "7:00", "7:00", "7:30", "7:30", "7:30", "7:30"])
        var settings = AlarmSettings(isOn: true)
        settings.rang = date("2027-01-15 07:00")
        let plan = try plan(settings, days, "2027-01-15 07:05")
        #expect(plan.next.wake == date("2027-01-16 07:30"))
        #expect(!plan.ring.weekdays.contains(6))
        settings = AlarmSettings(isOn: true, mode: .fixed, fixed: 9 * 60, rang: date("2027-01-15 07:00"))
        #expect(try self.plan(settings, days, "2027-01-15 07:05").next.wake == date("2027-01-16 09:00"))
    }

    /// The strap hands over the running night in pieces. The alarm that is set does not listen to them.
    @Test func aNightInPiecesMovesNothing() throws {
        var days = days(until: "2027-01-14", wakes: Array(repeating: "7:00", count: 7))
        var settings = AlarmSettings(isOn: true)
        settings.next = date("2027-01-15 07:00")
        let key = DayKey(string: "2027-01-15")
        var piece = Day(key: key)
        piece.night = Night(start: date("2027-01-14 23:00"), end: date("2027-01-15 05:30"), spans: [], hasStages: false)
        piece.sleepPerformance = 80
        days[key] = piece
        #expect(try plan(settings, days, "2027-01-15 05:40").next.wake == date("2027-01-15 07:00"))
        // Up early and without an alarm for today, it is about tomorrow.
        settings.next = nil
        #expect(try plan(settings, days, "2027-01-15 05:40").next.wake == date("2027-01-16 07:00"))
    }

    // MARK: Good night

    private func night(_ start: String, _ end: String, awake: Double = 0) -> Night {
        let (start, end) = (date(start), date(end))
        return Night(start: start, end: end, spans: [StageSpan(stage: .light, start: start, end: start.addingTimeInterval(3600)), StageSpan(stage: .awake, start: start.addingTimeInterval(3600), end: start.addingTimeInterval(3600 + awake * 60)),
                                                     StageSpan(stage: .light, start: start.addingTimeInterval(3600 + awake * 60), end: end)], hasStages: true)
    }

    /// Late to bed: all of the sleep, however late it gets. Early to bed: half an hour more, towards the usual time.
    @Test func enoughSleepComesFirst() {
        let days = days(until: "2027-01-14", wakes: Array(repeating: "7:00", count: 7))
        let late = Bedtime(at: date("2027-01-15 02:00"), days: days, calendar: calendar), early = Bedtime(at: date("2027-01-14 21:00"), days: days, calendar: calendar)
        for night in [late, early] { #expect(night.need > 480 && night.awake == 30) }
        #expect((0..<5).contains(late.wake.timeIntervalSince(late.start) / 60 - late.need - 30))
        #expect((30..<35).contains(early.wake.timeIntervalSince(early.start) / 60 - early.need - 30))
        // Never past the usual time only because of it.
        let close = Bedtime(at: date("2027-01-14 22:10"), days: days, calendar: calendar)
        #expect(close.wake == date("2027-01-15 07:00"))
        // Nothing known about you yet: eight hours.
        #expect(Bedtime(at: date("2027-01-15 02:00"), days: [:], calendar: calendar).wake == date("2027-01-15 10:00"))
    }

    @Test func theAlarmFollowsTheSleep() {
        let bed = Bedtime(at: date("2027-01-15 01:00"), days: [:], calendar: calendar)
        #expect(bed.wake == date("2027-01-15 09:00"))
        // Fell asleep fifty minutes later, and lay awake for half an hour.
        let later = bed.following(night("2027-01-15 01:50", "2027-01-15 05:00", awake: 30), now: date("2027-01-15 05:02"))
        #expect(later.slept == 160 && later.wake == date("2027-01-15 10:20"))
        // Five minutes are not worth telling anybody.
        #expect(later.following(night("2027-01-15 01:50", "2027-01-15 05:20", awake: 35), now: date("2027-01-15 05:22")).wake == later.wake)
        // Awake half the night: an hour and a half later is the end of it.
        #expect(bed.following(night("2027-01-15 01:10", "2027-01-15 08:00", awake: 200), now: date("2027-01-15 08:02")).wake == date("2027-01-15 10:30"))
        // About to ring, by hand, or an older night: it stays.
        #expect(bed.following(night("2027-01-15 01:10", "2027-01-15 08:50", awake: 200), now: date("2027-01-15 08:50")).wake == bed.wake)
        #expect(bed.following(night("2027-01-14 15:00", "2027-01-14 19:00"), now: date("2027-01-15 01:10")) == bed)
        var mine = bed
        mine.isByHand = true
        #expect(mine.following(night("2027-01-15 01:50", "2027-01-15 05:00", awake: 30), now: date("2027-01-15 05:02")).wake == bed.wake)
        // Enough already: soon, but not at once.
        #expect(bed.following(night("2027-01-14 22:00", "2027-01-15 08:00"), now: date("2027-01-15 08:05")).wake > date("2027-01-15 08:20"))
    }

    /// One night has its own ring. The mornings after it keep the usual one, even if the app never runs again.
    @Test func goodNightReplacesOneMorning() throws {
        let days = days(until: "2027-01-14", wakes: Array(repeating: "7:00", count: 7))
        var settings = AlarmSettings(isOn: true, mode: .fixed, fixed: 420)
        settings.bedtime = Bedtime(at: date("2027-01-15 02:00"), days: days, calendar: calendar)
        let wake = try #require(settings.bedtime?.wake), plan = try plan(settings, days, "2027-01-15 02:01")
        #expect(plan.next.wake == wake && wake > date("2027-01-15 10:00"))
        #expect(plan.morning == DayKey(string: "2027-01-15"))
        // 15 January 2027 is a Friday.
        #expect(plan.ring.weekdays == [6])
        #expect(plan.daily == .init(minutes: 420, weekdays: Set(1...7).subtracting([6])))
        settings.isOn = false
        #expect(try self.plan(settings, days, "2027-01-15 02:01").rings == [plan.ring])
        // Over, and it is about the usual alarm again.
        settings.isOn = true
        settings.rang = wake
        let after = try self.plan(settings, days, "2027-01-15 12:00")
        #expect(after.next.wake == date("2027-01-16 07:00") && after.daily == nil)
    }
}

@Suite struct AlarmKeeperTests {
    private let defaults = UserDefaults(suiteName: UUID().uuidString)!

    @MainActor private final class Orders { var all: [AlarmOrder?] = [] }

    /// Nights that end at the same time every day, up to yesterday, so that this morning is still to come or over, as the clock has it.
    private func keeper(_ bell: SilentBell, _ orders: Orders) -> AlarmKeeper {
        let keeper = AlarmKeeper(bell: bell, defaults: defaults)
        keeper.tellStrap = { orders.all.append($0) }
        return keeper
    }

    @Test func onStaysOnAndOffIsOff() async throws {
        let bell = SilentBell(), orders = Orders(), keeper = keeper(bell, orders)
        keeper.choose(.fixed)
        keeper.wake(at: 420)
        #expect(orders.all.allSatisfy { $0 == nil })
        await keeper.turn(true)
        await keeper.settle()
        let next = try #require(keeper.plan?.next.wake)
        #expect(bell.rings == [.init(minutes: 420, weekdays: Set(1...7))])
        #expect(orders.all.last == .some(.ring(next)))
        #expect(bell.reminder?.wake == next)

        // Another start of the app, nothing to confirm.
        let bellAgain = SilentBell(isAsked: true), again = self.keeper(bellAgain, orders)
        again.update()
        await again.settle()
        #expect(again.settings.isOn)
        #expect(bellAgain.rings == bell.rings)
        #expect(orders.all.last == .some(.ring(next)))

        // The strap is told until it has said yes, and then left alone.
        again.strapSaid(StrapAlarm(time: next, proof: .confirmed))
        await again.turn(false)
        await again.settle()
        #expect(bellAgain.rings.isEmpty && bellAgain.reminder == nil)
        #expect(orders.all.last == .some(.off))
        again.strapSaid(StrapAlarm(proof: .sent))
        again.update()
        await again.settle()
        #expect(orders.all.last == .some(.off))
        again.strapSaid(StrapAlarm(proof: .accepted))
        again.update()
        await again.settle()
        #expect(orders.all.last == .some(nil))
    }

    @Test func dayAfterDay() async throws {
        let bell = SilentBell(), orders = Orders(), keeper = keeper(bell, orders)
        keeper.choose(.fixed)
        keeper.wake(at: 420)
        await keeper.turn(true)
        await keeper.settle()
        let first = try #require(keeper.plan?.next.wake)
        func day(after date: Date) -> Date { Calendar.current.date(byAdding: .day, value: 1, to: date)! }

        // While it rings nobody is disturbed.
        let count = orders.all.count
        keeper.update(now: first.addingTimeInterval(30))
        await keeper.settle()
        #expect(orders.all.count == count)
        // Stopped by hand, or two minutes later, the next one is set.
        keeper.update(isUp: true, now: first.addingTimeInterval(40))
        await keeper.settle()
        #expect(orders.all.last == .some(.ring(day(after: first))))
        #expect(keeper.settings.rang == first)
    }

    @Test func skippedAndBack() async throws {
        let bell = SilentBell(), orders = Orders(), keeper = keeper(bell, orders)
        keeper.choose(.fixed)
        await keeper.turn(true)
        let plan = try #require(keeper.plan)
        // An answer to yesterday's notification does not count for today.
        keeper.skip(plan.morning.advanced(by: -1))
        #expect(keeper.plan?.isSkipped == false)
        keeper.skip(plan.morning)
        await keeper.settle()
        #expect(keeper.plan?.isSkipped == true)
        #expect(orders.all.last == .some(.ring(try #require(keeper.plan?.next.wake))))
        #expect(bell.rings.first?.weekdays.count == 6)
        keeper.unskip()
        await keeper.settle()
        #expect(orders.all.last == .some(.ring(plan.next.wake)))
        #expect(bell.rings.first?.weekdays.count == 7)
    }

    @Test func goodNightAndGoodMorning() async throws {
        let bell = SilentBell(), orders = Orders(), keeper = keeper(bell, orders), now = Date.now
        await keeper.goodNight(now: now)
        await keeper.settle()
        let wake = try #require(keeper.bedtime?.wake)
        #expect(keeper.isNightShown && keeper.isArmed && !keeper.settings.isOn)
        #expect(orders.all.last == .some(.ring(wake)))
        #expect(bell.rings.count == 1 && keeper.phone == bell.rings)
        // Another start of the app in the middle of the night.
        let again = self.keeper(SilentBell(isAsked: true), orders)
        #expect(again.bedtime == keeper.bedtime && again.isNightShown)

        // Not tired after all: nothing is left of it.
        keeper.strapSaid(StrapAlarm(time: wake, proof: .confirmed))
        keeper.goodMorning(now: now.addingTimeInterval(600))
        await keeper.settle()
        #expect(keeper.bedtime == nil && !keeper.isNightShown && keeper.settings.rang == nil)
        #expect(bell.rings.isEmpty && orders.all.last == .some(.off))

        // Slept until it rang. For two minutes nobody touches it, then it is over.
        await keeper.goodNight(now: now)
        await keeper.settle()
        let count = orders.all.count
        keeper.update(now: wake.addingTimeInterval(20))
        await keeper.settle()
        #expect(keeper.bedtime == nil && !keeper.isNightShown && orders.all.count == count && !bell.rings.isEmpty)
        keeper.update(now: wake.addingTimeInterval(130))
        await keeper.settle()
        #expect(bell.rings.isEmpty && orders.all.last == .some(.off))
    }

    /// Sleep mode knows no time of day. Without good night the rhythm wakes you, and the time you once chose plays no part.
    @Test func sleepModeIsItsOwn() async throws {
        let bell = SilentBell(), orders = Orders(), keeper = keeper(bell, orders), now = Date.now, calendar = Calendar.current
        // Every night of the last week ended at the time it will be in six hours.
        let usual = Date(timeIntervalSince1970: (now.addingTimeInterval(6 * 3600).timeIntervalSince1970 / 300).rounded() * 300)
        var days: [DayKey: Day] = [:]
        for back in 1...7 {
            let end = calendar.date(byAdding: .day, value: -back, to: usual)!, key = DayKey(end)
            days[key] = Day(key: key)
            days[key]?.night = Night(start: end.addingTimeInterval(-8 * 3600), end: end, spans: [.init(stage: .light, start: end.addingTimeInterval(-8 * 3600), end: end)], hasStages: true)
        }
        keeper.choose(.fixed)
        keeper.wake(at: 180)
        keeper.choose(.sleep)
        keeper.update(days: days, now: now)
        await keeper.turn(true)
        await keeper.settle()
        #expect(orders.all.last == .some(.ring(usual)) && bell.reminder?.isSleepMode == true)
        // Six hours are left, but the night on the screen is a whole one, and only saying good night makes it real.
        let outlook = try #require(keeper.outlook(now))
        #expect(outlook.night.lightsOut == now && outlook.night.wake > usual.addingTimeInterval(3600) && keeper.plan?.next.wake == usual)
        await keeper.goodNight(now: now)
        await keeper.settle()
        #expect(keeper.outlook(now) == keeper.plan && orders.all.last == .some(.ring(outlook.night.wake)))
        // With a time of day nothing of this shows.
        keeper.goodMorning(now: now.addingTimeInterval(60))
        keeper.choose(.rhythm)
        #expect(keeper.outlook(now) == keeper.plan && keeper.plan?.night.wake == usual)
    }

    /// Up after a real night, before the usual alarm: this morning it stays quiet.
    @Test func upBeforeTheUsualAlarm() async throws {
        let bell = SilentBell(), orders = Orders(), keeper = keeper(bell, orders), now = Date.now
        let usual = Calendar.current.dateComponents([.hour, .minute], from: now.addingTimeInterval(7 * 3600))
        keeper.choose(.fixed)
        keeper.wake(at: usual.hour! * 60 + usual.minute!)
        await keeper.turn(true)
        await keeper.goodNight(now: now)
        keeper.wake(at: now.addingTimeInterval(9 * 3600), now: now)
        keeper.update(now: now.addingTimeInterval(60))
        #expect(keeper.bedtime?.wake == now.addingTimeInterval(9 * 3600))
        keeper.goodMorning(now: now.addingTimeInterval(5 * 3600))
        await keeper.settle()
        #expect(try #require(keeper.plan?.next.wake) > now.addingTimeInterval(20 * 3600))
    }

    /// Without permission the iPhone stays quiet, the strap does not.
    @Test func refusedOnTheIPhone() async throws {
        let bell = SilentBell(answer: false), orders = Orders(), keeper = keeper(bell, orders)
        keeper.choose(.fixed)
        await keeper.turn(true)
        await keeper.settle()
        #expect(keeper.mayRing == false && keeper.phone.isEmpty && bell.rings.isEmpty)
        #expect(orders.all.last == .some(.ring(try #require(keeper.plan?.next.wake))))
    }

    @Test func nothingIsLeftAfterErasing() async {
        let bell = SilentBell(), orders = Orders(), keeper = keeper(bell, orders)
        keeper.choose(.fixed)
        await keeper.turn(true)
        await keeper.settle()
        keeper.strapSaid(StrapAlarm(time: keeper.plan?.next.wake, proof: .confirmed))
        await keeper.erase()
        #expect(bell.rings.isEmpty && bell.reminder == nil && keeper.strap == nil)
        #expect(orders.all.last == .some(.off))
        #expect(defaults.data(forKey: "alarm") == nil && defaults.data(forKey: "strapAlarm") == nil)
    }
}

@Suite struct StrapAlarmTests {
    /// What passed between app and strap, as type and command.
    private struct Line {
        var isSent: Bool, bytes: [UInt8]
        var type: UInt8 { bytes[4] }
        var command: UInt8 { bytes[6] }
        var payload: [UInt8] { Array(bytes[7..<(bytes.count - 4)]) }

        init?(_ text: String) {
            let parts = text.split(separator: " ", maxSplits: 2)
            guard parts.count == 3, parts[1] == ">" || parts[1] == "<" else { return nil }
            isSent = parts[1] == ">"
            let digits = Array(parts[2])
            bytes = stride(from: 0, to: digits.count, by: 2).compactMap { UInt8(String(digits[$0...($0 + 1)]), radix: 16) }
        }

        func isAsking(_ command: Command) -> Bool { isSent && self.command == command.rawValue }
        var isAlarm: Bool { [.setAlarm, .getAlarm, .disableAlarm].contains(where: isAsking) }
    }

    private func session(_ link: SimulatedLink) async throws -> StrapSession {
        let session = StrapSession(link: link, store: try Store(path: NSTemporaryDirectory() + UUID().uuidString + ".sqlite"))
        await session.setWatched(true)
        return session
    }

    @Test func exactBytes() {
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(AlarmOrder.ring(date).command.rawValue == 66)
        #expect(AlarmOrder.ring(date).payload == [0x01, 0x00, 0xD2, 0x49, 0x6B, 0x00, 0x00, 0x00, 0x00])
        #expect(AlarmOrder.off.command.rawValue == 69)
        #expect(AlarmOrder.off.payload == [0x01])
        let frame = Frame(type: PacketType.command, sequence: 5, command: 66, payload: AlarmOrder.ring(date).payload)
        #expect(Array(frame.bytes.prefix(17)) == [0xAA, 0x10, 0x00, 0x57, 0x23, 0x05, 0x42, 0x01, 0x00, 0xD2, 0x49, 0x6B, 0x00, 0x00, 0x00, 0x00, frame.bytes[16]])
    }

    /// Set right after the clock on every connection, and read back.
    @Test(.timeLimit(.minutes(1))) func setAgainAfterEveryConnection() async throws {
        let link = SimulatedLink(behavior: .init(discovery: 0, backlog: 120, pace: 0)), session = try await session(link)
        let time = Date(timeIntervalSince1970: (Date.now.timeIntervalSince1970 + 30_000).rounded(.down))
        await session.setAlarm(.ring(time))
        let run = Task { await session.run(known: SimulatedLink.id) }
        defer { run.cancel() }
        var lines: [Line] = [], confirmed = 0, synced = 0, notes: [String] = []
        for await update in session.updates {
            switch update {
            case let .passed(text): if let line = Line(text) { lines.append(line) }
            case let .note(text): notes.append(text)
            case .alarm(StrapAlarm(time: time, proof: .confirmed)): confirmed += 1
            case .synced:
                synced += 1
                if synced == 1 { link.disconnect(); link.connect(SimulatedLink.id) }
            default: break
            }
            if synced == 2 { break }
        }
        #expect(confirmed == 2)
        #expect(notes.contains { $0.hasPrefix("alarm read back") && $0.hasSuffix("as set") })
        let sent = lines.filter(\.isSent).map(\.command)
        #expect(sent.count { $0 == Command.setAlarm.rawValue } == 2)
        // The clock first, then the alarm, and only then the history.
        let clock = try #require(sent.lastIndex(of: Command.setClock.rawValue)), alarm = try #require(sent.lastIndex(of: Command.setAlarm.rawValue)), history = try #require(sent.lastIndex(of: Command.sendHistory.rawValue))
        #expect(clock < alarm && alarm < history)
        #expect(lines.first { $0.isAsking(.setAlarm) }?.payload == AlarmOrder.ring(time).payload)
    }

    /// Whatever is changed during a transfer waits for its end, and only the last word is sent.
    @Test(.timeLimit(.minutes(1))) func neverDuringATransfer() async throws {
        let session = try await session(SimulatedLink(behavior: .init(discovery: 0, backlog: 6000, pace: 0.02)))
        let run = Task { await session.run(known: SimulatedLink.id) }
        defer { run.cancel() }
        let time = Date(timeIntervalSince1970: (Date.now.timeIntervalSince1970 + 30_000).rounded(.down))
        var lines: [Line] = [], chunks = 0
        for await update in session.updates {
            switch update {
            case let .passed(text): if let line = Line(text) { lines.append(line) }
            case .receiving:
                chunks += 1
                if chunks == 2 { await session.setAlarm(.ring(time.addingTimeInterval(-600))) }
                if chunks == 4 { await session.setAlarm(.ring(time)) }
            case .stalled: Issue.record("stalled")
            default: break
            }
            if case .alarm(StrapAlarm(time: time, proof: .confirmed)) = update { break }
        }
        var isRunning = false, transfers = 0
        for line in lines {
            if line.isAsking(.sendHistory) { isRunning = true; transfers += 1 }
            if !line.isSent, line.type == PacketType.metadata, line.command == HistoryMarker.complete.rawValue { isRunning = false }
            #expect(!(isRunning && line.isAlarm))
        }
        #expect(transfers >= 1 && chunks >= 4)
        #expect(lines.filter { $0.isAsking(.setAlarm) }.map(\.payload) == [AlarmOrder.ring(time).payload])
    }

    @Test(.timeLimit(.minutes(1))) func switchedOff() async throws {
        let session = try await session(SimulatedLink(behavior: .init(discovery: 0, backlog: 60, pace: 0, readsAlarmBack: false)))
        let time = Date(timeIntervalSince1970: (Date.now.timeIntervalSince1970 + 30_000).rounded(.down))
        await session.setAlarm(.ring(time))
        let run = Task { await session.run(known: SimulatedLink.id) }
        defer { run.cancel() }
        var lines: [Line] = [], proofs: [StrapAlarm] = [], isDone = false
        for await update in session.updates {
            switch update {
            case let .passed(text): if let line = Line(text) { lines.append(line) }
            case let .alarm(state):
                proofs.append(state)
                isDone = state == StrapAlarm(proof: .accepted)
            case .synced: await session.setAlarm(.off)
            default: break
            }
            if isDone { break }
        }
        // It said yes but did not say which one it has, so it never counts as confirmed.
        #expect(proofs == [StrapAlarm(time: time, proof: .sent), StrapAlarm(time: time, proof: .accepted), StrapAlarm(proof: .sent), StrapAlarm(proof: .accepted)])
        #expect(lines.filter { $0.isAsking(.disableAlarm) }.map(\.payload) == [[1]])
    }

    /// A strap that never had an alarm from this app is not told anything about one.
    @Test(.timeLimit(.minutes(1))) func leftAlone() async throws {
        let session = try await session(SimulatedLink(behavior: .init(discovery: 0, backlog: 60, pace: 0)))
        let run = Task { await session.run(known: SimulatedLink.id) }
        defer { run.cancel() }
        for await update in session.updates {
            if case let .passed(text) = update, let line = Line(text) { #expect(!line.isAlarm) }
            if case .synced = update { break }
        }
    }
}
