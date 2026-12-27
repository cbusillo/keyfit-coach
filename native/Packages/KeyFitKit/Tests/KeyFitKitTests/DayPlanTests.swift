import Foundation
@testable import KeyFitKit
import Testing

/// Breaks when the next step is practice before a due test, a rest that takes the button away, or no word of one.
struct DayPlanTests {
    private func next(lessons: [Double] = [], now: Double = 1000, logiDays: Int = 5, sinceLogi: Int? = 1, letters: Bool = false, sinceSplit: Int? = nil) -> NextStep {
        DayPlan.next(DayPlan.Day(nowMs: now * 60000, lessonEndsMs: lessons.map { $0 * 60000 }, logiDays: logiDays, sinceLogi: sinceLogi,
                                 level: "Home row", lettersTaught: letters, sinceSplit: sinceSplit))
    }

    @Test func aDueTestComesBeforePracticeOnly() {
        #expect(next(logiDays: 0, sinceLogi: nil).activity == .logiTest)
        #expect(next(logiDays: 1, sinceLogi: 1).activity == .logiTest)
        #expect(next(logiDays: 1, sinceLogi: 0).activity == .lesson)
        #expect(next(sinceLogi: DayPlan.retestDays).activity == .logiTest)
        #expect(next(lessons: [100], logiDays: 0, sinceLogi: nil).activity == .lesson)
        #expect(next(letters: true).activity == .splitTest)
        #expect(next(letters: true, sinceSplit: 2).activity == .lesson)
    }

    /// Breaks when the short test is asked for before its letters are known, on one keyboard only, or again the same week.
    @Test func theShortTestComesOnBothKeyboardsOnceItsLettersAreKnown() {
        func next(_ ready: Bool, _ logi: Int?, _ split: Int?, letters: Bool = false) -> Activity? {
            var day = DayPlan.Day(nowMs: 0, lessonEndsMs: [], logiDays: 5, sinceLogi: 1, level: "Home row", lettersTaught: letters, sinceSplit: 1)
            (day.shortReady, day.sinceShortLogi, day.sinceShortSplit) = (ready, logi, split)
            return DayPlan.next(day).activity
        }
        #expect(next(false, nil, nil) == .lesson && next(true, nil, nil) == .shortSplit && next(true, nil, 0) == .shortLogi)
        #expect(next(true, 2, 2) == .lesson && next(true, 9, 9, letters: true) == .lesson)
    }

    @Test func aRestOrTheDaysEndIsAdviceAndNeverBlocks() {
        let fresh = next(), last = 1000 - DayPlan.restMinutes + 6.5
        let resting = next(lessons: [last]), rested = next(lessons: [1000 - DayPlan.restMinutes])
        let done = next(lessons: Array(repeating: 100, count: DayPlan.lessonsADay))
        #expect([resting, rested, done].allSatisfy { $0.activity == .lesson && $0.title == fresh.title })
        let best = Date(timeIntervalSince1970: (last + DayPlan.restMinutes) * 60).formatted(date: .omitted, time: .shortened)
        #expect(resting.reason.contains(best) && !rested.reason.contains("after"))
        #expect(done.reason != rested.reason)
    }
}
