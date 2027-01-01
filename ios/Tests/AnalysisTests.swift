import Foundation
import Testing
@testable import VibeHealth

@Suite struct AnalysisTests {
    let world = SampleWorld()
    let key = DayKey(string: "2026-11-18")

    @Test func rmssdOfKnownSeries() throws {
        let series = (0..<200).map { $0 % 2 == 0 ? 1000 : 1040 }
        #expect(abs(try #require(Vitals.rmssd(series)) - 40) < 0.001)
        // One missed beat must not blow the value up.
        var ectopic = series
        ectopic[100] = 1900
        #expect(abs(try #require(Vitals.rmssd(ectopic)) - 40) < 0.001)
        #expect(Vitals.rmssd([1000, 1010]) == nil)
    }

    @Test func findsTheNight() throws {
        for offset in 0..<5 {
            let key = key.advanced(by: offset)
            let plan = world.plan(key)
            let window = DayBuilder.nightWindow(key)
            let samples = world.samples(from: Date(timeIntervalSince1970: Double(window.lowerBound)),
                                        to: Date(timeIntervalSince1970: Double(window.upperBound)))
            let night = try #require(SleepAnalysis.night(in: samples))
            #expect(abs(night.start.timeIntervalSince(plan.night.start)) < 25 * 60)
            #expect(abs(night.end.timeIntervalSince(plan.night.end)) < 25 * 60)
            var agree = 0.0, total = 0.0
            for minute in stride(from: plan.night.start, to: plan.night.end, by: 60) {
                let truth = plan.night.spans.first { minute < $0.end }?.stage
                let guess = night.spans.first { minute < $0.end }?.stage
                total += 1
                if truth == guess { agree += 1 }
            }
            print("stage agreement", key, (agree / total * 100).rounded(), "asleep", night.minutesAsleep, plan.night.minutesAsleep)
            #expect(agree / total > 0.75)

            var day = Day(key: key)
            DayBuilder.addNight(to: &day, samples: samples)
            let hrv = try #require(day.hrv), resting = try #require(day.restingRate), breaths = try #require(day.respiration)
            print("hrv", hrv, plan.hrv, "rhr", resting, plan.resting, "resp", breaths)
            #expect(abs(hrv / plan.hrv - 1) < 0.25)
            #expect(abs(resting - plan.resting) < 2)
            #expect(abs(breaths - 14.7) < 1)
        }
    }

    /// The live stream alone carries no movement. The night must still not swallow the evening.
    @Test(arguments: [0.0, 8.0]) func findsTheNightInThePulseAlone(startsLate: Double) throws {
        for offset in 0..<5 {
            let key = key.advanced(by: offset)
            let plan = world.plan(key)
            let window = DayBuilder.nightWindow(key)
            let samples = world.samples(from: Date(timeIntervalSince1970: Double(window.lowerBound) + startsLate * 3600),
                                        to: Date(timeIntervalSince1970: Double(window.upperBound)))
                .map { Sample(time: $0.time, heartRate: $0.heartRate, rr: $0.rr) }
            let night = try #require(SleepAnalysis.night(in: samples))
            print("pulse alone", key, night.start.timeIntervalSince(plan.night.start) / 60, night.end.timeIntervalSince(plan.night.end) / 60)
            #expect(abs(night.start.timeIntervalSince(plan.night.start)) < 40 * 60)
            #expect(abs(night.end.timeIntervalSince(plan.night.end)) < 40 * 60)
        }
    }

    @Test func stepsComeFromDifferences() async throws {
        let store = try Store(path: NSTemporaryDirectory() + UUID().uuidString + ".sqlite")
        let midnight = 1_798_000_020
        // Before midnight, two walks with a gap between them, then the counter begins anew.
        let counts = [(-300, 5000), (-60, 5040), (60, 5100), (120, 5150), (7200, 5900), (7260, 20), (7320, 80)]
        try await store.save(samples: counts.map { Sample(time: midnight + $0.0, heartRate: 70, stepCounter: $0.1) }, unknown: [])
        #expect(try await store.steps(in: midnight..<midnight + 86400) == 60 + 50 + 750 + 60)
        #expect(try await store.steps(in: midnight - 172_800..<midnight - 86400) == nil)
        try await store.save(live: [Sample(time: midnight + 7325, heartRate: 71)])
        #expect(try await store.steps(in: midnight..<midnight + 86400) == 920)
    }

