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
            #expect(agree / total > 0.55)

            var day = Day(key: key)
            DayBuilder.addNight(to: &day, samples: samples)
            let hrv = try #require(day.hrv), resting = try #require(day.restingRate), breaths = try #require(day.respiration)
            print("hrv", hrv, plan.hrv, "rhr", resting, plan.resting, "resp", breaths)
            #expect(abs(hrv / plan.hrv - 1) < 0.25)
            #expect(abs(resting - plan.resting) < 5)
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
        #expect((9...14).contains(Load.strain(run)))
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
}
