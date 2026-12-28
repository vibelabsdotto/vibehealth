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

    @Test func noNightWithoutWearing() {
        let still = (0..<40_000).map { Sample(time: 1_790_000_000 + $0, gravity: SIMD3(0, 0, 1), worn: false) }
        #expect(SleepAnalysis.night(in: still) == nil)
        #expect(SleepAnalysis.night(in: []) == nil)
    }

    @Test func scoreNeedsABaselineAndMovesTheRightWay() throws {
        let usual = (0..<10).map { VibeCheck.Night(hrv: 60 + Double($0 % 3) * 4, restingRate: 52 + Double($0 % 2), minutesAsleep: 460) }
        let normal = VibeCheck.Night(hrv: 64, restingRate: 52.5, minutesAsleep: 470)
        #expect(VibeCheck.evaluate(normal, baseline: Array(usual.prefix(3))).score == nil)
        let base = try #require(VibeCheck.evaluate(normal, baseline: usual).score)
        #expect((50...75).contains(base))
        let good = try #require(VibeCheck.evaluate(.init(hrv: 85, restingRate: 49, minutesAsleep: 500), baseline: usual).score)
        let bad = try #require(VibeCheck.evaluate(.init(hrv: 38, restingRate: 60, minutesAsleep: 300), baseline: usual).score)
        #expect(good > base && base > bad && bad < 34)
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
        #expect(scores.count == 61 - VibeCheck.nightsNeeded)
        #expect(Set(scores.map { $0 < 34 ? 0 : $0 < 67 ? 1 : 2 }).count == 3)
        print("scores", history.days.compactMap { $0.strain.map { ($0 * 10).rounded() / 10 } })
        #expect(history.days.allSatisfy { ($0.strain ?? 0) > 1 && ($0.strain ?? 0) < 20 })
    }
}