    @Test func oxygenCountsEveryMeasurementOnce() {
        func window(_ index: Int, _ values: [Int]) -> [Sample] { values.enumerated().map { Sample(time: 1_798_000_200 + index * 1200 + $0, heartRate: 52, oxygen: $1) } }
        let four = (0..<4).flatMap { window($0, [96, 96, 97]) }
        #expect(DayBuilder.oxygen(four[...]) == nil)
        #expect(DayBuilder.oxygen((four + window(4, Array(repeating: 91, count: 20)))[...]) == 95)
    }

    @Test func higherOfBothCountersWins() {
        var day = Day(key: key)
        day.steps = 4000
        day.countSteps(band: 605)
        #expect(day.steps == 4000 && day.phoneSteps == 4000)
        day.countSteps(band: 12_100)
        #expect(day.steps == 10_000)
        day.countSteps(phone: 11_000)
        #expect(day.steps == 11_000)
    }

    /// A night, a restless or busy time after it, sleep once more, and then the day.
    private func secondSleep(gap: Int, moving: Double, rate: Int, again: Int = 85 * 60) -> (samples: [Sample], first: Night, wake: Date, end: Date) {
        let plan = world.plan(key), wake = plan.night.end, begin = Int(wake.timeIntervalSince1970), window = DayBuilder.nightWindow(key)
        var random = SampleWorld.Random(state: 3)
        var restless: Set<Int> = []
        // Movement comes in bouts of a minute.
        for minute in 0..<gap / 60 where Double.random(in: 0..<1, using: &random) < moving { restless.insert(minute) }
        let calm = Int(plan.resting) + 6
        let samples = world.samples(from: Date(timeIntervalSince1970: Double(window.lowerBound)), to: key.date.addingTimeInterval(21 * 3600)).map { sample in
            let elapsed = sample.time - begin
            guard elapsed >= 0, elapsed < gap + again else { return sample }
            let isMoving = elapsed < gap && restless.contains(elapsed / 60)
            let angle = isMoving ? Float.random(in: 0...1.5, using: &random) : Float((elapsed + gap) / 5400) * 0.3
            return Sample(time: sample.time, heartRate: elapsed < gap ? (isMoving ? rate + 8 : rate) : calm, rr: sample.rr, gravity: SIMD3(cos(angle), 0, sin(angle)))
        }
        return (samples, plan.night, wake, wake.addingTimeInterval(Double(gap + again)))
    }

    private func analysed(_ samples: [Sample]) -> Day {
        var day = Day(key: key)
        DayBuilder.addNight(to: &day, samples: samples.filter { $0.time < DayBuilder.nightWindow(key).upperBound })
        DayBuilder.addNaps(to: &day, samples: samples)
        return day
    }

    @Test func wokenUpTossedAboutAndSleptOn() throws {
        let made = secondSleep(gap: 95 * 60, moving: 0.2, rate: Int(world.plan(key).resting) + 8)
        let day = analysed(made.samples), night = try #require(day.night)
        print("slept on", night.start.timeIntervalSince(made.first.start) / 60, night.end.timeIntervalSince(made.end) / 60, "awake", night.minutes(in: .awake))
        #expect(abs(night.start.timeIntervalSince(made.first.start)) < 25 * 60)
        #expect(abs(night.end.timeIntervalSince(made.end)) < 15 * 60)
        // The restless minutes are not all sleep.
        #expect(night.minutes(in: .awake) > made.first.minutes(in: .awake) + 5)
        #expect(day.naps == nil)
    }

    /// Up and about, or awake in bed with the phone: the night is over, and what follows is a nap.
    @Test(arguments: [(0.95, 30), (0.65, 8)]) func gotUpAndLayDownAgain(moving: Double, above: Int) throws {
        let made = secondSleep(gap: 95 * 60, moving: moving, rate: Int(world.plan(key).resting) + above)
        let day = analysed(made.samples), night = try #require(day.night), nap = try #require(day.naps?.first)
        #expect(abs(night.end.timeIntervalSince(made.wake)) < 25 * 60)
        #expect(day.naps?.count == 1 && abs(nap.minutes - 85) < 15)
    }

