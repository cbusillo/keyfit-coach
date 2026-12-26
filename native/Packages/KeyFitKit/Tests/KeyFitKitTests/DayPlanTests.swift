@testable import KeyFitKit
import Testing

/// Breaks when the next step is practice before a due test, more practice without a rest, or never an end.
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

    @Test func lessonsHaveRestsAndAnEnd() {
        #expect(next().title == "Home row lesson")
        let resting = next(lessons: [1000 - DayPlan.restMinutes + 6.5])
        #expect(resting.activity == nil && resting.reason.contains("7 minutes"))
        #expect(next(lessons: [1000 - DayPlan.restMinutes]).activity == .lesson)
        #expect(next(lessons: Array(repeating: 100, count: DayPlan.lessonsADay)).title == "Done for today")
    }
}