    @Test func anOrdinaryDayHasNoNaps() {
        for offset in 0..<5 {
            let key = key.advanced(by: offset)
            var day = Day(key: key)
            let window = DayBuilder.sleepWindow(day)
            let samples = world.samples(from: Date(timeIntervalSince1970: Double(window.lowerBound)), to: Date(timeIntervalSince1970: Double(window.upperBound)))
            DayBuilder.addNight(to: &day, samples: samples.filter { $0.time < DayBuilder.nightWindow(key).upperBound })
            DayBuilder.addNaps(to: &day, samples: samples)
            #expect(day.night != nil && day.naps == nil)
        }
    }

    @Test func aNapPaysBackSleep() {
        var day = Day(key: key)
        day.sleepNeed = SleepNeed(base: 480, debt: 0, strain: 0)
        day.night = Night(start: key.date, end: key.date.addingTimeInterval(6 * 3600), spans: [StageSpan(stage: .light, start: key.date, end: key.date.addingTimeInterval(6 * 3600))], hasStages: false)
        let without = SleepPlan.need(base: 480, yesterday: day).debt
        day.naps = [Nap(start: key.date.addingTimeInterval(13 * 3600), end: key.date.addingTimeInterval(14 * 3600))]
        #expect(abs(without - SleepPlan.need(base: 480, yesterday: day).debt - 0.73 * 60) < 0.01)
    }

    @Test func clockTimesBecomeANight() {
        func at(_ hour: Int, _ minute: Int) -> Date { Calendar.current.date(bySettingHour: hour, minute: minute, second: 40, of: .now)! }
        func check(_ asleep: Date, _ awake: Date, _ from: Double, _ to: Double) {
            let night = SleepEdit.dates(on: key, asleep: asleep, awake: awake)
            #expect(night.lowerBound == key.date.addingTimeInterval(from * 3600) && night.upperBound == key.date.addingTimeInterval(to * 3600))
        }
        check(at(23, 30), at(7, 0), -0.5, 7)
        check(at(3, 15), at(11, 0), 3.25, 11)
        check(at(0, 0), at(8, 30), 0, 8.5)
        check(at(21, 0), at(23, 0), -3, -1)
    }

    /// Corrected times survive every new calculation, change all that follows from them, and can be changed again or taken back.
    @Test func aNightSetByHand() async throws {
        let store = try Store(path: NSTemporaryDirectory() + UUID().uuidString + ".sqlite"), analyst = Analyst(store: store)
        let now = key.date.addingTimeInterval(20 * 3600), plan = world.plan(key)
        try await store.save(days: world.history(days: 12, until: key.date.addingTimeInterval(-3600 * 3)).days)
        try await store.save(samples: world.samples(from: key.date.addingTimeInterval(-6 * 3600), to: now), unknown: [])
        func rebuild(_ day: Day?) async throws -> Day {
            if let day { try await store.save(days: [day]) }
            return try #require(try await analyst.rebuild(since: key.date, known: store.days(), body: SampleWorld.body, now: now).last { $0.key == key })
        }
        let measured = try await rebuild(nil), automatic = try #require(measured.night)
        #expect(measured.score != nil && measured.sleepEdit == nil)

        // Four hours only.
        var edited = measured
        let start = Date(timeIntervalSince1970: (plan.night.start.timeIntervalSince1970 / 60).rounded() * 60), short = start.addingTimeInterval(4 * 3600)
        edited.editSleep(from: start, to: short)
        let shorter = try await rebuild(edited)
        #expect(shorter.night?.start == start && shorter.night?.end == short)
        #expect(shorter.night?.spans.first?.start == start && shorter.night?.spans.last?.end == short && shorter.night?.hasStages == true)
        #expect(zip(shorter.night!.spans, shorter.night!.spans.dropFirst()).allSatisfy { $0.end == $1.start })
        #expect(shorter.hrv != measured.hrv && shorter.sleepPerformance! < measured.sleepPerformance! && shorter.score! < measured.score!)
        #expect(shorter.strain! >= measured.strain! && shorter.stress != measured.stress && shorter.curve.start == start)
        #expect(try await rebuild(nil) == shorter)

        // And once more, longer than anything the strap took for sleep.
        edited = shorter
        let long = automatic.end.addingTimeInterval(3600)
        edited.editSleep(from: start, to: long)
        let longer = try await rebuild(edited)
        #expect(longer.night?.end == long && longer.sleepPerformance! > shorter.sleepPerformance!)
        #expect(longer.sleepEdit?.before == automatic)

        edited = longer
        edited.undoSleepEdit()
        #expect(try await rebuild(edited) == measured)

        // Travels as JSON without loss.
        #expect(try Coding.decoder.decode(Day.self, from: Coding.encoder.encode(longer)) == longer)
    }

    @Test func aNightSetByHandWithoutMeasurements() async throws {
        let store = try Store(path: NSTemporaryDirectory() + UUID().uuidString + ".sqlite"), analyst = Analyst(store: store)
        let now = key.date.addingTimeInterval(20 * 3600), start = key.date, end = start.addingTimeInterval(8 * 3600)
        var day = Day(key: key)
        day.editSleep(from: start, to: end)
        let rebuilt = try #require(try await analyst.rebuild(since: key.date, known: [day], body: .init(), now: now).last { $0.key == key })
        #expect(rebuilt.night?.minutesAsleep == 480 && rebuilt.night?.hasStages == false && rebuilt.hrv == nil && rebuilt.sleepPerformance != nil)
        var undone = rebuilt
        undone.undoSleepEdit()
        #expect(undone.night == nil && undone.sleepPerformance == nil)

        // The seconds are gone, the course of the night is not.
        var old = Day(key: key)
        old.night = world.plan(key).night
        old.hrv = 60
        let known = old.night!
        old.editSleep(from: known.start.addingTimeInterval(-1800), to: known.end.addingTimeInterval(-3600))
        let cut = try #require(try await analyst.rebuild(since: key.date, known: [old], body: .init(), now: now).last { $0.key == key })
        #expect(cut.hrv == 60 && cut.night?.hasStages == true && abs(cut.night!.minutesInBed - known.minutesInBed + 30) < 0.01)
        #expect(abs(Stage.allCases.reduce(0) { $0 + cut.night!.minutes(in: $1) } - cut.night!.minutesInBed) < 0.01)
        undone = cut
        undone.undoSleepEdit()
        #expect(undone.night == known)
    }

    @Test func noNightWithoutWearing() {
        let still = (0..<40_000).map { Sample(time: 1_790_000_000 + $0, gravity: SIMD3(0, 0, 1), worn: false) }
        #expect(SleepAnalysis.night(in: still) == nil)
        #expect(SleepAnalysis.night(in: []) == nil)
    }

    @Test func scoreNeedsABaselineAndMovesTheRightWay() throws {
        let usual = (0..<10).map { Recovery.Night(hrv: 60 + Double($0 % 3) * 4, restingRate: 52 + Double($0 % 2), minutesAsleep: 460) }
        let normal = Recovery.Night(hrv: 64, restingRate: 52.5, minutesAsleep: 470)
        #expect(Recovery.evaluate(normal, baseline: Array(usual.prefix(3))).score == nil)
        let base = try #require(Recovery.evaluate(normal, baseline: usual).score)
        #expect((50...75).contains(base))
        let good = try #require(Recovery.evaluate(.init(hrv: 85, restingRate: 49, minutesAsleep: 500), baseline: usual).score)
        let bad = try #require(Recovery.evaluate(.init(hrv: 38, restingRate: 60, minutesAsleep: 300), baseline: usual).score)
        #expect(good > base && base > bad && bad < 34)
    }

    /// Days from the WHOOP account and a strap that knows only a piece of one of them.
    @Test func strapAndAccountShareADay() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try Store(path: folder.appending(path: "test.sqlite").path), analyst = Analyst(store: store)
        let today = DayKey(Date(timeIntervalSince1970: 1_790_000_000)), now = today.date.addingTimeInterval(20 * 3600)
        let account = world.history(days: 12, until: now).days.map { day in
            var day = day
            day.origin = .whoop
            day.curve = Curve(start: day.curve.start, values: [])
            return day
        }
        let day = try #require(account.last { $0.key == today })

        // Two hours in the afternoon, as if the strap came off afterwards.
        try await store.save(samples: world.samples(from: today.date.addingTimeInterval(14 * 3600), to: today.date.addingTimeInterval(16 * 3600)), unknown: [])
        try await store.save(days: analyst.rebuild(since: today.date, known: [], body: .init(), now: now))
        #expect(try await store.days().first { $0.key == today }?.origin == .strap)
        try await store.merge(days: account)
        var stored = try await store.days()
        let merged = try #require(stored.first { $0.key == today })
        #expect(merged.origin == .whoop && abs(merged.night!.minutesAsleep - day.night!.minutesAsleep) < 1)
        let rebuilt = try #require(try await analyst.rebuild(since: today.date, known: stored, body: .init(), now: now).last { $0.key == today })
        #expect(rebuilt.origin == .whoop && rebuilt.score == day.score && !rebuilt.curve.isEmpty)

        // What WHOOP had counted by the time of the import is a start, not the end of the day.
        #expect(rebuilt.strain == day.strain)
        var early = merged
        (early.strain, early.averageRate) = (0, nil)
        #expect(try #require(await analyst.rebuild(since: today.date, known: [early], body: .init(), now: now).last { $0.key == today }?.averageRate) > 30)

        // Half a night does not replace a whole one, a whole one does and has a score at once.
        let night = try #require(day.night)
        try await store.save(samples: world.samples(from: night.start.addingTimeInterval(-1800), to: night.start.addingTimeInterval(3 * 3600)), unknown: [])
        stored = try await store.days()
        #expect(try await analyst.rebuild(since: today.date, known: stored, body: .init(), now: now).last { $0.key == today }?.origin == .whoop)
        try await store.save(samples: world.samples(from: night.start.addingTimeInterval(3 * 3600), to: night.end.addingTimeInterval(3600)), unknown: [])
        let whole = try #require(try await analyst.rebuild(since: today.date, known: stored, body: .init(), now: now).last { $0.key == today })
        #expect(whole.origin == .strap && whole.score != nil)

        // Values from the evening say nothing about a night that a flight has moved half out of its window.
        var moved = whole
        moved.night!.start = whole.night!.start.addingTimeInterval(-7200)
        let after = try await analyst.rebuild(since: today.date.addingTimeInterval(15 * 3600), known: [moved], body: .init(), now: now).last { $0.key == today }
        #expect(after?.night?.start == moved.night!.start)
    }

    @Test func strainScale() {
        #expect(Load.strain(0) == 0)
        #expect(Load.strain(100_000) <= 21)
        let run = (0..<45).reduce(0.0) { sum, _ in sum + Load.impulse(0.75) }
        #expect((9...15).contains(Load.strain(run)))
    }

    @Test func historyIsPlausible() {
        let end = key.date.addingTimeInterval(20 * 3600)
        let history = world.history(days: 60, until: end)
        #expect(history.days.count == 61)
        let scores = history.days.compactMap(\.score)
        print("scores", scores)
        #expect(scores.count == 61 - Recovery.nightsNeeded)
        #expect(Set(scores.map { $0 < 34 ? 0 : $0 < 67 ? 1 : 2 }).count == 3)
        print("scores", history.days.compactMap { $0.strain.map { ($0 * 10).rounded() / 10 } })
        #expect(history.days.allSatisfy { ($0.strain ?? 0) > 1 && ($0.strain ?? 0) < 20 })
    }

    /// Walking raises the pulse without being stress. A pulse that rises without a step is.
    @Test func walkingIsNoStress() throws {
        let start = Date(timeIntervalSince1970: 1_798_000_020), first = Int(start.timeIntervalSince1970)
        func day(walks: Bool) throws -> Day {
            var counter = 5000
            let minutes = (0..<240).map { index in
                let isWalking = (60..<120).contains(index)
                if walks, isWalking { counter += 115 }
                return Minute(time: first + 60 * index, rate: isWalking ? 104 : 78, low: 70, high: 110, steps: counter)
            }
            var day = Day(key: DayKey(start))
            day.restingRate = 56
            day.maximumRate = 195
            day.curve = DayBuilder.curve(minutes, from: start, to: start.addingTimeInterval(240 * 60))
            return day
        }
        func levels(walks: Bool) throws -> [Double] { try Stress.levels(day(walks: walks)).map { try #require($0.level) } }
        let calm = try levels(walks: true), tense = try levels(walks: false)
        #expect(calm.count == 48)
        #expect(tense[16...22].allSatisfy { $0 > 2.5 })
        #expect(calm[16...22].allSatisfy { $0 < 1.6 })
        #expect(calm[0...10] == tense[0...10])
        #expect(Activity(start: start.addingTimeInterval(3600), end: start.addingTimeInterval(7200), averageRate: 104, maximumRate: 110, strain: 4)
            .symbol(in: try day(walks: true).curve) == "figure.walk")
    }

    /// Being busy at home raises the pulse and shakes the wrist. Only a real walk or real effort is an activity.
    @Test func onlyWalksAndEffortAreActivities() throws {
        let key = DayKey(string: "2026-12-14"), first = Int(key.date.timeIntervalSince1970) + 12 * 3600
        /// Pulse and what the step counter gained, for minutes 60 to 60 + `count` of three hours.
        func found(_ count: Int, known: [Activity] = [], _ minute: (Int) -> (rate: Double, steps: Int)) -> [Activity] {
            var counter = 5000
            let minutes = (0..<180).map { index in
                let (rate, steps) = (60..<60 + count).contains(index) ? minute(index) : (76, 0)
                counter += steps
                return Minute(time: first + 60 * index, rate: rate, low: Int(rate) - 5, high: Int(rate) + 5, steps: counter)
            }
            var day = Day(key: key)
            day.restingRate = 62
            day.activities = known
            DayBuilder.finish(&day, minutes: minutes, nextNight: nil, recent: [], body: .init(maximumRate: 195), now: key.date.addingTimeInterval(20 * 3600))
            return day.activities
        }
        let busy = [90, 12, 0, 47, 20, 105, 38, 0, 60, 25]
        #expect(found(60) { (104, busy[$0 % 10]) }.isEmpty)
        #expect(found(8) { _ in (104, 98) }.isEmpty)
        #expect(found(14) { _ in (104, 98) }.count == 1)
        // A red light on the way does not cut the walk in two.
        let walk = found(25) { (104, $0 == 72 ? 20 : 98) }
        #expect(walk.count == 1)
        #expect(try abs(#require(walk.first).start.timeIntervalSince1970 - Double(first + 3600)) <= 120)
        #expect(try (22...27).contains(#require(walk.first).end.timeIntervalSince(walk[0].start) / 60))
        #expect(found(12) { _ in (150, 0) }.count == 1)
        // What was given a name stays, found or not.
        let start = Date(timeIntervalSince1970: Double(first + 3600))
        var mine = Activity(start: start, end: start.addingTimeInterval(3600), averageRate: 104, maximumRate: 110, strain: 4)
        #expect(found(60, known: [mine]) { (104, busy[$0 % 10]) }.isEmpty)
        mine.name = "yoga"
        #expect(found(60, known: [mine]) { (104, busy[$0 % 10]) } == [mine])
        #expect(found(25, known: [mine]) { _ in (104, 98) }.map(\.name) == ["yoga"])
    }

    @Test func sleepDoesNotCountAsStress() {
        let start = Date(timeIntervalSince1970: 1_798_000_000)
        var day = Day(key: DayKey(start))
        day.restingRate = 55
        day.night = Night(start: start, end: start.addingTimeInterval(24 * 300), spans: [], hasStages: false)
        day.curve = Curve(start: start, values: Array(repeating: 100, count: 24) + Array(repeating: 62, count: 24))
        let levels = Stress.levels(day)
        #expect(levels.count == 48)
        #expect(Stress.minutes(levels).reduce(0, +) == 24 * 5)
        #expect(Stress.mean(levels)! < 1)
    }
}
